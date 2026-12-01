import HtmlColor
import HtmlData
import HtmlEntities
import HtmlTokens
import Styled

Meta : List({ key : Str, value : Str })
Row : { fields : List(Str), cells : List(Meta), colors : Meta, all_headings : Bool, cell_open : Bool }
Document : {
	rows : List(List(Str)),
	records : List({ meta : Meta, cells : List(Meta) }),
	groups : List({ start : U64, meta : Meta }),
	header : Bool,
	metadata : Meta,
	group_name : Str,
	group_colors : Meta,
	last_group_colors : Meta,
	row : [NoRow, Row(Row)],
	opened : Bool,
	closed : Bool,
}

Html :: [].{
	parse = parse_html
	recognizes = recognizes_html
	write = write_html
}

recognizes_html : Str -> Bool
recognizes_html = |text| {
	bytes = text.to_utf8()
	var $i = if bytes.take_first(3) == [239, 187, 191] 3 else 0
	while HtmlTokens.space(bytes.get($i) ?? 0) { $i = $i + 1 }
	if bytes.get($i) != Ok(60) { return False }
	while $i < bytes.len() {
		match HtmlTokens.next(bytes, $i) {
			Err(_) => return False
			Ok(step) => {
				match step.token {
					Markup(tag) if tag.name == "table" and !tag.closing => return True
					_ => { $i = step.next }
				}
			}
		}
	}
	False
}

empty : Document
empty = {
	rows: [], records: [], groups: [], header: False, metadata: [],
	group_name: "", group_colors: [], last_group_colors: [],
	row: NoRow, opened: False, closed: False,
}

finish_row : Document -> Try(Document, [Invalid(Str)])
finish_row = |document| {
	match document.row {
		NoRow => Ok(document)
		Row(row) => {
			index = document.rows.len()
			if row.fields.len() == 0 { return Err(Invalid("rows must contain at least one field")) }
			if index > 0 and row.fields.len() != (document.rows.first() ?? []).len() { return Err(Invalid("ragged rows")) }
			groups = if document.group_colors != document.last_group_colors or (index == 1 and document.header and document.group_colors.len() > 0) {
				document.groups.append({ start: index, meta: document.group_colors })
			} else document.groups
			Ok({
				..document,
				rows: document.rows.append(row.fields),
				records: document.records.append({ meta: row.colors, cells: row.cells }),
				groups,
				header: document.header or (index == 0 and (row.all_headings or document.group_name == "thead")),
				last_group_colors: document.group_colors,
				row: NoRow,
			})
		}
	}
}

append_text : Document, Str -> Document
append_text = |document, piece| {
	match document.row {
		Row(row) if row.cell_open => {
			text = (row.fields.last() ?? "").concat(piece)
			{ ..document, row: Row({ ..row, fields: row.fields.drop_last(1).append(text) }) }
		}
		_ => document
	}
}

apply : Document, { name : Str, closing : Bool, style : Str }, List(Str), List(Str) -> Try(Document, [Invalid(Str)])
apply = |document, tag, names, entities| {
	if tag.name == "table" and !tag.closing {
		if document.opened { return Err(Invalid("expected exactly one HTML table; found another table")) }
		metadata = HtmlColor.read(names, entities, tag.style, "table")?
		return Ok({ ..document, metadata, opened: True })
	}
	if !document.opened or document.closed { return Ok(document) }
	match tag.name {
		"table" => {
			updated = finish_row(document)?
			Ok({ ..updated, closed: True })
		}
		"thead" | "tbody" | "tfoot" => {
			updated = finish_row(document)?
			if tag.closing { return Ok({ ..updated, group_colors: [], group_name: "" }) }
			scope = "${tag.name} at row ${(updated.rows.len() + 1).to_str()}"
			meta = HtmlColor.read(names, entities, tag.style, scope)?
			Ok({ ..updated, group_colors: meta, group_name: tag.name })
		}
		"tr" => {
			updated = finish_row(document)?
			if tag.closing { return Ok(updated) }
			scope = "row ${(updated.rows.len() + 1).to_str()}"
			meta = HtmlColor.read(names, entities, tag.style, scope)?
			Ok({ ..updated, row: Row({ fields: [], cells: [], colors: meta, all_headings: True, cell_open: False }) })
		}
		"td" | "th" => {
			match document.row {
				NoRow if tag.closing => Ok(document)
				NoRow => Err(Invalid("HTML cell outside a row"))
				Row(row) if tag.closing => Ok({ ..document, row: Row({ ..row, cell_open: False }) })
				Row(row) => {
					scope = "row ${(document.rows.len() + 1).to_str()}, cell ${(row.fields.len() + 1).to_str()}"
					meta = HtmlColor.read(names, entities, tag.style, scope)?
					Ok({ ..document, row: Row({
						..row,
						fields: row.fields.append(""), cells: row.cells.append(meta),
						all_headings: row.all_headings and tag.name == "th", cell_open: True,
					}) })
				}
			}
		}
		"br" if !tag.closing => Ok(append_text(document, "\n"))
		_ => Ok(document)
	}
}

