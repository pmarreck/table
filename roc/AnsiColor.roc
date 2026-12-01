import Styled

Colors : { foreground : Str, background : Str }
State : { foreground : Str, background : Str, reverse : Bool }
Change : { index : U64, colors : Colors }
Meta : List({ key : Str, value : Str })

AnsiColor :: [].{
	scan : Str, Bool -> Try({ text : Str, changes : List(Change) }, [Invalid(Str)])
	scan = |source, ansi| {
		if !source.contains("\u(1b)") { return Ok({ text: source, changes: [] }) }
		parts = source.split_on("\u(1b)")
		first = parts.first() ?? ""
		var $out = [first]
		var $index = first.to_utf8().len()
		var $state = empty_state
		var $changes = []
		for part in parts.drop_first(1) {
			bytes = part.to_utf8()
			if !ansi or bytes.first() != Ok(91) { return Err(Invalid("unsupported terminal escape")) }
			var $end = 1
			while sgr_byte(bytes.get($end) ?? 0) and $end <= 128 { $end = $end + 1 }
			if $end > 129 or bytes.get($end) != Ok(109) { return Err(Invalid("unsupported terminal escape")) }
			previous = display($state)
			$state = apply($state, Str.from_utf8_lossy(bytes.drop_first(1).take_first($end - 1)))?
			colors = display($state)
			if colors != previous { $changes = $changes.append({ index: $index, colors }) }
			text = bytes.drop_first($end + 1)
			$index = $index + text.len()
			$out = $out.append(Str.from_utf8_lossy(text))
		}
		Ok({ text: Str.join_with($out, ""), changes: $changes })
	}

	cell : List(Change), U64, U64, U64 -> { meta : Meta, next : U64, mixed : Bool }
	cell = |changes, cursor, start, length| {
		var $next = cursor
		while $next < changes.len() and (changes.get($next) ?? { index: start + 1, colors: display(empty_state) }).index <= start {
			$next = $next + 1
		}
		first = if $next == 0 display(empty_state) else (changes.get($next - 1) ?? { index: 0, colors: display(empty_state) }).colors
		var $mixed = False
		var $at = $next
		end = start + length
		while $at < changes.len() and !$mixed {
			change = changes.get($at) ?? { index: end, colors: first }
			if change.index >= end {
				$at = changes.len()
			} else {
				following = changes.get($at + 1) ?? { index: end, colors: first }
				$mixed = following.index != change.index and change.colors != first
				$at = $at + 1
			}
		}
		foreground = if first.foreground == "" [] else [{ key: "c", value: first.foreground }]
		meta = if first.background == "" foreground else foreground.append({ key: "bgc", value: first.background })
		{ meta, next: $next, mixed: $mixed }
	}

	paint : List(Meta), Str -> Str
	paint = |scopes, text| {
		foreground = sequence(scopes, "c", "38")
		background = sequence(scopes, "bgc", "48")
		if foreground == "" and background == "" text else "${foreground}${background}${text}\u(1b)[0m"
	}
}

empty_state : State
empty_state = { foreground: "", background: "", reverse: False }

sgr_byte : U8 -> Bool
sgr_byte = |b| b >= 48 and b <= 57 or b == 58 or b == 59

display : State -> Colors
display = |state| if state.reverse { foreground: state.background, background: state.foreground } else { foreground: state.foreground, background: state.background }

parse_byte : Str -> Try(U64, [BadColor])
parse_byte = |value| U8.from_str(value).map_err(|_| BadColor).map_ok(U8.to_u64)

hex_digits : List(U8)
hex_digits = "0123456789abcdef".to_utf8()

