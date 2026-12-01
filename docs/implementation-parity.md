# Implementation parity

Rust, Zig, Roc and LuaJIT independently implement the documented conversion
model, intermediate grammar, CSV/TSV, NDJSON/JSONL, Markdown, HTML, visual-table parsing
and source detection. The owner requested the compiled implementations on
2026-11-05 and added LuaJIT on 2026-11-06. No implementation invokes another
converter as its backend. All may invoke the same pinned predecessor renderer
for ASCII/ANSI output. Native helpers shared by Zig and LuaJIT supply OS I/O,
process launch and Unicode properties, not table parsing or conversion.

`./test` builds all four native executables and runs the same twelve CLI
integration tests against each, including streaming before EOF, PTY terminal
width, header flags, failure output and bundled-renderer relocation. Every
implementation also runs the same format-pair, autodetection, external CSV/GFM
oracle and benchmark-fixture checks. A separate corpus compares exit status,
stdout and stderr byte for byte for 1,200 cases across all four. About output is
validated separately because target ABI/runtime metadata legitimately differs.
Finite agreement is evidence for these cases, not a proof over all possible
inputs. Rust is a comparison reference, while the external parsers and fixed
wire vectors provide separate correctness oracles.

The NDJSON/JSONL contract adds 165 independently authored acceptance vectors,
shared with both WASM engines through a hex-safe fixture. Existing cjson and
JavaScript JSON parsers check ordinary values independently; byte-exact fixtures
check arbitrary-precision numeric tokens without floating-point conversion.
The Lua harness mechanically checks that the browser fixture matches its cases.
Keyed objects, compact arrays, coercion options, aliases, malformed input and
Unicode boundaries are covered. See [the format contract](ndjson.md).

The HTML and color contract reuses 31 independently specified fixtures in
the four CLIs and both WASM guests. The fixture checks literal T1 and T2
bytes, projected inherited colors, ANSI palette and truecolor input, safe
HTML output, warning behavior and scoped rejections. See the
[T2 grammar and inheritance rules](intermediate-format.md#t2).

The shared harness runs in LuaJIT. CSV output is read by the separately packaged
`csv` crate (1.4.0); cmark-gfm renders Markdown, and libxml2 extracts its cell
text. Randomized tests use fixed seeds and the same xorshift32 sequence for all
four executables. That sequence differs from the earlier harness, while the
case counts and control-character, quoting and Unicode input classes remain.

The visual-parser optimization expanded the corpus from 496 to 858 cases. It
exhausts all ASCII cell bytes in both visual modes, checks malformed and Unicode
row boundaries, and exercises Unicode fallback after ASCII prefixes of lengths
0, 1, 15–17, 31–33 and 63–65. Shared acceptance also checks all ASCII cell bytes
against expected CSV or required rejection. The new boundary cases exposed a
preexisting Roc/LuaJIT diagnostic mismatch for a lone vertical separator; both
now match Rust and Zig.

The current suite has passed natively on Linux x86-64. Mechatron also runs the
macOS ARM64 package checks. Linux x86-64 checks run all four ARM64 cross-built CLIs under pinned static
QEMU and PRoot, with the same twelve CLI tests, shared acceptance checks and
1,200-case parity corpus. The Rust harness and Lua runner execute as ARM64;
external CSV/GFM oracles remain native. LuaJIT's converter retains its normal
JIT behavior while the test runner uses `-joff`. These are emulated results,
not native ARM64 qualification. See [platform qualification](plan_context/platform-qualification.md).

Native Linux ARM64 packages still require a native builder. Rust also retains
its Windows cross-build outputs. The pinned Roc platform does not supply Windows ARM64 host
artifacts and its x86-64 host lacks required CRT import libraries. Zig and LuaJIT
Windows runtime qualification is also pending. None of those gaps is
silently substituted with a different implementation.

`CANONICAL_IMPL` records the default selection. It remains `rust` until Roc
meets the same wider platform qualification. `./build canonize IMPL` only records
a registered choice; the next successful build updates published commands.
Explicit native executables are `table-rust`, `table-zig`, `table-roc` and
`table-luajit`. Windows publication refuses a non-Rust selection. The native
Nix package includes the interpreter and native library closure for LuaJIT;
its script is not a standalone static binary.

The benchmark matrix and its verified fixtures are shared by all four.
Preliminary Linux measurements using code from `a7c46aa` are in the README;
those measurements cover the earlier 48-case matrix. The current matrix has
64 cases, including both NDJSON directions, and remains unbaselined. Historical
measurements do not establish general language performance or approval of a
performance epoch.
