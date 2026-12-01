//! Explicit metadata at each table scope. RGB channels inherit independently.
use crate::Table;
use std::collections::BTreeMap;
use std::fmt;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rgb(pub u8, pub u8, pub u8);

impl Rgb {
    pub fn from_hex(value: &str) -> Option<Self> {
        let digit = |byte: u8| (byte as char).to_digit(16).map(|n| n as u8);
        let pair = |a, b| Some(digit(a)? * 16 + digit(b)?);
        match *value.as_bytes() {
            [r, g, b] => Some(Self(digit(r)? * 17, digit(g)? * 17, digit(b)? * 17)),
            [r, rr, g, gg, b, bb] => Some(Self(pair(r, rr)?, pair(g, gg)?, pair(b, bb)?)),
            _ => None,
        }
    }
}

impl fmt::Display for Rgb {
    fn fmt(&self, out: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(out, "{:02x}{:02x}{:02x}", self.0, self.1, self.2)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Colors {
    pub foreground: Option<Rgb>,
    pub background: Option<Rgb>,
}

impl Colors {
    pub fn over(self, parent: Self) -> Self {
        Self {
            foreground: self.foreground.or(parent.foreground),
            background: self.background.or(parent.background),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Metadata {
    pub colors: Colors,
    pub extra: BTreeMap<String, String>,
}

impl Metadata {
    pub fn is_empty(&self) -> bool {
        self.colors == Colors::default() && self.extra.is_empty()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StyledTable {
    pub text: Table,
    pub table: Metadata,
    /// Group start positions in physical rows, including the optional header.
    /// Empty entries may delimit a group that clears previous group metadata.
    pub groups: BTreeMap<usize, Metadata>,
    pub rows: BTreeMap<usize, Metadata>,
    pub cells: BTreeMap<(usize, usize), Metadata>,
}

impl From<Table> for StyledTable {
    fn from(text: Table) -> Self {
        Self {
            text,
            table: Metadata::default(),
            groups: BTreeMap::new(),
            rows: BTreeMap::new(),
            cells: BTreeMap::new(),
        }
    }
}

impl StyledTable {
    pub fn physical_rows(&self) -> impl Iterator<Item = &[String]> {
        self.text.header.iter().chain(&self.text.rows).map(Vec::as_slice)
    }

    pub fn has_metadata(&self) -> bool {
        self.metadata().any(|entry| !entry.is_empty())
    }

    pub fn has_colors(&self) -> bool {
        self.metadata().any(|entry| entry.colors != Colors::default())
    }

    fn metadata(&self) -> impl Iterator<Item = &Metadata> {
        std::iter::once(&self.table)
            .chain(self.groups.values())
            .chain(self.rows.values())
            .chain(self.cells.values())
    }

    pub fn colors_at(&self, row: usize, column: usize) -> Colors {
        let table = self.table.colors;
        let group = self.groups.range(..=row).next_back().map(|(&start, style)| {
            if start == 0 && row != 0 && self.text.header.is_some() {
                Colors::default()
            } else {
                style.colors
            }
        }).unwrap_or_default();
        let record = self.rows.get(&row).map(|style| style.colors).unwrap_or_default();
        let cell = self.cells.get(&(row, column)).map(|style| style.colors).unwrap_or_default();
        cell.over(record.over(group.over(table)))
    }

    pub(crate) fn validate(&self) -> Result<(), &'static str> {
        self.text.validate()?;
        let count = self.text.rows.len() + usize::from(self.text.header.is_some());
        let width = self.physical_rows().next().map_or(0, <[String]>::len);
        if self.groups.keys().chain(self.rows.keys()).any(|&row| row >= count)
            || self.cells.keys().any(|&(row, col)| row >= count || col >= width)
        {
            return Err("metadata refers to a missing row or cell");
        }
        Ok(())
    }
}
