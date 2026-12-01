# table

[![Mechatron Prime CI](https://img.shields.io/endpoint?url=https%3A%2F%2Fthelio-nixos.tail66c90.ts.net%2Fbadges%2Ftable.json&style=for-the-badge)](https://thelio-nixos.tail66c90.ts.net/mechatron-prime/)

Convert tables between CSV, TSV, Markdown, HTML, JSON Lines, ASCII and ANSI terminal tables.
`table` detects the input format when it can and reports ambiguity when it
cannot. A [versioned intermediate format](docs/intermediate-format.md) preserves
cell contents, header presence and scoped foreground and background colors.

**[Open the online converter](https://pmarreck.github.io/table/)** for the same
eight formats in a responsive Elm interface. Conversion and fingerprinting run
locally in WebAssembly; your table is never uploaded.

```sh
printf 'name,count\nAlice,2\n' | table --to markdown
# | name | count |
# | --- | --- |
# | Alice | 2 |
```

Rust, Zig, Roc and LuaJIT provide the same CLI. All four pass one shared
acceptance suite and 1,200 exact stdout, stderr and exit-status comparisons on
Linux x86-64 and under Linux ARM64 emulation. Mechatron also runs the macOS
ARM64 package checks. Rust remains the checked-in default while broader platform
qualification is completed. Roc is intended to become the default after that
qualification. See
[implementation parity](docs/implementation-parity.md).

## Build and run

Build with `./build` and run the complete current suite with `./test`. Both
require Nix. The build publishes commands in `bin/<PF>/`; on Linux x86-64:

```sh
printf 'name,count\nAlice,2\n' | bin/linux-amd64/table --to markdown
```

Rust builds use the pinned Rust 1.100.0 provider for native executables, the
independent CSV oracle, cross targets and WASM. Cargo lockfiles and the other
language toolchains retain their existing pins.

Build wrappers capture `rN-abcdef` identities from the commit and its `yolo`
base, with dirty state reported separately. `--about`, the web footer and
`BUILD-INFO.json` carry that identity. Direct Nix builds without supplied Git
metadata report `provenance-unavailable`; `bash scripts/nix-build` accepts the
usual `nix build` arguments while supplying verified Git metadata.

The build also publishes `bin/<PF>/tsv-to-ansi-table`, the pinned predecessor's
original command, for existing scripts and its fixed-width streaming mode.

`./build --all-platforms` builds and publishes Linux x86-64 and ARM64, macOS
ARM64, and Windows x86-64 and ARM64, using a suitable native or remote builder. It stops on the
first failure. Native packages include all four implementations; `--all-implementations`
builds that complete native package, and
`--all` combines both scopes. A foreign build is checked by executable header;
native execution remains a separate qualification. `./build --platform PF`
selects one target.

The published default command follows `CANONICAL_IMPL`. For explicit runs, the
Nix installation tree contains `bin/table-rust`, `bin/table-zig`, `bin/table-roc`
and `bin/table-luajit`; for example, after `./build`:

```sh
.nix-out/linux-amd64/release/bin/table-roc --to markdown < data.csv
```

`nix build .#rust`, `.#zig`, `.#roc` and `.#luajit` also expose the corresponding
packages. `./build canonize roc` records a selection without building or changing
installed commands; rerun `./build` to publish it. Windows publication currently
requires the Rust selection and refuses an unqualified alternative. The complete
Linux ARM64 package still requires a native builder. Explicit cross outputs also
include `linux-arm64-zig-cross`, `linux-arm64-roc-cross`, `linux-arm64-luajit-cross`,
`windows-amd64-zig-cross`, `windows-arm64-zig-cross` and
`windows-amd64-luajit-cross`; these are separate from native runtime qualification.
LuaJIT includes its pinned interpreter
and native I/O/Unicode dependency in the Nix closure; it is not a standalone
statically linked executable.

Rust, Zig and Roc Linux executables use static musl builds. LuaJIT uses its
pinned Nix runtime. macOS outputs use the native system runtime. Native Nix build and tests have been exercised
on Linux x86-64 and macOS ARM64. Publication through `./build` has been
exercised on Linux x86-64. Earlier GNU Linux ARM64 converter and predecessor Zig
renderer builds had their headers inspected and each executable
run separately under isolated QEMU. The converter's visual path was also run
under QEMU with an explicit emulator shim for the renderer. Native Linux ARM64 runtime
testing, including the current musl ARM64 output, remains open. The Windows cross-builds bundle
both executables and a renderer in `libexec` without requiring symlink support.
An earlier x86-64 bundle was exercised under isolated Wine, including the
published `bin/mswin-amd64` directory, but not on native Windows. The ARM64
executables have been cross-built and identified as ARM64 PE files, but their
UCRT linker mapping has not been tested on native Windows. The publisher uses
regular executable files and retains the previous Windows publication for
rollback. Bundles include dependency and Unicode license notices.

## Formats and detection

Choose the destination with `--to csv|tsv|markdown|ir|ascii|ansi|ndjson|jsonl|html`. `ndjson`
and `jsonl` are aliases. When `--from`
is omitted (or set to `auto`), the converter examines the complete input. It
recognizes an IR signature, JSON Lines records, HTML tables, Markdown table structure,
boxed ASCII/ANSI tables, or a consistent multi-column CSV/TSV parse. Valid JSON
Lines and HTML with leading markup take precedence over incidental delimiters. Multiple matching formats,
empty input and single-column delimited input require an explicit `--from`.
Detection uses the source alone; the destination does not resolve ambiguity.
Visual input still requires `--allow-lossy`. Use `--from` to override detection
or preserve streaming: autodetection buffers stdin through EOF, while explicit
`--from tsv` retains fixed-width visual streaming. Literal delimiter characters
can make CSV and TSV both plausible, so automatic selection cannot establish
the producer's intended format in every case.

CSV and TSV
treat the first row as a header by default; `--no-header` treats it as data.
IR carries header presence. CSV and TSV do not, so choose the same header
option when reading them back. Input must be UTF-8 and rectangular. CSV accepts
quoted fields and embedded newlines; TSV rejects embedded tabs and newlines
when writing. Empty input represents no rows; a blank line represents one empty
cell. CRLF and LF record endings are accepted.

NDJSON/JSONL accepts object records with identical key sets, or rectangular
array records. Array input uses its first row as headers by default;
`--no-header` treats all arrays as data. Output defaults to keyed objects when
headers exist and arrays otherwise. `--keys` requires headers; `--arrays` emits
available headers once, followed by data arrays. Numeric text becomes JSON
numbers without floating-point rounding; other cells remain strings. Empty
cells stay `""` unless `--coerce-empty-to-null` is set. Use `--ndjson` or `--jsonl`
as output shortcuts. `--json` also works, with a warning on stderr.
See [JSON Lines forms, coercions and validation](docs/ndjson.md).

HTML accepts one `<table>` in a fragment or document. A first row with only
`<th>` cells or inside `<thead>` supplies the header. Cells preserve text and
character references, and `<br>` supplies line breaks. Output escapes cell
text and uses generated table markup. Attributes other than inline color
declarations are ignored, including `rowspan` and `colspan`. The physical
rows must form a rectangle.

```sh
table --to html < data.csv
table --from html --to ansi < colored-table.html
```

The reader keeps inline `color` and `background-color` on the table, row
groups, rows and cells. Each channel inherits independently, with the cell
taking priority over its row, then its group, then the table. Supported
values are CSS named colors, hex colors, and numeric or percentage `rgb()`
and `rgba()` with opaque alpha. Invalid or unsupported declarations report
the affected scope and property. HTML, IR and colored ANSI output carry
colors. Other destinations warn on stderr when they discard them.

Markdown requires a header and delimiter row. Input reads table-cell source,
not rendered inline Markdown: it removes surrounding cell whitespace and
backslash escapes on ASCII punctuation, but does not interpret emphasis,
links, entities, HTML or code spans. It therefore does not reconstruct the
rendered text of arbitrary Markdown. Output escapes ASCII punctuation to keep
cell contents literal and rejects cells with leading or trailing whitespace or
control characters. Headerless tables, multiline cells and those whitespace
cases cannot be represented by this Markdown dialect. Column alignment is not
preserved.

Input is currently buffered in memory. CSV, TSV and IR can contain arbitrary
cell contents, including terminal control sequences; do not display untrusted
output directly in a terminal. Visual output applies the renderer's
terminal-safety policy described below.

## Terminal tables

ASCII and ANSI output delegate to a pinned build of the predecessor's Rust
renderer. They retain its width, alignment, overflow, glyph and color behavior;
for example `--widths 20,10 --align left,right --overflow truncate,auto`.
`--terminal-width`, `--color`, `--plain` and `--decimal-separator` are also
accepted. `TSV_TO_ANSI_TABLE_GLYPHS` retains the predecessor's documented
custom-glyph syntax. Display formats are lossy: cells may be clipped, padded
or sanitized. Embedded tab and line breaks become replacement characters, and
other terminal controls are sanitized by the renderer. A warning accompanies
visual output. For TSV input the converter connects the predecessor directly to stdin and
stdout; when all widths are fixed, it streams rows before EOF. A malformed
late row may follow output already written. Other input formats buffer input
and rendered output. Terminal width selection uses `--terminal-width`, then
`COLUMNS`, then the parent terminal width, with an 80-column fallback. Parent
terminal width detection for buffered input is implemented on Unix.

Visual input requires `--allow-lossy`, because padding is stripped and prior
clipping or replacement cannot be undone. For example:

```sh
table --from ansi --to csv --allow-lossy < displayed-table.txt
```

The reader accepts boxed tables with the predecessor's ASCII or Unicode border
profiles and exact display-cell column boundaries. Unicode input uses the same
pinned Unicode 17 grapheme and width policy as the predecessor renderer. Extra separators, inconsistent widths, missing borders and ambiguous
row separators are errors. A separator after the first row marks a header; its
absence means no header. ANSI input reads basic and bright palette colors,
256-color indices and truecolor, with either semicolon or colon SGR
parameters. Palette values use fixed ANSI/xterm RGB values. Cells with mixed
colors use the first visible color and report the approximation. Other
terminal escape forms are rejected, and ASCII input rejects all escapes.
ANSI output uses truecolor for preserved colors. `--color never` and `--plain`
discard those colors with a warning.

Custom input borders can be specified as 11 comma-separated single, safe,
one-cell Unicode characters (excluding whitespace and comma), in this order: top left, top join, top
right, middle left, middle join, middle right, bottom left, bottom join, bottom
right, horizontal, vertical. For example, `--visual-glyphs '*,*,*,*,*,*,*,*,*,~,!'`.
Horizontal, vertical and junction glyphs must be distinct from one another.
An input cell containing the vertical separator is rejected as ambiguous.

The Nix suite exercises all 64 format pairs on unclipped, unambiguous data,
checks CSV against the independent Rust `csv` crate using control characters and
randomized cells, checks rendered Markdown with the GFM reference parser, and
runs the pinned predecessor's CLI checks for headers, options, colors, glyphs
and fixed-width streaming against the compatibility executable. These checks
are not a claim that visual tables recover clipped or padded source data.

## Tests and benchmarks

### Online converter

The [web app](https://pmarreck.github.io/table/) supports CSV, TSV, Markdown,
ASCII, ANSI, IR, NDJSON/JSONL and HTML in both directions, conservative format detection, header
selection, per-column widths/alignment/clipping, color, decimal separators,
plain layouts and custom input borders. Finite choices use dropdowns.
Copy and Download retain the original output bytes. IR's preview substitutes
the pinned printable-binary glyphs for control characters; copying uses raw IR,
and downloading preserves exact bytes. The preview itself is not an IR encoding.

`nix build .#web` builds all static assets using pinned Elm and WASM toolchains.
`./test` exercises **both Rust and Zig** WASM guests with 106 format and layout
cases plus shared fixtures for JSON Lines and HTML colors. It covers all 64
browser conversion routes, fingerprinting, options, raw clipboard/download
checks, stale-result protection, inert HTML, local-only requests and mobile
layout. Browser tests replace the clipboard with a collecting adapter.
GitHub Actions publishes the checked static artifact to Pages; Mechatron remains
the project's CI. The app has no conversion backend, analytics, external fonts
or saved table history. Browser input is limited to 8 MiB; use the CLI for larger
tables.

The web app uses the **Rust conversion core**, with the pinned renderer linked
as a common pure Zig library. Both candidate modules run the same browser ABI.
`./bm-web` compares them in Chromium using the shared performance engine, with
one-core and 12-core affinity settings and native CLI output verification.

Measured November 7, 2026 on a Threadripper 3990X with Chromium 149.0.7827.55,
Rust 1.97.1 and Zig 0.16.0, seed `20261107`. Each entry below is the median
milliseconds per conversion for **one-core / 12-core affinity**, using 4,096
three-column ASCII data rows. Twelve warmups precede nine batched samples. Timing
includes the WASM ABI, conversion and owned output copy; it excludes fixture
generation, validation, compilation, browser startup and network loading.

| Browser WASM workload | Rust | Zig |
|---|---:|---:|
| CSV → TSV | 1.14 / 1.13 | 1.13 / 1.21 |
| CSV → IR | 1.17 / 1.20 | 1.52 / 1.45 |
| Markdown → CSV | 1.96 / 1.91 | 3.51 / 4.16 |
| ASCII → CSV | 4.01 / 4.14 | 5.65 / 5.81 |
| Autodetect CSV | 3.78 / 3.60 | 4.44 / 4.18 |
| CSV → ANSI | 25.03 / 24.60 | 27.47 / 32.37 |

Rust was faster on most cases and its module is about 408 KiB versus Zig's
1.4 MiB. These measurements support the web selection, rather than a general
language ranking. All 24 cases are **UNBASELINED**; two Zig 12-core cases needed
one retry for noise, and no baseline was accepted. The affinity settings do not
make these converters multithreaded. [Raw samples and run IDs](docs/web-wasm-results.json)
preserve the selected observations. Both builds use portable wasm32/WASI;
SIMD-specific optimization is deferred until profiling establishes a bottleneck.

`./test` is the complete current correctness suite, built through Nix. Every
implementation runs the same 12 CLI integration tests, format-pair checks,
autodetection checks, independent CSV and GFM Markdown oracles, and benchmark
fixture checks. The direct parity corpus compares stdout, stderr and exit status
for 858 cases, including malformed input and randomized quoted/control-character
cells. `--about` is checked separately because ABI/runtime metadata can differ.
Finite tests establish agreement for those cases, not a universal proof. The CI
manifest builds the Linux checks, Linux ARM64 cross target, macOS ARM64 package
and both Windows targets from the exact pushed commit. Native Windows and Linux
ARM64 runtime qualification remains open; Linux x86-64 checks additionally run
the full shared suite under ARM64 emulation. Cross-builds and emulator results are
separate evidence.

`./bm` measures the same eight workloads for all four implementations with
one-core and 12-core affinity settings. It requires every selected executable,
checks complete output before accepting each timing, and records binary hashes.
Use `./bm --implementation rust|zig|roc|luajit` for an explicit subset. The
`TABLE_BENCHMARK_RUST`, `TABLE_BENCHMARK_ZIG`, `TABLE_BENCHMARK_ROC` and
`TABLE_BENCHMARK_LUAJIT` variables can select other optimized executables.
The JSON Lines workloads cover CSV → NDJSON and NDJSON → CSV. The historical
measurements below predate those additions.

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
