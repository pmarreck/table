module View exposing (click, examples, fileChooser, licenses, preview, submit, view)

import Dict
import Html as H exposing (Html)
import Html.Attributes as A
import Html.Events as E
import Json.Decode as D
import Types exposing (Cell, Column, ConversionResult, Format(..), Model, Msg(..), Phase(..), Setting(..), Toggle(..), available, effectiveSource, errorText, formatLabel, formatName, names, visual, working)


select : String -> String -> String -> List ( String, String ) -> (String -> Msg) -> Bool -> Html Msg
select id caption value choices message disabled =
    H.div [ A.class "field" ]
        [ H.label [ A.for id ] [ H.text caption ]
        , H.select [ A.id id, A.value value, E.onInput message, A.disabled disabled ]
            (List.map (\( key, label ) -> H.option [ A.value key ] [ H.text label ]) choices)
        ]


check : String -> Bool -> Toggle -> Html Msg
check caption checked toggle =
    H.label [ A.class "check" ]
        [ H.input [ A.type_ "checkbox", A.checked checked, E.onCheck (SetToggle toggle) ] []
        , H.span [] [ H.text caption ]
        ]


alignChoices : List ( String, String )
alignChoices =
    [ ( "auto", "Auto" ), ( "left", "Left" ), ( "right", "Right" ), ( "center", "Center" ) ]


overflowChoices : List ( String, String )
overflowChoices =
    [ ( "auto", "Smart clipping" )
    , ( "suffix-ellipsis", "Keep start + ellipsis" )
    , ( "prefix-ellipsis", "Keep end + ellipsis" )
    , ( "truncate-right", "Keep start" )
    , ( "truncate-left", "Keep end" )
    ]


