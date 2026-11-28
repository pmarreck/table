//! JSON Lines table codec. Number tokens stay textual, including large integers.
use crate::Table;
use std::collections::{HashMap, HashSet};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum OutputMode { #[default] Auto, Keys, Arrays }

#[derive(Debug)]
enum Value { Text(String), Atom(String), Null, Array(Vec<Value>), Object(Vec<(String, Value)>) }
impl Value {
    fn compact(&self, out: &mut String) {
        match self {
            Self::Text(s) => quote(s, out),
            Self::Atom(s) => out.push_str(s),
            Self::Null => out.push_str("null"),
            Self::Array(values) => {
                out.push('[');
                for (i, v) in values.iter().enumerate() { if i > 0 { out.push(','); } v.compact(out); }
                out.push(']');
            }
            Self::Object(values) => {
                out.push('{');
                for (i, (k, v)) in values.iter().enumerate() {
                    if i > 0 { out.push(','); } quote(k, out); out.push(':'); v.compact(out);
                }
                out.push('}');
            }
        }
    }
    fn cell(self) -> String {
        match self {
            Self::Text(s) | Self::Atom(s) => s,
            Self::Null => String::new(),
            value => { let mut out = String::new(); value.compact(&mut out); out }
        }
    }
}

pub fn number(text: &str) -> bool {
    let b = text.as_bytes(); let mut i = usize::from(b.first() == Some(&b'-'));
    if b.get(i) == Some(&b'0') { i += 1; }
    else {
        if !b.get(i).is_some_and(|c| matches!(c, b'1'..=b'9')) { return false; }
        while b.get(i).is_some_and(u8::is_ascii_digit) { i += 1; }
    }
    if b.get(i) == Some(&b'.') {
        i += 1; let start = i;
        while b.get(i).is_some_and(u8::is_ascii_digit) { i += 1; }
        if i == start { return false; }
    }
    if b.get(i).is_some_and(|c| *c == b'e' || *c == b'E') {
        i += 1;
        if b.get(i).is_some_and(|c| *c == b'+' || *c == b'-') { i += 1; }
        let start = i;
        while b.get(i).is_some_and(u8::is_ascii_digit) { i += 1; }
        if i == start { return false; }
    }
    i == b.len()
}

fn quote(text: &str, out: &mut String) {
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""), '\\' => out.push_str("\\\\"),
            '\u{8}' => out.push_str("\\b"), '\u{c}' => out.push_str("\\f"),
            '\n' => out.push_str("\\n"), '\r' => out.push_str("\\r"), '\t' => out.push_str("\\t"),
            c if c < ' ' => {
                use std::fmt::Write;
                // String's formatting implementation cannot fail.
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

// Match the structural/depth preflight used by the standard-parser backend,
// so truncated records take precedence over duplicate-member diagnostics.
fn balanced(bytes: &[u8]) -> bool {
    let (mut depth, mut quoted, mut escaped) = (0usize, false, false);
    for &byte in bytes {
        if escaped { escaped = false; }
        else if quoted && byte == b'\\' { escaped = true; }
        else if byte == b'"' { quoted = !quoted; }
        else if !quoted {
            match byte {
                b'[' | b'{' => { depth += 1; if depth > 128 { return false; } }
                b']' | b'}' => { if depth == 0 { return false; } depth -= 1; }
                _ => {}
            }
        }
    }
    depth == 0 && !quoted
}

struct Parser<'a> { bytes: &'a [u8], i: usize }
impl Parser<'_> {
    fn ws(&mut self) { while self.bytes.get(self.i).is_some_and(|c| matches!(c, b' ' | b'\t' | b'\r')) { self.i += 1; } }
    fn take(&mut self, b: u8) -> bool {
        if self.bytes.get(self.i) == Some(&b) { self.i += 1; true } else { false }
    }
    fn hex(&mut self) -> Result<u32, &'static str> {
        let mut n = 0;
        for _ in 0..4 {
            let b = *self.bytes.get(self.i).ok_or("invalid NDJSON")?;
            let digit = (b as char).to_digit(16).ok_or("invalid NDJSON")?;
            self.i += 1; n = n * 16 + digit;
        }
        Ok(n)
    }
    fn string(&mut self) -> Result<String, &'static str> {
        if !self.take(b'"') { return Err("invalid NDJSON"); }
        let mut out = Vec::new();
        loop {
            let b = *self.bytes.get(self.i).ok_or("invalid NDJSON")?; self.i += 1;
            match b {
                b'"' => return String::from_utf8(out).map_err(|_| "invalid NDJSON"),
                b'\\' => {
                    let e = *self.bytes.get(self.i).ok_or("invalid NDJSON")?; self.i += 1;
                    match e {
                        b'"' | b'\\' | b'/' => out.push(e),
                        b'b' => out.push(8), b'f' => out.push(12), b'n' => out.push(10), b'r' => out.push(13), b't' => out.push(9),
                        b'u' => {
                            let mut cp = self.hex()?;
                            if (0xd800..=0xdbff).contains(&cp) {
                                if !self.take(b'\\') || !self.take(b'u') { return Err("invalid NDJSON"); }
                                let low = self.hex()?;
                                if !(0xdc00..=0xdfff).contains(&low) { return Err("invalid NDJSON"); }
                                cp = 0x10000 + (cp - 0xd800) * 1024 + low - 0xdc00;
                            }
                            let c = char::from_u32(cp).ok_or("invalid NDJSON")?;
                            out.extend_from_slice(c.encode_utf8(&mut [0; 4]).as_bytes());
                        }
                        _ => return Err("invalid NDJSON"),
                    }
                }
                0..=31 => return Err("invalid NDJSON"),
                _ => out.push(b),
            }
        }
    }
    fn value(&mut self, depth: usize) -> Result<Value, &'static str> {
        self.ws();
        let first = *self.bytes.get(self.i).ok_or("invalid NDJSON")?;
        if first == b'"' { return self.string().map(Value::Text); }
        if first == b'[' || first == b'{' {
            if depth >= 128 { return Err("invalid NDJSON"); }
            self.i += 1; self.ws();
            let object = first == b'{'; let end = if object { b'}' } else { b']' };
            let mut values = Vec::new(); let mut pairs = Vec::new(); let mut keys = HashSet::new();
            if !self.take(end) {
                loop {
                    if object {
                        let key = self.string()?;
                        self.ws(); if !self.take(b':') { return Err("invalid NDJSON"); }
                        let value = self.value(depth + 1)?;
                        if !keys.insert(key.clone()) { return Err("duplicate NDJSON object key"); }
                        pairs.push((key, value));
                    } else { values.push(self.value(depth + 1)?); }
                    self.ws();
                    if self.take(end) { break; }
                    if !self.take(b',') { return Err("invalid NDJSON"); }
                    self.ws();
                }
            }
            return Ok(if object { Value::Object(pairs) } else { Value::Array(values) });
        }
        let start = self.i;
        while self.bytes.get(self.i).is_some_and(|c| !matches!(c, b' ' | b'\t' | b'\r' | b',' | b']' | b'}')) { self.i += 1; }
        let token = std::str::from_utf8(&self.bytes[start..self.i]).map_err(|_| "invalid NDJSON")?;
        match token {
            "null" => Ok(Value::Null),
            "true" | "false" => Ok(Value::Atom(token.into())),
            s if number(s) => Ok(Value::Atom(s.into())),
            _ => Err("invalid NDJSON"),
        }
    }
}

