import HtmlTokens

HtmlEntities :: [].{
	references = references
	decode = decode
	lookup = lookup
	escape = escape
}

references : Str -> List(Str)
references = |text| text.trim().split_on("\n")

before : List(U8), List(U8) -> Bool
before = |left, right| {
	for i in 0..<left.len() {
		if i >= right.len() { return False }
		a = left.get(i) ?? 0
		b = right.get(i) ?? 0
		if a != b { return a < b }
	}
	left.len() < right.len()
}

lookup : List(Str), Str -> Str
lookup = |lines, name| {
	needle = name.to_utf8()
	var $lo = 0
	var $hi = lines.len()
	while $lo < $hi {
		index = $lo + ($hi - $lo) // 2
		parts = (lines.get(index) ?? "").split_on("\t")
		key = parts.first() ?? ""
		if key == name { return parts.get(1) ?? "" }
		if before(key.to_utf8(), needle) { $lo = index + 1 } else { $hi = index }
	}
	""
}

numeric : U8 -> U64
numeric = |b| {
	if b >= 48 and b <= 57 U8.to_u64(b - 48)
	else if b >= 97 and b <= 102 U8.to_u64(b - 87)
	else if b >= 65 and b <= 70 U8.to_u64(b - 55)
	else 255
}

c1 : List(U64)
c1 = [0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021,
	0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
	0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
	0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178]

scalar : U64 -> Str
scalar = |n| {
	if n == 0 or n > 0x10ffff or n >= 0xd800 and n <= 0xdfff { return "�" }
	a = 128 + n % 64
	b = 128 + n // 64 % 64
	c = 128 + n // 4096 % 64
	codes = if n < 128 [n] else if n < 2048 [192 + n // 64, a] else if n < 65536 [224 + n // 4096, b, a] else [240 + n // 262144, c, b, a]
	Str.from_utf8_lossy(codes.map(U64.to_u8_wrap))
}

read_number : List(U8), U64, U64 -> { next : U64, number : U64 }
read_number = |bytes, start, base| {
	var $i = start
	var $value = 0
	while numeric(bytes.get($i) ?? 0) < base {
		if $value <= 0x10ffff { $value = $value * base + numeric(bytes.get($i) ?? 0) }
		$i = $i + 1
	}
	{ next: $i, number: $value }
}

named : List(Str), List(U8), U64, Bool -> { next : U64, value : Str }
named = |dictionary, bytes, start, attribute| {
	var $i = start
	while $i < start + 32 and HtmlTokens.word(bytes.get($i) ?? 0) { $i = $i + 1 }
	if bytes.get($i) == Ok(59) and $i > start { $i = $i + 1 }
	while $i > start {
		found = lookup(dictionary, HtmlTokens.slice(bytes, start, $i))
		if found != "" {
			following = bytes.get($i) ?? 0
			if attribute and bytes.get($i - 1) != Ok(59) and (following == 61 or HtmlTokens.word(following)) {
				return { next: start, value: "&" }
			}
			text = found.split_on(",").map(|code| scalar(read_number(code.to_utf8(), 0, 16).number))
			return { next: $i, value: Str.join_with(text, "") }
		}
		$i = $i - 1
	}
	{ next: start, value: "&" }
}

decode : List(Str), Str, Bool -> Str
decode = |dictionary, text, attribute| {
	if !text.contains("&") and !text.contains("\u(0)") { return text }
	bytes = text.to_utf8()
	var $i = 0
	var $out = []
	while $i < bytes.len() {
		start = $i
		while $i < bytes.len() and bytes.get($i) != Ok(38) and bytes.get($i) != Ok(0) { $i = $i + 1 }
		if $i > start { $out = $out.append(HtmlTokens.slice(bytes, start, $i)) }
		if bytes.get($i) == Ok(0) {
			$out = $out.append("�")
			$i = $i + 1
		} else if bytes.get($i) == Ok(38) {
			$i = $i + 1
			hex = bytes.get($i + 1) == Ok(120) or bytes.get($i + 1) == Ok(88)
			num_start = $i + (if hex 2 else 1)
			number = if bytes.get($i) == Ok(35) read_number(bytes, num_start, if hex 16 else 10) else { next: num_start, number: 0 }
			if number.next > num_start {
				val = number.number
				cp = if val >= 128 and val <= 159 c1.get(val - 128) ?? val else val
				$out = $out.append(scalar(cp))
				$i = number.next + (if bytes.get(number.next) == Ok(59) 1 else 0)
			} else {
				item = named(dictionary, bytes, $i, attribute)
				$out = $out.append(item.value)
				$i = item.next
			}
		}
	}
	Str.join_with($out, "")
}

escape : Str -> Try(Str, [Invalid(Str)])
escape = |text| {
	bytes = text.to_utf8()
	var $result = []
	for byte in bytes {
		replacement = match byte {
			0 => return Err(Invalid("HTML cannot represent a NUL in a cell"))
			38 => "&amp;"
			60 => "&lt;"
			62 => "&gt;"
			10 => "<br>"
			13 => "&#13;"
			_ => ""
		}
		$result = if replacement == "" $result.append(byte) else $result.concat(replacement.to_utf8())
	}
	Ok(Str.from_utf8_lossy($result))
}