view : Model -> Html Msg
view model =
    let
        choices : List ( String, String )
        choices =
            List.map (\( _, key, label ) -> ( key, label )) names

        sourceName : String
        sourceName =
            model.source |> Maybe.map formatName |> Maybe.withDefault "auto"

        output : String
        output =
            Types.output model |> Maybe.map .display |> Maybe.withDefault ""

        hasResult : Bool
        hasResult =
            Types.output model /= Nothing

        blocked : Bool
        blocked =
            model.phase == Approval

        detected : String
        detected =
            if model.phase == Canceled then
                "Canceled"

            else if model.phase == Loading then
                "Loading converter…"

            else if not (available model) then
                "Converter unavailable"

            else if working model then
                "Checking input…"

            else
                model.detected |> Maybe.map (\f -> formatLabel f ++ " identified") |> Maybe.withDefault "Ready for your table"
    in
    H.div [ A.class "shell" ]
        [ H.header [ A.class "site-header" ]
            [ H.a [ A.href "./", A.class "brand", A.attribute "aria-label" "table home" ]
                [ H.span [ A.class "brand-mark", A.attribute "aria-hidden" "true" ] (List.repeat 6 (H.i [] [])), H.span [] [ H.text "table" ] ]
            , H.a [ A.class "github-link", A.href "https://github.com/pmarreck/table", A.target "_blank", A.rel "noopener noreferrer" ] [ H.text "View on GitHub ↗" ]
            ]
        , H.main_ []
            [ H.section [ A.class "intro" ]
                [ H.div []
                    [ H.p [ A.class "eyebrow" ] [ H.text "A UNIVERSAL TABLE CONVERTER" ]
                    , H.h1 [] [ H.text "Tables, translated." ]
                    , H.p [ A.class "lede" ] [ H.text "Move between data, documents and terminal tables. A cleaner format is a paste away." ]
                    ]
                , H.div [ A.class "privacy" ] [ H.span [ A.class "status-dot" ] [], H.text "Your data stays on this device" ]
                ]
            , H.div [ A.class "converter" ]
                [ H.div [ A.class "conversion-bar" ]
                    [ select "source-format" "Input format" sourceName (( "auto", "Auto-detect" ) :: choices) SetSource False
                    , H.span [ A.class "direction", A.attribute "aria-hidden" "true" ] [ H.text "→" ]
                    , select "output-format" "Output format" (formatName model.destination) choices SetDestination False
                    , examples model
                    ]
                , H.div [ A.class "workspace" ]
                    [ H.section [ A.class "editor-card" ]
                        [ H.div [ A.class "card-heading" ] [ H.h2 [] [ H.text "Source" ], H.span [ A.class "fingerprint", A.attribute "aria-live" "polite" ] [ H.text detected ] ]
                        , H.label [ A.for "source-input", A.class "sr-only" ] [ H.text "Source table" ]
                        , H.textarea [ A.id "source-input", A.value model.input, E.onInput EditInput, A.spellcheck False, A.attribute "wrap" "off", A.attribute "autocapitalize" "off", A.placeholder "Paste a table here…" ] []
                        , H.div [ A.class "editor-footer" ]
                            [ H.div [ A.class "text-actions" ]
                                [ H.button [ A.type_ "button", click Example ]
                                    [ H.text
                                        (if available model then
                                            "Load example"

                                         else
                                            "Reset & retry"
                                        )
                                    ]
                                , fileChooser model
                                , H.button [ A.type_ "button", click Clear ] [ H.text "Clear" ]
                                ]
                            , H.span [] [ H.text (String.fromInt (String.length model.input) ++ " characters") ]
                            ]
                        ]
                    , H.section [ A.class "editor-card result-card" ]
                        [ H.div [ A.class "card-heading" ]
                            [ H.h2 []
                                [ H.text
                                    (if model.destination == Markdown || model.destination == Html then
                                        formatLabel model.destination ++ " source"

                                     else
                                        "Result"
                                    )
                                ]
                            , H.div [ A.class "result-actions" ]
                                [ H.button [ A.type_ "button", A.class "download", A.disabled (not hasResult), click Download, A.title "Download the original output bytes", A.attribute "aria-label" "Download result" ] [ H.text "↓" ]
                                , H.button [ A.type_ "button", A.class "copy", A.disabled (not hasResult), click Copy ]
                                    [ H.text
                                        (if model.copyStatus /= "" then
                                            model.copyStatus

                                         else if model.destination == Ir then
                                            "Copy raw IR"

                                         else
                                            "Copy result"
                                        )
                                    ]
                                ]
                            ]
                        , if visual model.detected then
                            H.div [ A.classList [ ( "lossy", True ), ( "waiting", blocked ) ] ]
                                [ check "Accept possible loss from visual input" model.lossy Lossy
                                , if blocked then
                                    H.p [ A.attribute "role" "status" ] [ H.text "Check this box to convert. Padding is removed and text may already be clipped." ]

                                  else
                                    H.text ""
                                ]

                          else
                            H.text ""
                        , H.label [ A.for "result-output", A.class "sr-only" ] [ H.text "Converted table" ]
                        , H.textarea
                            [ A.id "result-output"
                            , A.value output
                            , A.readonly True
                            , A.spellcheck False
                            , A.attribute "wrap" "off"
                            , A.placeholder
                                (if blocked then
                                    "Waiting for your approval above."

                                 else
                                    "Your converted table appears here."
                                )
                            ]
                            []
                        , H.div [ A.class "editor-footer", A.attribute "aria-live" "polite" ]
                            [ H.span []
                                [ H.text
                                    (if hasResult then
                                        String.fromInt model.rows ++ " rows · " ++ String.fromInt model.columns ++ " columns"

                                     else
                                        "Waiting for conversion"
                                    )
                                ]
                            , H.span [] [ H.text (Types.output model |> Maybe.map (\r -> String.fromInt r.bytes ++ " bytes") |> Maybe.withDefault "") ]
                            ]
                        ]
                    ]
                , if errorText model /= "" then
                    H.div [ A.class "error", A.attribute "role" "alert" ] [ H.text (errorText model) ]

                  else
                    H.text ""
                , case Maybe.map .warning (Types.output model) of
                    Just warning ->
                        if String.isEmpty warning then
                            H.text ""

                        else
                            H.div [ A.id "result-warnings", A.class "ir-notice", A.attribute "role" "status" ] [ H.text warning ]

                    Nothing ->
                        H.text ""
                , case Types.output model of
                    Nothing ->
                        H.text ""

                    Just result ->
                        preview result
                , if hasResult || model.destination == Ir then
                    H.aside [ A.id "ir-help", A.class "ir-notice" ]
                        [ H.strong [] [ H.text "Native intermediate format (IR)" ]
                        , H.p []
                            [ H.text "T1 carries table data. T2 adds metadata such as foreground and background colors. "
                            , H.a [ A.href "https://github.com/pmarreck/table/blob/yolo/docs/intermediate-format.md" ] [ H.text "Read the IR format specification" ]
                            , H.text "."
                            ]
                        , H.p []
                            [ H.text "The preview shows control bytes as "
                            , H.a [ A.href "https://github.com/pmarreck/printable_binary" ] [ H.text "printable_binary" ]
                            , H.text " glyphs. Select IR as the output to copy or download the original bytes."
                            ]
                        , if model.destination == Ir then
                            H.text ""

                          else
                            H.pre [ A.id "native" ]
                                [ H.text (Maybe.withDefault "" (Maybe.map .native (Types.output model)))
                                ]
                        , H.div [ A.id "ir-legend", A.class "ir-legend" ] [ H.text model.legend ]
                        ]

                  else
                    H.text ""
                , if model.destination == Ansi then
                    H.p [ A.class "hint output-note" ] [ H.text "The preview makes ANSI escape codes visible. Copy and download retain the original styling codes." ]

                  else
                    H.text ""
                , H.div [ A.class "format-options" ]
                    [ select "header-mode"
                        (if effectiveSource model == Just Ndjson then
                            "Array input header"

                         else
                            "CSV / TSV header"
                        )
                        (if model.header then
                            "header"

                         else
                            "data"
                        )
                        [ ( "header", "First row is a header" ), ( "data", "All rows are data" ) ]
                        (\s -> SetToggle Header (s == "header"))
                        (effectiveSource model /= Just Csv && effectiveSource model /= Just Tsv && effectiveSource model /= Just Ndjson)
                    ]
                , if effectiveSource model == Just Ndjson then
                    H.p [ A.class "hint output-note" ] [ H.text "Object keys supply headers. For array input, choose whether the first row contains headers." ]

                  else
                    H.text ""
                , if model.destination == Ndjson then
                    H.div [ A.class "format-options" ]
                        [ select "json-row-form"
                            "JSON Lines row form"
                            model.jsonMode
                            [ ( "auto", "Objects with headers; arrays without" ), ( "keys", "Objects with keys (headers required)" ), ( "arrays", "Compact arrays" ) ]
                            (SetSetting JsonMode)
                            False
                        , check "Emit null for empty cells" model.coerceEmptyToNull EmptyNull
                        , H.p [ A.class "hint" ] [ H.text "Numbers become JSON numbers. Other cells stay strings. Compact arrays include a header row when headers are available." ]
                        ]

                  else
                    H.text ""
                , optionsView model
                ]
            ]
        , H.footer [ A.class "site-footer" ]
            [ H.span [] [ H.text ("Built with Elm + WebAssembly. Processed locally. " ++ model.buildRevision) ]
            , H.div [] [ H.a [ A.href "./README.html" ] [ H.text "Interactive guide" ], H.a [ A.href "https://github.com/pmarreck/table" ] [ H.text "Source code" ], licenses ]
            ]
        ]