rgb : U64, U64, U64 -> Str
rgb = |r, g, b| {
	var $out = []
	for value in [r, g, b] {
		$out = $out.append(hex_digits.get(value // 16) ?? 48).append(hex_digits.get(value % 16) ?? 48)
	}
	Str.from_utf8_lossy($out)
}

palette : U64 -> Str
palette = |index| {
	if index < 16 {
		return ["000000", "800000", "008000", "808000", "000080", "800080", "008080", "c0c0c0", "808080", "ff0000", "00ff00", "ffff00", "0000ff", "ff00ff", "00ffff", "ffffff"].get(index) ?? ""
	}
	if index >= 232 {
		gray = 8 + 10 * (index - 232)
		return rgb(gray, gray, gray)
	}
	levels = [0, 95, 135, 175, 215, 255]
	offset = index - 16
	rgb(levels.get(offset // 36) ?? 0, levels.get(offset // 6 % 6) ?? 0, levels.get(offset % 6) ?? 0)
}

subparameters : List(Str) -> Try(Str, [BadColor])
subparameters = |values| {
	match values {
		["5", index] => Ok(palette(parse_byte(index)?))
		["2", r, g, b] => Ok(rgb(parse_byte(r)?, parse_byte(g)?, parse_byte(b)?))
		["2", space, r, g, b] if space == "" or space == "0" => Ok(rgb(parse_byte(r)?, parse_byte(g)?, parse_byte(b)?))
		_ => Err(BadColor)
	}
}

extended : List(Str), List(Str), U64 -> Try({ value : Str, next : U64 }, [BadColor])
extended = |items, colon, index| {
	if colon.len() > 0 { return Ok({ value: subparameters(colon)?, next: index }) }
	mode = items.get(index).map_err(|_| BadColor)?
	if mode.contains(":") { return Ok({ value: subparameters(mode.split_on(":"))?, next: index + 1 }) }
	count = if mode == "2" 4 else if mode == "5" 2 else 0
	Ok({ value: subparameters(items.drop_first(index).take_first(count))?, next: index + count })
}

apply : State, Str -> Try(State, [Invalid(Str)])
apply = |initial, parameters| {
	items = parameters.split_on(";")
	var $index = 0
	var $state = initial
	while $index < items.len() {
		parts = (items.get($index) ?? "").split_on(":")
		$index = $index + 1
		number = parts.first() ?? ""
		code = if number == "" 0 else U64.from_str(number) ?? 65536
		if code == 38 or code == 48 or code == 58 {
			channel = if code == 38 "foreground" else if code == 48 "background" else "underline"
			color = extended(items, parts.drop_first(1), $index).map_err(|_| Invalid("invalid ANSI ${channel} color"))?
			$index = color.next
			if code == 38 { $state = { ..$state, foreground: color.value } }
			if code == 48 { $state = { ..$state, background: color.value } }
		} else if parts.len() == 1 {
			$state = match code {
				0 => empty_state
				7 => { ..$state, reverse: True }
				27 => { ..$state, reverse: False }
				39 => { ..$state, foreground: "" }
				49 => { ..$state, background: "" }
				_ if code >= 30 and code <= 37 => { ..$state, foreground: palette(code - 30) }
				_ if code >= 90 and code <= 97 => { ..$state, foreground: palette(code - 82) }
				_ if code >= 40 and code <= 47 => { ..$state, background: palette(code - 40) }
				_ if code >= 100 and code <= 107 => { ..$state, background: palette(code - 92) }
				_ => $state
			}
		}
	}
	Ok($state)
}

sequence : List(Meta), Str, Str -> Str
sequence = |scopes, key, code| {
	for meta in scopes {
		value = Styled.get(meta, key).to_utf8()
		if value.len() == 6 {
			r = pair(value, 0)
			g = pair(value, 2)
			b = pair(value, 4)
			return "\u(1b)[${code};2;${r.to_str()};${g.to_str()};${b.to_str()}m"
		}
	}
	""
}

pair : List(U8), U64 -> U8
pair = |bytes, start| digit(bytes.get(start) ?? 48) * 16 + digit(bytes.get(start + 1) ?? 48)

digit : U8 -> U8
digit = |b| if b < 97 b - 48 else b - 87
