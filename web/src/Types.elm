module Types exposing (Cell, Column, ConversionResult, Entry(..), ExampleData, Format(..), Model, Msg(..), Phase(..), Reply(..), Setting(..), Surface(..), Toggle(..), available, effectiveSource, errorText, formatLabel, formatName, names, output, parseFormat, visual, working)

import Dict exposing (Dict)
import Json.Decode as D


type Format
    = Csv
    | Tsv
    | Markdown
    | Ascii
    | Ansi
    | Ir
    | Ndjson
    | Html


type Setting
    = Width
    | Alignment
    | Overflow
    | Decimal
    | Color
    | Borders
    | Glyphs
    | JsonMode


type Toggle
    = Header
    | Lossy
    | Plain
    | EmptyNull


type alias Column =
    { width : String, alignment : String, overflow : String }


type alias Cell =
    { text : String, header : Bool, foreground : String, background : String }


type alias ExampleData =
    { seed : String, source : Format, destination : Format, input : String, jsonMode : String, color : String }


type Entry
    = Controls
    | Command
    | CommandWithHeader


type Surface
    = Converter
    | Guide (Dict String String) String


type Phase
    = Loading
    | Idle
    | Waiting
    | Inspecting
    | Approval
    | Generating
    | Reading
    | Converting
    | Success ConversionResult
    | Canceled
    | Failed String
    | Unavailable String


type Reply
    = Ready String
    | Inspected Format Int Int
    | Generated ExampleData
    | Converted ConversionResult
    | Loaded String
    | Saved String
    | Rejected String
    | SaveFailed String
    | Offline String


type alias ConversionResult =
    { display : String, ansi : String, bytes : Int, warning : String, native : String, rendered : List (List Cell) }


type alias Model =
    { input : String
    , seed : String
    , source : Maybe Format
    , destination : Format
    , detected : Maybe Format
    , phase : Phase
    , surface : Surface
    , generated : Bool
    , entry : Entry
    , draft : Maybe String
    , target : String
    , token : Int
    , rows : Int
    , columns : Int
    , notice : String
    , copyStatus : String
    , header : Bool
    , lossy : Bool
    , plain : Bool
    , width : String
    , alignment : String
    , overflow : String
    , decimal : String
    , color : String
    , borders : String
    , glyphs : String
    , overrides : Dict Int Column
    , page : Int
    , legend : String
    , jsonMode : String
    , coerceEmptyToNull : Bool
    , buildRevision : String
    }


type Msg
    = EditInput String
    | SetSource String
    | SetDestination String
    | SetSetting Setting String
    | SetToggle Toggle Bool
    | SetColumn Int Setting String
    | SetPage Int
    | Inspect Int
    | EditSeed String
    | Generate Bool
    | Received D.Value
    | Cancel
    | OpenFile D.Value
    | LoadSample
    | EditTarget String
    | SubmitTarget
    | EditCommand String
    | SubmitCommand
    | CopyCommand
    | Copy
    | Download
    | ResetCopy Int
    | Example
    | Clear


names : List ( Format, String, String )
names =
    [ ( Csv, "csv", "CSV" )
    , ( Tsv, "tsv", "TSV" )
    , ( Markdown, "markdown", "Markdown" )
    , ( Ascii, "ascii", "ASCII table" )
    , ( Ansi, "ansi", "ANSI table" )
    , ( Ir, "ir", "IR" )
    , ( Ndjson, "ndjson", "NDJSON/JSONL" )
    , ( Html, "html", "HTML table" )
    ]


formatName : Format -> String
formatName format =
    case format of
        Csv ->
            "csv"

        Tsv ->
            "tsv"

        Markdown ->
            "markdown"

        Ascii ->
            "ascii"

        Ansi ->
            "ansi"

        Ir ->
            "ir"

        Ndjson ->
            "ndjson"

        Html ->
            "html"


formatLabel : Format -> String
formatLabel format =
    names |> List.filter (\( f, _, _ ) -> f == format) |> List.head |> Maybe.map (\( _, _, label ) -> label) |> Maybe.withDefault ""


parseFormat : String -> Maybe Format
parseFormat name =
    names
        |> List.filter
            (\( _, value, _ ) ->
                value
                    == (if name == "jsonl" then
                            "ndjson"

                        else
                            name
                       )
            )
        |> List.head
        |> Maybe.map (\( f, _, _ ) -> f)


visual : Maybe Format -> Bool
visual format =
    format == Just Ascii || format == Just Ansi


effectiveSource : Model -> Maybe Format
effectiveSource model =
    case model.source of
        Nothing ->
            model.detected

        chosen ->
            chosen


output : Model -> Maybe ConversionResult
output model =
    case model.phase of
        Success result ->
            Just result

        _ ->
            Nothing


available : Model -> Bool
available model =
    case model.phase of
        Loading ->
            False

        Unavailable _ ->
            False

        _ ->
            True


working : Model -> Bool
working model =
    List.member model.phase [ Waiting, Inspecting, Reading, Generating, Converting ]


errorText : Model -> String
errorText model =
    case model.phase of
        Failed message ->
            message

        Unavailable message ->
            message

        _ ->
            model.notice
