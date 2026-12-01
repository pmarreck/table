Tag : { name : Str, closing : Bool, style : Str }
Token : [Text(Str), Markup(Tag), End]
Step : { next : U64, token : Token }

HtmlTokens :: [].{
	next = next_token
	lower = lower
	space = space
	word = word
	slice = slice
}

lower : Str -> Str
lower = |text| Str.from_utf8_lossy(text.to_utf8().map(|b| if b >= 65 and b <= 90 b + 32 else b))

space : U8 -> Bool
space = |b| b == 32 or b >= 9 and b <= 13

letter : U8 -> Bool
letter = |b| b >= 65 and b <= 90 or b >= 97 and b <= 122

word : U8 -> Bool
word = |b| letter(b) or b >= 48 and b <= 57

slice : List(U8), U64, U64 -> Str
slice = |bytes, start, end| Str.from_utf8_lossy(bytes.drop_first(start).take_first(end - start))

matches : List(U8), U64, List(U8) -> Bool
matches = |bytes, start, pattern| bytes.drop_first(start).take_first(pattern.len()) == pattern

after_space : List(U8), U64 -> U64
after_space = |bytes, start| {
	var $i = start
	while space(bytes.get($i) ?? 0) { $i = $i + 1 }
	$i
}

tag : List(U8), U64 -> Try({ next : U64, tag : Tag }, [Invalid(Str)])
tag = |bytes, start| {
	closing = bytes.get(start + 1) == Ok(47)
	name_start = start + (if closing 2 else 1)
	var $i = name_start
	while $i < bytes.len() and !space(bytes.get($i) ?? 0) and bytes.get($i) != Ok(47) and bytes.get($i) != Ok(62) { $i = $i + 1 }
	name = lower(slice(bytes, name_start, $i))
	var $style = ""
	var $has_style = False
	while $i < bytes.len() {
		$i = after_space(bytes, $i)
		if bytes.get($i) == Ok(62) { return Ok({ next: $i + 1, tag: { name, closing, style: $style } }) }
		if matches(bytes, $i, [47, 62]) { return Ok({ next: $i + 2, tag: { name, closing, style: $style } }) }
		key_start = $i
		while $i < bytes.len() and !space(bytes.get($i) ?? 0) and ![61, 47, 62].contains(bytes.get($i) ?? 0) { $i = $i + 1 }
		if $i == key_start { return Err(Invalid("malformed HTML tag or attribute")) }
		key = lower(slice(bytes, key_start, $i))
		$i = after_space(bytes, $i)
		var $value = ""
		if bytes.get($i) == Ok(61) {
			$i = after_space(bytes, $i + 1)
			quote = bytes.get($i) ?? 0
			quoted = quote == 34 or quote == 39
			if quoted { $i = $i + 1 }
			value_start = $i
			while $i < bytes.len() and (if quoted bytes.get($i) != Ok(quote) else !space(bytes.get($i) ?? 0) and bytes.get($i) != Ok(62)) {
				$i = $i + 1
			}
			$value = slice(bytes, value_start, $i)
			if quoted {
				if bytes.get($i) != Ok(quote) { return Err(Invalid("malformed HTML tag or attribute")) }
				$i = $i + 1
			}
		}
		if key == "style" and !$has_style {
			$style = $value
			$has_style = True
		}
	}
	Err(Invalid("malformed HTML tag or attribute"))
}

declaration : List(U8), U64, List(U8), Str -> Try(U64, [Invalid(Str)])
declaration = |bytes, start, ending, error| {
	var $i = start
	while $i < bytes.len() and !matches(bytes, $i, ending) { $i = $i + 1 }
	if $i == bytes.len() Err(Invalid(error)) else Ok($i + ending.len())
}

raw_end : List(U8), U64, Str -> Try({ next : U64, close : U64 }, [Invalid(Str)])
raw_end = |bytes, start, name| {
	length = name.to_utf8().len()
	var $i = start
	while $i < bytes.len() {
		if matches(bytes, $i, [60, 47]) and $i + length + 2 < bytes.len() {
			following = bytes.get($i + length + 2) ?? 0
			if (space(following) or following == 62 or following == 47) and lower(slice(bytes, $i + 2, $i + 2 + length)) == name {
				close = $i
				return tag(bytes, close).map_ok(|item| { next: item.next, close })
			}
		}
		$i = $i + 1
	}
	Err(Invalid("unterminated ignored HTML element"))
}

is_markup : List(U8), U64 -> Bool
is_markup = |bytes, i| {
	b = bytes.get(i + 1) ?? 0
	bytes.get(i) == Ok(60) and (b == 33 or b == 63 or letter(b) or (b == 47 and letter(bytes.get(i + 2) ?? 0)))
}

next_token : List(U8), U64 -> Try(Step, [Invalid(Str)])
next_token = |bytes, start| {
	var $i = start
	var $templates = 0
	while $i < bytes.len() {
		text_start = $i
		while $i < bytes.len() and !is_markup(bytes, $i) { $i = $i + 1 }
		if $i > text_start {
			if $templates == 0 { return Ok({ next: $i, token: Text(slice(bytes, text_start, $i)) }) }
		} else if matches(bytes, $i, [60, 33, 45, 45]) {
			$i = declaration(bytes, $i + 4, [45, 45, 62], "unterminated HTML comment")?
		} else if [33, 63].contains(bytes.get($i + 1) ?? 0) {
			$i = declaration(bytes, $i + 2, [62], "unterminated HTML declaration")?
		} else {
			item = tag(bytes, $i)?
			$i = item.next
			if item.tag.name == "template" {
				if !item.tag.closing { $templates = $templates + 1 }
				else if $templates > 0 { $templates = $templates - 1 }
			} else if !item.tag.closing and ["script", "style", "title", "textarea", "iframe", "xmp", "noembed", "noframes"].contains(item.tag.name) {
				ended = raw_end(bytes, item.next, item.tag.name)?
				$i = ended.next
				if $templates == 0 and item.tag.name == "textarea" {
					start_text = item.next + (if bytes.get(item.next) == Ok(10) 1 else 0)
					return Ok({ next: $i, token: Text(slice(bytes, start_text, ended.close)) })
				}
			} else if $templates == 0 {
				return Ok({ next: item.next, token: Markup(item.tag) })
			}
		}
	}
	if $templates > 0 { return Err(Invalid("unterminated ignored HTML element")) }
	Ok({ next: $i, token: End })
}