optionsView : Model -> Html Msg
optionsView model =
    let
        rendering : Bool
        rendering =
            visual (Just model.destination)

        inputBorders : Bool
        inputBorders =
            visual (effectiveSource model) || (model.source == Nothing && model.detected == Nothing)
    in
    if not rendering && not inputBorders then
        H.text ""

    else
        H.details [ A.class "options" ]
            [ H.summary [] [ H.span [] [ H.text "Conversion options" ], H.span [ A.class "summary-hint" ] [ H.text "Layout, clipping and borders" ] ]
            , if rendering then
                H.div [ A.class "options-grid" ]
                    [ H.div [ A.class "field" ] [ H.label [ A.for "table-width" ] [ H.text "Table width" ], H.input [ A.id "table-width", A.type_ "number", A.min "1", A.max "10000", A.value model.width, E.onInput (SetSetting Width) ] [], H.small [] [ H.text "Maximum width in display cells" ] ]
                    , select "alignment" "Default alignment" model.alignment alignChoices (SetSetting Alignment) False
                    , select "clipping" "Clipping" model.overflow overflowChoices (SetSetting Overflow) False
                    , select "decimal" "Decimal separator" model.decimal [ ( ".", "Period (1.25)" ), ( ",", "Comma (1,25)" ), ( "٫", "Arabic (1٫25)" ) ] (SetSetting Decimal) False
                    , select "color" "ANSI color" model.color [ ( "auto", "Auto" ), ( "always", "Always" ), ( "never", "Never" ) ] (SetSetting Color) False
                    , H.div [ A.class "plain-option" ] [ check "Minimal layout (no borders)" model.plain Plain, H.small [] [ H.text "Auto preserves existing colors in ANSI output. Always also styles a header when the input has no colors." ] ]
                    ]

              else
                H.text ""
            , if inputBorders then
                H.div [ A.class "border-options" ]
                    [ select "input-borders" "Input borders" model.borders [ ( "auto", "Auto-detect" ), ( "ascii", "ASCII" ), ( "unicode", "Unicode" ), ( "rounded", "Rounded" ), ( "custom", "Custom glyphs" ) ] (SetSetting Borders) False
                    , if model.borders == "custom" then
                        H.div [ A.class "field wide" ] [ H.label [ A.for "custom-glyphs" ] [ H.text "Custom input glyphs" ], H.input [ A.id "custom-glyphs", A.value model.glyphs, E.onInput (SetSetting Glyphs) ] [], H.small [] [ H.text "11 comma-separated glyphs: top, middle and bottom junctions, then horizontal and vertical." ] ]

                      else
                        H.text ""
                    ]

              else
                H.text ""
            , if rendering && model.columns > 0 then
                columnsView model

              else
                H.text ""
            , if rendering then
                H.p [ A.class "hint render-note" ] [ H.text "Visual output can clip, pad or sanitize cell contents. Use CSV, TSV or IR to keep the data representation." ]

              else
                H.text ""
            ]


