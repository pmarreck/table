import HtmlEntities
import HtmlTokens
import Styled

Meta : List({ key : Str, value : Str })

HtmlColor :: [].{
	read = read
}

read : List(Str), List(Str), Str, Str -> Try(Meta, [Invalid(Str)])
read = |names, entities, style, scope| {
	if style == "" { return Ok([]) }
	decoded = HtmlEntities.decode(entities, style, True)
	var $foreground = ""
	var $background = ""
	var $priority_foreground = False
	var $priority_background = False
	for declaration in declarations(decoded.to_utf8()) {
		parts = declaration.split_on(":")
		property = HtmlTokens.lower(trim(parts.first() ?? ""))
		if property == "color" or property == "background-color" {
			raw = trim(Str.join_with(parts.drop_first(1), ":"))
			flags = raw.split_on("!")
			important = flags.len() > 1 and HtmlTokens.lower(trim(flags.last() ?? "")) == "important"
			value = if important trim(Str.join_with(flags.drop_last(1), "!")) else raw
			rgb = literal(names, HtmlTokens.lower(value)).map_err(|_| Invalid("${scope}: invalid or unsupported ${property}; expected an opaque CSS color"))?
			if property == "color" and (important or !$priority_foreground) {
				$foreground = rgb
				$priority_foreground = important
			}
			if property == "background-color" and (important or !$priority_background) {
				$background = rgb
				$priority_background = important
			}
		}
	}
	first = if $foreground == "" [] else [{ key: "c", value: $foreground }]
	Ok(if $background == "" first else first.append({ key: "bgc", value: $background }))
}

declarations : List(U8) -> List(Str)
declarations = |bytes| {
	var $out = []
	var $part = []
	var $index = 0
	var $depth = 0
	var $quote = 0
	while $index < bytes.len() {
		byte = bytes.get($index) ?? 0
		following = bytes.get($index + 1) ?? 0
		if byte == 92 and $index + 1 < bytes.len() {
			$part = $part.append(byte).append(following)
			$index = $index + 2
		} else if $quote == 0 and byte == 47 and following == 42 {
			$index = $index + 2
			while $index < bytes.len() and !(bytes.get($index) == Ok(42) and bytes.get($index + 1) == Ok(47)) {
				$index = $index + 1
			}
			$index = $index + 2
		} else {
			if $quote != 0 {
				if byte == $quote { $quote = 0 }
			} else if byte == 34 or byte == 39 { $quote = byte }
			else if byte == 40 { $depth = $depth + 1 }
			else if byte == 41 and $depth > 0 { $depth = $depth - 1 }
			if byte == 59 and $depth == 0 and $quote == 0 {
				$out = $out.append(Str.from_utf8_lossy($part))
				$part = []
			} else { $part = $part.append(byte) }
			$index = $index + 1
		}
	}
	$out.append(Str.from_utf8_lossy($part))
}

literal : List(Str), Str -> Try(Str, [InvalidColor])
literal = |names, value| {
	bytes = value.to_utf8()
	if bytes.first() == Ok(35) {
		digits = bytes.drop_first(1)
		opaque = if digits.len() == 4 and digits.last() == Ok(102) digits.take_first(3)
			else if digits.len() == 8 and digits.drop_first(6) == [102, 102] digits.take_first(6)
			else digits
		return Styled.hex(Str.from_utf8_lossy(opaque))
	}
	function = value.split_on("(")
	if function.len() == 1 {
		rgb = HtmlEntities.lookup(names, value)
		return if rgb == "" Err(InvalidColor) else Ok(rgb)
	}
	name = function.first() ?? ""
	args = (function.get(1) ?? "").to_utf8()
	if function.len() != 2 or (name != "rgb" and name != "rgba") or args.last() != Ok(41) {
		return Err(InvalidColor)
	}
	text = Str.from_utf8_lossy(args.drop_last(1))
	parsed = if text.contains(",") {
		values = text.split_on(",").map(trim)
		{ components: if values.len() == 4 values.take_first(3) else values, alpha: values.get(3), has_alpha: values.len() == 4 }
	} else {
		parts = text.split_on("/")
		if parts.len() > 2 { return Err(InvalidColor) }
		{ components: words((parts.first() ?? "").to_utf8()), alpha: parts.get(1).map_ok(trim), has_alpha: parts.len() == 2 }
	}
	if parsed.components.len() != 3 { return Err(InvalidColor) }
	if parsed.has_alpha and number(parsed.alpha ?? "", 1.0)? < 1.0 { return Err(InvalidColor) }
	var $out = ""
	for part in parsed.components {
		n = number(part, 255.0)?
		clamped = if n < 0.0 0.0 else if n > 255.0 255.0 else n
		byte = F64.round_to_u64_try(clamped).map_err(|_| InvalidColor)?
		digits = "0123456789abcdef".to_utf8()
		hex = [digits.get(byte // 16) ?? 48, digits.get(byte % 16) ?? 48]
		$out = $out.concat(Str.from_utf8_lossy(hex))
	}
	Ok($out)
}

space : U8 -> Bool
space = |b| [9, 10, 12, 13, 32].contains(b)

trim : Str -> Str
trim = |value| {
	bytes = value.to_utf8()
	var $start = 0
	var $end = bytes.len()
	while $start < $end and space(bytes.get($start) ?? 0) { $start = $start + 1 }
	while $start < $end and space(bytes.get($end - 1) ?? 0) { $end = $end - 1 }
	HtmlTokens.slice(bytes, $start, $end)
}

number : Str, F64 -> Try(F64, [InvalidColor])
number = |value, scale| {
	raw = value.to_utf8()
	percent = raw.last() == Ok(37)
	text = if percent Str.from_utf8_lossy(raw.drop_last(1)) else value
	if !text.to_utf8().all(|b| b >= 48 and b <= 57 or [46, 43, 45, 101, 69].contains(b)) { return Err(InvalidColor) }
	num = F64.from_str(text).map_err(|_| InvalidColor)?
	if !F64.is_finite(num) { return Err(InvalidColor) }
	Ok(if percent num * scale / 100.0 else num)
}

words : List(U8) -> List(Str)
words = |bytes| {
	var $i = 0
	var $out = []
	while $i < bytes.len() {
		while space(bytes.get($i) ?? 0) { $i = $i + 1 }
		start = $i
		while $i < bytes.len() and !space(bytes.get($i) ?? 0) { $i = $i + 1 }
		if $i > start { $out = $out.append(HtmlTokens.slice(bytes, start, $i)) }
	}
	$out
}
