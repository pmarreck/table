# Table intermediate representation

This is a byte format for exactly one table, not terminal output. Its fields are
valid UTF-8 strings and may contain any Unicode scalar value, including NUL,
newlines, ESC and FS/GS/RS/US. The marker definitions below are byte values in hexadecimal.

## T1

```
document = FS "T1" [ GS row ] *row FS
row      = field *( US field ) RS
field    = *( ordinary / escape )
escape   = ESC ( "e" / "f" / "g" / "r" / "u" )
FS = 1c; GS = 1d; RS = 1e; US = 1f; ESC = 1b
```

`e`, `f`, `g`, `r`, and `u` encode literal ESC, FS, GS, RS, and US,
respectively. `ordinary` is any byte except those five, provided the decoded
field is valid UTF-8. No other escape is legal. GS marks the sole header row,
which must come first; it is absent when there is no header. Every row has at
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

T1 preserves cell contents, header presence, row order and column count. It carries no metadata.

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
```

`value` and `field` share the T1 UTF-8 and literal escape rules. `key` starts
with an ASCII lowercase letter and may continue with lowercase letters,
digits, dots, hyphens and underscores. A scope may contain a key only once.
The optional header group comes first and holds exactly one row. Each body
group starts a fresh group scope. All rows still have the same field count.

`c` is foreground color and `bgc` is background color. They accept three or
six hex digits, with no `#`. Three digits expand by duplication. Each key
inherits independently from the nearest containing scope when omitted. IR
round trips retain unknown metadata keys and their UTF-8 values, including
escaped literal separators.

This example uses names for the raw separators. Line breaks and spaces separate tokens.

```text
FS T2 ESC [ bgc US 333 ESC ]
GS B
  RS ESC [ c US 0f0 ESC ]
    US ESC [ c US f80 ESC ] Alice
    US Bob
FS
```

Both cells inherit the gray background. Alice gets the foreground defined on
her cell and Bob gets the row's green foreground. Writers sort keys and emit
six lowercase hex digits. Tables with no metadata use T1, including when the
input used T2 without metadata.

Rendered tables may be clipped, padded or sanitized. HTML and ANSI output
can represent colors within their respective limitations. Conversions that
discard colors report the loss separately from the output bytes.
