//! SGR scanning for boxed ANSI tables. Only color state survives conversion.
use crate::style::{Colors, Rgb};

const UNSUPPORTED: &str = "unsupported terminal escape";

#[derive(Default)]
struct State {
    colors: Colors,
    reversed: bool,
}

impl State {
    fn displayed(&self) -> Colors {
        if self.reversed {
            Colors { foreground: self.colors.background, background: self.colors.foreground }
        } else {
            self.colors
        }
    }

    fn apply(&mut self, sequence: &str) -> Result<(), &'static str> {
        let mut parameters = sequence.split(';');
        while let Some(parameter) = parameters.next() {
            let (code, colon) = match parameter.split_once(':') {
                Some((code, suffix)) => (code, Some(suffix)),
                None => (parameter, None),
            };
            let code = if code.is_empty() { Some(0) } else { code.parse::<u16>().ok() };
            let extended = match code {
                Some(38) => Some("invalid ANSI foreground color"),
                Some(48) => Some("invalid ANSI background color"),
                Some(58) => Some("invalid ANSI underline color"),
                _ => None,
            };
            if let Some(error) = extended {
                let value = if let Some(colon) = colon {
                    subparameters(colon)
                } else {
                    let next = parameters.next().ok_or(error)?;
                    if next.contains(':') {
                        subparameters(next)
                    } else {
                        match next {
                            "2" => Some(Rgb(
                                byte(parameters.next()).ok_or(error)?,
                                byte(parameters.next()).ok_or(error)?,
                                byte(parameters.next()).ok_or(error)?,
                            )),
                            "5" => byte(parameters.next()).map(palette),
                            _ => None,
                        }
                    }
                }.ok_or(error)?;
                match code {
                    Some(38) => self.colors.foreground = Some(value),
                    Some(48) => self.colors.background = Some(value),
                    _ => (),
                }
            } else if colon.is_none() {
                match code {
                    Some(0) => *self = Self::default(),
                    Some(7) => self.reversed = true,
                    Some(27) => self.reversed = false,
                    Some(code @ 30..=37) => self.colors.foreground = Some(palette((code - 30) as u8)),
                    Some(code @ 90..=97) => self.colors.foreground = Some(palette((code - 82) as u8)),
                    Some(code @ 40..=47) => self.colors.background = Some(palette((code - 40) as u8)),
                    Some(code @ 100..=107) => self.colors.background = Some(palette((code - 92) as u8)),
                    Some(39) => self.colors.foreground = None,
                    Some(49) => self.colors.background = None,
                    _ => (),
                }
            }
        }
        Ok(())
    }
}

fn byte(parameter: Option<&str>) -> Option<u8> { parameter?.parse().ok() }

fn subparameters(input: &str) -> Option<Rgb> {
    let values: Vec<_> = input.split(':').collect();
    match values.as_slice() {
        ["5", index] => byte(Some(index)).map(palette),
        ["2", r, g, b] | ["2", "" | "0", r, g, b] => {
            Some(Rgb(byte(Some(r))?, byte(Some(g))?, byte(Some(b))?))
        }
        _ => None,
    }
}

fn palette(index: u8) -> Rgb {
    const ANSI: [Rgb; 16] = [
        Rgb(0, 0, 0), Rgb(128, 0, 0), Rgb(0, 128, 0), Rgb(128, 128, 0),
        Rgb(0, 0, 128), Rgb(128, 0, 128), Rgb(0, 128, 128), Rgb(192, 192, 192),
        Rgb(128, 128, 128), Rgb(255, 0, 0), Rgb(0, 255, 0), Rgb(255, 255, 0),
        Rgb(0, 0, 255), Rgb(255, 0, 255), Rgb(0, 255, 255), Rgb(255, 255, 255),
    ];
    match index {
        0..=15 => ANSI[index as usize],
        16..=231 => {
            const LEVEL: [u8; 6] = [0, 95, 135, 175, 215, 255];
            let offset = (index - 16) as usize;
            Rgb(LEVEL[offset / 36], LEVEL[offset / 6 % 6], LEVEL[offset % 6])
        }
        _ => {
            let gray = 8 + 10 * (index - 232);
            Rgb(gray, gray, gray)
        }
    }
}

pub(crate) struct Scanned {
    pub text: String,
    changes: Vec<(usize, Colors)>,
}

impl Scanned {
    pub(crate) fn scan(input: &str, ansi: bool) -> Result<Self, &'static str> {
        let mut text = String::new();
        let mut changes = Vec::new();
        let mut state = State::default();
        let mut spans = input.split('\x1b');
        text.push_str(spans.next().unwrap_or_default());
        for span in spans {
            if !ansi { return Err(UNSUPPORTED); }
            let span = span.strip_prefix('[').ok_or(UNSUPPORTED)?;
            let end = span.bytes().take(129).take_while(|b| b.is_ascii_digit() || *b == b';' || *b == b':').count();
            if end > 128 || span.as_bytes().get(end) != Some(&b'm') {
                return Err(UNSUPPORTED);
            }
            let previous = state.displayed();
            state.apply(&span[..end])?;
            let colors = state.displayed();
            if colors != previous {
                changes.push((text.len(), colors));
            }
            text.push_str(&span[end + 1..]);
        }
        Ok(Self { text, changes })
    }

    pub(crate) fn cell_style(&self, field: &str) -> (Colors, bool) {
        let content = field.trim_matches(' ');
        let visible = if content.is_empty() { field } else { content };
        let offset = visible.as_ptr() as usize - self.text.as_ptr() as usize;
        let next = self.changes.partition_point(|&(index, _)| index <= offset);
        let first = next.checked_sub(1).map(|i| self.changes[i].1).unwrap_or_default();
        let mut mixed = false;
        // Changes that occur at one offset have no renderable content between them.
        let end = offset + visible.len();
        let changes = &self.changes[next..];
        for (i, &(index, colors)) in changes.iter().enumerate() {
            if index >= end { break; }
            if changes.get(i + 1).is_none_or(|&(next, _)| next != index) && colors != first {
                mixed = true;
                break;
            }
        }
        (first, mixed)
    }
}
