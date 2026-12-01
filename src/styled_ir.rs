//! T2 uses scope openers. T1 remains the canonical representation of plain tables.
use crate::style::{Metadata, Rgb, StyledTable};
use crate::{ESC, FS, GS, RS, Table, US, escape, unescape};

const SIGNATURE: &[u8] = b"\x1cT2";
const OPEN: &[u8] = b"\x1b[";
const CLOSE: &[u8] = b"\x1b]";

pub fn recognizes(input: &[u8]) -> bool {
    input.starts_with(b"\x1cT1") || input.starts_with(SIGNATURE)
}

pub fn decode(input: &[u8]) -> Result<StyledTable, String> {
    let Some(input) = input.strip_prefix(SIGNATURE) else {
        return crate::decode(input).map(StyledTable::from).map_err(str::to_owned);
    };
    let mut reader = Reader(input);
    let mut table = StyledTable::from(Table { header: None, rows: Vec::new() });
    table.table = reader.metadata("file")?;
    let mut row_index = 0;
    while reader.take(&[GS]) {
        let scope = format!("group at row {}", row_index + 1);
        let group = reader.metadata(&scope)?;
        let header = if row_index == 0 && reader.take(b"H") {
            true
        } else if reader.take(b"B") {
            false
        } else {
            return Err(format!("{scope}: expected H or B group marker"));
        };
        table.groups.insert(row_index, group);
        let start = row_index;
        while reader.take(&[RS]) {
            if header && row_index != start {
                return Err("IR header group must contain exactly one row".into());
            }
            let scope = format!("row {}", row_index + 1);
            let row_style = reader.metadata(&scope)?;
            if !row_style.is_empty() {
                table.rows.insert(row_index, row_style);
            }
            let mut cells = Vec::new();
            while reader.take(&[US]) {
                let col = cells.len();
                let scope = format!("row {}, cell {}", row_index + 1, col + 1);
                let cell_style = reader.metadata(&scope)?;
                if !cell_style.is_empty() {
                    table.cells.insert((row_index, col), cell_style);
                }
                cells.push(reader.text(false).map_err(|error| format!("{scope}: {error}"))?);
            }
            if cells.is_empty() {
                return Err(format!("{scope}: expected at least one cell"));
            }
            if header {
                table.text.header = Some(cells);
            } else {
                table.text.rows.push(cells);
            }
            row_index += 1;
        }
        if row_index == start {
            return Err(format!("{scope}: expected at least one row"));
        }
    }
    if !reader.take(&[FS]) {
        return Err("expected IR group or file terminator".into());
    }
    if !reader.0.is_empty() {
        return Err("trailing intermediate bytes".into());
    }
    table.validate()?;
    Ok(table)
}

pub fn encode(table: &StyledTable) -> Result<Vec<u8>, String> {
    table.validate()?;
    if !table.has_metadata() {
        return crate::encode(&table.text).map_err(str::to_owned);
    }
    let mut bytes = SIGNATURE.to_vec();
    emit_metadata(Some(&table.table), &mut bytes)?;
    for (row_index, row) in table.physical_rows().enumerate() {
        let group = table.groups.get(&row_index);
        let has_header = table.text.header.is_some();
        if row_index == 0 || (has_header && row_index == 1) || group.is_some() {
            bytes.push(GS);
            emit_metadata(group, &mut bytes)?;
            bytes.push(if has_header && row_index == 0 { b'H' } else { b'B' });
        }
        bytes.push(RS);
        emit_metadata(table.rows.get(&row_index), &mut bytes)?;
        for (col, cell) in row.iter().enumerate() {
            bytes.push(US);
            emit_metadata(table.cells.get(&(row_index, col)), &mut bytes)?;
            escape(cell, &mut bytes);
        }
    }
    bytes.push(FS);
    Ok(bytes)
}

