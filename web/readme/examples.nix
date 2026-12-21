{ pkgs, zigCompiler, renderer, rendererSource }:
let
  random = renderer.inputs.random;
in pkgs.runCommand "table-example-wasm" { nativeBuildInputs = [ zigCompiler ]; } ''
  export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global" ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local"
  mkdir -p zig src "$out"
  cp ${rendererSource}/*.zig zig/
  # Array repetition in the locked random project's test declarations was
  # removed in Zig 0.17. Keep the same seeds and the same generator.
  mkdir random
  cp ${random}/src/*.zig random/
  substituteInPlace random/randomz.zig \
    --replace-fail 'const seed = [_]u8{0x39} ** 32;' 'const seed: [32]u8 = @splat(0x39);' \
    --replace-fail 'var untouched = [_]u8{0xa5} ** 2;' 'var untouched: [2]u8 = @splat(0xa5);' \
    --replace-fail 'var seed = [_]u8{0} ** 32;' 'var seed: [32]u8 = @splat(0);'
  cp ${renderer}/src/example-words.txt src/
  cp ${./examples.zig} examples.zig
  zig fmt --check examples.zig
  zig build-exe -target wasm32-freestanding -O safe -fno-entry -fstrip \
    --export=seed_ptr --export=table_ptr --export=table_len --export=generate \
    --max-memory=4194304 --dep randomz -Mroot=examples.zig \
    --dep fixed --dep fixed_simd -Mrandomz=random/randomz.zig \
    --dep fixed --dep fixed_vector -Mfixed_simd=${random}/src/fixed_simd_dispatch.zig \
    --dep fixed -Mfixed_vector=${random}/src/fixed_simd.zig \
    -Mfixed=${random}/src/fixed.zig -femit-bin="$out/examples.wasm"
''
