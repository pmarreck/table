{ pkgs, packages, profilingTool, luaTools, csvOracle, markdownCells }:
let
  wine = pkgs.wine64Packages.minimal;
  sources = pkgs.lib.fileset.toSource {
    root = ../.;
    fileset = pkgs.lib.fileset.unions [
      ../scripts/harness.lua ../scripts/benchmark.lua ../profiling.json
      ../tests/shared.lua ../tests/parity.lua ../tests/ndjson.lua ../tests/html-color.lua
      ../tests/ndjson-vectors.json ../tests/html-color-vectors.json
    ];
  };
in pkgs.runCommand "table-windows-amd64-parity" {
  nativeBuildInputs = [ pkgs.file pkgs.cmark-gfm luaTools ];
  TABLE_PROFILING_SRC = "${profilingTool}/share/performance-profile/src";
  TABLE_SHA256 = "${pkgs.coreutils}/bin/sha256sum";
  TABLE_TEST_SHELL = pkgs.runtimeShell;
} ''
  # Wine starts helper processes on first use. Keep their setup diagnostics
  # separate from the CLI stderr compared by the parity runner.
  export HOME="$TMPDIR/home" WINEPREFIX="$TMPDIR/wine" XDG_RUNTIME_DIR="$TMPDIR/xdg"
  export WINEDEBUG=-all WINEDLLOVERRIDES='mscoree,mshtml='
  unset DISPLAY WAYLAND_DISPLAY DBUS_SESSION_BUS_ADDRESS
  mkdir -m 700 "$HOME" "$XDG_RUNTIME_DIR"
  wine=${wine}/bin/wine
  "$wine" --version
  "$wine" cmd.exe /c echo WINE-CONTROL > control.out
  grep -F WINE-CONTROL control.out

  ln -s ${sources}/tests tests
  ln -s ${sources}/scripts scripts
  ln -s ${sources}/profiling.json profiling.json
  adapter() {
    local name=$1 exe=$2
    file -Lb "$exe" | grep -E 'PE32\+.*x86-64'
    printf '#!%s\nexport WINEPREFIX=%q WINEDEBUG=-all WINEDLLOVERRIDES=%q HOME=%q XDG_RUNTIME_DIR=%q\nexec %q %q "$@"\n' \
      "$BASH" "$WINEPREFIX" "$WINEDLLOVERRIDES" "$HOME" "$XDG_RUNTIME_DIR" "$wine" "$exe" > "$name.sh"
    install -m755 "$name.sh" "$name"
  }
  adapter rust ${packages.windows-amd64-cross}/bin/table.exe
  adapter zig ${packages.windows-amd64-zig-cross}/bin/table-zig.exe
  adapter luajit-cli ${packages.windows-amd64-luajit-cross}/bin/table-luajit.exe
  adapter renderer ${packages.windows-amd64-cross}/libexec/tsv-to-ansi-table.exe

  # Prove the parent libexec is selected even when the original renderer
  # remains accessible in the Nix store on Wine's Z: drive.
  mkdir -p relocated/{bin,libexec}
  cp ${packages.windows-amd64-zig-cross}/bin/table-zig.exe relocated/bin/
  printf 'invalid executable' > relocated/libexec/tsv-to-ansi-table.exe
  printf 'a,b\n1,2\n' > input.csv
  if "$wine" "$PWD/relocated/bin/table-zig.exe" --from csv --to ansi < input.csv > stdout 2> stderr; then
    echo 'Zig failed to use the bundled renderer' >&2
    exit 1
  fi
  test ! -s stdout
  grep -F 'cannot start renderer' stderr

  for implementation in rust zig luajit-cli; do
    "./$implementation" --about | grep -F 'PF=mswin-amd64'
    luajit tests/shared.lua "$PWD/$implementation" "$PWD/renderer" \
      ${csvOracle}/bin/table-csv-oracle ${markdownCells}/bin/table-markdown-cells
  done

  # Roc lacks a Windows host with the required CRT support. These are
  # pairwise diagnostics, separate from the mandatory four-way Linux runs.
  for implementation in zig luajit-cli; do
    echo "Windows x86-64 under Wine: Rust vs $implementation"
    luajit tests/parity.lua --pair "$PWD/rust" "$PWD/$implementation"
  done
  touch "$out"
''
