# ~/nixos-config/pkgs/vesktop/default.nix
#
# nixpkgs' Vesktop, bumped past what nixpkgs ships. 1.7.0 added global
# keybinds (1.7.1 fixed the Keybinds page crashing); unstable is on 1.6.9.
# Only version + hashes change: 1.7.x keeps electron 45 and pnpm 12, which the
# nixpkgs derivation checks for in preBuild. Drop this file once nixpkgs
# unstable reaches >= this version.
#
# Bump: set version, then rebuild twice. The first build reports the src hash
# mismatch, the second the pnpmDeps one; paste each "got:" hash in.
#
# 1.7.0 also brought uiohook-napi (the keybind hook), a prebuilt .node that links
# X11 libs the nixpkgs derivation doesn't carry, and ships an arm64 copy that
# autoPatchelf can't satisfy on x86_64.
{ stdenv, vesktop, libX11, libXrandr, libXtst, libXt }:

vesktop.overrideAttrs (finalAttrs: prev: {
  buildInputs = prev.buildInputs ++ [ libX11 libXrandr libXtst libXt ];

  preFixup = (prev.preFixup or "") + ''
    find $out -name 'uiohook-napi-*.node' \
      ! -name 'uiohook-napi-${if stdenv.hostPlatform.isAarch64 then "arm64" else "x64"}.node' -delete
  '';

  version = "1.7.2";

  src = prev.src.override {
    rev = "v${finalAttrs.version}";
    hash = "sha256-BvUcoCNUj+O5Qs3V2V4hvZJI6RwcxfmwmPFNYNQXX4U=";
  };

  pnpmDeps = prev.pnpmDeps.overrideAttrs {
    outputHash = "sha256-sPc/crZsQM2CNmCiwnxWKLDNMk/Vnsaao97NrUnwdow=";
  };
})