columnsView : Model -> Html Msg
columnsView model =
    let
        row : Int -> Html Msg
        row index =
            let
                column : Column
                column =
                    Dict.get index model.overrides |> Maybe.withDefault { width = "", alignment = "inherit", overflow = "inherit" }

                prefix : String
                prefix =
                    "column-" ++ String.fromInt (index + 1)
            in
            H.div [ A.class "column-row" ]
                [ H.strong [] [ H.text ("Column " ++ String.fromInt (index + 1)) ]
                , H.div [ A.class "column-width" ]
                    [ select (prefix ++ "-width-mode")
                        "Width"
                        (if column.width == "" then
                            "auto"

                         else
                            "fixed"
                        )
                        [ ( "auto", "Auto width" ), ( "fixed", "Fixed width" ) ]
                        (\s ->
                            SetColumn index
                                Width
                                (if s == "fixed" then
                                    "12"

                                 else
                                    ""
                                )
                        )
                        False
                    , if column.width /= "" then
                        H.input [ A.type_ "number", A.min "1", A.max "10000", A.value column.width, A.attribute "aria-label" ("Column " ++ String.fromInt (index + 1) ++ " width"), E.onInput (SetColumn index Width) ] []

                      else
                        H.text ""
                    ]
                , select (prefix ++ "-align") "Alignment" column.alignment (( "inherit", "Use default" ) :: alignChoices) (SetColumn index Alignment) False
                , select (prefix ++ "-clip") "Clipping" column.overflow (( "inherit", "Use default" ) :: overflowChoices) (SetColumn index Overflow) False
                ]

        start : Int
        start =
            model.page * 8
    in
    H.div [ A.class "column-options" ]
        [ H.div [ A.class "column-title" ] [ H.h3 [] [ H.text "Per-column overrides" ], H.span [] [ H.text "Defaults apply unless overridden" ] ]
        , H.div [] (List.map row (List.range start (min (model.columns - 1) (start + 7))))
        , if model.columns > 8 then
            H.div [ A.class "pagination" ] [ H.button [ A.type_ "button", A.disabled (model.page == 0), click (SetPage (model.page - 1)) ] [ H.text "Previous" ], H.span [] [ H.text (String.fromInt (start + 1) ++ "–" ++ String.fromInt (min model.columns (start + 8)) ++ " of " ++ String.fromInt model.columns) ], H.button [ A.type_ "button", A.disabled (start + 8 >= model.columns), click (SetPage (model.page + 1)) ] [ H.text "Next" ] ]

          else
            H.text ""
        ]