parse_html : Str -> Try(Styled, [Invalid(Str)])
parse_html = |source| {
	first = Str.join_with(source.split_on("\r\n"), "\n")
	bytes = Str.join_with(first.split_on("\r"), "\n").to_utf8()
	names = HtmlEntities.references(HtmlData.colors)
	entities = HtmlEntities.references(HtmlData.entities)
	var $doc = empty
	var $i = 0
	while $i < bytes.len() {
		step = HtmlTokens.next(bytes, $i)?
		$i = step.next
		match step.token {
			Markup(tag) => { $doc = apply($doc, tag, names, entities)? }
			Text(text) => {
				match $doc.row {
					Row(row) if row.cell_open => { $doc = append_text($doc, HtmlEntities.decode(entities, text, False)) }
					_ => {}
				}
			}
			End => {}
		}
	}
	if !$doc.opened { return Err(Invalid("expected an HTML table")) }
	if !$doc.closed { return Err(Invalid("missing closing HTML table tag")) }
	Ok(Styled.new($doc.rows, $doc.header, $doc.metadata, $doc.groups, $doc.records, False))
}

open_tag : Str, Meta -> Str
open_tag = |tag, meta| {
	c = Styled.get(meta, "c")
	bgc = Styled.get(meta, "bgc")
	fg = if c == "" "" else "color:#${c};"
	bg = if bgc == "" "" else "background-color:#${bgc};"
	if c == "" and bgc == "" "<${tag}>" else "<${tag} style=\"${fg}${bg}\">"
}

write_html : Styled -> Try(List(U8), [Invalid(Str)])
write_html = |table| {
	rows = Styled.rows(table)
	groups = Styled.groups(table)
	records = Styled.records(table)
	header = Styled.header(table)
	var $out = [open_tag("table", Styled.file(table)), "\n"]
	var $name = ""
	var $group = 0
	for index in 0..<rows.len() {
		row_header = header and index == 0
		group = groups.get($group) ?? { start: rows.len(), meta: [] }
		if index == 0 or header and index == 1 or group.start == index {
			if $name != "" { $out = $out.append("  </${$name}>\n") }
			$name = if row_header "thead" else "tbody"
			metadata = if group.start == index {
				$group = $group + 1
				group.meta
			} else []
			$out = $out.append("  ${open_tag($name, metadata)}\n")
		}
		record = records.get(index) ?? { meta: [], cells: [] }
		$out = $out.append("    ${open_tag("tr", record.meta)}")
		cells = rows.get(index) ?? []
		tag = if row_header "th" else "td"
		for column in 0..<cells.len() {
			text = HtmlEntities.escape(cells.get(column) ?? "")?
			$out = $out.append("${open_tag(tag, record.cells.get(column) ?? [])}${text}</${tag}>")
		}
		$out = $out.append("</tr>\n")
	}
	if $name != "" { $out = $out.append("  </${$name}>\n") }
	Ok(Str.join_with($out.append("</table>\n"), "").to_utf8())
}
