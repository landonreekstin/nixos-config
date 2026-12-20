# ~/nixos-config/hosts/gaming-pc/system.nix
{ config, pkgs, lib, ... }:

{
  customConfig = {
    # Secrets and network values: lando/nixos-private (modules/nixos/common/private.nix).
    private.checkout = "/home/lando/nixos-private";


    user = {
      name = "lando";
      # home = "/home/lando"; # Defaults correctly based on user.name
      email = "landonreekstin@gmail.com";
      shell.bash.color = "blue";
      sopsPassword = true;
    };

    system = {
      hostName = "gaming-pc"; # Actual hostname for this machine
      stateVersion = "24.11"; # DO NOT CHANGE
      timeZone = "America/Chicago";
      locale = "en_US.UTF-8";
      betaTesterHost = true;
    };

    bootloader = {
      quietBoot = false;
      # Boot partition is ~1GB and NVIDIA early-KMS initrds are large (~130MB/gen),
      # but clearing the leftover Arch kernels freed 211MB, so 10 fits comfortably.
      configurationLimit = 10;
      plymouth = {
        enable = true;
        theme = "circuit";
      };
    };

  };

  # Shorter sudo grace period than the 30 minutes set for every host in
  # common/system-tweaks.nix: sudo keeps the last timestamp_timeout it reads.
  security.sudo.extraConfig = lib.mkAfter "Defaults timestamp_timeout=5";
}
