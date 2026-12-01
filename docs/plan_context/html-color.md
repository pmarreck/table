# HTML and scoped colors

Add HTML as an input and output format in all four CLIs and both web engines. Recognize one table in a fragment or document. Its physical `th` and `td` cells form the rows. Ignore attributes other than inline color declarations, including span attributes. Reject ragged rows and ambiguous multiple tables. Keep cell content as text and escape it on HTML output. No script, stylesheet, or resource loading is needed.

Resolve foreground and background separately, from cell to row to group to table. Read inline `color` and `background-color` on those elements. Report invalid or unsupported declarations by property and location. HTML output uses only generated markup and validated literal colors. A conversion to a format that cannot carry the colors emits a warning on stderr, or beside the result in the web app.

Preserve T1 input and plain T1 output. T2 uses fixed `FS T2` magic followed by optional file metadata, then explicitly opened groups, records and fields. GS opens a header (`H`) or body (`B`) group, RS opens a row and US opens a cell. Each scope may carry one `ESC [` ... `ESC ]` block immediately after its opener, following the fixed magic in the file case. The letter after GS metadata distinguishes a sole one-row header group from body groups. FS closes the file. Header and body groups can both inherit from the file, and each body group has its own scope.

`T1` and `T2` are literal two-byte signatures on the wire. Read this example left to right. It has a gray table background, a green body row and an orange cell containing `Alice`.

```text
FS T2 ESC [ bgc US 333 ESC ]
GS B
  RS ESC [ c US 0f0 ESC ]
    US ESC [ c US f80 ESC ] Alice
    US Bob
FS
```

Spaces and line breaks in the diagram only separate tokens. `US Bob` inherits the row's green foreground and the table's gray background. All metadata precedes the content it applies to.

Use `US` between key and value and `RS` between pairs inside the block. Reuse T1 escapes for reserved bytes in property values and cell text. Keys `c` and `bgc` accept three or six ASCII hex digits. Writers normalize them to six lowercase digits. Validate known fields, reject duplicate keys, and retain unknown UTF-8 metadata through IR round trips. Scope markers are distinct from literal bytes escaped within metadata or text.

Read ANSI SGR base and bright palette colors, indexed colors and RGB, including semicolon and colon extended parameters and the foreground/background defaults. Convert named/indexed colors with a documented fixed palette, since the originating terminal theme is unavailable. Keep terminal controls out of cell text. Use the color of the first visible cell content for mixed runs and warn when a later visible run differs. Color placement on ANSI output must follow the renderer's actual visible column layout after clipping. Preserve existing output and fixed-width TSV streaming for plain inputs.

Use independently specified wire and conversion cases in the CLI and WASM suites. Cover literal controls and delimiters, empty styled cells, one-channel overrides and scope resets, 3/6-digit colors, bad metadata and HTML colors, all ANSI color families, unsupported destinations, warnings on stderr, and malformed input with no partial output.

References: [HTML table model](https://html.spec.whatwg.org/multipage/tables.html), [CSS Color hex notation](https://www.w3.org/TR/css-color-4/#hex-notation), and [XTerm SGR parameters](https://invisible-island.net/xterm/ctlseqs/ctlseqs.html).
