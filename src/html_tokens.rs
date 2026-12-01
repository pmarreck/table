//! Tokenize table fragments without building a DOM or invoking browser features.
#[derive(Debug)]
pub(crate) struct Tag<'a> {
    pub name: &'a str,
    pub closing: bool,
    pub style: Option<&'a str>,
}

pub(crate) enum Token<'a> {
    Text(&'a str),
    Tag(Tag<'a>),
}

pub(crate) struct Tokens<'a> {
    rest: &'a str,
}

const MALFORMED: &str = "malformed HTML tag or attribute";

impl<'a> Tokens<'a> {
    pub fn new(text: &'a str) -> Self { Self { rest: text } }

    pub fn next(&mut self) -> Result<Option<Token<'a>>, &'static str> {
        let mut templates = 0usize;
        loop {
            if self.rest.is_empty() {
                return if templates == 0 { Ok(None) } else { Err("unterminated ignored HTML element") };
            }
            let text_end = self.rest.match_indices('<').find(|(index, _)| {
                let after = &self.rest.as_bytes()[index + 1..];
                matches!(after, [b'!' | b'?', ..])
                    || after.strip_prefix(b"/").unwrap_or(after).first().is_some_and(u8::is_ascii_alphabetic)
            }).map_or(self.rest.len(), |(index, _)| index);
            if text_end > 0 {
                let (text, remaining) = self.rest.split_at(text_end);
                self.rest = remaining;
                if templates == 0 { return Ok(Some(Token::Text(text))); }
                continue;
            }
            if let Some(comment) = self.rest.strip_prefix("<!--") {
                let end = comment.find("-->").ok_or("unterminated HTML comment")?;
                self.rest = &comment[end + 3..];
            } else if matches!(self.rest.as_bytes()[1], b'!' | b'?') {
                let end = self.rest.find('>').ok_or("unterminated HTML declaration")?;
                self.rest = &self.rest[end + 1..];
            } else {
                let tag = self.tag()?;
                if tag.name.eq_ignore_ascii_case("template") {
                    templates = if tag.closing { templates.saturating_sub(1) } else { templates + 1 };
                } else if !tag.closing && raw(tag.name) {
                    let contents = self.skip_element(tag.name)?;
                    if templates == 0 && tag.name.eq_ignore_ascii_case("textarea") {
                        return Ok(Some(Token::Text(contents.strip_prefix('\n').unwrap_or(contents))));
                    }
                } else if templates == 0 {
                    return Ok(Some(Token::Tag(tag)));
                }
            }
        }
    }

    /// Ignore raw text from active or document-level elements. Their content
    /// cannot open a table or become part of a cell.
    fn skip_element(&mut self, name: &str) -> Result<&'a str, &'static str> {
        let Some((index, _)) = self.rest.match_indices("</").find(|(index, _)| {
            let after = &self.rest[index + 2..];
            after.get(..name.len()).is_some_and(|tag| tag.eq_ignore_ascii_case(name))
                && after.as_bytes().get(name.len()).is_some_and(|b| b.is_ascii_whitespace() || matches!(b, b'>' | b'/'))
        }) else {
            return Err("unterminated ignored HTML element");
        };
        let (contents, remaining) = self.rest.split_at(index);
        self.rest = remaining;
        self.tag()?;
        Ok(contents)
    }

    fn tag(&mut self) -> Result<Tag<'a>, &'static str> {
        self.rest = &self.rest[1..];
        let closing = self.take('/');
        let name_end = self.rest.find(|ch: char| ch.is_ascii_whitespace() || matches!(ch, '/' | '>')).ok_or(MALFORMED)?;
        let name = &self.rest[..name_end];
        self.rest = &self.rest[name_end..];
        let mut style = None;
        loop {
            self.space();
            if self.take('>') || self.take_str("/>") {
                return Ok(Tag { name, closing, style });
            }
            let key_end = self.rest.find(|ch: char| ch.is_ascii_whitespace() || matches!(ch, '=' | '>' | '/')).ok_or(MALFORMED)?;
            if key_end == 0 { return Err(MALFORMED); }
            let key = &self.rest[..key_end];
            self.rest = &self.rest[key_end..];
            self.space();
            let value = if self.take('=') {
                self.space();
                self.attribute_value()?
            } else {
                ""
            };
            if style.is_none() && key.eq_ignore_ascii_case("style") { style = Some(value); }
        }
    }

    fn attribute_value(&mut self) -> Result<&'a str, &'static str> {
        if let Some(&quote @ (b'\'' | b'"')) = self.rest.as_bytes().first() {
            self.rest = &self.rest[1..];
            let end = self.rest.find(char::from(quote)).ok_or(MALFORMED)?;
            let value = &self.rest[..end];
            self.rest = &self.rest[end + 1..];
            Ok(value)
        } else {
            let end = self.rest.find(|ch: char| ch.is_ascii_whitespace() || ch == '>').ok_or(MALFORMED)?;
            let value = &self.rest[..end];
            self.rest = &self.rest[end..];
            Ok(value)
        }
    }

    fn space(&mut self) {
        self.rest = self.rest.trim_start_matches(|ch: char| ch.is_ascii_whitespace());
    }

    fn take(&mut self, byte: char) -> bool {
        if let Some(value) = self.rest.strip_prefix(byte) {
            self.rest = value;
            true
        } else {
            false
        }
    }

    fn take_str(&mut self, prefix: &str) -> bool {
        if let Some(value) = self.rest.strip_prefix(prefix) {
            self.rest = value;
            true
        } else {
            false
        }
    }
}

fn raw(name: &str) -> bool {
    ["script", "style", "title", "textarea", "iframe", "xmp", "noembed", "noframes"]
        .iter().any(|tag| name.eq_ignore_ascii_case(tag))
}
