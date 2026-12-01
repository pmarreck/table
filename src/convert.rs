//! Shared parsing and text output for the Rust CLI and WASM adapter.
use crate::ndjson::OutputMode;
use crate::style::StyledTable;

pub const DISCARDED_COLOR: &str = "color data was discarded";
pub const MIXED_ANSI: &str = "mixed ANSI cell colors were approximated using the first visible color";

pub fn parse(format: &str, bytes: &[u8], header: bool, glyphs: Option<&str>) -> Result<(StyledTable, bool), String> {
    if format == "ir" {
        return crate::styled_ir::decode(bytes).map(|table| (table, false));
    }
    let text = std::str::from_utf8(bytes).map_err(|_| if format == "ndjson" { "invalid NDJSON" } else { "input is not UTF-8" })?;
    if format == "html" {
        return crate::html::parse(text).map(|table| (table, false));
    }
    if format == "ansi" {
        return crate::visual_input::parse_styled(text, glyphs).map_err(str::to_owned);
    }
    let plain = match format {
        "csv" | "tsv" => crate::parse_delimited(text, format == "csv", header),
        "markdown" => crate::markdown::parse(text),
        "ndjson" => crate::ndjson::parse(text, header),
        "ascii" => crate::visual_input::parse(text, false, glyphs),
        _ => return Err("invalid input format".into()),
    }?;
    Ok((plain.into(), false))
}

pub fn write(format: &str, table: &StyledTable, json_mode: OutputMode, empty_null: bool) -> Result<Vec<u8>, String> {
    let text = match format {
        "ir" => return crate::styled_ir::encode(table),
        "html" => crate::html::write(table),
        "csv" | "tsv" => crate::write_delimited(&table.text, format == "csv"),
        "markdown" => crate::markdown::write(&table.text),
        "ndjson" => crate::ndjson::write(&table.text, json_mode, empty_null),
        _ => return Err("invalid output format".into()),
    }?;
    Ok(text.into_bytes())
}