fn valid_key(key: &str) -> bool {
    let Some((first, rest)) = key.as_bytes().split_first() else { return false };
    first.is_ascii_lowercase()
        && rest.iter().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'-' | b'.' | b'_'))
}

fn emit_metadata(meta: Option<&Metadata>, bytes: &mut Vec<u8>) -> Result<(), String> {
    use std::borrow::Cow;
    let Some(meta) = meta.filter(|entry| !entry.is_empty()) else { return Ok(()) };
    let mut fields = Vec::new();
    for (key, value) in &meta.extra {
        if !valid_key(key) || matches!(key.as_str(), "c" | "bgc") {
            return Err(format!("invalid IR metadata key {key:?}"));
        }
        fields.push((key.as_str(), Cow::Borrowed(value.as_str())));
    }
    for (key, rgb) in [("bgc", meta.colors.background), ("c", meta.colors.foreground)] {
        if let Some(rgb) = rgb {
            fields.push((key, Cow::Owned(rgb.to_string())));
        }
    }
    fields.sort_unstable_by_key(|(key, _)| *key);
    bytes.extend_from_slice(OPEN);
    for (index, (key, value)) in fields.into_iter().enumerate() {
        if index > 0 {
            bytes.push(RS);
        }
        bytes.extend_from_slice(key.as_bytes());
        bytes.push(US);
        escape(&value, bytes);
    }
    bytes.extend_from_slice(CLOSE);
    Ok(())
}

struct Reader<'a>(&'a [u8]);

impl Reader<'_> {
    fn take(&mut self, prefix: &[u8]) -> bool {
        if let Some(rest) = self.0.strip_prefix(prefix) {
            self.0 = rest;
            true
        } else {
            false
        }
    }

    fn text(&mut self, in_block: bool) -> Result<String, &'static str> {
        let mut bytes = Vec::new();
        while let Some((&first, rest)) = self.0.split_first() {
            match first {
                FS | GS | RS | US => break,
                ESC if in_block && self.0.starts_with(CLOSE) => break,
                ESC => {
                    let (&code, rest) = rest.split_first().ok_or("incomplete escape")?;
                    bytes.push(unescape(code)?);
                    self.0 = rest;
                }
                _ => {
                    bytes.push(first);
                    self.0 = rest;
                }
            }
        }
        String::from_utf8(bytes).map_err(|_| "invalid UTF-8 field")
    }

    fn metadata(&mut self, scope: &str) -> Result<Metadata, String> {
        self.read_metadata().map_err(|error| format!("{scope}: {error}"))
    }

    fn read_metadata(&mut self) -> Result<Metadata, String> {
        let mut meta = Metadata::default();
        if !self.take(OPEN) || self.take(CLOSE) {
            return Ok(meta);
        }
        loop {
            let key = self.text(true)?;
            if !valid_key(&key) || !self.take(&[US]) {
                return Err("expected IR metadata key and value separator".into());
            }
            let value = self.text(true)?;
            match key.as_str() {
                "c" | "bgc" => {
                    let (channel, name) = if key == "c" {
                        (&mut meta.colors.foreground, "foreground color")
                    } else {
                        (&mut meta.colors.background, "background color")
                    };
                    if channel.is_some() {
                        return Err(format!("duplicate IR metadata key {key:?}"));
                    }
                    *channel = Some(Rgb::from_hex(&value).ok_or_else(|| {
                        format!("invalid {name}; expected 3 or 6 hex digits")
                    })?);
                }
                _ => {
                    if meta.extra.contains_key(&key) {
                        return Err(format!("duplicate IR metadata key {key:?}"));
                    }
                    meta.extra.insert(key, value);
                }
            }
            if self.take(CLOSE) {
                return Ok(meta);
            }
            if self.0.is_empty() {
                return Err("unterminated IR metadata block".into());
            }
            if !self.take(&[RS]) {
                return Err("expected IR metadata pair separator or closing escape".into());
            }
        }
    }
}