examples : Model -> Html Msg
examples model =
    H.div [ A.class "examples" ]
        [ H.form [ A.class "example-actions", submit (Generate False) ]
            [ H.button [ A.class "primary", A.type_ "button", click (Generate True), A.disabled (not (available model)), A.id "roll-example", A.title "Replace the input and choose two different formats" ] [ H.text "Roll" ]
            , H.label [ A.for "example-seed" ] [ H.text "Seed" ]
            , H.input [ A.id "example-seed", A.value model.seed, E.onInput EditSeed, A.maxlength 80, A.spellcheck False, A.autocomplete False ] []
            , H.button [ A.id "replay-example", A.type_ "submit", A.disabled (not (available model)) ] [ H.text "Replay" ]
            ]
        , H.div [ A.class "seed-note" ]
            [ H.small []
                [ H.text "Randomization chosen by the csprng "
                , H.a [ A.href "https://github.com/pmarreck/random" ] [ H.text "random" ]
                , H.text " project."
                ]
            , H.button [ A.id "cancel", A.type_ "button", click Cancel, A.disabled (not (working model)) ] [ H.text "Cancel" ]
            ]
        ]


preview : ConversionResult -> Html Msg
preview result =
    let
        cell : Cell -> Html Msg
        cell value =
            (if value.header then
                H.th

             else
                H.td
            )
                [ A.style "color" value.foreground, A.style "background-color" value.background ]
                [ H.text value.text ]
    in
    if List.isEmpty result.rendered then
        H.text ""

    else
        H.section [ A.class "preview" ]
            [ H.h2 [] [ H.text "Rendered" ]
            , H.table [ A.id "rendered" ]
                [ H.tbody [] (List.map (\row -> H.tr [] (List.map cell row)) result.rendered) ]
            , if List.length result.rendered == 40 then
                H.small [] [ H.text "Showing up to 40 rows." ]

              else
                H.text ""
            ]


click : Msg -> H.Attribute Msg
click msg =
    E.stopPropagationOn "click" (D.succeed ( msg, True ))


submit : Msg -> H.Attribute Msg
submit msg =
    E.custom "submit" (D.succeed { message = msg, stopPropagation = True, preventDefault = True })


fileChooser : Model -> Html Msg
fileChooser model =
    H.label [ A.class "file-picker" ]
        [ H.text "Open file"
        , H.input [ A.type_ "file", A.id "file", A.disabled (not (available model)), A.value "", E.on "change" (D.map OpenFile (D.at [ "target", "files", "0" ] D.value)) ] []
        ]


licenses : Html Msg
licenses =
    H.details [ A.class "licenses" ]
        [ H.summary [] [ H.text "Licenses" ]
        , H.a [ A.href "./LICENSES.txt" ] [ H.text "Runtime licenses and notices" ]
        ]
