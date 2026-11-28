# NDJSON and JSONL

`ndjson` and `jsonl` name the same table format. Both work with `--from` and
`--to`. The `--ndjson` and `--jsonl` shortcuts choose this output format:

```sh
printf 'name,count\nAlice,12\n' | table --jsonl
# {"name":"Alice","count":12}

table --from jsonl --to csv < records.jsonl
```

`--json` also selects JSON Lines output, with one warning on stderr explaining
that the result is NDJSON/JSONL rather than one JSON document and recommending
`--jsonl` or `--ndjson`. The warning never enters stdout.

## Keyed objects and compact arrays

By default, output uses an object for each data row when the table has headers.
Without headers, output uses arrays. `--keys` explicitly requests objects and
errors if headers are absent. Object output requires unique header names.

`--arrays` requests the compact form. It writes the available headers once as
an array, then writes each data row as an array:

```sh
printf 'name,count\nAlice,12\nBob,3\n' | table --jsonl --arrays
# ["name","count"]
# ["Alice",12]
# ["Bob",3]
```

Without headers, `--arrays` writes only data arrays. `--keys` and `--arrays`
cannot be combined. Both, along with `--coerce-empty-to-null`, require NDJSON
output. Duplicate header names can be preserved with `--arrays`, but cannot be
represented as object keys. A header-only table has no object records to emit;
use `--arrays` to retain its header row.

## Reading JSON Lines

Every record must be an object, or every record must be an array. Mixing these
forms is an error.

Object keys supply the headers in the first object's property order. Every later
object must have exactly the same key set; changing the property order is allowed.
Missing keys, additional keys, and duplicate keys are errors. Duplicate properties
inside nested objects are also rejected.

Array input treats the first array as headers by default. Use `--no-header` for
headerless array data, or `--header` to make the default explicit:

```sh
table --from ndjson --no-header --to csv < headerless-arrays.jsonl
```

These switches affect array input only. Objects always derive their headers from
keys. Array rows must have the same width. Empty arrays and empty objects are
rejected because a table row must contain at least one field.

Autodetection recognizes valid object/array JSON Lines before incidental CSV or
TSV delimiter matches. Empty input still needs an explicit `--from`.

## Cell types

The table model stores text. JSON type metadata is not retained across
conversions:

| JSON input | Table cell text | JSON output |
| --- | --- | --- |
| `"hello"` | `hello` | `"hello"` |
| `12`, `-0`, `1E+30` | Exact numeric token | Same numeric token |
| `"12"` | `12` | `12` |
| `"001"` | `001` | `"001"` |
| `null` | Empty string | `""`, or `null` with `--coerce-empty-to-null` |
| `true`, `false` | `true`, `false` | `"true"`, `"false"` |
| Object or array | Compact JSON text | A JSON string containing that text |

Only numbers are inferred on output. Cells must match the complete JSON number
grammar, equivalent to this ASCII regular expression:

```text
^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$
```

Thus `+1`, `.5`, `01`, `NaN`, `Infinity`, and text with surrounding whitespace
remain strings. Valid numeric tokens retain their spelling and precision,
including integers larger than a floating-point type can represent. Headers
always encode as strings.

Empty data cells remain `""` by default. `--coerce-empty-to-null` changes only
empty data cells to `null`; it never changes header names. Nested JSON is
compacted on input, preserving object property order and numeric token spelling.
Its text is not guessed to be a structured JSON value on output.

## Encoding and validation

Output is compact UTF-8 with one LF-terminated JSON record per line. Input
accepts LF, CRLF, and a final record without a line terminator. Blank lines,
invalid UTF-8, byte order marks before records, malformed escapes, unpaired
surrogates, trailing material, and non-JSON numeric syntax are rejected. JSON
nesting is limited to 128 containers, including the record's outer container.
Errors produce no partial stdout.

The record encoding follows the shared requirements of the
[NDJSON specification](https://github.com/ndjson/ndjson-spec) and
[JSON Lines](https://jsonlines.org/). Numeric recognition follows
[RFC 8259, section 6](https://www.rfc-editor.org/rfc/rfc8259#section-6).

The Elm interface exposes the same keyed/array output selection, empty-to-null
option and input header setting. Conversion stays inside client-side WASM. The
same independently authored 165 acceptance vectors exercise all four CLIs and
both browser engines; direct CLI parity additionally compares exact output and
diagnostics across all seven formats.
