port module Main exposing (main)

import Browser
import Dict
import Guide
import Invocation
import Json.Decode as D
import Json.Encode as J
import Process
import Protocol
import State
import Task
import Types exposing (Column, Entry(..), Model, Msg(..), Phase(..), Reply(..), Setting(..), Surface(..), Toggle(..), available, formatName, parseFormat, visual)
import View


port toEngine : J.Value -> Cmd msg


port fromEngine : (D.Value -> msg) -> Sub msg


main : Program D.Value Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , subscriptions = \_ -> fromEngine Received
        , view =
            \model ->
                case model.surface of
                    Converter ->
                        View.view model

                    Guide _ fallback ->
                        Guide.view fallback model
        }


init : D.Value -> ( Model, Cmd Msg )
init flags =
    case D.decodeValue Protocol.flags flags of
        Ok ( revision, surface ) ->
            send "start" [] (State.initial revision surface)

        Err _ ->
            let
                model : Model
                model =
                    State.initial "" Converter
            in
            ( { model | phase = Unavailable "Invalid page configuration. Reload to try again." }, Cmd.none )


send : String -> List ( String, J.Value ) -> Model -> ( Model, Cmd Msg )
send kind fields model =
    ( model, toEngine (J.object (( "kind", J.string kind ) :: ( "token", J.int model.token ) :: fields)) )


changed : Model -> ( Model, Cmd Msg )
changed =
    schedule 220


limited : Model -> Bool
limited model =
    case model.surface of
        Guide _ _ ->
            not model.generated

        Converter ->
            False


schedule : Float -> Model -> ( Model, Cmd Msg )
schedule delay model =
    if not (available model) then
        ( model, Cmd.none )

    else
        let
            next : Model
            next =
                State.invalidate Waiting model
        in
        if limited next && String.length next.input > 16384 then
            stop (Failed "The demo accepts up to 16 KiB. Try the full converter.") model

        else if next.input == "" then
            stop
                (if limited next then
                    Failed "Paste a table or load a sample."

                 else
                    Idle
                )
                { model | detected = Nothing, rows = 0, columns = 0 }

        else
            ( next, Cmd.batch [ Tuple.second (send "invalidate" [] next), Process.sleep delay |> Task.perform (\_ -> Inspect next.token) ] )


stop : Phase -> Model -> ( Model, Cmd Msg )
stop phase model =
    send "invalidate" [] (State.invalidate phase model)


