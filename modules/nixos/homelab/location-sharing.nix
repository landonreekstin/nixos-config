# ~/nixos-config/modules/nixos/homelab/location-sharing.nix
#
# Private location sharing between lando's GrapheneOS phone and em's iPhone, with no
# company in the middle (docs/location-sharing.md). Everything reaches mini-server over
# WireGuard only.
#
#   lando: OwnTracks (MQTT mode) ──▶ Mosquitto (this module) ──▶ HA owntracks integration
#   em:    Home Assistant iOS app ──▶ HA (mobile_app) ──▶ person.<viewer>
#
# - HA republishes em's position in OwnTracks format, so she shows up as a friend on
#   lando's OwnTracks map.
# - script.locate_<owner> ("Where's lando?" on em's dashboard) asks lando's phone for a
#   fresh fix right away (OwnTracks remote command reportLocation) and pushes an ntfy alert
#   to lando saying she looked. No approval, and no location in the alert.
#
# The MQTT and OwnTracks integrations themselves are added once in HA's UI (config flows
# can't be set from YAML); see the doc.
{ config, pkgs, lib, private, ... }:

let
  cfg = config.customConfig.homelab.locationSharing;

  ownerTopic = "owntracks/${cfg.owner.user}/${cfg.owner.device}";
  viewerTopic = "owntracks/${cfg.viewer.name}/${cfg.viewer.device}";

  # Runs as hass from HA's shell_command. The topic stays out of the Nix store.
  notifyViewed = pkgs.writeShellScript "location-viewed-notify" ''
    topic=$(cat ${config.sops.secrets.location-ntfy-topic.path} 2>/dev/null)
    [ -n "$topic" ] || { echo "no ntfy topic" >&2; exit 1; }
    exec ${pkgs.curl}/bin/curl -fsS -m 15 \
      -H "Title: Location checked" -H "Tags: round_pushpin" \
      -d ${lib.escapeShellArg "${cfg.viewer.name} checked your location"} \
      "https://ntfy.sh/$topic" >/dev/null
  '';
in
{
  options.customConfig.homelab.locationSharing = with lib; {
    enable = mkEnableOption "private OwnTracks/Home Assistant location sharing (docs/location-sharing.md)";

    mqttPort = mkOption {
      type = types.port;
      default = 1883;
      description = "Port Mosquitto listens on for OwnTracks.";
    };

    owner = {
      user = mkOption {
        type = types.str;
        default = "lando";
        description = "OwnTracks username of the phone that shares on demand (the MQTT topic's user part).";
      };
      device = mkOption {
        type = types.str;
        default = "phone";
        description = "OwnTracks device id set in the owner's app.";
      };
      allowFrom = mkOption {
        type = types.listOf types.str;
        default = [ "10.10.0.3" ];
        description = "Source addresses allowed to reach Mosquitto (the owner's WireGuard peer).";
      };
    };

    viewer = {
      name = mkOption {
        type = types.str;
        default = "em";
        description = "Short name of the person viewing (used in the alert text, and as her OwnTracks tid and topic user).";
      };
      device = mkOption {
        type = types.str;
        default = "iphone";
        description = "Device part of the OwnTracks topic her position is republished on.";
      };
      person = mkOption {
        type = types.str;
        default = "person.em";
        description = "HA person entity whose position is republished to the owner's OwnTracks.";
      };
    };

  };

  config = lib.mkIf cfg.enable {
    sops.secrets = {
      mosquitto-owntracks-owner = {
        sopsFile = private.secret "mini-server";
        restartUnits = [ "mosquitto.service" ];
      };
      mosquitto-homeassistant = {
        sopsFile = private.secret "mini-server";
        restartUnits = [ "mosquitto.service" ];
      };
      # ntfy.sh topic for the "location checked" alert. Its own topic, not the security
      # one, so hass can't post security alerts and the two don't mix on the phone.
      location-ntfy-topic = {
        sopsFile = private.secret "mini-server";
        owner = "hass";
        mode = "0400";
      };
    };

    services.mosquitto = {
      enable = true;
      listeners = [{
        port = cfg.mqttPort;
        users = {
          # The phone reads everyone (so friends show on its map) but writes only its own topics.
          ${cfg.owner.user} = {
            passwordFile = config.sops.secrets.mosquitto-owntracks-owner.path;
            acl = [
              "read owntracks/#"
              "readwrite owntracks/${cfg.owner.user}/#"
            ];
          };
          homeassistant = {
            passwordFile = config.sops.secrets.mosquitto-homeassistant.path;
            acl = [ "readwrite owntracks/#" ];
          };
        };
      }];
    };

    # Only the owner's WireGuard peer gets in; HA connects over loopback.
    networking.firewall.extraCommands = lib.concatMapStrings (src: ''
      iptables -A nixos-fw -p tcp -s ${src} --dport ${toString cfg.mqttPort} -j nixos-fw-accept
    '') cfg.owner.allowFrom;

    services.home-assistant = {
      extraComponents = [ "mqtt" "owntracks" ];
      config = {
        # owntracks.mqtt_topic stays at its default, owntracks/#: HA reads the user from
        # wherever "#" sits, so owntracks/lando/# breaks parsing ("Can't parse topic").
        # The viewer's republished position therefore also shows up as
        # device_tracker.<viewer>_<device>. It is disabled in the entity registry and
        # is not one of person.<viewer>'s trackers.

        shell_command.location_viewed_notify = "${notifyViewed}";

        script."locate_${cfg.owner.user}" = {
          alias = "Where's ${cfg.owner.user}?";
          icon = "mdi:map-marker-radius";
          mode = "single";
          sequence = [
            {
              action = "mqtt.publish";
              data = {
                topic = "${ownerTopic}/cmd";
                payload = builtins.toJSON { _type = "cmd"; action = "reportLocation"; };
              };
            }
            {
              action = "shell_command.location_viewed_notify";
              continue_on_error = true;
            }
          ];
        };

        "automation location_sharing" = [{
          id = "location_sharing_republish_${cfg.viewer.name}";
          alias = "Share ${cfg.viewer.name}'s location with ${cfg.owner.user}'s OwnTracks";
          mode = "queued";
          triggers = [{ trigger = "state"; entity_id = cfg.viewer.person; }];
          conditions = [{
            condition = "template";
            value_template = "{{ state_attr('${cfg.viewer.person}', 'latitude') is number }}";
          }];
          actions = [{
            action = "mqtt.publish";
            data = {
              topic = viewerTopic;
              retain = true;
              payload = ''
                {{ {"_type": "location", "tid": "${cfg.viewer.name}",
                    "lat": state_attr('${cfg.viewer.person}', 'latitude'),
                    "lon": state_attr('${cfg.viewer.person}', 'longitude'),
                    "acc": state_attr('${cfg.viewer.person}', 'gps_accuracy') | int(0),
                    "tst": as_timestamp(states['${cfg.viewer.person}'].last_updated) | int} | to_json }}'';
            };
          }];
        }];
      };
    };
  };
}
