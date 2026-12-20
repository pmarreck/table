//! Single-worker owned-buffer ABI; no caller-provided allocation/free pairs.
use crate::conversion::{self, Column, Output, Request};
use std::sync::Mutex;
struct State {
    request: Vec<u8>,
    result: Vec<u8>,
    source: u32,
    rows: u32,
    columns: u32,
    warnings: u32,
}
static STATE: Mutex<State> = Mutex::new(State {
    request: Vec::new(),
    result: Vec::new(),
    source: 0,
    rows: 0,
    columns: 0,
    warnings: 0,
});
#[no_mangle]
pub extern "C" fn table_request(length: u32) -> usize {
    let mut s = STATE.lock().unwrap();
    s.result.clear();
    s.source = 0;
    s.rows = 0;
    s.columns = 0;
    s.warnings = 0;
    s.request.clear();
    if length < 48 || length > 16 * 1024 * 1024 {
        return 0;
    }
    let extra = (length as usize).saturating_sub(s.request.len());
    if s.request.try_reserve(extra).is_err() {
        return 0;
    }
    s.request.resize(length as usize, 0);
    s.request.as_mut_ptr() as usize
}
#[no_mangle]
pub extern "C" fn table_result_ptr() -> usize {
    STATE.lock().unwrap().result.as_ptr() as usize
}
#[no_mangle]
pub extern "C" fn table_result_len() -> usize {
    STATE.lock().unwrap().result.len()
}
#[no_mangle]
pub extern "C" fn table_source() -> u32 {
    STATE.lock().unwrap().source
}
#[no_mangle]
pub extern "C" fn table_rows() -> u32 {
    STATE.lock().unwrap().rows
}
#[no_mangle]
pub extern "C" fn table_columns() -> u32 {
    STATE.lock().unwrap().columns
}
#[no_mangle]
pub extern "C" fn table_warnings() -> u32 {
    STATE.lock().unwrap().warnings
}
#[no_mangle]
pub extern "C" fn table_run() -> u32 {
    let mut s = STATE.lock().unwrap();
    s.source = 0;
    s.rows = 0;
    s.columns = 0;
    s.warnings = 0;
    match execute(&s.request) {
        Ok(Output {
            bytes,
            source,
            rows,
            columns,
            warnings,
        }) => {
            s.result = bytes;
            s.source = source;
            s.rows = rows;
            s.columns = columns;
            s.warnings = warnings;
            0
        }
        Err(message) => {
            s.result = message.into_bytes();
            1
        }
    }
}
fn execute(bytes: &[u8]) -> Result<Output, String> {
    let bad = || "invalid browser conversion request".to_string();
    if bytes.len() < 48 {
        return Err(bad());
    }
    let word = |i: usize| u32::from_le_bytes(bytes[i * 4..i * 4 + 4].try_into().unwrap());
    if word(0) != 0x31574254
        || word(1) > 1
        || word(2) > 8
        || word(3) > 8
        || word(4) & !255 != 0
        || word(9) > 10000
        || word(11) > 8 * 1024 * 1024
    {
        return Err(bad());
    }
    let count = word(9) as usize;
    let glyph_len = word(10) as usize;
    let input_len = word(11) as usize;
    let start = 48 + count * 16;
    if start > bytes.len()
        || glyph_len > bytes.len() - start
        || input_len != bytes.len() - start - glyph_len
    {
        return Err(bad());
    }
    let columns: Vec<Column> = (0..count)
        .map(|i| Column {
            index: word(12 + i * 4),
            width: word(13 + i * 4),
            alignment: word(14 + i * 4),
            overflow: word(15 + i * 4),
        })
        .collect();
    let glyphs =
        std::str::from_utf8(&bytes[start..start + glyph_len]).map_err(|_| "input is not UTF-8")?;
    let glyphs = if glyphs.is_empty() {
        None
    } else {
        Some(glyphs)
    };
    let input = &bytes[start + glyph_len..];
    conversion::run(
        input,
        Request {
            source: word(2),
            destination: word(3),
            flags: word(4),
            terminal: word(5),
            decimal: word(6),
            alignment: word(7),
            overflow: word(8),
            columns: &columns,
            glyphs,
        },
        word(1) == 0,
    )
}
