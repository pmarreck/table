{ pkgs }:
let
  ghosttyWeb = pkgs.fetchurl {
    url = "https://registry.npmjs.org/ghostty-web/-/ghostty-web-0.4.0.tgz";
    hash = "sha256-kL9HO2x/Q6teUu6Y2CleBPscawe5KOl5VInfHoy4gC4=";
  };
  # Submodule at coder/ghostty-web 9e4e126 (0.4.0).
  license = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/ghostty-org/ghostty/5714ed07a1012573261b7b7e3ed2add9c1504496/LICENSE";
    hash = "sha256-OGIRhz5begL2Y65Net+WKFmZ+RYI+PnzH+z9D0CV5vE=";
  };
  source = pkgs.lib.fileset.toSource {
    root = ./.;
    fileset = pkgs.lib.fileset.unions [ ./generate.mjs ./examples.mjs ./page.html ./readme.css ./terminal.mjs ./controls.mjs ./demo.mjs ];
  };
in ''
  tar xzf ${ghosttyWeb} package/dist package/LICENSE
  cp package/dist/*.js "$out/"
  cp ${../../docs/table.png} "$out/table.png"
  cp ${../../docs/icon.png} "$out/icon.png"
  cp ${source}/{terminal.mjs,controls.mjs,demo.mjs,examples.mjs} "$out/"
  cat style.css ${./dice.css} > "$out/style.css"
  cat ${source}/readme.css ${./dice.css} > "$out/readme.css"
  export PATH="${pkgs.lib.makeBinPath [ pkgs.cmark-gfm pkgs.nodejs ]}:$PATH"
  node ${source}/generate.mjs ${../../README.md} "$out"
  {
    printf '\n===== ghostty-web 0.4.0 =====\n'
    cat package/LICENSE
    printf '\n===== libghostty =====\n'
    cat ${license}
  } >> "$out/LICENSES.txt"
''
