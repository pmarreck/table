{ pkgs, renderer }:
let
  random = renderer.inputs.random;
in pkgs.runCommand "table-example-wasm" { nativeBuildInputs = [ pkgs.zig_0_16 ]; } ''
  export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global" ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local"
  mkdir -p zig src "$out"
  cp ${renderer}/zig/*.zig zig/
  cp ${renderer}/src/example-words.txt src/
  cp ${./examples.zig} examples.zig
  zig fmt --check examples.zig
  zig build-exe -target wasm32-freestanding -O ReleaseSafe -fno-entry -fstrip \
    --export=seed_ptr --export=table_ptr --export=table_len --export=generate \
    --max-memory=4194304 --dep randomz -Mroot=examples.zig \
    --dep fixed --dep fixed_simd -Mrandomz=${random}/src/randomz.zig \
    --dep fixed --dep fixed_vector -Mfixed_simd=${random}/src/fixed_simd_dispatch.zig \
    --dep fixed -Mfixed_vector=${random}/src/fixed_simd.zig \
    -Mfixed=${random}/src/fixed.zig -femit-bin="$out/examples.wasm"
''
