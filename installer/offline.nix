# ~/nixos-config/installer/offline.nix
# Turns the base installer ISO into an offline installer for ONE host: the host's whole
# system closure and its disko script are baked into the ISO's /nix/store, and a guided
# installer (./install-host.sh) starts by itself on tty1. Needs no network and no
# admin machine: boot, pick the disk, type ERASE, choose a password, restart.
#
# Built per host by flake.nix as packages.x86_64-linux."installer-<host>":
#   NIXPKGS_ALLOW_UNFREE=1 nix build --impure .#installer-<host>
# See docs/installation.md.
{ host, targetSystem, hwConfig }:
{ pkgs, lib, ... }:

let
  tcfg = targetSystem.config;
  toplevel = tcfg.system.build.toplevel;
  diskoScript = tcfg.system.build.diskoScript;
  userName = tcfg.customConfig.user.name;

  # The guided installer picks ONE drive; multi-disk layouts (the NAS) need deploy-host.sh.
  disks = lib.attrValues tcfg.disko.devices.disk;
  configuredDisk =
    if lib.length disks == 1 then (lib.head disks).device
    else throw "installer-${host}: the offline installer only handles single-disk hosts (this one has ${toString (lib.length disks)}); use scripts/deploy-host.sh.";

  # Offline installs can't carry a sops host's secrets (they're encrypted to a host key
  # that doesn't exist yet), so only hosts that set the password with chpasswd qualify.
  sopsHost = tcfg.customConfig.user.sopsPassword;

  # A substituted script, not writeShellApplication: reading a generated file into
  # `text` would be import-from-derivation and build the whole target system at eval.
  installer = pkgs.replaceVarsWith {
    name = "install-${host}";
    src = ./install-host.sh;
    dir = "bin";
    isExecutable = true;
    replacements = {
      inherit host toplevel diskoScript;
      # Its own store path, so it is in the ISO's closure (a path into the flake source
      # was substituted as text without its source being shipped).
      hwConfig = pkgs.writeText "${host}-hardware-configuration.nix" (builtins.readFile hwConfig);
      inherit (pkgs) runtimeShell;
      path = lib.makeBinPath (with pkgs; [ util-linux gawk gnugrep gnused coreutils findutils diffutils ]);
      user = userName;
      inherit configuredDisk;
      setPassword = if sopsHost then "false" else "true";
    };
  };
in
{
  assertions = [{
    assertion = !sopsHost;
    message = "installer-${host}: hosts with sopsPassword = true can't be installed offline (their secrets need the new host key); use scripts/deploy-host.sh.";
  }];

  networking.hostName = "${host}-installer";

  isoImage = {
    storeContents = [ toplevel diskoScript ];
    # zstd builds the squashfs far faster than the default xz, for a slightly larger image.
    squashfsCompression = "zstd -Xcompression-level 6";
    volumeID = lib.toUpper (lib.substring 0 32 "${host}-install");
    appendToMenuLabel = " — install ${host}";
  };
  image.baseName = lib.mkForce "${host}-installer";

  environment.systemPackages = [ installer ];

  # The live ISO autologins `nixos` on tty1; start the guided installer there, once.
  # Other ttys (Alt+F2…) stay plain shells for debugging.
  environment.loginShellInit = ''
    if [ "$(tty)" = /dev/tty1 ] && [ -z "''${NIXOS_INSTALLER_STARTED:-}" ]; then
      export NIXOS_INSTALLER_STARTED=1
      install-${host} || true
    fi
  '';

  environment.etc."issue.nixos-installer".text = ''

    Offline installer for ${host}. It starts by itself on the first screen.
    To run it again: install-${host}

  '';
}
