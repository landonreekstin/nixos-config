# ~/nixos-config/hosts/optiplex-nas/system.nix
{ config, pkgs, lib, ... }:

{
  customConfig = {
    # Secrets and network values: lando/nixos-private (modules/nixos/common/private.nix).
    private.checkout = "/home/lando/nixos-private";


    user = {
      # This will be created during your installation.
      name = "lando"; # Or whatever user your script creates
      email = "landonreekstin@gmail.com";
      shell.bash.color = "bright-magenta";
      # Password hash from sops (user-password-hash in the private optiplex-nas.yaml),
      # enforced on every activation (mutableUsers = false). The NAS was the last host
      # with an imperative password: it missed the 2026-12-19 rotation, and a lost
      # /etc/shadow locked it out in 2026-09.
      sopsPassword = true;
    };

    system = {
      hostName = "optiplex-nas";
      stateVersion = "25.05"; # Match your flake's version
      timeZone = "America/Chicago";
      locale = "en_US.UTF-8";
    };

  };
}
