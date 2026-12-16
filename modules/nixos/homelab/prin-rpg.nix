# ~/nixos-config/modules/nixos/homelab/prin-rpg.nix
#
# Principia RPG's online server (lando's game; its docs/online.md): the pre-alpha for a few friends, the start of the
# real live server. One headless Godot process is the host: Campus Security, the clock (which stops while nobody's on),
# everyone's save, what they earn, and the reports players send from the Esc menu.
#
# It runs a pinned release, never a checkout: pkgs/prin-rpg/release.nix names the release the game's `make release`
# made, whose pack (on http://192.168.1.76/public/prin-rpg/) is fetched by its hash: the very file gaming-pc's and
# blaney-pc's launcher runs, and players run the Windows build of the same tag. The server lets in only its own version.
# A new release: pkgs/prin-rpg/release.nix, then rebuild this host, gaming-pc and blaney-pc.
#
# Players reach it at 192.168.1.76:24565 (UDP) over WireGuard: optiplex-fw redirects that alias's port to this host
# (docs/networking.md "Principia RPG"). Accounts: the game's `make add-player` from gaming-pc
# (its tools/server_admin.py, run here over ssh). Its folder is group prin-rpg, which lando is in, so the game's
# `make reports` can take the reports over ssh.
#
# It does not start at boot: start and stop it from the game-control dashboard (http://192.168.1.76:8080, its
# "Principia RPG" tile; game-control.nix). No idle watchdog: nothing outside the game can count its players yet.
# `autoStart = true` brings back starting at boot.
{ config, lib, pkgs, ... }:

let
  cfg = config.customConfig.homelab.prinRpg;
  dir = "/var/lib/prin-rpg";
  pkg = pkgs.callPackage ../../../pkgs/prin-rpg { godot = pkgs.unstable.godot_4; };
in
{
  options.customConfig.homelab.prinRpg = with lib; {
    enable = mkEnableOption "Principia RPG's online server";
    port = mkOption {
      type = types.port;
      default = 24565;
      description = "UDP port the game listens on (Net.PORT in the game).";
    };
    autoStart = mkOption {
      type = types.bool;
      default = false;
      description = "Start at boot, instead of only from the game-control dashboard.";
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

    # Players reach it through optiplex-fw (pf decides who); this opens it on the host firewall.
    networking.firewall.allowedUDPPorts = [ cfg.port ];

    systemd.services.prin-rpg = {
      description = "Principia RPG online server";
      after = [ "network.target" ];
      wantedBy = lib.optional cfg.autoStart "multi-user.target";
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
