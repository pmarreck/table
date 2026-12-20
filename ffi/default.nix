{ pkgs, rustPlatform, renderer, unicodeSource, buildInfo }:
let
  suffix = pkgs.stdenv.hostPlatform.extensions.sharedLibrary;
  darwin = pkgs.stdenv.hostPlatform.isDarwin;
  library = rustPlatform.buildRustPackage {
    pname = "libtable"; version = "1";
    src = pkgs.lib.fileset.toSource {
      root = ../.;
      fileset = pkgs.lib.fileset.unions [
        ../Cargo.toml ../Cargo.lock ../src ../wasm-renderer.zig ../wasm/protocol.zig
        ../wasm/rust/Cargo.toml ../wasm/rust/Cargo.lock ../wasm/rust/src
      ];
    };
    cargoRoot = "wasm/rust";
    cargoLock.lockFile = ../wasm/rust/Cargo.lock;
    nativeBuildInputs = [ pkgs.zig_0_16 pkgs.rustfmt ];
    buildPhase = ''
      mkdir -p "$out/lib"
      rustfmt --edition 2021 --check wasm/rust/src/lib.rs
      cp -r ${renderer}/zig web-renderer
      (
        export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global" ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local"
        unset NIX_CFLAGS_COMPILE NIX_LDFLAGS
        zig build-lib wasm-renderer.zig -static -O ReleaseSafe -fPIC -lc -fllvm -fcompiler-rt \
          -I${unicodeSource} -femit-bin=librenderer.a
      )
      export CARGO_PROFILE_RELEASE_PANIC=unwind
      cargo rustc --manifest-path wasm/rust/Cargo.toml --frozen --offline --release --lib -- \
        -C link-arg="$PWD/librenderer.a" \
        ${if darwin then ''-C link-arg="-Wl,-install_name,$out/lib/libtable.dylib"'' else "-C link-arg=-Wl,-soname,libtable.so.1"}
    '';
    # An independent, installed-header-only C consumer runs in checks.ffi.
    doCheck = false;
    installPhase = ''
      mkdir -p "$out/include" "$out/share/table" "$out/share/licenses/libtable"
      cp ${./table.h} "$out/include/table.h"
      cp ${buildInfo} "$out/share/table/BUILD-INFO.json"
      cp ${../LICENSE} "$out/share/licenses/libtable/LICENSE"
      cp ${renderer}/LICENSE "$out/share/licenses/libtable/renderer"
      cp ${unicodeSource}/LICENSE.md "$out/share/licenses/libtable/utf8proc"
      cp wasm/rust/target/release/libtable_web_rust${suffix} "$out/lib/libtable${suffix}${pkgs.lib.optionalString (!darwin) ".1"}"
      ${pkgs.lib.optionalString (!darwin) ''ln -s libtable.so.1 "$out/lib/libtable.so"''}
    '';
  };
  check = pkgs.runCommand "libtable-c-consumer" { nativeBuildInputs = [ pkgs.stdenv.cc ]; } ''
    flags=(-std=c11 -pedantic -Wall -Wextra -Werror -I${library}/include -L${library}/lib)
    "$CC" "''${flags[@]}" ${./example.c} -ltable -o example
    "$CC" "''${flags[@]}" ${./check.c} -ltable -o check
    mkdir -p "$out"
    ./example > "$out/result"
    printf '{"city":"Bogotá","count":34}\n' | cmp - "$out/result"
    ./check
  '';
in { inherit library check; }
