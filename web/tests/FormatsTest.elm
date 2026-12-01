module FormatsTest exposing (tests)

import Expect
import Test exposing (Test, describe, test)
import Types exposing (Format(..))


tests : Test
tests =
    describe "Public conversion formats"
        [ test "every supported format appears once in both dropdowns" <|
            \_ ->
                Types.names
                    |> List.map (\( _, name, _ ) -> name)
                    |> List.sort
                    |> Expect.equal [ "ansi", "ascii", "csv", "html", "ir", "markdown", "ndjson", "tsv" ]
        , test "HTML identifies its format and canonical transport name" <|
            \_ ->
                Types.parseFormat "html"
                    |> Maybe.map Types.formatName
                    |> Expect.equal (Just "html")
        , test "HTML preserves colors without fixed-width rendering controls" <|
            \_ ->
                Types.parseFormat "html"
                    |> Types.visual
                    |> Expect.equal False
        , test "NDJSON and JSONL identify the same format" <|
            \_ ->
                [ Types.parseFormat "ndjson", Types.parseFormat "jsonl" ]
                    |> Expect.equal [ Just Ndjson, Just Ndjson ]
        , test "NDJSON uses its canonical transport name" <|
            \_ -> Expect.equal "ndjson" (Types.formatName Ndjson)
        , test "unsupported source names do not silently select a format" <|
            \_ -> Expect.equal Nothing (Types.parseFormat "json")
        ]
