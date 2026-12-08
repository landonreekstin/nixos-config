# ~/nixos-config/modules/nixos/programs/prin-rpg.nix
{ config, pkgs, lib, ... }:

# Principia RPG (lando's campus game, http://192.168.1.76:3000/lando/prin-rpg): the pinned release the online server
# on mini-server runs (pkgs/prin-rpg/release.nix), so lando and Blaney play what the friends play. `principia-rpg-live` and
# a start-menu entry "Principia RPG — Live Server" (named apart from the repo's own game's launchers). Its account
# file is per person, not in this config: put the prin-rpg-<name>.cfg the
# game's `make add-player` writes at ~/.local/share/godot/app_userdata/Principia RPG/prin-rpg.cfg. The game's own
# checkout (`gd`, `make dev`) stays the development build and doesn't play online.
let
  cfg = config.customConfig.programs.prin-rpg;
in
{
  options.customConfig.programs.prin-rpg = with lib; {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Install Principia RPG's pinned release: `principia-rpg-live` and the start-menu entry \"Principia RPG — Live Server\".";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      (pkgs.callPackage ../../../pkgs/prin-rpg/client.nix { godot = pkgs.unstable.godot_4; })
    ];
  };
}
