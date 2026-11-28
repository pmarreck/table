{ pkgs }:
let
  elm = pkgs.elmPackages.elm;
  home = import ./nix/elm-home.nix {
    inherit pkgs elm;
    projects = [
      { elmJson = ./elm.json; sources = import ./elm-deps.nix; }
      { elmJson = ./review/elm.json; sources = import ./review/elm-deps.nix; }
    ];
    extraSources = [ (import ./nix/test-runner-srcs.nix) ];
  };
in pkgs.stdenvNoCC.mkDerivation {
  name = "table-elm-quality-check";
  src = pkgs.lib.fileset.toSource {
    root = ./.;
    fileset = pkgs.lib.fileset.unions [ ./elm.json ./src ./tests ./review/elm.json ./review/src ];
  };
  nativeBuildInputs = [ elm pkgs.elmPackages.elm-format pkgs.elmPackages.elm-test-rs pkgs.elmPackages.elm-review pkgs.nodejs ];
  buildPhase = home + ''
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    elm-format --validate src tests review/src
    elm-test-rs --offline --compiler "$(command -v elm)"
    elm-review --offline --compiler "$(command -v elm)"
  '';
  installPhase = "touch $out";
}
