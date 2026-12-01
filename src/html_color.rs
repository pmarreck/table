use crate::style::{Colors, Rgb};
use std::collections::HashMap;
use std::sync::OnceLock;

/// Extract the two supported declarations from an inline style attribute.
pub(crate) fn declarations(style: &str, scope: &str) -> Result<Colors, String> {
    let mut colors = Colors::default();
    let mut importance = [false; 2];
    let cleaned = without_comments(style);
    for declaration in split_declarations(&cleaned) {
        let (property, raw) = match declaration.split_once(':') {
            Some(pair) => pair,
            None => (declaration, ""),
        };
        let property = trim(property);
        let (field, priority, label) = if property.eq_ignore_ascii_case("color") {
            (&mut colors.foreground, &mut importance[0], "color")
        } else if property.eq_ignore_ascii_case("background-color") {
            (&mut colors.background, &mut importance[1], "background-color")
        } else {
            continue;
        };
        let (value, important) = match raw.rsplit_once('!') {
            Some((value, flag)) if trim(flag).eq_ignore_ascii_case("important") => (trim(value), true),
            _ => (trim(raw), false),
        };
        let rgb = literal(value).ok_or_else(|| format!("{scope}: invalid or unsupported {label}; expected an opaque CSS color"))?;
        if important || !*priority {
            *field = Some(rgb);
            *priority = important;
        }
    }
    Ok(colors)
}

fn space(ch: char) -> bool { matches!(ch, ' ' | '\t' | '\n' | '\r' | '\x0c') }
fn trim(text: &str) -> &str { text.trim_matches(space) }

fn without_comments(style: &str) -> String {
    let mut output = String::new();
    let mut chars = style.chars().peekable();
    let mut quote = None;
    while let Some(ch) = chars.next() {
        match (quote, ch) {
            (Some(_), '\\') => {
                output.push(ch);
                if let Some(escaped) = chars.next() {
                    output.push(escaped);
                }
            }
            (Some(q), ch) if q == ch => { quote = None; output.push(ch); }
            (None, '\'' | '"') => { quote = Some(ch); output.push(ch); }
            (None, '/') if chars.next_if_eq(&'*').is_some() => {
                while let Some(ch) = chars.next() {
                    if ch == '*' && chars.next_if_eq(&'/').is_some() {
                        break;
                    }
                }
            }
            _ => output.push(ch),
        }
    }
    output
}

fn split_declarations(style: &str) -> impl Iterator<Item = &str> {
    let mut quote = None;
    let mut escaped = false;
    let mut depth = 0usize;
    style.split(move |ch| {
        if escaped {
            escaped = false;
            return false;
        }
        match (quote, ch) {
            (_, '\\') => escaped = true,
            (Some(q), ch) if q == ch => quote = None,
            (None, '\'' | '"') => quote = Some(ch),
            (None, '(') => depth += 1,
            (None, ')') => depth = depth.saturating_sub(1),
            (None, ';') if depth == 0 => return true,
            _ => (),
        }
        false
    })
}

fn literal(value: &str) -> Option<Rgb> {
    if let Some(hex) = value.strip_prefix('#') {
        return Rgb::from_hex(hex).or_else(|| match hex.len() {
            4 if hex.as_bytes().last().is_some_and(|b| b.eq_ignore_ascii_case(&b'f')) => {
                Rgb::from_hex(hex.get(..3)?)
            }
            8 if hex.get(6..)?.eq_ignore_ascii_case("ff") => Rgb::from_hex(hex.get(..6)?),
            _ => None,
        });
    }
    let value = value.to_ascii_lowercase();
    if let Some((function, arguments)) = value.split_once('(') {
        let (parts, alpha) = components(arguments.strip_suffix(')')?)?;
        if let Some(alpha) = alpha {
            let opacity = if let Some(percent) = alpha.strip_suffix('%') {
                decimal(percent)? / 100.0
            } else {
                decimal(alpha)?
            };
            if opacity < 1.0 { return None; }
        }
        return match function {
            "rgb" | "rgba" => Some(Rgb(channel(parts[0])?, channel(parts[1])?, channel(parts[2])?)),
            _ => None,
        };
    }
    static COLORS: OnceLock<HashMap<&'static str, Rgb>> = OnceLock::new();
    COLORS.get_or_init(|| {
        include_str!("css-colors.tsv").lines().filter_map(|row| {
            let (name, hex) = row.split_once('\t')?;
            Some((name, Rgb::from_hex(hex)?))
        }).collect()
    }).get(value.as_str()).copied()
}

fn components(arguments: &str) -> Option<([&str; 3], Option<&str>)> {
    if arguments.contains(',') {
        let mut values = arguments.split(',').map(trim);
        let parts = [values.next()?, values.next()?, values.next()?];
        let alpha = values.next();
        return values.next().is_none().then_some((parts, alpha));
    }
    let (values, alpha) = arguments.split_once('/').map_or((arguments, None), |(values, alpha)| {
        (values, Some(trim(alpha)))
    });
    let mut values = values.split(space).filter(|value| !value.is_empty());
    let parts = [values.next()?, values.next()?, values.next()?];
    values.next().is_none().then_some((parts, alpha))
}

fn decimal(text: &str) -> Option<f64> {
    let value = text.parse::<f64>().ok()?;
    value.is_finite().then_some(value)
}

fn channel(value: &str) -> Option<u8> {
    let value = if let Some(percent) = value.strip_suffix('%') {
        decimal(percent)? * 255.0 / 100.0
    } else {
        decimal(value)?
    };
    Some(value.clamp(0.0, 255.0).round() as u8)
}
