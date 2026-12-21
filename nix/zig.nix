{ pkgs }:
let
  version = "0.17.1";
  host = {
    x86_64-linux = "x86_64-linux";
    aarch64-linux = "aarch64-linux";
    aarch64-darwin = "aarch64-macos";
  }.${pkgs.stdenv.buildPlatform.system};
  # Official binary archives from https://ziglang.org/download/index.json.
  hashes = {
    x86_64-linux = "sha256-NYGGPjy8/Q/ODvxoLOfp6T2pZmipd3kdNWom0qfpsXo=";
    aarch64-linux = "sha256-oVRtVkbrGEQ3kY1mNcprdioOiJ6sCc73IO56HtP+d5U=";
    aarch64-macos = "sha256-dfG8eh6YUvF+yaDBiV92fE7FbUa8ioNJIO7OHQNZ3Y0=";
  };
in pkgs.stdenvNoCC.mkDerivation {
  pname = "table-zig-compiler";
  inherit version;
  src = pkgs.fetchurl {
    url = "https://ziglang.org/download/${version}/zig-${host}-${version}.tar.xz";
    hash = hashes.${host};
  };
  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;
  installPhase = ''
    mkdir -p "$out/bin" "$out/lib"
    cp zig "$out/bin/"
    cp -r lib "$out/lib/zig"
    cp LICENSE "$out/"
    test "$("$out/bin/zig" version)" = "${version}"
  '';
  meta = { mainProgram = "zig"; license = pkgs.lib.licenses.mit; };
}
