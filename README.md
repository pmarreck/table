# table

[![Mechatron Prime CI](https://img.shields.io/endpoint?url=https%3A%2F%2Fthelio-nixos.tail66c90.ts.net%2Fbadges%2Ftable.json&style=for-the-badge)](https://thelio-nixos.tail66c90.ts.net/mechatron-prime/)

Paste spreadsheet rows or pipe CSV to `table` to get Markdown, JSON Lines
or an aligned terminal table. See how Zürich and 東京 line up in ANSI output.

```sh
table --to ansi --color always <<'CSV'
City,Item,Qty
Zürich,Pears,8
東京,Yuzu,120
Bogotá,Limes,34
CSV
```

![Terminal table with city and item columns aligned on the left and quantities 8, 120 and 34 aligned on the right](docs/table.png)

**[Open the online converter](https://pmarreck.github.io/table/)** · [Try the interactive README](https://pmarreck.github.io/table/README.html) · [Command and browser reference](docs/usage.md)

## Build and run

To embed the converter in an application, build the [C library](docs/c-api.md)
with `nix build .#libtable`. The [C example](https://github.com/pmarreck/table/blob/yolo/ffi/example.c) converts CSV to JSON Lines.

With Nix installed, run these commands in a checkout on Linux x86-64.
The build publishes `bin/<PF>/table`. Use `bin/macos-arm64` on Apple silicon.

```sh
./build
export PATH="$PWD/bin/linux-amd64:$PATH"
printf 'name,count\nAlice,2\n' | table --to markdown
table --help
```

```text
| name | count |
| --- | --- |
| Alice | 2 |
```

Rust, Zig, Roc and LuaJIT share the same CLI. Rust is the default until Roc
completes platform qualification. See the [build options and platform limits](docs/usage.md#build-and-run)
and [implementation parity](docs/implementation-parity.md).

## Formats and detection

Choose CSV, TSV, JSON Lines (NDJSON or JSONL), Markdown, HTML, ASCII, ANSI
or the [binary intermediate format](docs/intermediate-format.md) in either
direction. Input must be rectangular UTF-8. Detection reads to the end of
the input. If the format is ambiguous, use `--from`. CSV and TSV treat the
first row as headers unless you pass `--no-header`.

```sh
table --to jsonl < data.csv
table --from tsv --to jsonl --arrays < data.tsv
table --to markdown < data.jsonl
table --from html --to ansi < colors.html
```

[JSON Lines](docs/ndjson.md) uses objects when headers are available.
Use `--arrays` to write headers once, followed by rows of values. HTML, IR
and colored ANSI preserve colors. Other outputs warn about discarded colors.

## Terminal tables

Terminal output can clip, pad or replace cell contents. Reading ASCII or
ANSI requires `--allow-lossy`. Use `--from tsv` with fixed widths to stream
rows. Keep untrusted raw output out of your terminal.
[Widths, alignment, colors and custom borders](docs/usage.md#terminal-tables)

## Tests and benchmarks

Run `./test` to check all four CLIs, both WASM engines and the browser.
The suite compares 1,200 CLI cases on Linux x86-64 and emulated Linux ARM64.
Run `./bm` for all four CLIs or `./bm-web` for browser measurements.

### Online converter

The [converter](https://pmarreck.github.io/table/) detects and converts
tables locally in WebAssembly. Paste or open up to 8 MiB of UTF-8 text. Roll the dice for a
seeded example. Try seed `42` for some quarterly optimism. Change the
destination to see the result update. Markdown and HTML include both
source and rendered views. Download IR to preserve the exact control bytes.

The [interactive README](https://pmarreck.github.io/table/README.html)
uses the same Elm app and conversion engine. Edit the command below the
table, for example `table --jsonl --arrays`, and press Enter. The guide
accepts 16 KiB and shows the first 40 lines. Copy result keeps every row.
Both pages work locally without uploading your input.

A [warmed Chromium benchmark](docs/usage.md#online-converter) converted
4,096 three-column CSV rows to TSV in **1.14 ms** median with Rust WASM
on one Threadripper 3990X core. This November 2026 observation excludes
startup and has no accepted baseline. [Raw samples](docs/web-wasm-results.json)

### Preliminary measurements

Measured on Linux x86-64 using code from commit `a7c46aa`, seed `20261106`, with
the pinned optimized toolchains and LuaJIT benchmark adapter. Each cell is the median milliseconds for **one-core /
12-core affinity**, from five fresh CLI processes. Startup converts one data row;
the other workloads use 4,096 data rows. Timing includes process launch, conversion,
pipe transfer and exit; fixture construction and verification are excluded.

| Workload | Rust | Zig | Roc | LuaJIT |
|---|---:|---:|---:|---:|
| Startup | 0.66 / 0.85 | 0.61 / 1.03 | 0.69 / 0.98 | 1.83 / 2.14 |
| CSV → TSV | 2.26 / 2.72 | 1.51 / 2.66 | 4.90 / 5.32 | 15.50 / 12.63 |
| CSV → IR | 2.18 / 3.39 | 1.61 / 2.82 | 3.64 / 5.80 | 12.27 / 14.43 |
| Markdown → CSV | 2.78 / 3.85 | 2.41 / 3.38 | 10.03 / 10.38 | 56.32 / 56.94 |
| ASCII → CSV | 4.69 / 5.76 | 2.96 / 4.69 | 5.78 / 7.11 | 47.53 / 48.61 |
| Autodetect CSV | 5.45 / 5.77 | 2.87 / 3.60 | 8.94 / 10.00 | 24.48 / 25.43 |

All 48 cases are **UNBASELINED**, with verified output and one attempt each. The
12-core setting is an affinity set, not a claim
that these algorithms use 12 threads. Shared-host scheduling and runtime/JIT
startup affect these observations. They compare these implementations and
fixtures, not the languages generally; no baseline was automatically accepted.

Roc's optimized ASCII input path splits rows directly and uses byte widths only
after proving a cell contains printable ASCII. On one core, the 4,096-row
ASCII → CSV fixture improved from 41.11 ms to 5.78 ms, about **7.1× faster**.
Unicode validation and width calculation remain the fallback for other cells.
[Measurements and qualifications](docs/roc-ascii-performance.md) include the
original diagnostic experiments and the production optimization.

`./big_o` and `./mg` currently measure Rust input growth and allocator usage.
`./test` enforces allocation-growth bounds and zero residual Rust allocations
for the CSV/IR cycle, with independent policy evaluation and negative controls.
`./performance-check` collects fresh growth, memory and four-implementation
startup observations; unapproved cohorts remain unbaselined and exit nonzero.
See [performance cases](docs/performance.md) for coverage and remaining gates.

## License

[MIT](LICENSE). Bundles include notices for the predecessor renderer, its
dependencies and Unicode data.
