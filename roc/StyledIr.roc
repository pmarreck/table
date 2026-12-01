import Intermediate
import Styled

Meta : List({ key : Str, value : Str })

StyledIr :: [].{
	decode : List(U8) -> Try(Styled, [Invalid(Str)])
	decode = |bytes| {
		if bytes.take_first(3) != [28, 84, 50] { return Err(Invalid("invalid intermediate signature")) }
		file = metadata(bytes, 3, "file")?
		var $index = file.next
		var $rows = []
		var $records = []
		var $groups = []
		var $has_header = False
		while bytes.get($index) == Ok(29) {
			start = $rows.len()
			group_scope = "group at row ${(start + 1).to_str()}"
			group = metadata(bytes, $index + 1, group_scope)?
			$groups = $groups.append({ start, meta: group.value })
			kind = bytes.get(group.next) ?? 0
			header = start == 0 and kind == 72
			if !header and kind != 66 { return Err(Invalid("${group_scope}: expected H or B group marker")) }
			$index = group.next + 1
			while bytes.get($index) == Ok(30) {
				row = $rows.len()
				if header and row != start { return Err(Invalid("IR header group must contain exactly one row")) }
				row_scope = "row ${(row + 1).to_str()}"
				record = metadata(bytes, $index + 1, row_scope)?
				$index = record.next
				var $cells = []
				var $styles = []
				while bytes.get($index) == Ok(31) {
					scope = "${row_scope}, cell ${($cells.len() + 1).to_str()}"
					style = metadata(bytes, $index + 1, scope)?
					value = text_at(bytes, style.next, False, scope)?
					$index = value.next
					$cells = $cells.append(value.text)
					$styles = $styles.append(style.value)
				}
				if $cells.len() == 0 { return Err(Invalid("${row_scope}: expected at least one cell")) }
				if row > 0 and $cells.len() != ($rows.first() ?? []).len() { return Err(Invalid("ragged rows")) }
				$rows = $rows.append($cells)
				$records = $records.append({ meta: record.value, cells: $styles })
				if header { $has_header = True }
			}
			if $rows.len() == start { return Err(Invalid("${group_scope}: expected at least one row")) }
		}
		if bytes.get($index) != Ok(28) { return Err(Invalid("expected IR group or file terminator")) }
		if $index + 1 != bytes.len() { return Err(Invalid("trailing intermediate bytes")) }
		Ok(Styled.new($rows, $has_header, file.value, $groups, $records, False))
	}

	encode : Styled -> Try(List(U8), [Invalid(Str)])
	encode = |value| {
		rows = Styled.rows(value)
		header = Styled.header(value)
		if !Styled.has_metadata(value) {
			return Intermediate.encode(if header Header(rows.first() ?? []) else NoHeader, if header rows.drop_first(1) else rows).map_err(
				|err| match err {
					EmptyRow => Invalid("rows must contain at least one field")
					RaggedRows => Invalid("ragged rows")
				},
			)
		}
		groups = Styled.groups(value)
		records = Styled.records(value)
		var $out = emit([28, 84, 50], Styled.file(value))
		var $next_group = 0
		for index in 0..<rows.len() {
			group = groups.get($next_group) ?? { start: rows.len(), meta: [] }
			if index == 0 or (header and index == 1) or group.start == index {
				$out = $out.append(29)
				if group.start == index {
					$out = emit($out, group.meta)
					$next_group = $next_group + 1
				}
				$out = $out.append(if header and index == 0 72 else 66)
			}
			record = records.get(index) ?? { meta: [], cells: [] }
			$out = emit($out.append(30), record.meta)
			row = rows.get(index) ?? []
			for column in 0..<row.len() {
				$out = emit($out.append(31), record.cells.get(column) ?? [])
				$out = escape($out, row.get(column) ?? "")
			}
		}
		Ok($out.append(28))
	}
}

ascii_lower : U8 -> Bool
ascii_lower = |byte| byte >= 97 and byte <= 122

valid_key : Str -> Bool
valid_key = |key| {
	b = key.to_utf8()
	ascii_lower(b.first() ?? 0) and b.drop_first(1).all(|c| ascii_lower(c) or c >= 48 and c <= 57 or c == 45 or c == 46 or c == 95)
}

