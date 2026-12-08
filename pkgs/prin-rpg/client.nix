# ~/nixos-config/pkgs/prin-rpg/client.nix
#
# Principia RPG for our own NixOS PCs: the pinned release (./release.nix) as players get it. It's the release's Linux
# pack from the public file drop, run on nixpkgs' release runtime (godot.export-template, not the editor: the server turns
# development builds away). Release runtimes won't take --main-pack, so the runtime is copied in as `principia-rpg-live`
# with `principia-rpg-live.pck` beside it, which is where it looks. Named "Live Server" everywhere (Blaney, 2026-12-08)
# so it's never mistaken for the launchers of the repo's own game (normal and dev). The account file: ~/.local/share/godot/app_userdata/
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
  pname = "principia-rpg-live";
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
    mkdir -p $out/libexec/principia-rpg-live $out/bin
    cp ${runtime}/libexec/godot.linuxbsd.template_release.x86_64 $out/libexec/principia-rpg-live/principia-rpg-live
    chmod +x $out/libexec/principia-rpg-live/principia-rpg-live
    ln -s $src $out/libexec/principia-rpg-live/principia-rpg-live.pck
    ln -s $out/libexec/principia-rpg-live/principia-rpg-live $out/bin/principia-rpg-live
    runHook postInstall
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "principia-rpg-live";
      desktopName = "Principia RPG — Live Server";
      genericName = "Live Server ${release.version}";
      comment = "The released game on lando's online server (v${release.version}), as the friends play it; not the repo's dev build";
      exec = "principia-rpg-live";
      icon = "applications-games";
      terminal = false;
      categories = [ "Game" "RolePlaying" ];
      keywords = [ "principia" "live" "server" "online" "release" ];
    })
  ];

  meta = {
    description = "Principia RPG — Live Server (pinned release ${release.version})";
    mainProgram = "principia-rpg-live";
    platforms = [ "x86_64-linux" ];
  };
}
