# ~/nixos-config/modules/nixos/homelab/mullvad.nix
{ config, lib, pkgs, ... }:

let
  cfg = config.customConfig.homelab.mullvad;
  mullvad = config.services.mullvad-vpn.package;

  # Alerts go through security-notify (services/security-monitor.nix). Each problem
  # alerts once when it starts and once when it clears; state lives in /run so a
  # reboot starts clean. TEST_STATUS, TEST_LOCKDOWN, TEST_TUN and TEST_SS (a file of
  # `ss -Htunp` output) stand in for the live values, so every alert can be exercised
  # without disconnecting the VPN under running torrents (docs/security.md).
  leakCheck = pkgs.writeShellScript "mullvad-leak-check" ''
    set -u
    export PATH=${lib.makeBinPath [ mullvad pkgs.coreutils pkgs.iproute2 pkgs.gawk ]}
    notify=${config.customConfig.services.securityMonitor.notifyCommand}
    d=/run/mullvad-leak-check
    mkdir -p "$d"

    problem() { # key prio title body: alert once, when the problem starts
      [ -e "$d/$1" ] && return 0
      "$notify" "$2" "$3" "$4"
      echo "$3" > "$d/$1"
    }
    resolved() { # key body
      [ -e "$d/$1" ] || return 0
      "$notify" default "Resolved: $(cat "$d/$1")" "$2"
      rm -f "$d/$1"
    }

    status=''${TEST_STATUS:-$(timeout 20 mullvad status 2>&1 | head -1)}
    lockdown=''${TEST_LOCKDOWN:-$(timeout 20 mullvad lockdown-mode get 2>&1)}

    # Not connected: alert on the second check in a row (rebuilds restart the daemon,
    # which passes through Connecting for a few seconds).
    if [ "$status" = Connected ]; then
      rm -f "$d/strikes"
      resolved status "Mullvad is connected again."
    else
      strikes=$(( $(cat "$d/strikes" 2>/dev/null || echo 0) + 1 ))
      echo "$strikes" > "$d/strikes"
      if [ "$strikes" -ge 2 ]; then
        problem status high "VPN not connected" "Mullvad has been '$status' for 5+ minutes. With lockdown on, traffic is blocked rather than leaking, but the NAS has no internet (DNS, downloads). If Blocked: mullvad relay update && mullvad reconnect"
      fi
    fi

    # Only a definite "off" alerts: when the daemon is not answering, the status
    # check above already covers it.
    case "$lockdown" in
      *": off"*) problem lockdown urgent "Mullvad lockdown is OFF" "If the tunnel drops, torrent and *arr traffic leaves through the home IP. Fix: mullvad lockdown-mode set on (the daemon's postStart also re-applies it)." ;;
      *": on"*) resolved lockdown "Mullvad lockdown is back on." ;;
    esac

    # A torrent client with a connection (or connection attempt) to a public address
    # from anything but the tunnel address. Skipped while there is no tunnel: sockets
    # still bound to the old tunnel address would all look like leaks, and that case
    # is already the status alert (plus the lockdown one if traffic could get out).
    tun=''${TEST_TUN-$(ip -4 -o addr show dev wg0-mullvad 2>/dev/null | awk '{ split($4, a, "/"); print a[1] }')}
    [ -z "$tun" ] && exit 0
    if [ -n "''${TEST_SS:-}" ]; then sockets=$(cat "$TEST_SS"); else sockets=$(ss -Htunp); fi
    leaks=$(printf '%s\n' "$sockets" | awk -v tun="$tun" -v procs=${lib.escapeShellArg (lib.concatStringsSep "|" cfg.leakAlerts.processes)} '
      $2 == "LISTEN" || $2 == "UNCONN" { next }
      $7 !~ ("users:\\(\\(\"(" procs ")") { next }
      {
        local = $5; sub(/:[0-9]+$/, "", local); gsub(/[\[\]]/, "", local)
        peer = $6;  sub(/:[0-9]+$/, "", peer);  gsub(/[\[\]]/, "", peer)
        if (local == tun) next
        if (peer ~ /^(10\.|127\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|::1$|fe80:|fc|fd|::ffff:(10|127|192\.168)\.)/) next
        match($7, /\(\("[^"]+"/); name = substr($7, RSTART + 3, RLENGTH - 4)
        print name, $1, local, "->", peer
      }')
    if [ -n "$leaks" ]; then
      n=$(printf '%s\n' "$leaks" | wc -l)
      problem leak urgent "Torrent traffic outside the VPN" "$n connection(s) not using the tunnel ($tun):
    $(printf '%s\n' "$leaks" | head -5)"
    else
      resolved leak "No torrent connections outside the tunnel."
    fi
  '';
in
{
  options.customConfig.homelab.mullvad = with lib; {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable Mullvad VPN daemon for system-wide VPN.";
    };

    watchdog = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Periodically recover the daemon from its `Blocked` state.

          Restarting mullvad-daemon -- which every `rebuild` does -- can leave it parked
          in `Blocked: Failure to generate tunnel parameters: Failure to select a matching
          tunnel relay`, and it does not retry on its own. That state drops all egress
          while *keeping* LAN sharing, which is what makes it so easy to misdiagnose: on
          the NAS, SSH still works and unbound still answers `.lan` for the whole network,
          so the host looks healthy from outside while it cannot resolve or reach anything
          itself, and every nix download fails.
        '';
      };

      interval = mkOption {
        type = types.str;
        default = "2min";
        description = "How often to check. systemd time span, see systemd.time(7).";
      };

      maxAttempts = mkOption {
        type = types.ints.positive;
        default = 5;
        description = ''
          Consecutive failed recoveries before the unit gives up attempting and starts
          failing loudly instead.

          Without this the watchdog retries forever on a fault it cannot fix. Verified
          2026-09-23 by pinning the relay to an unsatisfiable constraint: it detected
          `Blocked` and ran `relay update` + `reconnect` 11 times over 21 minutes, logged
          the identical failure each time, and told nobody -- while the NAS, and so the
          whole house's DNS, had no egress. A silent retry loop is nearly
          indistinguishable from no watchdog during the outage it exists for.

          After this many attempts the unit exits non-zero, so it shows up in
          `systemctl --failed`, and stops calling the CLI. It keeps *checking*: the
          counter resets the moment the daemon is no longer blocked, so once the cause
          clears -- by itself or by hand -- the watchdog re-arms with no intervention.
        '';
      };
    };

    leakAlerts = {
      enable = mkOption {
        type = types.bool;
        default = config.customConfig.services.securityMonitor.enable;
        defaultText = literalExpression "config.customConfig.services.securityMonitor.enable";
        description = ''
          Push an alert on the security topic (docs/security.md) when the VPN stops
          protecting the host: not connected for two checks in a row, lockdown mode off,
          or a torrent client holding an internet connection outside the tunnel. Each
          problem alerts once, and again when it clears. Complements `watchdog`, which
          recovers the Blocked state but tells nobody.
        '';
      };
      processes = mkOption {
        type = types.listOf types.str;
        default = [ "transmission" "qbittorrent" ];
        description = "Process names (as `ss -p` shows them, prefix match) that must only reach the internet through the tunnel.";
      };
    };
  };

  config = lib.mkIf cfg.enable {

    services.mullvad-vpn.enable = true;

    # Declaratively apply settings after the daemon starts.
    # Account login still requires a one-time manual `mullvad account login`.
    systemd.services.mullvad-daemon.postStart = ''
      while ! ${mullvad}/bin/mullvad status >/dev/null 2>&1; do sleep 1; done
      ${mullvad}/bin/mullvad auto-connect set on
      ${mullvad}/bin/mullvad lan set allow
      # Lockdown: if the tunnel is down or disconnected on purpose, block instead of
      # leaking torrent and *arr traffic out the home IP. LAN (incl. 10.10.0.0/24) stays allowed.
      ${mullvad}/bin/mullvad lockdown-mode set on
    '';

    systemd.services.mullvad-watchdog = lib.mkIf cfg.watchdog.enable {
      description = "Recover mullvad-daemon from the Blocked state";
      after = [ "mullvad-daemon.service" ];
      requires = [ "mullvad-daemon.service" ];
      serviceConfig = {
        Type = "oneshot";
        # systemd defaults Type=oneshot to TimeoutStartSec=infinity, and none of the
        # three CLI calls below has a timeout of its own. A single hung call against a
        # wedged daemon would therefore hang this unit forever -- and systemd will not
        # start a second instance while one is running, so the timer would stop doing
        # anything at all. The watchdog would be silently dead in exactly the situation
        # it exists for. A killed run is harmless: the next tick retries.
        TimeoutStartSec = "60s";
      };

      # Only `Blocked` is treated as a fault. `Disconnected` is deliberately ignored:
      # auto-connect already handles the ordinary case, and reconnecting here would
      # override a human who ran `mullvad disconnect` on purpose.
      #
      # `relay update` before `reconnect` because a stale relay list is one cause of the
      # failure -- and it works even while blocked, since the daemon allowlists the
      # Mullvad API. When the list is already fine (725 entries, as on 2026-09-23) the
      # update is a no-op and the reconnect is what actually recovers it.
      # Consecutive-failure counter. /run, not /var/lib, on purpose: a reboot clears the
      # daemon's state too, so a fresh boot should start the watchdog fresh.
      script = ''
        state=/run/mullvad-watchdog.failures

        status="$(${mullvad}/bin/mullvad status 2>&1 || true)"
        case "$status" in
          Blocked*) ;;
          *)
            # Healthy (or deliberately disconnected) -- clear the count and stop.
            echo 0 > "$state"
            exit 0
            ;;
        esac

        failures="$(cat "$state" 2>/dev/null || echo 0)"
        case "$failures" in ''' | *[!0-9]*) failures=0 ;; esac
        failures=$((failures + 1))
        echo "$failures" > "$state"

        if [ "$failures" -gt ${toString cfg.watchdog.maxAttempts} ]; then
          echo "still blocked after ${toString cfg.watchdog.maxAttempts} recovery attempts; not retrying." >&2
          echo "manual intervention needed -- check 'mullvad relay get' for an unsatisfiable constraint: $status" >&2
          exit 1
        fi

        echo "mullvad is blocked (attempt $failures/${toString cfg.watchdog.maxAttempts}), recovering: $status"
        ${mullvad}/bin/mullvad relay update || true
        sleep 5
        ${mullvad}/bin/mullvad reconnect || true
        sleep 10

        after="$(${mullvad}/bin/mullvad status 2>&1 || true)"
        echo "after recovery: $after"
        case "$after" in
          Blocked*) ;;
          *) echo 0 > "$state" ;;
        esac
      '';
    };

    systemd.timers.mullvad-watchdog = lib.mkIf cfg.watchdog.enable {
      description = "Periodically check mullvad for the Blocked state";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        # The boot delay gives the daemon time to make its own first attempt, so the
        # watchdog reacts to a real failure rather than racing normal startup.
        OnBootSec = "2min";
        OnUnitActiveSec = cfg.watchdog.interval;
        AccuracySec = "30s";
      };
    };

    systemd.services.mullvad-leak-check = lib.mkIf cfg.leakAlerts.enable {
      description = "Alert when Mullvad stops protecting this host";
      # No Requires= on the daemon: a daemon that is down is exactly what should alert.
      after = [ "mullvad-daemon.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = leakCheck;
        TimeoutStartSec = "90s";
      };
    };

    systemd.timers.mullvad-leak-check = lib.mkIf cfg.leakAlerts.enable {
      description = "Check every 5 minutes that Mullvad is protecting this host";
      wantedBy = [ "timers.target" ];
      timerConfig = { OnBootSec = "5min"; OnUnitActiveSec = "5min"; AccuracySec = "30s"; };
    };

  };
}
