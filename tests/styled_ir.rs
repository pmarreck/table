use table::style::{Colors, Rgb};
use table::styled_ir::{decode, encode};

#[test]
fn metadata_precedes_scope_and_channels_inherit_independently() {
    let wire = b"\x1cT2\x1b[bgc\x1f333\x1ec\x1fAbC\x1b]\
        \x1d\x1b[c\x1f00f\x1b]H\x1e\x1fName\x1fOther\
        \x1dB\x1e\x1b[c\x1f0f0\x1b]\x1f\x1b[bgc\x1f000\x1b]Alice\x1fBob\
        \x1e\x1f\x1fZ\x1c";
    let table = decode(wire).unwrap();
    assert_eq!(table.text.header.as_deref().unwrap(), ["Name", "Other"]);
    assert_eq!(table.text.rows, [["Alice", "Bob"], ["", "Z"]]);
    let gray = Some(Rgb(51, 51, 51));
    let green = Some(Rgb(0, 255, 0));
    assert_eq!(table.colors_at(0, 0), Colors { foreground: Some(Rgb(0, 0, 255)), background: gray });
    assert_eq!(table.colors_at(1, 0), Colors { foreground: green, background: Some(Rgb(0, 0, 0)) });
    assert_eq!(table.colors_at(1, 1), Colors { foreground: green, background: gray });
    assert_eq!(table.colors_at(2, 0), Colors { foreground: Some(Rgb(170, 187, 204)), background: gray });
    assert_eq!(decode(&encode(&table).unwrap()).unwrap(), table);
}

#[test]
fn preserves_unknown_scope_metadata_and_escapes() {
    let wire = b"\x1cT2\x1d\x1b[note\x1fbefore\x1be]\x1bu\x1bg\x1br\x1bfafter\x1b]B\x1e\x1f\x1be[\x1bu\x1c";
    let table = decode(wire).unwrap();
    assert_eq!(table.groups[&0].extra["note"], "before\x1b]\x1f\x1d\x1e\x1cafter");
    assert_eq!(table.text.rows, [["\x1b[\x1f"]]);
    assert_eq!(encode(&table).unwrap(), wire);
}

#[test]
fn rejects_invalid_metadata_with_its_location() {
    let invalid: &[(&[u8], &str)] = &[
        (b"\x1cT2\x1b[c\x1fzz0\x1b]\x1c", "table: invalid foreground color"),
        (b"\x1cT2\x1dB\x1e\x1b[bgc\x1fabcd\x1b]\x1fA\x1c", "row 1: invalid background color"),
        (b"\x1cT2\x1dB\x1e\x1fA\x1f\x1b[c\x1f\x1b]\x1c", "row 1, cell 2: invalid foreground color"),
        (b"\x1cT2\x1b[c\x1fabc\x1ec\x1f000\x1b]\x1c", "duplicate IR metadata key"),
        (b"\x1cT2\x1b[c\x1fabc\x1c", "closing escape"),
        (b"\x1cT2\x1dB\x1e\x1c", "row 1: expected at least one cell"),
        (b"\x1cT2\x1dB\x1e\x1fA\x1dH\x1e\x1fB\x1c", "expected H or B group marker"),
    ];
    for (wire, diagnostic) in invalid {
        let error = decode(wire).unwrap_err();
        assert!(error.contains(diagnostic), "{wire:?}: {error}");
    }
}

#[test]
fn unchanged_t1_examples_keep_their_wire_bytes() {
    for wire in [b"\x1cT1\x1c".as_slice(), b"\x1cT1\x1d\x1e\x1e\x1c", b"\x1cT1\x1f\x1e\x1c"] {
        let table = decode(wire).unwrap();
        assert_eq!(encode(&table).unwrap(), wire);
    }
}
