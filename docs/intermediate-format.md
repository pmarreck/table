# Table intermediate representation

IR stores one table. Both versions preserve cell text, row order, column count
and header presence. T2 adds scoped metadata such as foreground and background
color. The converter reads either version and writes T2 when metadata is present.

```sh
table --from html --to ir < report.html > report.ir
table --from ir --to html < report.ir > restored.html
```

IR contains control bytes. The online converter displays these as printable
glyphs and copies the original IR. Download the `.ir` file when you need exact
bytes across applications. [Online converter](https://pmarreck.github.io/table/)

## Shared byte rules

Fields are UTF-8 and can contain any Unicode scalar value, including NUL,
newlines and literal separator characters. The following marker values are hexadecimal.

```text
ESC = 1b
FS  = 1c
GS  = 1d
RS  = 1e
US  = 1f

field  = *(ordinary / escape)
escape = ESC ("e" / "f" / "g" / "r" / "u")
```

`e`, `f`, `g`, `r`, and `u` encode literal ESC, FS, GS, RS, and US,
respectively. `ordinary` is any byte outside those five. The decoded field
must be valid UTF-8. The same rules apply to T2 metadata values.

## T1

```text
document = FS "T1" [ GS row ] *row FS
row      = field *( US field ) RS
```

GS introduces the optional first row as the header. Every row has at
least one field, and all rows in a table have the same field count. A row with
one empty field is `RS`; two empty fields are `US RS`. A table with no rows is
`FS T1 FS`, distinct from a table with an empty header. EOF before the closing
FS, data after it, a bare structural marker in a field, invalid UTF-8, invalid
escapes, and ragged rows are errors. These constraints give one representation
per valid model and make concatenation or recovery from truncation explicit
errors rather than guesses.

The round-trip argument follows from the grammar: the encoder emits each of
the five reserved data bytes only as its distinct two-byte escape, while every
unescaped reserved byte has exactly one structural role. Decoding therefore
recovers each field byte in order and encounters the same field and row
boundaries. GS occurs only before the first row, so header presence also
survives. Conversely, accepted escapes have exactly one encoding, and accepted
ordinary bytes and boundaries are emitted unchanged. Thus decoding an encoded
valid model returns that model, and encoding an accepted document returns the
same bytes. The tests include fixed wire vectors, every ASCII scalar, malformed
escapes and structural markers; they are examples supporting this argument,
not an exhaustive proof of every possible input length.

## T2

T2 adds metadata to four scopes. A block immediately follows the scope's
opener, with the file block following the fixed `FS T2` signature.

```text
document = FS "T2" [metadata] [header] *body FS
header   = GS [metadata] "H" row
body     = GS [metadata] "B" 1*row
row      = RS [metadata] 1*cell
cell     = US [metadata] field
metadata = ESC "[" [pair *(RS pair)] ESC "]"
pair     = key US value
value    = field
```

`key` starts with an ASCII lowercase letter and may continue with lowercase letters,
digits, dots, hyphens and underscores. A scope may contain a key only once.
The optional header group comes first and holds exactly one row. Each body
group starts a fresh group scope. All rows still have the same field count.

`c` is foreground color and `bgc` is background color. Each takes three or
six hex digits without a leading `#`. Hex input is case-insensitive. Three
digits expand by duplication, so `f80` becomes `ff8800`. Each color independently
uses the nearest value in its cell, row, group or table. An uncolored group
inherits from the table. Unknown keys and their UTF-8 values survive IR
round trips at their original scopes.

This example names the raw separators. Only the shown tokens are written. Spaces
and line breaks lay out the diagram.

```text
FS T2 ESC [ bgc US 333 ESC ]
GS B
  RS ESC [ c US 0f0 ESC ]
    US ESC [ c US f80 ESC ] Alice
    US Bob
FS
```

Both cells inherit the gray background. Alice gets the foreground defined on
her cell and Bob gets the row's green foreground. Writers omit empty metadata
blocks, sort keys by byte value and emit six lowercase hex digits. Re-encoding
a table with no metadata produces T1, even when the input used T2.

T2 readers reject duplicate keys, malformed metadata and escapes, invalid
color values, ragged rows and extra bytes after the closing FS. Metadata
errors identify the affected scope. In a metadata block, `ESC ]` ends the
block. A literal ESC in a value still uses `ESC e`.

Rendered tables may be clipped, padded or sanitized. HTML and ANSI output
can represent colors within their respective limitations. Conversions that
discard colors report the loss separately from the output bytes.
