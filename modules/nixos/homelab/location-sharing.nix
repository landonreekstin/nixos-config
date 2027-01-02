# ~/nixos-config/modules/nixos/homelab/location-sharing.nix
#
# Private location sharing between lando's GrapheneOS phone and em's iPhone, with no
# company in the middle (docs/location-sharing.md). Everything reaches mini-server over
# WireGuard only.
#
#   lando: OwnTracks (MQTT mode) ──▶ Mosquitto (this module) ──▶ HA owntracks integration
#   em:    Home Assistant iOS app ──▶ HA (mobile_app) ──▶ person.em (her location stays in HA)
#
# - script.locate_<owner> ("Where's lando?" on em's dashboard) asks lando's phone for a
#   fresh fix right away (OwnTracks remote command reportLocation) and pushes an ntfy alert
#   to lando saying she looked. No approval, and no location in the alert.
#
# - script.<owner>_home_check answers "is he home?" for automations: it asks the phone for a
#   fresh fix only when one is needed, silently (no ntfy, and em's card is not touched).
#
# The MQTT and OwnTracks integrations themselves are added once in HA's UI (config flows
# can't be set from YAML); see the doc.
{ config, pkgs, lib, private, ... }:

let
  cfg = config.customConfig.homelab.locationSharing;

  ownerTopic = "owntracks/${cfg.owner.user}/${cfg.owner.device}";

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

    viewer.name = mkOption {
      type = types.str;
      default = "em";
      description = "Short name of the person viewing, used in the alert text.";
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
          # The phone may only use its own topics.
          ${cfg.owner.user} = {
            passwordFile = config.sops.secrets.mosquitto-owntracks-owner.path;
            acl = [ "readwrite owntracks/${cfg.owner.user}/#" ];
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

        shell_command.location_viewed_notify = "${notifyViewed}";

        # The script only fires an event. mqtt.publish and shell_command are admin-only
        # actions, and a script runs as whoever pressed the button (em is not an admin:
        # "Unauthorized"). The automation has no user attached, so it may run them.
        #
        # For the viewer's feedback card, the script then waits for the phone's answer
        # (an OwnTracks location with t = "r", the reply to reportLocation) and records
        # the outcome in input_text.locate_<owner>_status: asking → ok | no_answer (→ late, when the phone answers after all).
        # Waiting and setting a helper are not admin-only. The tst check skips the
        # retained previous reply that a fresh subscription is handed straight away.
        input_text."locate_${cfg.owner.user}_status" = {
          name = "Where's ${cfg.owner.user}? status";
          max = 16;
          initial = "idle";
        };

        script."locate_${cfg.owner.user}" = {
          alias = "Where's ${cfg.owner.user}?";
          icon = "mdi:map-marker-radius";
          mode = "single";
          max_exceeded = "silent";
          sequence = [
            {
              action = "input_text.set_value";
              target.entity_id = "input_text.locate_${cfg.owner.user}_status";
              data.value = "asking";
            }
            { event = "locate_${cfg.owner.user}_requested"; }
            {
              wait_for_trigger = [{
                trigger = "mqtt";
                topic = ownerTopic;
                value_template = "{{ 'fresh' if value_json.t is defined and value_json.t == 'r' and (value_json.tst | int(0)) > (now().timestamp() | int) - 60 else 'old' }}";
                payload = "fresh";
              }];
              timeout = "00:00:45";
              continue_on_timeout = true;
            }
            {
              action = "input_text.set_value";
              target.entity_id = "input_text.locate_${cfg.owner.user}_status";
              data.value = "{{ 'no_answer' if wait.trigger is none else 'ok' }}";
            }
          ];
        };

        # Returns { home = bool; }. Call it with response_variable. A position from the last
        # 5 minutes is used as is. No answer in 30 s (phone offline or asleep) falls back to
        # the last known position, and an unknown position counts as home, so a broken
        # tracker never costs lando his lights. QoS 0: a late answer is useless here, so
        # don't queue it on the broker. The caller must be an automation (mqtt.publish is
        # admin-only).
        script."${cfg.owner.user}_home_check" = {
          alias = "Is ${cfg.owner.user} home?";
          icon = "mdi:home-search";
          mode = "parallel";
          sequence = [
            {
              "if" = "{{ states.person.${cfg.owner.user} is none or (now() - states.person.${cfg.owner.user}.last_updated).total_seconds() > 300 }}";
              "then" = [
                {
                  action = "mqtt.publish";
                  data = {
                    topic = "${ownerTopic}/cmd";
                    payload = builtins.toJSON { _type = "cmd"; action = "reportLocation"; };
                  };
                }
                {
                  wait_for_trigger = [{
                    trigger = "mqtt";
                    topic = ownerTopic;
                    value_template = "{{ 'fresh' if value_json.tst is defined and (value_json.tst | int(0)) > (now().timestamp() | int) - 60 else 'old' }}";
                    payload = "fresh";
                  }];
                  timeout = "00:00:30";
                  continue_on_timeout = true;
                }
                # Let the OwnTracks integration process the same message.
                { delay = "00:00:02"; }
              ];
            }
            { variables.result.home = "{{ not is_state('person.${cfg.owner.user}', 'not_home') }}"; }
            { stop = "checked"; response_variable = "result"; }
          ];
        };

        "automation location_sharing" = [{
          id = "location_sharing_locate_${cfg.owner.user}";
          alias = "Ask ${cfg.owner.user}'s phone for a fresh location and tell him";
          mode = "single";
          max_exceeded = "silent";
          triggers = [{ trigger = "event"; event_type = "locate_${cfg.owner.user}_requested"; }];
          actions = [
            # The alert goes first and doesn't depend on the phone: it goes to ntfy.sh over
            # the internet, so it arrives even while the phone's VPN is off.
            {
              action = "shell_command.location_viewed_notify";
              continue_on_error = true;
            }
            # QoS 1: OwnTracks keeps a persistent MQTT session, so if the phone is offline
            # (VPN off, no signal) Mosquitto holds the request and delivers it when the
            # phone reconnects. The map then updates by itself.
            {
              action = "mqtt.publish";
              data = {
                topic = "${ownerTopic}/cmd";
                qos = 1;
                payload = builtins.toJSON { _type = "cmd"; action = "reportLocation"; };
              };
            }
          ];
        }
        # The script gives up after 45 s ("no_answer"), but the QoS 1 request is still
        # waiting on the broker. When the phone comes back and answers, switch em's card
        # to "late": found, and his phone was offline until then.
        {
          id = "location_sharing_locate_${cfg.owner.user}_late_answer";
          alias = "Mark a late answer from ${cfg.owner.user}'s phone";
          mode = "single";
          max_exceeded = "silent";
          triggers = [{
            trigger = "mqtt";
            topic = ownerTopic;
            value_template = "{{ 'fresh' if value_json.t is defined and value_json.t == 'r' and (value_json.tst | int(0)) > (now().timestamp() | int) - 300 else 'old' }}";
            payload = "fresh";
          }];
          conditions = [{
            condition = "state";
            entity_id = "input_text.locate_${cfg.owner.user}_status";
            state = "no_answer";
          }];
          actions = [{
            action = "input_text.set_value";
            target.entity_id = "input_text.locate_${cfg.owner.user}_status";
            data.value = "late";
          }];
        }];
      };
    };
  };
}
