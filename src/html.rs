//! Table fragments are read as inert text and written as newly escaped markup.
#[path = "html_color.rs"]
mod color;
#[path = "html_entities.rs"]
mod entities;
#[path = "html_tokens.rs"]
mod tokens;

use crate::Table;
use crate::style::{Colors, Metadata, StyledTable};
use std::fmt::Write;
use tokens::{Tag, Token, Tokens};

struct Record {
    colors: Colors,
    cells: Vec<String>,
    all_headings: bool,
    cell_open: bool,
}

struct Parser {
    table: StyledTable,
    opened: bool,
    closed: bool,
    row: Option<Record>,
    group: Option<(String, Colors)>,
    preceding_group_colors: Colors,
}

pub fn parse(input: &str) -> Result<StyledTable, String> {
    // Match the HTML input stream's newline normalization.
    let normalized = input.contains('\r').then(|| input.replace("\r\n", "\n").replace('\r', "\n"));
    let mut tokens = Tokens::new(normalized.as_deref().unwrap_or(input));
    let mut parser = Parser {
        table: StyledTable::from(Table { header: None, rows: Vec::new() }),
        opened: false,
        closed: false,
        row: None,
        group: None,
        preceding_group_colors: Colors::default(),
    };
    while let Some(token) = tokens.next()? {
        match token {
            Token::Text(text) => {
                if let Some(cell) = parser.open_cell() {
                    entities::decode(text, false, cell);
                }
            }
            Token::Tag(tag) => {
                let name = tag.name.to_ascii_lowercase();
                parser.tag(&name, &tag)?;
            }
        }
    }
    if !parser.opened { return Err("expected an HTML table".into()); }
    if !parser.closed { return Err("missing closing HTML table tag".into()); }
    parser.table.validate()?;
    Ok(parser.table)
}

pub(crate) fn recognizes(input: &str) -> bool {
    let input = input.strip_prefix('\u{feff}').unwrap_or(input).trim_start_matches(|ch| matches!(ch, ' ' | '\t'..='\r'));
    if !input.starts_with('<') { return false; }
    let mut tokens = Tokens::new(input);
    while let Ok(Some(token)) = tokens.next() {
        let Token::Tag(tag) = token else { continue };
        if !tag.closing && tag.name.eq_ignore_ascii_case("table") { return true; }
    }
    false
}

impl Parser {
    fn row_index(&self) -> usize {
        self.table.text.rows.len() + usize::from(self.table.text.header.is_some())
    }

    fn open_cell(&mut self) -> Option<&mut String> {
        let row = self.row.as_mut().filter(|row| row.cell_open)?;
        row.cells.last_mut()
    }

    fn end_row(&mut self) -> Result<(), &'static str> {
        let Some(row) = self.row.take() else { return Ok(()) };
        if row.cells.is_empty() { return Err("rows must contain at least one field"); }
        let index = self.row_index();
        let group = self.group.as_ref();
        let group_colors = group.map(|(_, colors)| *colors).unwrap_or_default();
        let header = index == 0 && (row.all_headings || group.is_some_and(|(name, _)| name == "thead"));
        if group_colors != self.preceding_group_colors
            || (index == 1 && self.table.text.header.is_some() && group_colors != Colors::default())
        {
            self.table.groups.insert(index, metadata(group_colors));
        }
        self.preceding_group_colors = group_colors;
        if row.colors != Colors::default() {
            self.table.rows.insert(index, metadata(row.colors));
        }
        if header { self.table.text.header = Some(row.cells); }
        else { self.table.text.rows.push(row.cells); }
        Ok(())
    }

    fn tag(&mut self, name: &str, tag: &Tag<'_>) -> Result<(), String> {
        if name == "table" && !tag.closing {
            if self.opened { return Err("expected exactly one HTML table; found another table".into()); }
            self.table.table = metadata(read_colors(tag, "table")?);
            self.opened = true;
            return Ok(());
        }
        if !self.opened || self.closed { return Ok(()); }
        match (name, tag.closing) {
            ("table", true) => {
                self.end_row()?;
                self.closed = true;
            }
            ("thead" | "tbody" | "tfoot", closing) => {
                self.end_row()?;
                self.group = if closing {
                    None
                } else {
                    Some((name.to_owned(), read_colors(tag, &format!("{name} at row {}", self.row_index() + 1))?))
                };
            }
            ("tr", closing) => {
                self.end_row()?;
                if !closing {
                    let scope = format!("row {}", self.row_index() + 1);
                    self.row = Some(Record {
                        colors: read_colors(tag, &scope)?, cells: Vec::new(), all_headings: true, cell_open: false,
                    });
                }
            }
            ("td" | "th", false) => {
                let index = self.row_index();
                let row = self.row.as_mut().ok_or("HTML cell outside a row")?;
                let column = row.cells.len();
                let colors = read_colors(tag, &format!("row {}, cell {}", index + 1, column + 1))?;
                if colors != Colors::default() {
                    self.table.cells.insert((index, column), metadata(colors));
                }
                row.cells.push(String::new());
                row.all_headings &= name == "th";
                row.cell_open = true;
            }
            ("td" | "th", true) => {
                if let Some(row) = self.row.as_mut() { row.cell_open = false; }
            }
            ("br", false) => {
                if let Some(cell) = self.open_cell() { cell.push('\n'); }
            }
            _ => (),
        }
        Ok(())
    }
}

