module Types exposing (Cell, Column, ConversionResult, ExampleData, Format(..), Model, Msg(..), Reply, Setting(..), Toggle(..), effectiveSource, formatLabel, formatName, names, parseFormat, visual)

import Dict exposing (Dict)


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
    { seed : String, source : String, destination : String, input : String, jsonMode : String, color : String }


type alias Reply =
    { kind : String, token : Int, ok : Bool, source : String, rows : Int, columns : Int, display : String, error : String, warning : String, bytes : Int, example : Maybe ExampleData, native : String, rendered : List (List Cell) }


type alias ConversionResult =
    { display : String, bytes : Int, warning : String, native : String, rendered : List (List Cell) }


type alias Model =
    { input : String
    , seed : String
    , source : Maybe Format
    , destination : Format
    , detected : Maybe Format
    , ready : Bool
    , inspecting : Bool
    , busy : Bool
    , token : Int
    , rows : Int
    , columns : Int
    , result : Maybe ConversionResult
    , error : String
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
    | Received Reply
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
