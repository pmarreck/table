module Guide exposing (view)

import Html as H exposing (Html)
import Html.Attributes as A
import Html.Events as E
import Invocation
import Json.Encode as J
import Types exposing (Format(..), Model, Msg(..), Phase(..), available, formatName, output)
import View exposing (click, submit)


label : Format -> String
label format =
    case format of
        Html ->
            "HTML"

        Ansi ->
            "ANSI"

        Ndjson ->
            "JSON Lines"

        _ ->
            Types.formatLabel format


selector : String -> String -> (String -> Msg) -> Bool -> Html Msg
selector id value message disabled =
    let
        choices : List (Html Msg)
        choices =
            List.map (\format -> H.option [ A.value (formatName format) ] [ H.text (label format) ]) Invocation.supported
    in
    H.select [ A.id id, A.value value, E.onInput message, A.disabled disabled ]
        (if id == "from" then
            H.option [ A.value "auto" ] [ H.text "Auto-detect" ] :: choices

         else
            choices
        )


status : Model -> String
status model =
    case model.phase of
        Success _ ->
            (Maybe.map label model.detected |> Maybe.withDefault "")
                ++ " · "
                ++ String.fromInt model.columns
                ++ (if model.columns == 1 then
                        " column"

                    else
                        " columns"
                   )

        Failed _ ->
            "Check input"

        Canceled ->
            "Canceled"

        Loading ->
            "Loading…"

        Unavailable _ ->
            "Static example"

        Generating ->
            "Generating…"

        Reading ->
            "Reading…"

        Waiting ->
            "Editing…"

        Idle ->
            "Ready"

        Inspecting ->
            "Checking…"

        Approval ->
            "Waiting for approval"

        Converting ->
            "Converting…"


mode : Model -> String
mode model =
    case model.phase of
        Success _ ->
            "WebAssembly · success (0)"

        Failed _ ->
            "Conversion failed (1)"

        Unavailable _ ->
            "Original example only"

        _ ->
            "Local WebAssembly"


editor : Model -> Html Msg
editor model =
    H.div [ A.class "pane editor" ]
        [ H.div [ A.class "bar" ]
            [ H.label [ A.for "from" ] [ H.text "Input" ]
            , selector "from" (Maybe.map formatName model.source |> Maybe.withDefault "auto") SetSource (not (available model))
            , H.button [ A.id "reset", click Example ] [ H.text "↺ Reset" ]
            ]
        , H.label [ A.for "source", A.class "hint" ] [ H.text "Edit, paste or open a UTF-8 table up to 16 KiB." ]
        , H.textarea [ A.id "source", A.value model.input, E.onInput EditInput, A.readonly (not (available model)), A.spellcheck False, A.autocomplete False, A.attribute "autocapitalize" "off", A.attribute "wrap" "off" ] []
        , H.div [ A.class "bar bottom" ]
            [ H.span [ A.id "status", A.attribute "role" "status" ] [ H.text (status model) ]
            , View.fileChooser model
            , H.button [ A.id "sample", click LoadSample, A.disabled (not (available model)) ] [ H.text "Load sample" ]
            ]
        ]


field : String -> String -> (String -> Msg) -> List (H.Attribute Msg)
field id value message =
    [ A.id id, A.value value, E.onInput message, A.attribute "autocapitalize" "off", A.autocomplete False, A.spellcheck False ]


