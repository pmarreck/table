//! Decode WHATWG character references as inert text.
use std::collections::HashMap;
use std::sync::OnceLock;

pub(crate) fn decode(mut input: &str, attribute: bool, output: &mut String) {
    while let Some(index) = input.find('&') {
        append_plain(&input[..index], output);
        input = &input[index + 1..];
        if let Some((ch, consumed)) = numeric(input) {
            output.push(ch);
            input = &input[consumed..];
        } else if let Some((text, consumed)) = named(input, attribute) {
            output.push_str(text);
            input = &input[consumed..];
        } else {
            output.push('&');
        }
    }
    append_plain(input, output);
}

fn append_plain(text: &str, output: &mut String) {
    // The tokenizer substitutes U+FFFD for raw null characters.
    for (index, part) in text.split('\0').enumerate() {
        if index > 0 { output.push('\u{fffd}'); }
        output.push_str(part);
    }
}

fn numeric(input: &str) -> Option<(char, usize)> {
    let digits = input.strip_prefix('#')?;
    let (base, digits) = if let Some(hex) = digits.strip_prefix(['x', 'X']) {
        (16, hex)
    } else {
        (10, digits)
    };
    let mut consumed = 0;
    let mut value = 0u32;
    for byte in digits.bytes() {
        let Some(digit) = (byte as char).to_digit(base) else { break };
        value = value.saturating_mul(base).saturating_add(digit);
        consumed += 1;
    }
    if consumed == 0 { return None; }
    let end = input.len() - digits.len() + consumed + usize::from(digits.as_bytes().get(consumed) == Some(&b';'));
    // Historical numeric references for these bytes use Windows-1252.
    const C1: [u32; 32] = [
        0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021,
        0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
        0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
        0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178,
    ];
    let value = match value {
        0 => 0xfffd,
        0x80..=0x9f => C1[(value - 0x80) as usize],
        _ => value,
    };
    Some((char::from_u32(value).unwrap_or('\u{fffd}'), end))
}

fn named(input: &str, attribute: bool) -> Option<(&'static str, usize)> {
    static ENTITIES: OnceLock<HashMap<&'static str, String>> = OnceLock::new();
    let length = input.bytes().take(32).take_while(u8::is_ascii_alphanumeric).count();
    if length == 0 { return None; }
    let limit = length + usize::from(input.as_bytes().get(length) == Some(&b';'));
    let entities = ENTITIES.get_or_init(|| {
        include_str!("html-entities.tsv").lines().filter_map(|row| {
            let (key, values) = row.split_once('\t')?;
            let value = values.split(',').map(|code| char::from_u32(u32::from_str_radix(code, 16).ok()?));
            Some((key, value.collect::<Option<String>>()?))
        }).collect()
    });
    for length in (1..=limit).rev() {
        let key = &input[..length];
        if let Some(value) = entities.get(key) {
            if attribute && !key.ends_with(';') && input.as_bytes().get(length)
                .is_some_and(|b| b.is_ascii_alphanumeric() || *b == b'=')
            {
                return None;
            }
            return Some((value, length));
        }
    }
    None
}
