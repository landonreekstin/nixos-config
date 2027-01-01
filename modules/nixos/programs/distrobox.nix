# ~/nixos-config/modules/nixos/programs/distrobox.nix
{ config, pkgs, lib, ... }:

# distrobox: Arch/Ubuntu/Fedora containers that share $HOME, the display and audio, for
# software that resists Nix packaging (vendor .debs, AUR-only tools, closed installers).
#   distrobox create -n arch -i docker.io/library/archlinux:latest
#   distrobox enter arch          # then pacman/yay as usual
#   distrobox-export --app <app>  # puts its launcher in the host's app menu
# Rootless podman is the backend: nothing runs as root and the containers live in
# ~/.local/share/containers, not in Nix. Normal users already get subuid/subgid ranges
# (isNormalUser → autoSubUidGidRange), which rootless podman needs.
let
  cfg = config.customConfig.programs.distrobox;
in
{
  options.customConfig.programs.distrobox.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "distrobox with rootless podman, for programs that resist Nix packaging.";
  };

  config = lib.mkIf cfg.enable {
    # Shared with other podman users (comfyui); enabling twice is harmless.
    virtualisation.podman.enable = true;
    environment.systemPackages = [ pkgs.distrobox ];
  };
}