text_at : List(U8), U64, Bool, Str -> Try({ next : U64, text : Str }, [Invalid(Str)])
text_at = |bytes, start, in_metadata, scope| {
	var $index = start
	var $out = []
	var $done = False
	while $index < bytes.len() and !$done {
		byte = bytes.get($index) ?? 0
		code = bytes.get($index + 1) ?? 0
		if (byte >= 28 and byte <= 31) or (in_metadata and byte == 27 and code == 93) {
			$done = True
		} else if byte == 27 {
			if $index + 1 == bytes.len() { return Err(Invalid("${scope}: incomplete escape")) }
			decoded = match code {
				101 => 27
				102 => 28
				103 => 29
				114 => 30
				117 => 31
				_ => return Err(Invalid("${scope}: invalid escape"))
			}
			$out = $out.append(decoded)
			$index = $index + 2
		} else {
			$out = $out.append(byte)
			$index = $index + 1
		}
	}
	text = Str.from_utf8($out).map_err(|_| Invalid("${scope}: invalid UTF-8 field"))?
	Ok({ next: $index, text })
}

is_close : List(U8), U64 -> Bool
is_close = |bytes, index| bytes.get(index) == Ok(27) and bytes.get(index + 1) == Ok(93)

metadata : List(U8), U64, Str -> Try({ next : U64, value : Meta }, [Invalid(Str)])
metadata = |bytes, start, scope| {
	if bytes.get(start) != Ok(27) or bytes.get(start + 1) != Ok(91) { return Ok({ next: start, value: [] }) }
	var $index = start + 2
	var $result = []
	if is_close(bytes, $index) { return Ok({ next: $index + 2, value: [] }) }
	var $done = False
	while !$done {
		key = text_at(bytes, $index, True, scope)?
		if !valid_key(key.text) or bytes.get(key.next) != Ok(31) { return Err(Invalid("${scope}: expected IR metadata key and value separator")) }
		value = text_at(bytes, key.next + 1, True, scope)?
		if $result.any(|entry| entry.key == key.text) { return Err(Invalid("${scope}: duplicate IR metadata key \"${key.text}\"")) }
		decoded = if key.text == "c" or key.text == "bgc" {
			channel = if key.text == "c" "foreground" else "background"
			Styled.hex(value.text).map_err(|_| Invalid("${scope}: invalid ${channel} color; expected 3 or 6 hex digits"))?
		} else value.text
		$result = $result.append({ key: key.text, value: decoded })
		$index = value.next
		if is_close(bytes, $index) {
			$done = True
		} else {
			if $index >= bytes.len() { return Err(Invalid("${scope}: unterminated IR metadata block")) }
			if bytes.get($index) != Ok(30) { return Err(Invalid("${scope}: expected IR metadata pair separator or closing escape")) }
			$index = $index + 1
		}
	}
	Ok({ next: $index + 2, value: $result })
}

escape : List(U8), Str -> List(U8)
escape = |output, value| {
	var $out = output
	for byte in value.to_utf8() {
		code = match byte {
			27 => 101
			28 => 102
			29 => 103
			30 => 114
			31 => 117
			_ => 0
		}
		$out = if code == 0 $out.append(byte) else $out.append(27).append(code)
	}
	$out
}

before : Str, Str -> Bool
before = |left, right| {
	a = left.to_utf8()
	b = right.to_utf8()
	for index in 0..<a.len() {
		if index >= b.len() { return False }
		x = a.get(index) ?? 0
		y = b.get(index) ?? 0
		if x != y { return x < y }
	}
	a.len() < b.len()
}

emit : List(U8), Meta -> List(U8)
emit = |output, entries| {
	if entries.len() == 0 { return output }
	var $sorted = []
	for entry in entries {
		var $position = 0
		while $position < $sorted.len() and before(($sorted.get($position) ?? entry).key, entry.key) {
			$position = $position + 1
		}
		$sorted = $sorted.take_first($position).append(entry).concat($sorted.drop_first($position))
	}
	var $out = output.append(27).append(91)
	var $initial = True
	for entry in $sorted {
		if !$initial { $out = $out.append(30) }
		$out = escape($out.concat(entry.key.to_utf8()).append(31), entry.value)
		$initial = False
	}
	$out.append(27).append(93)
}
