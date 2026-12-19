# ~/nixos-config/modules/nixos/common/system-tweaks.nix
{ config, pkgs, lib, ... }:
{
  security.sudo.extraConfig = ''
    Defaults timestamp_timeout=30
    Defaults env_keep += "SSH_AUTH_SOCK"
  '';

  # Cap the journal. Without a limit it grows to 10% of the filesystem, which had
  # reached 3.9G on gaming-pc; the NAS and mini-server have no more use for years
  # of logs than the desktops do.
  services.journald.extraConfig = ''
    SystemMaxUse=500M
    SystemMaxFileSize=50M
  '';
}
