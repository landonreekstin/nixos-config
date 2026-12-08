# ~/nixos-config/modules/nixos/homelab/prin-rpg.nix
#
# Principia RPG's online server (lando's game; its docs/online.md): the pre-alpha for a few friends, the start of the
# real live server. One headless Godot process is the host: Campus Security, the clock (which stops while nobody's on),
# everyone's save, what they earn, and the reports players send from the Esc menu.
#
# It runs a pinned release, never a checkout: `version` and `rev` name a tag (v<version>) the game's `make release`
# pushed, fetched from Forgejo's own copy of the repo on this host, so no token is needed. Players run the Windows
# build of the same tag (http://192.168.1.76/public/prin-rpg/), and the server lets in only its own version.
# A new release: pkgs/prin-rpg/release.nix (shared with the launcher on gaming-pc and blaney-pc), then rebuild.
#
# Players reach it at 192.168.1.76:24565 (UDP) over WireGuard: optiplex-fw redirects that alias's port to this host
# (docs/networking.md "Principia RPG"). Accounts: `prin-rpg-admin add <name> --ip 10.10.0.x --dir /var/lib/prin-rpg`
# (or the game's `make add-player` from gaming-pc). Its folder is group prin-rpg, which lando is in, so the game's
# `make reports` can take the reports over ssh.
{ config, lib, pkgs, ... }:

let
  cfg = config.customConfig.homelab.prinRpg;
  release = import ../../../pkgs/prin-rpg/release.nix;
  dir = "/var/lib/prin-rpg";
  src = builtins.fetchGit {
    url = "file://${cfg.repo}";
    ref = "refs/tags/v${cfg.version}";
    inherit (cfg) rev;
  };
  pkg = pkgs.callPackage ../../../pkgs/prin-rpg {
    inherit src;
    inherit (cfg) version;
    godot = pkgs.unstable.godot_4;
  };
in
{
  options.customConfig.homelab.prinRpg = with lib; {
    enable = mkEnableOption "Principia RPG's online server";
    version = mkOption {
      type = types.str;
      default = release.version;
      description = "The release to run: the tag v<version>, as project.godot's config/version (pkgs/prin-rpg/release.nix).";
    };
    rev = mkOption {
      type = types.str;
      default = release.rev;
      description = "The commit the tag v<version> points at (pkgs/prin-rpg/release.nix).";
    };
    repo = mkOption {
      type = types.str;
      default = "/var/lib/forgejo/repositories/lando/prin-rpg.git";
      description = "Forgejo's bare copy of the game's repo on this host.";
    };
    port = mkOption {
      type = types.port;
      default = 24565;
      description = "UDP port the game listens on (Net.PORT in the game).";
    };
  };

  config = lib.mkIf cfg.enable {
    users.groups.prin-rpg = { };
    users.users.prin-rpg = {
      isSystemUser = true;
      group = "prin-rpg";
      home = dir;
    };
    users.users.${config.customConfig.user.name}.extraGroups = [ "prin-rpg" ];

    # root reads Forgejo's repo at evaluation (builtins.fetchGit); git refuses a repo another user owns without this
    programs.git = {
      enable = true;
      config.safe.directory = [ cfg.repo ];
    };

    environment.systemPackages = [ pkg ]; # prin-rpg-admin

    systemd.services.prin-rpg = {
      description = "Principia RPG online server";
      after = [ "network.target" ];
      wantedBy = [ "multi-user.target" ];
      environment = {
        HOME = dir;
        XDG_DATA_HOME = "${dir}/.local/share";
        XDG_CONFIG_HOME = "${dir}/.config";
        XDG_CACHE_HOME = "${dir}/.cache";
      };
      serviceConfig = {
        Type = "simple";
        ExecStart = "${pkg}/bin/prin-rpg-server --server-dir=${dir} --port=${toString cfg.port}";
        User = "prin-rpg";
        Group = "prin-rpg";
        StateDirectory = "prin-rpg";
        StateDirectoryMode = "0770";
        UMask = "0007"; # (the group, lando, can file and move the reports)
        WorkingDirectory = dir;
        Restart = "on-failure";
        RestartSec = 10;
        SyslogIdentifier = "prin-rpg";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        NoNewPrivileges = true;
        MemoryMax = "8G"; # the whole campus, headless: about 4 GB
      };
    };
  };
}
