//! Overlay metadata on the exact cells produced by the existing box renderer.
use crate::style::{Colors, StyledTable};
use crate::visual_input::visit_clusters;
use std::fmt::Write;

const LAYOUT: &str = "could not locate colored cells in the rendered ANSI layout";

/// The base rendering must use boxed layout and suppress its synthetic colors.
pub fn paint(table: &StyledTable, rendered: &[u8]) -> Result<Vec<u8>, &'static str> {
    let text = std::str::from_utf8(rendered).map_err(|_| LAYOUT)?;
    let first = table.physical_rows().next().ok_or(LAYOUT)?;
    let lines: Vec<_> = text.split_inclusive('\n').collect();
    let header = table.text.header.is_some();
    if lines.len() != table.physical_rows().count() + 2 + usize::from(header) {
        return Err(LAYOUT);
    }
    let widths = top_widths(lines[0].strip_suffix('\n').ok_or(LAYOUT)?, first.len())?;
    let mut output = String::with_capacity(rendered.len());
    output.push_str(lines[0]);
    for row in 0..table.physical_rows().count() {
        let line = lines[row + 1 + usize::from(header && row > 0)];
        let line = line.strip_suffix('\n').ok_or(LAYOUT)?;
        paint_row(table, row, line, &widths, &mut output)?;
        output.push('\n');
        if header && row == 0 { output.push_str(lines[2]); }
    }
    output.push_str(lines[lines.len() - 1]);
    Ok(output.into_bytes())
}

fn top_widths(line: &str, columns: usize) -> Result<Vec<usize>, &'static str> {
    let mut offset = 0;
    let mut count = 0;
    let mut horizontal = "";
    let mut widths = Vec::new();
    visit_clusters(line, |cluster, _| {
        if offset == 1 { horizontal = cluster; }
        if offset > 0 {
            if horizontal == cluster {
                count += 1;
            } else {
                widths.push(count);
                count = 0;
            }
        }
        offset += 1;
    });
    if count != 0 || widths.len() != columns || widths.iter().any(|width| *width < 3) {
        return Err(LAYOUT);
    }
    Ok(widths)
}

fn paint_row(table: &StyledTable, row: usize, line: &str, widths: &[usize], output: &mut String) -> Result<(), &'static str> {
    let mut index = 0;
    let mut width = 0;
    let mut column = 0;
    let mut cell_start = 0;
    let mut valid = true;
    let mut separator = "";
    visit_clusters(line, |cluster, cells| {
        if !valid { return; }
        if index == 0 {
            separator = cluster;
            output.push_str(cluster);
            cell_start = cluster.len();
        } else if width == widths.get(column).copied().unwrap_or(usize::MAX) {
            if cluster != separator {
                valid = false;
                return;
            }
            push_colored(output, &line[cell_start..index], table.colors_at(row, column));
            output.push_str(separator);
            column += 1;
            width = 0;
            cell_start = index + cluster.len();
        } else {
            width += cells;
        }
        index += cluster.len();
    });
    if valid && column == widths.len() && cell_start == line.len() { Ok(()) } else { Err(LAYOUT) }
}

fn push_colored(output: &mut String, text: &str, colors: Colors) {
    if let Some(rgb) = colors.foreground {
        let _ = write!(output, "\x1b[38;2;{};{};{}m", rgb.0, rgb.1, rgb.2);
    }
    if let Some(rgb) = colors.background {
        let _ = write!(output, "\x1b[48;2;{};{};{}m", rgb.0, rgb.1, rgb.2);
    }
    output.push_str(text);
    if colors != Colors::default() { output.push_str("\x1b[0m"); }
}
