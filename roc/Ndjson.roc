## Pure JSON Lines codec. Numeric tokens never pass through floating point.
Ndjson :: [].{
	parse : List(U8), Bool -> Try({ rows : List(List(Str)), header : Bool }, [Invalid(Str)])
	parse = |bytes, header| {
		text = Str.from_utf8(bytes).map_err(|_| Invalid("invalid NDJSON"))?
		parts = text.split_on("\n")
		lines = if parts.last() == Ok("") parts.drop_last(1) else parts
		var $rows = []
		var $keys = []
		var $shape = ""
		for original in lines {
			raw = original.to_utf8()
			line = if raw.last() == Ok(13) raw.drop_last(1) else raw
			if !balanced(line) { return Err(Invalid("invalid NDJSON")) }
			parsed = value(line, 0, 0)?
			if skip(line, parsed.next) != line.len() { return Err(Invalid("invalid NDJSON")) }
			if parsed.kind != "object" and parsed.kind != "array" { return Err(Invalid("invalid NDJSON")) }
			if $shape != "" and $shape != parsed.kind { return Err(Invalid("NDJSON rows must all be objects or all be arrays")) }
			$shape = parsed.kind
			if parsed.kind == "object" {
				if $rows.len() == 0 {
					$keys = parsed.keys
					$rows = [$keys]
				}
				if parsed.keys.len() != $keys.len() or !$keys.all(|key| parsed.keys.contains(key)) { return Err(Invalid("NDJSON object keys differ between rows")) }
				var $row = []
				for key in $keys {
					var $index = 0
					while parsed.keys.get($index) != Ok(key) { $index = $index + 1 }
					$row = $row.append(parsed.cells.get($index) ?? "")
				}
				$rows = $rows.append($row)
			} else { $rows = $rows.append(parsed.cells) }
		}
		Ok({ rows: $rows, header: $shape == "object" or ($shape == "array" and header and $rows.len() > 0) })
	}
	write : List(List(Str)), Bool, Str, Bool -> Try(Str, [Invalid(Str)])
	write = |rows, header, mode, empty_null| {
		keys = mode == "keys" or (mode == "auto" and header)
		if keys and !header { return Err(Invalid("--keys requires header data for NDJSON output")) }
		head = rows.first() ?? []
		if keys {
			var $seen = []
			for key in head {
				if $seen.contains(key) { return Err(Invalid("NDJSON object output requires unique headers")) }
				$seen = $seen.append(key)
			}
		}
		var $lines = []
		for i in 0..<rows.len() {
			is_header = header and i == 0
			if !keys or !is_header {
				var $cells = []
				row = rows.get(i) ?? []
				for j in 0..<row.len() {
					text = row.get(j) ?? ""
					encoded = if is_header quote(text) else if text == "" and empty_null "null" else if number(text) text else quote(text)
					$cells = $cells.append(if keys "${quote(head.get(j) ?? "")}:${encoded}" else encoded)
				}
				body = Str.join_with($cells, ",")
				$lines = $lines.append(if keys "{${body}}\n" else "[${body}]\n")
			}
		}
		Ok(Str.join_with($lines, ""))
	}
}

# Classify truncated/deep records before duplicate members in every backend.
balanced : List(U8) -> Bool
balanced = |bytes| {
	var $depth = 0
	var $quoted = False
	var $escaped = False
	for b in bytes {
		if $escaped { $escaped = False }
		else if $quoted and b == 92 { $escaped = True }
		else if b == 34 { $quoted = !$quoted }
		else if !$quoted {
			if b == 91 or b == 123 {
				$depth = $depth + 1
				if $depth > 128 { return False }
			} else if b == 93 or b == 125 {
				if $depth == 0 { return False }
				$depth = $depth - 1
			}
		}
	}
	$depth == 0 and !$quoted
}

