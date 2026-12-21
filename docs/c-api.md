# libtable C API

Convert a byte buffer without launching a command, creating files, or
initializing a runtime. The shared library uses the browser's Rust conversion
core and Zig renderer. It supports all eight table formats.

## Build and link

```sh
nix build .#libtable
nix build .#libtable-check --no-link
```

Use `result/include/table.h` and link your application with `-Lresult/lib
-ltable`. Keep the matching shared library on your application's runtime
search path. The second command compiles and runs the [example](../ffi/example.c)
and an independent [C test](../ffi/check.c) using only the installed header
and library. The flake builds for the current host. Linux x86-64 is the
runtime test target.

### Why the renderer is a static archive

The shared library links a position-independent Zig archive built with
`zig build-lib -static -fllvm -fcompiler-rt`. Keep the compiler runtime
in the archive. On Linux x86-64 the pinned Zig 0.16.0 compiler exits with
SIGSEGV (139) in the single-object build, even when `tiny.zig` contains
only `export fn answer() u32 { return 42; }`.

```sh
zig build-obj tiny.zig -O ReleaseSafe -fPIC -lc -fcompiler-rt -femit-bin=tiny.o
```

Changing only `-fcompiler-rt` to `-fno-compiler-rt` lets both objects
compile, but leaves the renderer dependent on an undefined
`__zig_probe_stack`. The archive supplies that symbol locally in
`libtable.so.1`. When revisiting this choice, check for unresolved relocations
with `ldd -r result/lib/libtable.so.1` on Linux and run `libtable-check`.

## Convert a buffer

```c
#include <stdio.h>
#include "table.h"

int main(void) {
    const char csv[] = "city,count\nBogotá,34\n";
    table_options options = TABLE_OPTIONS(TABLE_JSONL);
    table_result result;
    int status = table_convert_v1(&options, csv, sizeof csv - 1, &result);
    FILE *stream = status ? stderr : stdout;
    if (result.len && fwrite(result.data, 1, result.len, stream) != result.len)
        status = 1;
    table_free_v1(&result);
    return status;
}
```

This writes `{"city":"Bogotá","count":34}` followed by a newline.
The [header](../ffi/table.h) defines the complete version 1 layout and flags.
The version suffix on each function identifies the ABI.

- Initialize the options with `TABLE_OPTIONS(destination)`. The defaults are
  source detection, a header row, automatic alignment and an 80-cell width.
  Set `options.from` explicitly for ambiguous or single-column input.
- Input and output lengths count **bytes**, including embedded zero bytes.
  Pointers may be null only for empty ranges. The input, options, glyphs and
  column overrides must remain readable and unchanged through the call.
- Pass a separate writable result record. A zero return code means success.
  The result contains the detected source, data row count, column count,
  warning bits and output bytes. On failure the bytes hold a UTF-8 diagnostic.
  Never pass these buffers to functions that expect a terminated string.
- Call `table_free_v1(&result)` on both paths. Only the original result owns
  the allocation. Copies of the record borrow the bytes. Other conversions
  leave the allocation intact. Freeing clears the record.
- Use separate result records for concurrent calls. No input pointer is
  retained. Version 1 accepts up to 4,294,967,295 input bytes, 10,000 column
  overrides and 4,096 bytes of custom border glyphs, subject to available
  memory. Limit untrusted inputs and output growth in your application.

## Options

Use bitwise OR to combine flags. Clear `TABLE_HEADER` for headerless CSV,
TSV or JSON Lines arrays. Set `TABLE_ALLOW_LOSSY` to read ASCII or ANSI
boxes. Pass the same eleven comma-separated glyphs as
[`--visual-glyphs`](usage.md) in `glyphs` and `glyphs_len` for custom borders.

For JSON Lines, use `TABLE_ARRAYS` for compact rows or `TABLE_KEYS` to
require headers. `TABLE_EMPTY_TO_NULL` converts empty cells to JSON null.
For visual output, `width` is a display width from 1 to 10,000. Column
indices start at zero. Use `TABLE_INHERIT` for a column's alignment or
overflow policy to keep the global setting.

Check `result.warnings` for `TABLE_COLOR_DISCARDED` and
`TABLE_MIXED_COLOR`. Choose HTML, ANSI or [IR](intermediate-format.md)
to retain supported colors.