fn metadata(colors: Colors) -> Metadata { Metadata { colors, ..Metadata::default() } }

fn read_colors(tag: &Tag<'_>, scope: &str) -> Result<Colors, String> {
    let Some(style) = tag.style else { return Ok(Colors::default()) };
    let mut decoded = String::new();
    entities::decode(style, true, &mut decoded);
    color::declarations(&decoded, scope)
}

pub fn write(table: &StyledTable) -> Result<String, &'static str> {
    table.validate()?;
    let mut out = String::new();
    open_tag(&mut out, "table", table.table.colors);
    out.push('\n');
    let has_header = table.text.header.is_some();
    let mut group_open = None;
    for (index, row) in table.physical_rows().enumerate() {
        let header = has_header && index == 0;
        let group = table.groups.get(&index);
        if index == 0 || (has_header && index == 1) || group.is_some() {
            if let Some(tag) = group_open { close_group(&mut out, tag); }
            let tag = if header { "thead" } else { "tbody" };
            out.push_str("  ");
            open_tag(&mut out, tag, group.map(|style| style.colors).unwrap_or_default());
            out.push('\n');
            group_open = Some(tag);
        }
        out.push_str("    ");
        open_tag(&mut out, "tr", table.rows.get(&index).map(|style| style.colors).unwrap_or_default());
        let tag = if header { "th" } else { "td" };
        for (column, cell) in row.iter().enumerate() {
            open_tag(&mut out, tag, table.cells.get(&(index, column)).map(|style| style.colors).unwrap_or_default());
            for ch in cell.chars() {
                match ch {
                    '&' => out.push_str("&amp;"),
                    '<' => out.push_str("&lt;"),
                    '>' => out.push_str("&gt;"),
                    '\n' => out.push_str("<br>"),
                    '\r' => out.push_str("&#13;"),
                    '\0' => return Err("HTML cannot represent a NUL in a cell"),
                    _ => out.push(ch),
                }
            }
            let _ = write!(out, "</{tag}>");
        }
        out.push_str("</tr>\n");
    }
    if let Some(tag) = group_open { close_group(&mut out, tag); }
    out.push_str("</table>\n");
    Ok(out)
}

fn close_group(out: &mut String, tag: &str) { let _ = writeln!(out, "  </{tag}>"); }

fn open_tag(out: &mut String, name: &str, colors: Colors) {
    let _ = write!(out, "<{name}");
    if colors != Colors::default() {
        out.push_str(" style=\"");
        if let Some(color) = colors.foreground { let _ = write!(out, "color:#{color};"); }
        if let Some(color) = colors.background { let _ = write!(out, "background-color:#{color};"); }
        out.push('"');
    }
    out.push('>');
}
