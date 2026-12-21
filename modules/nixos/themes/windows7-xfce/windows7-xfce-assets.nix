# ~/nixos-config/modules/nixos/themes/windows7-xfce/windows7-xfce-assets.nix
{ stdenv, lib, gnutar }:

# The two Win7 assets the XFCE theme takes from AeroThemePlasma: the `aero-drop` cursor
# theme and the Start orb. They are kept in ./assets/ instead of fetched, so nothing here
# depends on that repo any more (the KDE aerothemeplasma modules are mothballed).
# gitgud.io also 403s the NAS's Mullvad exit, which made the weekly updater fail gaming-pc
# whenever the old fetch was missing from its store (2026-W52).
#
# Both files are from AeroThemePlasma tag 6.3.4 (GPL-3.0, https://gitgud.io/wackyideas/AeroThemePlasma):
#   assets/aero-drop.tar.gz  misc/cursors/aero-drop.tar.gz, unchanged
#   assets/orb.png           the top 54x54 (normal-state) frame of the 54x162 sprite
#                            plasma/plasmoids/io.gitgud.wackyideas.SevenStart/contents/ui/orbs/orb.png,
#                            trimmed of its transparent padding so the orb fills the
#                            whiskermenu button (`magick orb.png -crop 54x54+0+0 +repage -trim +repage`)
stdenv.mkDerivation {
  pname = "windows7-xfce-assets";
  version = "6.3.4";

  src = ./assets;

  nativeBuildInputs = [ gnutar ];
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/share/icons" "$out/share/windows7-xfce"
    tar -xzf "$src/aero-drop.tar.gz" -C "$out/share/icons"
    install -m 444 "$src/orb.png" "$out/share/windows7-xfce/orb.png"
    runHook postInstall
  '';

  meta = {
    description = "Windows 7 aero-drop cursor + Start orb (from AeroThemePlasma 6.3.4)";
    homepage = "https://gitgud.io/wackyideas/AeroThemePlasma";
    license = lib.licenses.gpl3;
    platforms = lib.platforms.linux;
  };
}
