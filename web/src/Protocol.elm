module Protocol exposing (flags, receive)

import Dict
import Json.Decode as D exposing (Decoder, field)
import Types exposing (Cell, ConversionResult, ExampleData, Format, Reply(..), Surface(..), parseFormat)


flags : Decoder ( String, Surface )
flags =
    D.map2 Tuple.pair
        (field "revision" D.string)
        (field "samples" (D.nullable D.string)
            |> D.andThen
                (\raw ->
                    case raw of
                        Nothing ->
                            D.succeed Converter

                        Just json ->
                            case D.decodeString (D.dict D.string) json of
                                Ok samples ->
                                    if List.all (\key -> Dict.member key samples) [ "csv", "tsv", "html", "markdown", "ndjson", "ansi" ] then
                                        D.map (Guide samples) (field "preview" D.string)

                                    else
                                        D.fail "Incomplete samples"

                                Err _ ->
                                    D.fail "Invalid samples"
                )
        )


format : Decoder Format
format =
    D.string
        |> D.andThen
            (\name ->
                case parseFormat name of
                    Just known ->
                        D.succeed known

                    Nothing ->
                        D.fail "Unknown format"
            )


count : Decoder Int
count =
    D.int
        |> D.andThen
            (\n ->
                if n >= 0 then
                    D.succeed n

                else
                    D.fail "Negative count"
            )


example : Decoder ExampleData
example =
    D.map6 ExampleData
        (field "seed" D.string)
        (field "source" format)
        (field "destination" format)
        (field "input" D.string)
        (field "jsonMode" D.string)
        (field "color" D.string)
        |> D.andThen
            (\data ->
                if data.source /= data.destination && List.member data.jsonMode [ "arrays", "auto" ] && List.member data.color [ "always", "auto" ] then
                    D.succeed data

                else
                    D.fail "Invalid generated route"
            )


conversion : Decoder ConversionResult
conversion =
    let
        cell : Decoder Cell
        cell =
            D.map4 Cell (field "text" D.string) (field "header" D.bool) (field "foreground" D.string) (field "background" D.string)
    in
    D.map6 ConversionResult
        (field "display" D.string)
        (field "ansi" D.string)
        (field "bytes" count)
        (field "warning" D.string)
        (field "native" D.string)
        (field "rendered" (D.list (D.list cell)))


reply : String -> Bool -> Decoder Reply
reply kind ok =
    if not ok then
        let
            failure : String -> Reply
            failure =
                case kind of
                    "ready" ->
                        Offline

                    "copy" ->
                        SaveFailed

                    "download" ->
                        SaveFailed

                    _ ->
                        Rejected
        in
        D.map failure (field "error" D.string)

    else
        case kind of
            "ready" ->
                D.map Ready (field "display" D.string)

            "example" ->
                D.map Generated (field "example" example)

            "inspect" ->
                D.map3 Inspected (field "source" format) (field "rows" count) (field "columns" count)

            "convert" ->
                D.map Converted conversion

            "file" ->
                D.map Loaded (field "input" D.string)

            "copy" ->
                D.map Saved (field "label" D.string)

            "download" ->
                D.succeed (Saved "")

            _ ->
                D.fail "Unknown operation"


receive : Int -> D.Value -> Maybe Reply
receive token value =
    case D.decodeValue (field "token" D.int) value of
        Ok current ->
            if current /= token then
                Nothing

            else
                D.decodeValue (D.map2 reply (field "kind" D.string) (field "ok" D.bool) |> D.andThen identity) value
                    |> Result.withDefault malformed
                    |> Just

        Err _ ->
            Just malformed


malformed : Reply
malformed =
    Offline "Invalid response from the conversion engine. Reset to try again."