screen : String -> Model -> Html Msg
screen fallback model =
    let
        text : String
        text =
            if available model then
                Maybe.map .display (output model) |> Maybe.withDefault ""

            else
                fallback
    in
    H.div [ A.class "pane terminal" ]
        [ H.div [ A.class "bar" ]
            [ H.label [ A.for "to" ]
                [ H.text
                    (if List.member model.destination [ Html, Markdown ] then
                        "Source"

                     else
                        "Output"
                    )
                ]
            , selector "to" (formatName model.destination) SetDestination (not (available model))
            , H.button [ A.id "copy", click Copy, A.disabled (output model == Nothing) ]
                [ H.text
                    (if model.copyStatus == "Copied!" then
                        model.copyStatus

                     else
                        "Copy result"
                    )
                ]
            ]
        , H.div [ A.class "screen", A.tabindex 0, A.attribute "role" "region", A.attribute "aria-label" "Conversion result" ]
            [ H.node "table-output" [ A.id "tty", A.attribute "aria-hidden" "true", A.property "ansi" (J.string (Maybe.map .ansi (output model) |> Maybe.withDefault "")) ] []
            , H.pre [ A.id "result" ] [ H.text text ]
            ]
        , H.form [ A.id "prompt", submit SubmitTarget ]
            [ H.label [ A.for "target" ] [ H.text "to >" ]
            , H.input (field "target" model.target EditTarget ++ [ A.attribute "aria-label" "Destination format", A.attribute "aria-describedby" "tip", A.maxlength 16, A.placeholder "Type a format", A.disabled (not (available model)) ]) []
            , H.button [ A.disabled (not (available model)) ] [ H.text "Enter ↵" ]
            ]
        , H.span [ A.class "hint", A.id "tip" ] [ H.text "Try jsonl, markdown or ansi at the prompt." ]
        ]


view : String -> Model -> Html Msg
view fallback model =
    let
        result : Maybe Types.ConversionResult
        result =
            output model

        native : String
        native =
            result |> Maybe.map .native |> Maybe.withDefault ""
    in
    H.div [ A.class "playground" ]
        [ View.examples model
        , H.section [ A.id "demo", A.attribute "aria-label" "Interactive example" ] [ editor model, screen fallback model ]
        , H.p [ A.id "feedback", A.attribute "role" "alert" ] [ H.text (Types.errorText model) ]
        , H.form [ A.class "command", submit SubmitCommand ]
            [ H.label [ A.for "command" ] [ H.text "$" ]
            , H.input (field "command" (Maybe.withDefault (Invocation.command model) model.draft) EditCommand ++ [ A.maxlength 512, A.attribute "aria-label" "Table command", A.attribute "aria-describedby" "command-help", A.disabled (not (available model)) ]) []
            , H.button [ A.disabled (not (available model)) ] [ H.text "Run" ]
            , H.button [ A.type_ "button", A.id "copy-command", click CopyCommand, A.disabled (result == Nothing || model.draft /= Nothing) ]
                [ H.text
                    (if model.copyStatus == "Command copied" then
                        model.copyStatus

                     else
                        "Copy command"
                    )
                ]
            ]
        , H.div [ A.class "notes" ]
            [ H.span [ A.id "mode", A.attribute "role" "status" ]
                [ H.text
                    (if model.draft == Nothing then
                        mode model

                     else if Types.errorText model == "" then
                        "Press Run to apply your edits."

                     else
                        mode model
                    )
                ]
            , H.span [ A.id "warning" ] [ H.text (Maybe.map .warning result |> Maybe.withDefault "") ]
            ]
        , if model.destination == Ansi then
            H.text ""

          else
            result |> Maybe.map View.preview |> Maybe.withDefault (H.text "")
        , H.section [ A.id "intermediate", A.hidden (String.isEmpty native) ]
            [ H.h2 [] [ H.text "Native intermediate format (IR)" ]
            , H.p []
                [ H.text "Every format maps to "
                , H.a [ A.href "https://github.com/pmarreck/table/blob/yolo/docs/intermediate-format.md" ] [ H.text "table’s native format" ]
                , H.text ". T1 stores the rows and cells. T2 also stores colors. "
                , H.a [ A.href "https://github.com/pmarreck/printable_binary" ] [ H.text "printable_binary" ]
                , H.text " makes the control characters visible here."
                ]
            , H.pre [ A.id "native", A.tabindex 0 ] [ H.text native ]
            , H.code [ A.id "legend" ] [ H.text model.legend ]
            ]
        , View.licenses
        ]
