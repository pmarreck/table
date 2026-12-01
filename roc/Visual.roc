import AnsiColor
import Styled
import Text
import unicode.Scalar
import unicode.GeneralCategory

Visual :: [].{
	parse = parse_visual
}

Line : { text : Str, index : U64 }

empty_line : Line
empty_line = { text: "", index: 0 }

lines : Str -> List(Line)
lines = |source| {
	parts = source.split_on("\n")
	var $out = []
	var $offset = 0
	for text in (if parts.last() == Ok("") parts.drop_last(1) else parts) {
		bytes = text.to_utf8()
		clean = if bytes.last() == Ok(13) Str.from_utf8_lossy(bytes.drop_last(1)) else text
		$out = $out.append({ text: clean, index: $offset })
		$offset = $offset + bytes.len() + 1
	}
	$out
}

safe = |s| Scalar.iter(s).fold(
	True,
	|ok, v| {
		cp = Scalar.to_u32(v.scalar)
		category = GeneralCategory.short(GeneralCategory.of_scalar(v.scalar))
		ok and category != "Cc" and category != "Zl" and category != "Zp" and !(category == "Cf" and cp != 0x200c and cp != 0x200d and !(cp >= 0xe0020 and cp <= 0xe007f))
	},
)

scalar_text = |s| Scalar.iter(s).fold([], |out, v| out.append(Scalar.to_str(v.scalar) ?? ""))

border = |line, edges, horizontal| {
	c = scalar_text(line)
	if c.first() != edges.get(0) {
		return Err(Invalid("invalid table border"))
	}
	var $widths = []
	var $w = 0
	for i in 1..<c.len() {
		x = c.get(i) ?? ""
		if x == horizontal {
			$w = $w + 1
		} else if (Ok(x) == edges.get(1) and i + 1 < c.len()) or (Ok(x) == edges.get(2) and i + 1 == c.len()) {
			if $w < 3 {
				return Err(Invalid("table border column is too narrow"))
			}
			$widths = $widths.append($w)
			$w = 0
		} else {
			return Err(Invalid("invalid table border character"))
		}
	}
	if c.last() != edges.get(2) or $w != 0 or $widths.len() == 0 {
		return Err(Invalid("incomplete table border"))
	}
	Ok($widths)
}

parse_visual : Str, Bool, List(Str) -> Try(Styled, [Invalid(Str)])
parse_visual = |source, ansi, spec| {
	scanned = AnsiColor.scan(source, ansi)?
	s = scanned.text
	if s == "" {
		return Ok(Styled.new([], False, [], [], [], False))
	}
	ls = lines(s)
	if ls.len() < 3 {
		return Err(Invalid("incomplete visual table"))
	}
	g = match spec {
		[value] => {
			parts = value.split_on(",")
			if !parts.all(|v| scalar_text(v).len() == 1 and v != "," and v.trim() == v and v != "" and safe(v) and Text.width(v) == 1) {
				return Err(Invalid("custom visual glyphs must be single, safe, one-cell non-whitespace characters other than comma"))
			}
			if parts.len() != 11 {
				return Err(Invalid("custom visual glyphs require 11 comma-separated characters"))
			}
			if parts.take_first(9).any(|v| Ok(v) == parts.get(9) or Ok(v) == parts.get(10)) or parts.get(9) == parts.get(10) {
				return Err(Invalid("custom line, vertical and junction glyphs must be distinct"))
			}
			parts
		}
		_ => {
			start = scalar_text((ls.first() ?? empty_line).text).first() ?? ""
			if ansi and start == "┌" ["┌", "┬", "┐", "├", "┼", "┤", "└", "┴", "┘", "─", "│"] else if start == "+" ["+", "+", "+", "+", "+", "+", "+", "+", "+", "-", "|"] else return Err(Invalid("unrecognized visual border; provide explicit glyphs"))
		}
	}
	widths = border((ls.first() ?? empty_line).text, g.take_first(3), g.get(9) ?? "")?
	if widths != border((ls.last() ?? empty_line).text, g.drop_first(6).take_first(3), g.get(9) ?? "")? {
		return Err(Invalid("bottom border width mismatch"))
	}
	var $rows = []
	var $header = False
	var $divider = False
	var $records = []
	var $mixed = False
	var $cursor = 0
	v = g.get(10) ?? ""
	for item in ls.drop_first(1).drop_last(1) {
		line = item.text
		parts = line.split_on(v)
		if line != "" and parts.first() == Ok("") {
			if parts.len() < 3 or parts.last() != Ok("") {
				return Err(Invalid("invalid table row boundary"))
			}
			fields = parts.drop_first(1).drop_last(1)
			if fields.len() != widths.len() {
				return Err(Invalid("ambiguous vertical delimiter in table row"))
			}
			var $row = []
			var $styles = []
			separator = v.to_utf8().len()
			var $field_offset = item.index + separator
			for i in 0..<fields.len() {
				field = fields.get(i) ?? ""
				b = field.to_utf8()
				# Only printable ASCII has one byte per cell and no unsafe controls.
				ascii = b.all(|byte| byte >= 32 and byte <= 126)
				if !ascii and !safe(field) {
					return Err(Invalid("control or unsafe format character in visual cell"))
				}
				width = if ascii b.len() else Text.width(field)
				if Ok(width) != widths.get(i) or b.first() != Ok(32) or b.last() != Ok(32) {
					return Err(Invalid("table row does not match border widths"))
				}
				var $start = 0
				var $end = b.len()
				while $start < $end and b.get($start) == Ok(32) {
					$start = $start + 1
				}
				while $end > $start and b.get($end - 1) == Ok(32) {
					$end = $end - 1
				}
				if scanned.changes.len() > 0 {
					sample = if $start == $end { index: $field_offset, length: b.len() } else { index: $field_offset + $start, length: $end - $start }
					style = AnsiColor.cell(scanned.changes, $cursor, sample.index, sample.length)
					$cursor = style.next
					$mixed = $mixed or style.mixed
					$styles = $styles.append(style.meta)
				}
				$field_offset = $field_offset + b.len() + separator
				$row = $row.append(Str.from_utf8_lossy(b.drop_first($start).take_first($end - $start)))
			}
			$rows = $rows.append($row)
			if scanned.changes.len() > 0 { $records = $records.append({ meta: [], cells: $styles }) }
		} else {
			if $divider or $rows.len() != 1 or widths != border(line, g.drop_first(3).take_first(3), g.get(9) ?? "")? {
				return Err(Invalid("ambiguous or misplaced table separator"))
			}
			$header = True
			$divider = True
		}
	}
	if $rows.len() == 0 {
		return Err(Invalid("visual table has no rows"))
	}
	Ok(Styled.new($rows, $header, [], [], $records, $mixed))
}
