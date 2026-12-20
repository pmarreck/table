module Invocation exposing (command, parse, supported)

import Types exposing (Entry(..), Format(..), Model, effectiveSource, formatName, parseFormat, visual)


supported : List Format
supported =
    [ Csv, Tsv, Ndjson, Markdown, Ansi, Html ]


command : Model -> String
command model =
    let
        ansi : Bool
        ansi =
            model.destination == Ansi

        json : Bool
        json =
            model.destination == Ndjson

        flag : Bool -> String -> String
        flag enabled value =
            if enabled then
                " " ++ value

            else
                ""
    in
    "table"
        ++ (model.source |> Maybe.map (\source -> " --from " ++ formatName source) |> Maybe.withDefault "")
        ++ " --to "
        ++ formatName model.destination
        ++ flag (model.entry == CommandWithHeader && model.header) "--header"
        ++ flag (not model.header) "--no-header"
        ++ flag (model.lossy && (model.entry /= Controls || visual (effectiveSource model))) "--allow-lossy"
        ++ flag (ansi && model.color /= "auto") ("--color " ++ model.color)
        ++ flag (ansi && model.width /= "80") ("--terminal-width " ++ model.width)
        ++ flag (ansi && model.plain) "--plain"
        ++ flag (json && model.jsonMode /= "auto") ("--" ++ model.jsonMode)
        ++ flag (json && model.coerceEmptyToNull) "--coerce-empty-to-null"


parse : Model -> String -> Result String Model
parse model text =
    case String.words text of
        "table" :: args ->
            flags args
                Nothing
                False
                { model | draft = Nothing, entry = Command, source = Nothing, detected = Nothing, header = True, lossy = False, plain = False, color = "auto", width = "80", jsonMode = "auto", coerceEmptyToNull = False }

        _ ->
            Err "Start with table --to FORMAT. The guide runs one conversion without a shell."


flags : List String -> Maybe Format -> Bool -> Model -> Result String Model
flags args destination display model =
    case args of
        [] ->
            case destination of
                Nothing ->
                    Err "--to is required"

                Just to ->
                    if display && to /= Ansi then
                        Err "display options require ASCII or ANSI output"

                    else if to /= Ndjson && (model.jsonMode /= "auto" || model.coerceEmptyToNull) then
                        Err "--keys, --arrays and --coerce-empty-to-null require NDJSON output"

                    else
                        Ok { model | destination = to }

        "--from" :: "auto" :: rest ->
            flags rest destination display { model | source = Nothing }

        "--from" :: name :: rest ->
            guideFormat name |> Result.andThen (\source -> flags rest destination display { model | source = Just source })

        "--to" :: name :: rest ->
            guideFormat name |> Result.andThen (\to -> flags rest (Just to) display model)

        "--color" :: value :: rest ->
            if List.member value [ "never", "always", "auto" ] then
                flags rest destination True { model | color = value }

            else
                Err "Choose --color always, auto or never."

        "--terminal-width" :: value :: rest ->
            flags rest destination True { model | width = value }

        "--plain" :: rest ->
            flags rest destination True { model | plain = True }

        "--allow-lossy" :: rest ->
            flags rest destination display { model | lossy = True }

        "--no-header" :: rest ->
            flags rest destination display { model | entry = CommandWithHeader, header = False }

        "--header" :: rest ->
            flags rest destination display { model | entry = CommandWithHeader, header = True }

        "--coerce-empty-to-null" :: rest ->
            flags rest destination display { model | coerceEmptyToNull = True }

        option :: rest ->
            if List.member option [ "--ndjson", "--jsonl" ] then
                flags rest (Just Ndjson) display model

            else if List.member option [ "--keys", "--arrays" ] then
                let
                    mode : String
                    mode =
                        String.dropLeft 2 option
                in
                if model.jsonMode /= "auto" && model.jsonMode /= mode then
                    Err "--keys and --arrays cannot be used together"

                else
                    flags rest destination display { model | jsonMode = mode }

            else
                Err ("Unknown option or missing value in this guide. Check " ++ option)


guideFormat : String -> Result String Format
guideFormat name =
    case parseFormat name of
        Just format ->
            if List.member format supported then
                Ok format

            else
                Err "Use the full converter for ASCII and IR."

        Nothing ->
            Err "Enter csv, tsv, jsonl, markdown, html or ansi."
