module State exposing (initial, inspect, invalidate, reset, sample)

import Dict
import Types exposing (Entry(..), Format(..), Model, Phase(..), Surface(..), visual)


sample : Model -> String
sample model =
    case model.surface of
        Guide samples _ ->
            Dict.get (model.source |> Maybe.map Types.formatName |> Maybe.withDefault "csv") samples
                |> Maybe.withDefault ""

        Converter ->
            "Name,Team,Score\nAlex,Design,98\nSam,Engineering,100\nYuki,Research,95\n"


initial : String -> Surface -> Model
initial revision surface =
    let
        defaults : Model
        defaults =
            { input = ""
            , seed = "42"
            , source = Nothing
            , destination = Markdown
            , detected = Nothing
            , phase = Loading
            , surface = surface
            , target = ""
            , draft = Nothing
            , entry = Controls
            , generated = False
            , token = 1
            , rows = 0
            , columns = 0
            , notice = ""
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
            , buildRevision = revision
            }
    in
    case surface of
        Converter ->
            { defaults | input = sample defaults }

        Guide _ _ ->
            { defaults | input = sample defaults, destination = Ansi, color = "always", lossy = True }


reset : Model -> Model
reset model =
    let
        clean : Model
        clean =
            initial model.buildRevision model.surface
    in
    { clean | token = model.token, legend = model.legend, phase = model.phase }


invalidate : Phase -> Model -> Model
invalidate phase model =
    { model | phase = phase, token = model.token + 1, notice = "", copyStatus = "" }


inspect : Format -> Int -> Int -> Model -> Model
inspect format rows columns model =
    let
        phase : Phase
        phase =
            if model.entry /= Controls && model.lossy && not (visual (Just format)) then
                Failed "--allow-lossy and --visual-glyphs require visual input"

            else if model.entry == CommandWithHeader && not (List.member format [ Csv, Tsv, Ndjson ]) then
                Failed "--header and --no-header apply only to CSV, TSV or NDJSON array input"

            else if visual (Just format) && not model.lossy then
                if model.entry /= Controls then
                    Failed "Visual input is lossy. Pass --allow-lossy to accept padding removal and possible prior clipping."

                else
                    Approval

            else
                Converting
    in
    { model
        | phase = phase
        , detected = Just format
        , rows = rows
        , columns = columns
        , page = min model.page ((max 1 columns - 1) // 8)
        , overrides = Dict.filter (\index _ -> index < columns) model.overrides
    }
