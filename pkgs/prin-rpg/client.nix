# ~/nixos-config/pkgs/prin-rpg/client.nix
#
# Principia RPG for our own NixOS PCs: the pinned release (./release.nix) as players get it. It's the release's Linux
# pack from the public file drop, run on nixpkgs' release runtime (godot.export-template, not the editor: the server turns
# development builds away). Release runtimes won't take --main-pack, so the runtime is copied in as `principia-rpg` with
# `principia-rpg.pck` beside it, which is where it looks. The account file: ~/.local/share/godot/app_userdata/
# Principia RPG/prin-rpg.cfg (the game's docs/online.md).
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeDesktopItem,
  copyDesktopItems,
  godot,
}:

let
  release = import ./release.nix;
  runtime = godot.export-template;
in
stdenvNoCC.mkDerivation {
  pname = "principia-rpg";
  inherit (release) version;

  src = fetchurl {
    url = "http://192.168.1.76/public/prin-rpg/prin-rpg-${release.version}.pck";
    hash = release.pck;
  };
  dontUnpack = true;
  dontPatchELF = true; # (the runtime's library paths are already set; the pack isn't an ELF)
  dontStrip = true;

  nativeBuildInputs = [ copyDesktopItems ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/libexec/principia-rpg $out/bin
    cp ${runtime}/libexec/godot.linuxbsd.template_release.x86_64 $out/libexec/principia-rpg/principia-rpg
    chmod +x $out/libexec/principia-rpg/principia-rpg
    ln -s $src $out/libexec/principia-rpg/principia-rpg.pck
    ln -s $out/libexec/principia-rpg/principia-rpg $out/bin/principia-rpg
    runHook postInstall
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "principia-rpg";
      desktopName = "Principia RPG";
      comment = "The campus game, on the Prin server (pre-alpha ${release.version})";
      exec = "principia-rpg";
      icon = "applications-games";
      terminal = false;
      categories = [ "Game" "RolePlaying" ];
      keywords = [ "principia" "lando" "blaney" ];
    })
  ];

  meta = {
    description = "Principia RPG (pinned release ${release.version})";
    mainProgram = "principia-rpg";
    platforms = [ "x86_64-linux" ];
  };
}
