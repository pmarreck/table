use table::style::{Colors, Rgb};
use table::{ansi_output, html, styled_ir, visual_input};

#[test]
fn html_colors_and_inert_text_round_trip() {
    let source = r##"<!DOCTYPE html><script>let s = '<table>not markup</table>';</script>
        <!-- <table>ignored</table> -->
        <TABLE onclick="x()" class=demo STYLE='background-color:#333; color:aliceblue'>
        <thead style="color: blue"><tr><th>Name<th>Score</tr></thead>
        <tbody><tr style="color: rgb(0 255 0);background:url('ignore;color:#bad')">
        <td style="background-color: #abc; color: red !important; color: blue" colspan=4>
"x &amp; &NotEqualTilde; &#x1f642; &lt;script&gt;"<br>next<script>not cell text</script></td>
        <td data-test=">oops">12</tr></tbody><tbody><tr><td></td><td>13</td></tr></tbody></TABLE>"##;
    let decoded = html::parse(source).unwrap();
    assert_eq!(decoded.text.header.as_deref().unwrap(), ["Name", "Score"]);
    assert_eq!(decoded.text.rows[0], ["\n\"x & ≂\u{338} 🙂 <script>\"\nnext", "12"]);
    assert_eq!(decoded.text.rows[1], ["", "13"]);
    assert_eq!(decoded.colors_at(0, 0), Colors { foreground: Some(Rgb(0, 0, 255)), background: Some(Rgb(51, 51, 51)) });
    assert_eq!(decoded.colors_at(1, 0), Colors { foreground: Some(Rgb(255, 0, 0)), background: Some(Rgb(170, 187, 204)) });
    assert_eq!(decoded.colors_at(1, 1).foreground, Some(Rgb(0, 255, 0)));
    assert_eq!(decoded.colors_at(2, 1).foreground, Some(Rgb(240, 248, 255)));

    let ir = styled_ir::encode(&decoded).unwrap();
    let result = html::write(&styled_ir::decode(&ir).unwrap()).unwrap();
    assert!(result.contains("&lt;script&gt;"));
    assert!(result.contains("color:#ff0000;background-color:#aabbcc;"));
    let reparsed = html::parse(&result).unwrap();
    assert_eq!(decoded.text, reparsed.text);
    for row in 0..3 {
        for column in 0..2 {
            assert_eq!(decoded.colors_at(row, column), reparsed.colors_at(row, column));
        }
    }
}

#[test]
fn html_reports_the_invalid_property_and_scope() {
    let cases = [
        (r##"<table style="color:#nope"></table>"##, "table: invalid or unsupported color"),
        (r#"<table><tr style="background-color:rgba(0,0,0,.2)"><td>x</td></tr></table>"#, "row 1: invalid or unsupported background-color"),
        (r##"<table><tr><td>x<td style="color:#12345">y</tr></table>"##, "row 1, cell 2: invalid or unsupported color"),
        ("<table><tr><td>x</tr><tr><td>y<td>z</tr></table>", "ragged rows"),
        ("<table></table><table></table>", "exactly one HTML table"),
    ];
    for (input, diagnostic) in cases {
        let error = html::parse(input).unwrap_err();
        assert!(error.contains(diagnostic), "{input}: {error}");
    }
}

#[test]
fn ansi_reads_basic_bright_indexed_and_rgb_in_one_row() {
    let input = "+---+---+---+---+\n\x1b[31;104m| A \x1b[0m| \x1b[38;5;196mB\x1b[39m | \x1b[48:5:245mC\x1b[49m | \x1b[38:2::1:2:3;48;2;4;5;6mD\x1b[m |\n+---+---+---+---+\n";
    let (table, mixed) = visual_input::parse_styled(input, None).unwrap();
    assert!(!mixed);
    assert_eq!(table.text.rows, [["A", "B", "C", "D"]]);
    assert_eq!(table.colors_at(0, 0), Colors { foreground: Some(Rgb(128, 0, 0)), background: Some(Rgb(0, 0, 255)) });
    assert_eq!(table.colors_at(0, 1), Colors { foreground: Some(Rgb(255, 0, 0)), background: None });
    assert_eq!(table.colors_at(0, 2), Colors { foreground: None, background: Some(Rgb(138, 138, 138)) });
    assert_eq!(table.colors_at(0, 3), Colors { foreground: Some(Rgb(1, 2, 3)), background: Some(Rgb(4, 5, 6)) });
}

#[test]
fn ansi_mixed_cells_and_malformed_extended_colors() {
    let input = "+----+\n| \x1b[31mA\x1b[32mB\x1b[0m |\n+----+\n";
    let (table, mixed) = visual_input::parse_styled(input, None).unwrap();
    assert!(mixed);
    assert_eq!(table.colors_at(0, 0).foreground, Some(Rgb(128, 0, 0)));
    for (control, error) in [
        ("38;5;256", "invalid ANSI foreground color"),
        ("48:2::5:6", "invalid ANSI background color"),
        ("38;2;1;2", "invalid ANSI foreground color"),
    ] {
        let text = format!("+---+\n| \x1b[{control}mA |\n+---+\n");
        assert_eq!(visual_input::parse_styled(&text, None).unwrap_err(), error);
    }
}

#[test]
fn ansi_color_is_applied_to_rendered_cells_after_clipping() {
    let table = html::parse(r##"<table style="background-color:#123"><tr><td style="color:#fff">界xyz<td>go</tr></table>"##).unwrap();
    let rendered = "┌─────┬────┐\n│ 界… │ go │\n└─────┴────┘\n";
    let painted = ansi_output::paint(&table, rendered.as_bytes()).unwrap();
    let expected = "┌─────┬────┐\n│\x1b[38;2;255;255;255m\x1b[48;2;17;34;51m 界… \x1b[0m│\x1b[48;2;17;34;51m go \x1b[0m│\n└─────┴────┘\n";
    assert_eq!(painted, expected.as_bytes());
    let (table, mixed) = visual_input::parse_styled(expected, None).unwrap();
    assert!(!mixed);
    assert_eq!(table.text.rows, [["界…", "go"]]);
    assert_eq!(table.colors_at(0, 0), Colors { foreground: Some(Rgb(255, 255, 255)), background: Some(Rgb(17, 34, 51)) });
}