editInput : String -> Model -> ( Model, Cmd Msg )
editInput input model =
    changed { model | input = input, generated = False, detected = Nothing }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        EditInput value ->
            editInput value model

        SetSource value ->
            changed
                { model
                    | source = parseFormat value
                    , detected = Nothing
                    , page = 0
                    , entry = Controls
                    , draft = Nothing
                    , lossy =
                        if model.entry /= Controls then
                            True

                        else
                            model.lossy
                }

        SetDestination value ->
            case parseFormat value of
                Just format ->
                    schedule 0 { model | destination = format, draft = Nothing }

                Nothing ->
                    ( model, Cmd.none )

        SetSetting setting value ->
            changed
                (case setting of
                    Width ->
                        { model | width = value }

                    Alignment ->
                        { model | alignment = value }

                    Overflow ->
                        { model | overflow = value }

                    Decimal ->
                        { model | decimal = value }

                    Color ->
                        { model | color = value }

                    Borders ->
                        { model | borders = value }

                    Glyphs ->
                        { model | glyphs = value }

                    JsonMode ->
                        { model | jsonMode = value }
                )

        SetToggle toggle value ->
            changed
                (case toggle of
                    Header ->
                        { model | header = value }

                    Lossy ->
                        { model | lossy = value }

                    Plain ->
                        { model | plain = value }

                    EmptyNull ->
                        { model | coerceEmptyToNull = value }
                )

        SetColumn index setting value ->
            let
                old : Column
                old =
                    Dict.get index model.overrides |> Maybe.withDefault { width = "", alignment = "inherit", overflow = "inherit" }

                next : Column
                next =
                    case setting of
                        Width ->
                            { old | width = value }

                        Alignment ->
                            { old | alignment = value }

                        Overflow ->
                            { old | overflow = value }

                        _ ->
                            old
            in
            changed { model | overrides = Dict.insert index next model.overrides }

        SetPage page ->
            ( { model | page = max 0 (min page ((max 1 model.columns - 1) // 8)) }, Cmd.none )

        Inspect token ->
            if token == model.token && model.phase == Waiting then
                ( { model | phase = Inspecting }, request "inspect" model )

            else
                ( model, Cmd.none )

        EditSeed value ->
            ( { model | seed = value }, Cmd.none )

        Generate fresh ->
            send "example" [ ( "seed", J.string model.seed ), ( "fresh", J.bool fresh ) ] (State.invalidate Generating model)

        Received value ->
            case Protocol.receive model.token value of
                Nothing ->
                    ( model, Cmd.none )

                Just reply ->
                    receive reply model

        Copy ->
            send "copy" [] model

        CopyCommand ->
            send "copy" [ ( "command", J.string (Invocation.command model) ) ] model

        Download ->
            send "download" [] model

        ResetCopy token ->
            if token == model.token then
                ( { model | copyStatus = "" }, Cmd.none )

            else
                ( model, Cmd.none )

        Example ->
            if available model then
                schedule 0 (State.reset model)

            else
                send "start" [] (State.invalidate Loading (State.reset model))

        Clear ->
            editInput "" { model | overrides = Dict.empty }

        Cancel ->
            stop Canceled model

        OpenFile file ->
            send "file" [ ( "file", file ), ( "guide", J.bool (model.surface /= Converter) ) ] (State.invalidate Reading model)

        LoadSample ->
            editInput (State.sample model) model

        EditTarget text ->
            ( { model | target = text }, Cmd.none )

        SubmitTarget ->
            case parseFormat (String.toLower (String.trim model.target)) of
                Just format ->
                    if List.member format Invocation.supported then
                        schedule 0 { model | target = "", destination = format, draft = Nothing }

                    else
                        ( { model | notice = "Use the full converter for ASCII and IR." }, Cmd.none )

                Nothing ->
                    ( { model | notice = "Enter csv, tsv, jsonl, markdown, html or ansi." }, Cmd.none )

        EditCommand text ->
            ( { model | draft = Just text }, Cmd.none )

        SubmitCommand ->
            case Invocation.parse model (Maybe.withDefault (Invocation.command model) model.draft) of
                Ok parsed ->
                    schedule 0 parsed

                Err message ->
                    stop (Failed message) model


receive : Reply -> Model -> ( Model, Cmd Msg )
receive reply model =
    case reply of
        Ready legend ->
            schedule 0 { model | phase = Idle, legend = legend }

        Offline error ->
            stop (Unavailable error) model

        Rejected error ->
            ( { model | phase = Failed error }, Cmd.none )

        Generated example ->
            let
                clean : Model
                clean =
                    State.reset model
            in
            schedule 0
                { clean
                    | seed = example.seed
                    , input = example.input
                    , generated = True
                    , destination = example.destination
                    , jsonMode = example.jsonMode
                    , lossy = clean.lossy || visual (Just example.source)
                    , color = example.color
                    , width = "2000"
                }

        Inspected format rows columns ->
            let
                next : Model
                next =
                    State.inspect format rows columns model
            in
            if next.phase == Converting then
                ( next, request "convert" next )

            else
                ( next, Cmd.none )

        Converted result ->
            ( { model | phase = Success result }, Cmd.none )

        Loaded input ->
            editInput input model

        Saved status ->
            ( { model | copyStatus = status, notice = "" }
            , Process.sleep 2000 |> Task.perform (\_ -> ResetCopy model.token)
            )

        SaveFailed message ->
            ( { model | notice = message }, Cmd.none )


inputGlyphs : Model -> String
inputGlyphs model =
    if model.source /= Nothing && not (visual model.source) then
        ""

    else
        case model.borders of
            "ascii" ->
                "+,+,+,+,+,+,+,+,+,-,|"

            "unicode" ->
                "┌,┬,┐,├,┼,┤,└,┴,┘,─,│"

            "rounded" ->
                "╭,┬,╮,├,┼,┤,╰,┴,╯,─,│"

            "custom" ->
                model.glyphs

            _ ->
                ""


request : String -> Model -> Cmd Msg
request kind model =
    let
        column : ( Int, Column ) -> J.Value
        column ( index, option ) =
            J.object [ ( "index", J.int index ), ( "width", J.string option.width ), ( "alignment", J.string option.alignment ), ( "overflow", J.string option.overflow ) ]
    in
    toEngine
        (J.object
            [ ( "kind", J.string kind )
            , ( "token", J.int model.token )
            , ( "input", J.string model.input )
            , ( "limited", J.bool (limited model) )
            , ( "guide", J.bool (model.surface /= Converter) )
            , ( "options"
              , J.object
                    [ ( "from", J.string (model.source |> Maybe.map formatName |> Maybe.withDefault "auto") )
                    , ( "to", J.string (formatName model.destination) )
                    , ( "header", J.bool model.header )
                    , ( "jsonMode", J.string model.jsonMode )
                    , ( "coerceEmptyToNull", J.bool model.coerceEmptyToNull )
                    , ( "allowLossy", J.bool model.lossy )
                    , ( "plain", J.bool model.plain )
                    , ( "width", J.string model.width )
                    , ( "alignment", J.string model.alignment )
                    , ( "overflow", J.string model.overflow )
                    , ( "decimal", J.string model.decimal )
                    , ( "color", J.string model.color )
                    , ( "glyphs", J.string (inputGlyphs model) )
                    , ( "columns", J.list column (Dict.toList model.overrides) )
                    ]
              )
            ]
        )
