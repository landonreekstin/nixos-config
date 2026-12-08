# ~/nixos-config/pkgs/prin-rpg/default.nix
#
# Principia RPG's online server (lando's game, http://192.168.1.76:3000/lando/prin-rpg; its docs/online.md): the pinned
# release (./release.nix) as one Godot pack, the very file the launcher on gaming-pc and blaney-pc runs, fetched from the
# public file drop by its hash at build time (so evaluating, CI's included, needs nothing from our network). The server
# is the whole game run headless as the host (`-- --server`) on nixpkgs' Godot; `godot` is pkgs.unstable.godot_4.
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  godot,
}:

let
  release = import ./release.nix;
in
stdenvNoCC.mkDerivation {
  pname = "prin-rpg";
  inherit (release) version;

  src = fetchurl {
    url = "http://192.168.1.76/public/prin-rpg/prin-rpg-${release.version}.pck";
    hash = release.pck;
  };
  dontUnpack = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall
    makeWrapper ${lib.getExe godot} $out/bin/prin-rpg-server \
      --add-flags "--headless --audio-driver Dummy --main-pack $src -- --server"
    runHook postInstall
  '';

  meta = {
    description = "Principia RPG's online server (headless Godot), release ${release.version}";
    mainProgram = "prin-rpg-server";
    platforms = [ "x86_64-linux" ];
  };
}
