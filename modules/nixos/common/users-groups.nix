# ~/nixos-config/modules/nixos/common/users-groups.nix
{ config, pkgs, lib, ... }:
let
  cfg = config.customConfig; # Shortcut
in
{

  config = lib.mkMerge [
    {
      users.users.${cfg.user.name} = {
        isNormalUser = true;
        description = cfg.user.name;
        extraGroups = [ "networkmanager" "wheel" "video" "audio" ]; # Common groups, can be an option
        # The ONLY keys that can log in (services/ssh.nix sets authorizedKeysInHomedir =
        # false, so ~/.ssh/authorized_keys is ignored). One per device, labelled, so a
        # lost or retired device can be revoked by deleting its line. Reviewed in the
        # Dec 2026 security audit against GitHub key titles and sshd login logs.
        openssh.authorizedKeys.keys = lib.mkIf (cfg.services.ssh.enable) [
          # lando's own machines
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOIskZoPWjwNZiMshj1N4qsotaRneJH7Noa195EiZj3e gaming-pc"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICSrv2XS/TnsS3msswQl7jvaGK6luOoca2HExxT1Hwip optiplex-nas"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMuo/Kil4cW/OG+m3FDiUhas8Be5uGzXxTBd3G99zF1x mini-server"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYktBy6Y6JHbuCNaRAGI3xD8Zfdf9p+Ya+Z7W5EczjI asus-laptop (G14)"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILiUu/xNgEdcsIuaLekWDzty1JGyk2Asy7eqnbriPkmE optiplex"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP2HwEWfiXzoAxXnMiP9FLZAbOgcdxhTtcWtxYxooNEQ work-windows-laptop"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC290FRi/i3RSBQbHEVOwb2xeyMHYwY41aRCLiEayFK7 phone-connectbot"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGH+N9tH7l/ExcPnWANHrlGCAbYE9D4ooKPBCDKNFRbv phone-android"
          # Family/friends' machines lando manages (kept by choice, Dec 2026 audit)
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPCWscID0zYKSLJZgAzA/pYBPJwnFJGIzXREnTSTVWDb blaney-pc"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKwm8mWWENkk2O2h7qHodUCO1679W95JrpteQXOlaevw justus-pc"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO3w/328KOSHk1qvL9c0ERfTyFrF7f00UwDySQFWZolK atl-mini-pc"
        ];
        shell = cfg.user.shell.bash.pkg;
        home = cfg.user.home;
      };
    }

    # When sopsPassword is enabled, source the user's password hash from a SOPS secret
    # instead of relying on imperative chpasswd during installation.
    # mutableUsers = false ensures NixOS enforces the declarative password on every activation.
    (lib.mkIf cfg.user.sopsPassword {
      users.mutableUsers = false;
      sops.secrets.user-password-hash = {
        neededForUsers = true;
      };
      users.users.${cfg.user.name}.hashedPasswordFile =
        config.sops.secrets.user-password-hash.path;
    })
  ];
}
