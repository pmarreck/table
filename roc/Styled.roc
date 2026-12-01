## Style metadata keyed by physical row and cell coordinates.
Entry : { key : Str, value : Str }
Meta : List(Entry)
Group : { start : U64, meta : Meta }
Record : { meta : Meta, cells : List(Meta) }

Styled :: { rows : List(List(Str)), header : Bool, file : Meta, groups : List(Group), records : List(Record), mixed : Bool }.{
	new : List(List(Str)), Bool, Meta, List(Group), List(Record), Bool -> Styled
	new = |rows, header, file, groups, records, mixed| { rows, header, file, groups, records, mixed }

	rows : Styled -> List(List(Str))
	rows = |value| value.rows
	header : Styled -> Bool
	header = |value| value.header
	file : Styled -> Meta
	file = |value| value.file
	groups : Styled -> List(Group)
	groups = |value| value.groups
	records : Styled -> List(Record)
	records = |value| value.records
	mixed : Styled -> Bool
	mixed = |value| value.mixed

	has_metadata : Styled -> Bool
	has_metadata = |value| {
		value.file.len() > 0 or value.groups.any(|group| group.meta.len() > 0) or value.records.any(|row| row.meta.len() > 0 or row.cells.any(|cell| cell.len() > 0))
	}

	has_colors : Styled -> Bool
	has_colors = |value| {
		colors(value.file) or value.groups.any(|group| colors(group.meta)) or value.records.any(|row| colors(row.meta) or row.cells.any(colors))
	}

	get : Meta, Str -> Str
	get = |metadata, key| {
		for entry in metadata {
			if entry.key == key { return entry.value }
		}
		""
	}

	hex : Str -> Try(Str, [InvalidColor])
	hex = |value| {
		bytes = value.to_utf8()
		if bytes.len() != 3 and bytes.len() != 6 { return Err(InvalidColor) }
		var $out = []
		for digit in bytes {
			if !(digit >= 48 and digit <= 57 or digit >= 65 and digit <= 70 or digit >= 97 and digit <= 102) { return Err(InvalidColor) }
			byte = if digit >= 65 and digit <= 70 digit + 32 else digit
			$out = $out.append(byte)
			if bytes.len() == 3 { $out = $out.append(byte) }
		}
		Ok(Str.from_utf8_lossy($out))
	}
}

colors : Meta -> Bool
colors = |metadata| metadata.any(|entry| entry.key == "c" or entry.key == "bgc")