number : Str -> Bool
number = |text| {
	b = text.to_utf8()
	var $i = if b.first() == Ok(45) 1 else 0
	if b.get($i) == Ok(48) { $i = $i + 1 } else {
		x = b.get($i) ?? 0
		if x < 49 or x > 57 { return False }
		while digit(b.get($i) ?? 0) { $i = $i + 1 }
	}
	if b.get($i) == Ok(46) {
		$i = $i + 1
		start = $i
		while digit(b.get($i) ?? 0) { $i = $i + 1 }
		if $i == start { return False }
	}
	if b.get($i) == Ok(101) or b.get($i) == Ok(69) {
		$i = $i + 1
		if b.get($i) == Ok(43) or b.get($i) == Ok(45) { $i = $i + 1 }
		start = $i
		while digit(b.get($i) ?? 0) { $i = $i + 1 }
		if $i == start { return False }
	}
	$i == b.len()
}
digit : U8 -> Bool
digit = |b| b >= 48 and b <= 57
skip : List(U8), U64 -> U64
skip = |bytes, index| {
	var $i = index
	while [32, 9, 13].contains(bytes.get($i) ?? 0) { $i = $i + 1 }
	$i
}
quote : Str -> Str
quote = |text| {
	hex = "0123456789abcdef".to_utf8()
	var $out = [34]
	for b in text.to_utf8() {
		piece = match b {
			34 => [92, 34]
			92 => [92, 92]
			8 => [92, 98]
			12 => [92, 102]
			10 => [92, 110]
			13 => [92, 114]
			9 => [92, 116]
			_ if b < 32 => {
				n = U64.from_str(b.to_str()) ?? 0
				[92, 117, 48, 48, hex.get(n // 16) ?? 48, hex.get(n % 16) ?? 48]
			}
			_ => [b]
		}
		$out = $out.concat(piece)
	}
	Str.from_utf8_lossy($out.append(34))
}

Parsed : { next : U64, kind : Str, text : Str, compact : Str, keys : List(Str), cells : List(Str) }
StringResult : { text : Str, next : U64 }
HexResult : { value : U64, next : U64 }
hex4 : List(U8), U64 -> Try(HexResult, [Invalid(Str)])
hex4 = |bytes, index| {
	var $n = 0
	for i in index..<(index + 4) {
		b = bytes.get(i).map_err(|_| Invalid("invalid NDJSON"))?
		d = if b >= 48 and b <= 57 b - 48 else if b >= 65 and b <= 70 b - 55 else if b >= 97 and b <= 102 b - 87 else return Err(Invalid("invalid NDJSON"))
		wide = U64.from_str(d.to_str()).map_err(|_| Invalid("invalid NDJSON"))?
		$n = $n * 16 + wide
	}
	Ok({ value: $n, next: index + 4 })
}
utf8 : U64 -> Try(Str, [Invalid(Str)])
utf8 = |cp| {
	codes = if cp < 128 [cp] else if cp < 2048 [192 + cp // 64, 128 + cp % 64] else if cp < 65536 [224 + cp // 4096, 128 + (cp // 64) % 64, 128 + cp % 64] else [240 + cp // 262144, 128 + (cp // 4096) % 64, 128 + (cp // 64) % 64, 128 + cp % 64]
	var $out = []
	for code in codes { $out = $out.append(U8.from_str(code.to_str()).map_err(|_| Invalid("invalid NDJSON"))?) }
	Str.from_utf8($out).map_err(|_| Invalid("invalid NDJSON"))
}
string_at : List(U8), U64 -> Try(StringResult, [Invalid(Str)])
string_at = |bytes, index| {
	if bytes.get(index) != Ok(34) { return Err(Invalid("invalid NDJSON")) }
	var $i = index + 1
	var $out = []
	while $i < bytes.len() {
		b = bytes.get($i) ?? 0
		$i = $i + 1
		if b == 34 { return Ok({ text: Str.from_utf8_lossy($out), next: $i }) }
		if b < 32 { return Err(Invalid("invalid NDJSON")) }
		if b != 92 { $out = $out.append(b) } else {
			e = bytes.get($i).map_err(|_| Invalid("invalid NDJSON"))?
			$i = $i + 1
			if e == 117 {
				h = hex4(bytes, $i)?
				$i = h.next
				var $cp = h.value
				if $cp >= 0xd800 and $cp <= 0xdbff {
					if bytes.get($i) != Ok(92) or bytes.get($i + 1) != Ok(117) { return Err(Invalid("invalid NDJSON")) }
					low = hex4(bytes, $i + 2)?
					if low.value < 0xdc00 or low.value > 0xdfff { return Err(Invalid("invalid NDJSON")) }
					$cp = 0x10000 + ($cp - 0xd800) * 1024 + low.value - 0xdc00
					$i = low.next
				} else if $cp >= 0xdc00 and $cp <= 0xdfff { return Err(Invalid("invalid NDJSON")) }
				$out = $out.concat(utf8($cp)?.to_utf8())
			} else {
				decoded = match e {
					34 | 92 | 47 => e
					98 => 8
					102 => 12
					110 => 10
					114 => 13
					116 => 9
					_ => return Err(Invalid("invalid NDJSON"))
				}
				$out = $out.append(decoded)
			}
		}
	}
	Err(Invalid("invalid NDJSON"))
}
value : List(U8), U64, U64 -> Try(Parsed, [Invalid(Str)])
value = |bytes, index, depth| {
	start = skip(bytes, index)
	b = bytes.get(start).map_err(|_| Invalid("invalid NDJSON"))?
	if b == 34 {
		s = string_at(bytes, start)?
		return Ok({ next: s.next, kind: "string", text: s.text, compact: quote(s.text), keys: [], cells: [] })
	}
	if b == 91 or b == 123 {
		if depth >= 128 { return Err(Invalid("invalid NDJSON")) }
		object = b == 123
		closing = if object 125 else 93
		var $i = skip(bytes, start + 1)
		var $keys = []
		var $cells = []
		var $pieces = []
		if bytes.get($i) != Ok(closing) {
			var $done = False
			while !$done {
				key = if object {
					parsed_key = string_at(bytes, $i)?
					$i = skip(bytes, parsed_key.next)
					if bytes.get($i) != Ok(58) { return Err(Invalid("invalid NDJSON")) }
					$i = $i + 1
					parsed_key.text
				} else ""
				child = value(bytes, $i, depth + 1)?
				if object {
					if $keys.contains(key) { return Err(Invalid("duplicate NDJSON object key")) }
					$keys = $keys.append(key)
				}
				$cells = $cells.append(child.text)
				$pieces = $pieces.append(if object "${quote(key)}:${child.compact}" else child.compact)
				$i = skip(bytes, child.next)
				if bytes.get($i) == Ok(closing) { $done = True } else {
					if bytes.get($i) != Ok(44) { return Err(Invalid("invalid NDJSON")) }
					$i = skip(bytes, $i + 1)
				}
			}
		}
		body = Str.join_with($pieces, ",")
		compact = if object "{${body}}" else "[${body}]"
		return Ok({ next: $i + 1, kind: if object "object" else "array", text: compact, compact, keys: $keys, cells: $cells })
	}
	var $i = start
	while $i < bytes.len() and ![32, 9, 13, 44, 93, 125].contains(bytes.get($i) ?? 0) { $i = $i + 1 }
	token = Str.from_utf8_lossy(bytes.drop_first(start).take_first($i - start))
	if token != "null" and token != "true" and token != "false" and !number(token) { return Err(Invalid("invalid NDJSON")) }
	Ok({ next: $i, kind: "atom", text: if token == "null" "" else token, compact: token, keys: [], cells: [] })
}
