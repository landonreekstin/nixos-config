# ~/nixos-config/installer/base.nix
# Shared module for every installer ISO built from this flake: the generic
# `nixosConfigurations.installer` and each offline `installer-<host>` package
# (see ./offline.nix). Layered on top of nixpkgs' installation-cd-minimal.nix,
# which already provides NetworkManager (`nmtui` for Wi-Fi) and autologin on tty1.
{ pkgs, lib, ... }:

{
  # SSH as root with lando's key, so scripts/deploy-host.sh (nixos-anywhere) can
  # connect the moment the stick boots. Key-only: the console password below must
  # never work over the network.
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };

  # No root password: the console autologins `nixos`, which has passwordless sudo.
  users.users.root.openssh.authorizedKeys.keyFiles = [ ../keys/lando.pub ];

  networking = {
    useDHCP = lib.mkDefault true;
    hostName = lib.mkDefault "nixos-installer";
  };

  documentation.enable = false;

  # On-target bootstrap helper for online installs without LAN access to gaming-pc.
  # Usage: sudo nixos-install-local <hostname> <username>
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "nixos-install-local" ''
      set -euo pipefail
      HOSTNAME="''${1:?Usage: nixos-install-local <hostname> <username>}"
      USERNAME="''${2:?Usage: nixos-install-local <hostname> <username>}"
      REPO="https://github.com/landonreekstin/nixos-config.git"
      echo "Cloning nixos-config from GitHub..."
      git clone "$REPO" /tmp/nixos-config
      cd /tmp/nixos-config
      sudo ./scripts/install-new-host.sh "$HOSTNAME" "$USERNAME"
    '')
  ];

  environment.etc."issue.nixos-installer".text = lib.mkDefault ''

    ╔══════════════════════════════════════════════════════╗
    ║           NixOS Installer — landonreekstin           ║
    ╠══════════════════════════════════════════════════════╣
    ║  OPTION A — Admin machine on same LAN (gaming-pc):   ║
    ║    ./scripts/deploy-host.sh <hostname> <ip>          ║
    ║                                                      ║
    ║  OPTION B — No LAN / off-site install:               ║
    ║    nmtui   (connect to Wi-Fi first, if needed)       ║
    ║    sudo nixos-install-local <hostname> <username>    ║
    ╚══════════════════════════════════════════════════════╝

  '';
}
