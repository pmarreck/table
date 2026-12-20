module FrontendTest exposing (tests)

import Expect
import Invocation
import Json.Encode as J
import Protocol
import State
import Test exposing (Test, describe, test)
import Types exposing (Format(..), Model, Phase(..), Reply(..), Surface(..))


inspectReply : String -> J.Value
inspectReply format =
    J.object
        [ ( "kind", J.string "inspect" )
        , ( "token", J.int 4 )
        , ( "ok", J.bool True )
        , ( "columns", J.int 2 )
        , ( "rows", J.int 3 )
        , ( "source", J.string format )
        ]


initial : Model
initial =
    State.initial "build" Converter


tests : Test
tests =
    describe "Both Elm surfaces"
        [ test "a typed reply carries the source and dimensions" <|
            \_ ->
                Protocol.receive 4 (inspectReply "csv")
                    |> Expect.equal (Just (Inspected Csv 3 2))
        , test "cancel advances the generation, ignoring stale replies and dropping output" <|
            \_ ->
                let
                    previous : Model
                    previous =
                        { initial | token = 4, phase = Success { bytes = 1, display = "x", ansi = "", native = "", rendered = [], warning = "" } }

                    canceled : Model
                    canceled =
                        State.invalidate Canceled previous
                in
                ( canceled.phase, Types.output canceled, Protocol.receive canceled.token (inspectReply "csv") )
                    |> Expect.equal ( Canceled, Nothing, Nothing )
        , test "an unknown format is a protocol error" <|
            \_ ->
                case Protocol.receive 4 (inspectReply "zip") of
                    Just (Offline _) ->
                        Expect.pass

                    _ ->
                        Expect.fail "Invalid inspection passed"
        , test "visual conversion waits for explicit consent in the converter" <|
            \_ ->
                List.map (\lossy -> (State.inspect Ansi 2 3 { initial | lossy = lossy }).phase) [ False, True ]
                    |> Expect.equal [ Approval, Converting ]
        , test "custom JSON options round trip to canonical CLI arguments" <|
            \_ ->
                Invocation.parse initial "table --from tsv --jsonl --arrays --coerce-empty-to-null"
                    |> Result.map Invocation.command
                    |> Expect.equal (Ok "table --from tsv --to ndjson --arrays --coerce-empty-to-null")
        , test "explicit headers require a format that accepts them" <|
            \_ ->
                Invocation.parse initial "table --from html --to csv --header"
                    |> Result.map (State.inspect Html 1 2)
                    |> Result.map .phase
                    |> Expect.equal (Ok (Failed "--header and --no-header apply only to CSV, TSV or NDJSON array input"))
        , test "incompatible options do not silently fall back to another mode" <|
            \_ ->
                Invocation.parse initial "table --jsonl --arrays --keys"
                    |> Expect.equal (Err "--keys and --arrays cannot be used together")
        ]
