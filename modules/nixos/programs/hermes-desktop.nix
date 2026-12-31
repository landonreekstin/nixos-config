# ~/nixos-config/modules/nixos/programs/hermes-desktop.nix
{ config, pkgs, lib, inputs, ... }:

# Hermes Desktop, upstream's Electron app (inputs.hermes-agent), as a client of the Hermes
# gateway on mini-server (homelab/hermes.nix, docs/hermes.md). Only the package: upstream's
# Home Manager module would also manage a local HERMES_HOME and gateway, and this host
# runs no Hermes of its own. The remote connection (https://hermes.lan plus its session
# token) is the app's own state, so it is added once in Settings → Machines.
let
  cfg = config.customConfig.programs.hermesDesktop;
in
{
  options.customConfig.programs.hermesDesktop.enable =
    lib.mkEnableOption "Hermes Desktop, connected to the Hermes gateway on mini-server";

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      inputs.hermes-agent.packages.${pkgs.stdenv.hostPlatform.system}.desktop
    ];
  };
}
