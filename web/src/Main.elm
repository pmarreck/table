port module Main exposing (main)

import Browser
import Dict
import Json.Encode as J
import Process
import Task
import Types exposing (Column, Format(..), Model, Msg(..), Reply, Setting(..), Toggle(..), formatName, parseFormat, visual)
import View


port toEngine : J.Value -> Cmd msg


port fromEngine : (Reply -> msg) -> Sub msg


sample : String
sample =
    "Name,Team,Score\nAlex,Design,98\nSam,Engineering,100\nYuki,Research,95\n"


main : Program String Model Msg
main =
    Browser.element
        { init = \revision -> ( { initial | buildRevision = revision }, Cmd.none )
        , update = update
        , subscriptions = \_ -> fromEngine Received
        , view = View.view
        }


initial : Model
initial =
    { input = sample
    , seed = "42"
    , source = Nothing
    , destination = Markdown
    , detected = Nothing
    , ready = False
    , inspecting = False
    , busy = False
    , token = 1
    , rows = 0
    , columns = 0
    , result = Nothing
    , error = ""
    , copyStatus = ""
    , header = True
    , lossy = False
    , plain = False
    , width = "80"
    , alignment = "auto"
    , overflow = "auto"
    , decimal = "."
    , color = "auto"
    , borders = "auto"
    , glyphs = "+,+,+,+,+,+,+,+,+,-,|"
    , overrides = Dict.empty
    , page = 0
    , legend = ""
    , jsonMode = "auto"
    , coerceEmptyToNull = False
    , buildRevision = "provenance-unavailable"
    }


changed : Model -> ( Model, Cmd Msg )
changed =
    schedule 220


schedule : Float -> Model -> ( Model, Cmd Msg )
schedule delay model =
    let
        next : Model
        next =
            { model | token = model.token + 1, result = Nothing, error = "", copyStatus = "", busy = False, inspecting = model.ready }
    in
    ( next
    , Cmd.batch
        [ toEngine (J.object [ ( "kind", J.string "invalidate" ), ( "token", J.int next.token ) ])
        , Process.sleep delay |> Task.perform (\_ -> Inspect next.token)
        ]
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        EditInput value ->
            changed { model | input = value, detected = Nothing }

        SetSource value ->
            changed { model | source = parseFormat value, detected = Nothing, page = 0 }

        SetDestination value ->
            case parseFormat value of
                Just format ->
                    schedule 0 { model | destination = format }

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
            if token /= model.token || not model.ready then
                ( model, Cmd.none )

            else if model.input == "" then
                ( { model | inspecting = False, detected = Nothing, rows = 0, columns = 0 }, Cmd.none )

            else
                ( { model | inspecting = True }, request "inspect" model )

        EditSeed value ->
            ( { model | seed = value }, Cmd.none )

        Generate fresh ->
            let
                token : Int
                token =
                    model.token + 1
            in
            ( { model | token = token, busy = True, inspecting = False, result = Nothing, error = "", copyStatus = "" }
            , toEngine (J.object [ ( "kind", J.string "example" ), ( "token", J.int token ), ( "seed", J.string model.seed ), ( "fresh", J.bool fresh ) ])
            )

        Received reply ->
            if reply.kind == "ready" then
                if reply.ok then
                    if model.ready then
                        ( { model | legend = reply.display }, Cmd.none )

                    else
                        ( { model | ready = True, inspecting = True, legend = reply.display }, request "inspect" model )

                else
                    ( { model | ready = False, error = reply.error }, Cmd.none )

            else if reply.token /= model.token then
                ( model, Cmd.none )

            else
                case reply.kind of
                    "example" ->
                        case reply.example of
                            Just example ->
                                schedule 0
                                    { initial
                                        | token = model.token
                                        , ready = True
                                        , buildRevision = model.buildRevision
                                        , legend = model.legend
                                        , seed = example.seed
                                        , input = example.input
                                        , destination = Maybe.withDefault Markdown (parseFormat example.destination)
                                        , jsonMode = example.jsonMode
                                        , lossy = visual (parseFormat example.source)
                                        , color = example.color
                                        , width = "2000"
                                    }

                            Nothing ->
                                ( { model | busy = False, error = reply.error }, Cmd.none )

                    "inspect" ->
                        let
                            inspected : Model
                            inspected =
                                { model
                                    | inspecting = False
                                    , detected =
                                        if reply.ok then
                                            parseFormat reply.source

                                        else
                                            Nothing
                                    , rows = reply.rows
                                    , columns = reply.columns
                                    , error = reply.error
                                    , page = min model.page ((max 1 reply.columns - 1) // 8)
                                    , overrides = Dict.filter (\index _ -> index < reply.columns) model.overrides
                                }
                        in
                        if reply.ok && (not (visual inspected.detected) || inspected.lossy) then
                            ( { inspected | busy = True }, request "convert" inspected )

                        else
                            ( inspected, Cmd.none )

                    "convert" ->
                        ( { model
                            | busy = False
                            , error = reply.error
                            , result =
                                if reply.ok then
                                    Just { display = reply.display, bytes = reply.bytes, warning = reply.warning, native = reply.native, rendered = reply.rendered }

                                else
                                    Nothing
                          }
                        , Cmd.none
                        )

                    "copy" ->
                        ( { model
                            | copyStatus =
                                if reply.ok then
                                    "Copied!"

                                else
                                    "Copy failed"
                            , error = reply.error
                          }
                        , Process.sleep 2000 |> Task.perform (\_ -> ResetCopy model.token)
                        )

                    "download" ->
                        ( { model | error = reply.error }, Cmd.none )

                    _ ->
                        ( model, Cmd.none )

        Copy ->
            ( model, action "copy" model )

        Download ->
            ( model, action "download" model )

        ResetCopy token ->
            if token == model.token then
                ( { model | copyStatus = "" }, Cmd.none )

            else
                ( model, Cmd.none )

        Example ->
            schedule 0 { initial | ready = model.ready, legend = model.legend, buildRevision = model.buildRevision, token = model.token }

        Clear ->
            changed { model | input = "", detected = Nothing, rows = 0, columns = 0, overrides = Dict.empty }


action : String -> Model -> Cmd Msg
action kind model =
    toEngine (J.object [ ( "kind", J.string kind ), ( "token", J.int model.token ) ])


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
