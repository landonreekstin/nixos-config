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
        openssh.authorizedKeys.keys = lib.mkIf (cfg.services.ssh.enable) [ # Simpler: if SSH service is on for host, apply these keys for this user
          # Ensure this user is the one these keys are for. If keys are specific to 'lando'
          # you might need: lib.mkIf (cfg.services.ssh.enable && cfg.user.name == "lando")
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILMzC5MBalzHuf4Bzd29KuvfaPSR91s7X+xg1OhZjnnu"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILiUu/xNgEdcsIuaLekWDzty1JGyk2Asy7eqnbriPkmE"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAHx/cuuV/hFddQhYcoTGLWfbxbNfMPBYzkmD5cnriFM"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILYktBy6Y6JHbuCNaRAGI3xD8Zfdf9p+Ya+Z7W5EczjI"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICSrv2XS/TnsS3msswQl7jvaGK6luOoca2HExxT1Hwip"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOIskZoPWjwNZiMshj1N4qsotaRneJH7Noa195EiZj3e"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIP2HwEWfiXzoAxXnMiP9FLZAbOgcdxhTtcWtxYxooNEQ"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEz8NPkwVxknQBd5TQFRoYJoX9wc5mgiN9d+5VXU3J5u"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKwm8mWWENkk2O2h7qHodUCO1679W95JrpteQXOlaevw"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPCWscID0zYKSLJZgAzA/pYBPJwnFJGIzXREnTSTVWDb"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO3w/328KOSHk1qvL9c0ERfTyFrF7f00UwDySQFWZolK"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMuo/Kil4cW/OG+m3FDiUhas8Be5uGzXxTBd3G99zF1x lando@mini-server"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGH+N9tH7l/ExcPnWANHrlGCAbYE9D4ooKPBCDKNFRbv lando@android"
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC290FRi/i3RSBQbHEVOwb2xeyMHYwY41aRCLiEayFK7 lando@pixel6-connectbot"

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