pub fn parse(input: &str, array_header: bool) -> Result<Table, &'static str> {
    let mut rows = Vec::new(); let mut header: Option<Vec<String>> = None; let mut object_shape = None;
    for line in input.split_terminator('\n') {
        let line = line.strip_suffix('\r').unwrap_or(line);
        if !balanced(line.as_bytes()) { return Err("invalid NDJSON"); }
        let mut parser = Parser { bytes: line.as_bytes(), i: 0 };
        let value = parser.value(0)?; parser.ws();
        if parser.i != line.len() { return Err("invalid NDJSON"); }
        match value {
            Value::Object(pairs) => {
                if object_shape == Some(false) { return Err("NDJSON rows must all be objects or all be arrays"); }
                object_shape = Some(true);
                if header.is_none() { header = Some(pairs.iter().map(|(key, _)| key.clone()).collect()); }
                let map: HashMap<_, _> = pairs.into_iter().map(|(k, v)| (k, v.cell())).collect();
                let keys = header.as_ref().ok_or("invalid NDJSON")?;
                if map.len() != keys.len() || keys.iter().any(|k| !map.contains_key(k)) { return Err("NDJSON object keys differ between rows"); }
                rows.push(keys.iter().map(|k| map[k].clone()).collect());
            }
            Value::Array(values) => {
                if object_shape == Some(true) { return Err("NDJSON rows must all be objects or all be arrays"); }
                object_shape = Some(false);
                rows.push(values.into_iter().map(Value::cell).collect());
            }
            _ => return Err("invalid NDJSON"),
        }
    }
    if object_shape == Some(false) && array_header && !rows.is_empty() { header = Some(rows.remove(0)); }
    let table = Table { header, rows }; table.validate()?; Ok(table)
}

pub fn write(table: &Table, mode: OutputMode, empty_null: bool) -> Result<String, &'static str> {
    table.validate()?;
    let keys = match mode { OutputMode::Auto => table.header.is_some(), OutputMode::Keys => true, OutputMode::Arrays => false };
    if keys && table.header.is_none() { return Err("--keys requires header data for NDJSON output"); }
    if keys {
        let mut seen = HashSet::new();
        if table.header.iter().flatten().any(|key| !seen.insert(key)) { return Err("NDJSON object output requires unique headers"); }
    }
    let mut out = String::new();
    if !keys { if let Some(header) = &table.header { array(header, false, true, &mut out); } }
    for row in &table.rows {
        if keys {
            out.push('{');
            for (i, (key, value)) in table.header.iter().flatten().zip(row).enumerate() {
                if i > 0 { out.push(','); } quote(key, &mut out); out.push(':'); cell(value, empty_null, &mut out);
            }
            out.push_str("}\n");
        } else { array(row, empty_null, false, &mut out); }
    }
    Ok(out)
}
fn cell(value: &str, empty_null: bool, out: &mut String) {
    if value.is_empty() && empty_null { out.push_str("null"); }
    else if number(value) { out.push_str(value); }
    else { quote(value, out); }
}
fn array(row: &[String], empty_null: bool, header: bool, out: &mut String) {
    out.push('[');
    for (i, value) in row.iter().enumerate() {
        if i > 0 { out.push(','); }
        if header { quote(value, out); } else { cell(value, empty_null, out); }
    }
    out.push_str("]\n");
}
