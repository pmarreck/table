import AnsiColor
import Styled
import Text

Meta : List({ key : Str, value : Str })

AnsiOutput :: [].{
	paint = paint_table
}

widths : Str, U64 -> Try(List(U64), [Layout])
widths = |top, columns| {
	glyphs = Text.clusters(top)
	horizontal = glyphs.get(1) ?? ""
	if horizontal == "" { return Err(Layout) }
	var $count = 0
	var $widths = []
	for glyph in glyphs.drop_first(1) {
		if glyph == horizontal {
			$count = $count + 1
		} else {
			if $count < 3 { return Err(Layout) }
			$widths = $widths.append($count)
			$count = 0
		}
	}
	if $count != 0 or $widths.len() != columns { return Err(Layout) }
	Ok($widths)
}

paint_line : Str, List(U64), List(Meta), List(Meta) -> Try(Str, [Layout])
paint_line = |line, columns, cells, scopes| {
	glyphs = Text.clusters(line)
	separator = glyphs.first() ?? ""
	if separator == "" { return Err(Layout) }
	var $out = [separator]
	var $cell = []
	var $width = 0
	var $column = 0
	for glyph in glyphs.drop_first(1) {
		if $width == (columns.get($column) ?? 0) {
			if glyph != separator or $column >= columns.len() { return Err(Layout) }
			metadata = [cells.get($column) ?? []].concat(scopes)
			$out = $out.append(AnsiColor.paint(metadata, Str.join_with($cell, ""))).append(separator)
			$cell = []
			$width = 0
			$column = $column + 1
		} else {
			$cell = $cell.append(glyph)
			$width = $width + Text.width(glyph)
		}
	}
	if $column != columns.len() or $cell.len() != 0 { return Err(Layout) }
	Ok(Str.join_with($out, ""))
}

paint_table : Styled, List(U8) -> Try(List(U8), [Layout])
paint_table = |table, rendered| {
	text = Str.from_utf8(rendered).map_err(|_| Layout)?
	lines = text.split_on("\n")
	rows = Styled.rows(table)
	header = Styled.header(table)
	if rows.len() == 0 or lines.last() != Ok("") or lines.len() != rows.len() + 3 + (if header 1 else 0) {
		return Err(Layout)
	}
	top = lines.first() ?? ""
	columns = widths(top, (rows.first() ?? []).len())?
	groups = Styled.groups(table)
	records = Styled.records(table)
	file = Styled.file(table)
	var $out = [top]
	var $next_group = 0
	var $group = []
	for index in 0..<rows.len() {
		group = groups.get($next_group) ?? { start: rows.len(), meta: [] }
		if index == 1 and header { $group = [] }
		if group.start == index {
			$group = group.meta
			$next_group = $next_group + 1
		}
		record = records.get(index) ?? { meta: [], cells: [] }
		line = lines.get(index + 1 + (if header and index > 0 1 else 0)) ?? ""
		painted = paint_line(line, columns, record.cells, [record.meta, $group, file])?
		$out = $out.append(painted)
		if header and index == 0 { $out = $out.append(lines.get(2) ?? "") }
	}
	Ok(Str.join_with($out.append(lines.get(lines.len() - 2) ?? "").append(""), "\n").to_utf8())
}
