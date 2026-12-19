# ~/nixos-config/modules/nixos/common/default.nix
# This file serves as the import point for common modules to be used in all hosts.
{ ... }: # No specific args needed here usually, they are passed to the individual modules
{
  imports = [
    ./options.nix
    ./bootloader.nix
    ./nix-settings.nix
    ./internationalisation.nix
    ./users-groups.nix
    ./sudo-password.nix
    ./system-tweaks.nix
    ./base-environment.nix
    ./networking.nix
    ./lan-hosts.nix
    ./audio.nix
    ./commands.nix
    ./blaney-commands.nix
    ./lando-commands.nix
    ./auto-update.nix
    ./private.nix
    ./home-manager.nix
  ];
}