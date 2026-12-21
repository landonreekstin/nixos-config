# ~/nixos-config/modules/nixos/homelab/radicale.nix
#
# Radicale (CalDAV + CardDAV) on mini-server: lando's private calendars, tasks and contacts,
# replacing the Google ones (docs/self-hosted-apps.md). Reached only over WireGuard, as
# https://cal.lan through nginx (reverse-proxy-mini.nix); Radicale itself listens on
# localhost.
#
# Accounts live in a bcrypt htpasswd file in the private mini-server sops file
# (`radicale-htpasswd`). Besides lando there is one service account, `signal-calendar`
# (homelab/signal-calendar.nix). The rights file below limits it to *writing* into one
# calendar: it cannot list, read or touch any other collection. `hermes-calendar`
# (homelab/hermes-calendar.nix) is the reverse: it may only *read* the calendars listed.
{ config, lib, private, ... }:

let
  cfg = config.customConfig.homelab.radicale;
in
{
  options.customConfig.homelab.radicale = with lib; {
    enable = mkEnableOption "Radicale CalDAV/CardDAV server (https://cal.lan)";

    port = mkOption {
      type = types.port;
      default = 5232;
      description = "Localhost port Radicale listens on (nginx proxies cal.lan to it).";
    };

    owner = mkOption {
      type = types.str;
      default = "lando";
      description = "The Radicale account that owns the calendars.";
    };

    serviceWriters = mkOption {
      type = types.attrsOf types.str;
      default = { };
      example = { signal-calendar = "c2f1…"; };
      description = ''
        Service accounts that may only write (create/update events) into one of the
        owner's calendars: account name → calendar collection id (the last path segment
        of the calendar's URL). They get no other access, not even to list collections.
      '';
    };

    serviceReaders = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = { };
      example = { hermes-calendar = [ "personal" ]; };
      description = ''
        Service accounts that may only read some of the owner's calendars: account name →
        list of calendar collection ids. Radicale itself refuses them any write, and any other
        collection.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets.radicale-htpasswd = {
      sopsFile = private.secret "mini-server";
      owner = "radicale";
      group = "radicale";
      mode = "0400";
      restartUnits = [ "radicale.service" ];
    };

    services.radicale = {
      enable = true;
      settings = {
        server.hosts = [ "127.0.0.1:${toString cfg.port}" ];
        auth = {
          type = "htpasswd";
          htpasswd_filename = config.sops.secrets.radicale-htpasswd.path;
          htpasswd_encryption = "bcrypt";
        };
        storage.filesystem_folder = "/var/lib/radicale/collections";
      };

      # First matching section wins. Nix writes the sections sorted by name, hence the numbers.
      # R/W = principal and plain collections, r/w = calendars and address books.
      rights =
        lib.concatMapAttrs
          (user: calendar: {
            "10-${user}-write-one-calendar" = {
              inherit user;
              collection = "${cfg.owner}/${calendar}";
              permissions = "w";
            };
            "11-${user}-nothing-else" = {
              inherit user;
              collection = ".*";
              permissions = "";
            };
          })
          cfg.serviceWriters
        // lib.concatMapAttrs
          (user: calendars:
            lib.listToAttrs (map
              (calendar: lib.nameValuePair "20-${user}-read-${calendar}" {
                inherit user;
                collection = "${cfg.owner}/${calendar}";
                permissions = "r";
              })
              calendars)
            // {
              "21-${user}-nothing-else" = {
                inherit user;
                collection = ".*";
                permissions = "";
              };
            })
          cfg.serviceReaders
        // {
          "50-root" = {
            user = ".+";
            collection = "";
            permissions = "R";
          };
          "51-principal" = {
            user = ".+";
            collection = "{user}";
            permissions = "RW";
          };
          "52-calendars" = {
            user = ".+";
            collection = "{user}/[^/]+";
            permissions = "rw";
          };
        };
    };
  };
}
