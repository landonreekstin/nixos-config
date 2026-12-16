# ~/nixos-config/modules/nixos/services/security-monitor.nix
{ config, pkgs, lib, ... }:

# Lightweight security monitoring that pushes to ntfy.sh (docs/security.md):
#   - SSH logins: every accepted login, named by the authorized-key label that was used.
#   - Listener drift: a port that starts listening on a non-loopback address.
#   - Kernel drift: the running kernel is older than the installed one (needs a reboot).
# Alerts carry only the hostname and what changed. The topic name is the only secret.
let
  cfg = config.customConfig.services.securityMonitor;
  host = config.networking.hostName;
  stateDir = "/var/lib/security-monitor";
  topicFile = if cfg.ntfyTopicFile == null then "" else cfg.ntfyTopicFile;

  notify = pkgs.writeShellApplication {
    name = "security-notify";
    runtimeInputs = [ pkgs.curl pkgs.coreutils ];
    text = ''
      # security-notify <priority> <title> <body>. Never fails its caller.
      prio="$1" title="$2" body="$3"
      echo "alert [$prio] $title: $body" >&2
      topic_file=${lib.escapeShellArg topicFile}
      if [ -z "$topic_file" ] || [ ! -r "$topic_file" ]; then
        echo "no ntfy topic configured; alert only logged" >&2
        exit 0
      fi
      topic=$(tr -d '[:space:]' < "$topic_file")
      curl -fsS -m 15 -o /dev/null \
        -H "Title: [${host}] $title" -H "Priority: $prio" -H "Tags: shield" \
        -d "$body" "https://ntfy.sh/$topic" || echo "ntfy push failed" >&2
      exit 0
    '';
  };

  # proto port scope, one per line, sorted. scope is "any" for a wildcard bind and
  # "addr" for a specific address, so a VPN tunnel address changing is not drift.
  # Loopback, link-local and multicast binds are dropped, and so are UDP ports in the
  # ephemeral range (clients' outgoing sockets show up there).
  snapshot = pkgs.writeShellScript "security-listeners-snapshot" ''
    ${pkgs.iproute2}/bin/ss -Htuln | ${pkgs.gawk}/bin/awk -v ignore=${lib.escapeShellArg (lib.concatMapStringsSep " " toString cfg.listenerDrift.ignorePorts)} '
      BEGIN { n = split(ignore, ig, " "); for (i = 1; i <= n; i++) skip[ig[i]] = 1 }
      {
        local = $5; sub(/%[^:\]]+/, "", local)
        port = local; sub(/.*:/, "", port)
        addr = substr(local, 1, length(local) - length(port) - 1)
        gsub(/[\[\]]/, "", addr)
        if (addr ~ /^(127\.|::1$|fe80:|ff0|224\.|239\.)/ || addr ~ /\.255$/) next
        if ($1 == "udp" && port + 0 >= 32768) next
        if (port in skip) next
        scope = (addr == "0.0.0.0" || addr == "::" || addr == "*") ? "any" : "addr"
        print $1, port, scope
      }' | sort -u
  '';

  listenerCheck = pkgs.writeShellScript "security-listener-check" ''
    set -eu
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.iproute2 pkgs.gnugrep ]}
    mkdir -p ${stateDir}
    base=${stateDir}/listeners.baseline
    alerted=${stateDir}/listeners.alerted
    cur=$(mktemp); trap 'rm -f "$cur"' EXIT
    ${snapshot} > "$cur"
    if [ ! -e "$base" ]; then
      cp "$cur" "$base"
      echo "baseline created with $(wc -l < "$base") listeners"
      exit 0
    fi
    touch "$alerted"
    new=$(comm -13 "$base" "$cur" | comm -23 - <(sort -u "$alerted"))
    [ -z "$new" ] && exit 0
    body="Not in the baseline:"
    while read -r proto port scope; do
      who=$(ss -Hlnp -A "$proto" "sport = :$port" | grep -o 'users:(("[^"]*"' | head -1 | cut -d'"' -f2 || true)
      body="$body
$proto $port ($scope) by ''${who:-unknown}"
    done <<< "$new"
    body="$body
Expected? Run: sudo security-ack"
    ${notify}/bin/security-notify high "New listening port" "$body"
    printf '%s\n' "$new" >> "$alerted"
  '';

  ack = pkgs.writeShellApplication {
    name = "security-ack";
    runtimeInputs = [ pkgs.coreutils pkgs.diffutils ];
    text = ''
      if [ "$(id -u)" != 0 ]; then echo "run with sudo" >&2; exit 1; fi
      mkdir -p ${stateDir}
      cur=$(mktemp); trap 'rm -f "$cur"' EXIT
      ${snapshot} > "$cur"
      if [ -e ${stateDir}/listeners.baseline ]; then
        changes=$(diff ${stateDir}/listeners.baseline "$cur" | grep '^[<>]' || true)
        echo "''${changes:-no change}"
      fi
      cp "$cur" ${stateDir}/listeners.baseline
      : > ${stateDir}/listeners.alerted
      echo "listener baseline updated"
    '';
  };

  # Follows sshd's log and alerts on each accepted login, naming the key by the
  # comment it has in /etc/ssh/authorized_keys.d (the labels in users-groups.nix).
  # Repeats of the same user+key+source within quietMinutes are not re-sent, so a
  # nix-copy burst is one alert.
  sshWatch = pkgs.writeShellScript "security-ssh-watch" ''
    set -u
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.openssh pkgs.systemd ]}
    declare -A label last
    for f in /etc/ssh/authorized_keys.d/*; do
      [ -r "$f" ] || continue
      while read -r _ fp comment; do
        label[$fp]=$(echo "$comment" | sed -E 's/ \([A-Z0-9-]+\)$//')
      done < <(ssh-keygen -lf "$f" 2>/dev/null)
    done
    quiet=" ${lib.concatStringsSep " " cfg.sshLoginAlerts.quietKeys} "
    journalctl -f -n0 -o cat SYSLOG_IDENTIFIER=sshd-session SYSLOG_IDENTIFIER=sshd \
      | while read -r line; do
        case "$line" in
          "Accepted "*) ;;
          *) continue ;;
        esac
        # Accepted publickey for USER from IP port N ssh2: ED25519 SHA256:FP
        user=$(echo "$line" | sed -nE 's/.* for ([^ ]+) from .*/\1/p')
        src=$(echo "$line" | sed -nE 's/.* from ([^ ]+) port .*/\1/p')
        method=$(echo "$line" | sed -nE 's/^Accepted ([^ ]+) .*/\1/p')
        fp=$(echo "$line" | grep -oE 'SHA256:[A-Za-z0-9+/=]+' || true)
        name=''${label[$fp]:-unlabelled key $fp}
        case "$quiet" in *" $name "*) continue ;; esac
        k="$user|$fp|$src" now=$(date +%s)
        if [ -n "''${last[$k]:-}" ] && [ $((now - ''${last[$k]})) -lt ${toString (cfg.sshLoginAlerts.quietMinutes * 60)} ]; then
          continue
        fi
        last[$k]=$now
        prio=default
        [ "$user" = root ] && prio=urgent
        [ -z "''${label[$fp]:-}" ] && prio=high
        ${notify}/bin/security-notify "$prio" "SSH login: $user" "$user from $src with $name ($method)"
      done
  '';

  kernelCheck = pkgs.writeShellScript "security-kernel-check" ''
    set -eu
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gnused ]}
    mkdir -p ${stateDir}
    booted=$(readlink -f /run/booted-system/kernel)
    current=$(readlink -f /run/current-system/kernel)
    stamp=${stateDir}/kernel.alerted
    if [ "$booted" = "$current" ]; then rm -f "$stamp"; exit 0; fi
    # Once per new kernel, then weekly while it stays unbooted.
    if [ -e "$stamp" ] && [ "$(cat "$stamp")" = "$current" ] \
       && [ $(( $(date +%s) - $(stat -c %Y "$stamp") )) -lt 604800 ]; then
      exit 0
    fi
    ${notify}/bin/security-notify default "Reboot needed" \
      "Running $(uname -r), installed $(basename "$(dirname "$current")" | sed -E 's/^[a-z0-9]{32}-//'). Kernel fixes apply only after a reboot."
    echo "$current" > "$stamp"
  '';
in
{
  options.customConfig.services.securityMonitor = with lib; {
    enable = mkEnableOption "security monitoring with ntfy push alerts (docs/security.md)";
    ntfyTopicFile = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = ''
        File holding the secret ntfy.sh topic for security alerts (a sops secret). When
        null, alerts are only written to the journal.
      '';
    };
    sshLoginAlerts = {
      enable = mkOption { type = types.bool; default = true; description = "Alert on every accepted SSH login."; };
      quietMinutes = mkOption {
        type = types.ints.positive;
        default = 60;
        description = "Do not repeat an alert for the same user, key and source within this many minutes.";
      };
      quietKeys = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "gaming-pc" ];
        description = "Authorized-key labels (comments) whose logins never alert, e.g. automation.";
      };
    };
    listenerDrift = {
      enable = mkOption { type = types.bool; default = true; description = "Alert hourly on new listening ports."; };
      ignorePorts = mkOption {
        type = types.listOf types.port;
        default = [ ];
        description = "Ports that come and go on their own (game lobbies, casting) and should never alert.";
      };
    };
    kernelDrift.enable = mkOption {
      type = types.bool;
      default = true;
      description = "Alert when the running kernel is older than the installed one.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ notify ack ];

    systemd.tmpfiles.rules = [ "d ${stateDir} 0700 root root - -" ];

    systemd.services.security-ssh-watch = lib.mkIf cfg.sshLoginAlerts.enable {
      description = "Push an alert for each SSH login";
      after = [ "network-online.target" "sshd.service" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      # Re-read the key labels whenever the system changes.
      restartTriggers = [ config.environment.etc."ssh/authorized_keys.d/${config.customConfig.user.name}".source or "" ];
      serviceConfig = {
        ExecStart = sshWatch;
        Restart = "always";
        RestartSec = 10;
      };
    };

    systemd.services.security-listener-check = lib.mkIf cfg.listenerDrift.enable {
      description = "Alert on new listening ports";
      serviceConfig = { Type = "oneshot"; ExecStart = listenerCheck; };
    };
    systemd.timers.security-listener-check = lib.mkIf cfg.listenerDrift.enable {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnBootSec = "15min"; OnUnitActiveSec = "1h"; };
    };

    systemd.services.security-kernel-check = lib.mkIf cfg.kernelDrift.enable {
      description = "Alert when a reboot is needed for the installed kernel";
      serviceConfig = { Type = "oneshot"; ExecStart = kernelCheck; };
    };
    systemd.timers.security-kernel-check = lib.mkIf cfg.kernelDrift.enable {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnCalendar = "daily"; Persistent = true; RandomizedDelaySec = "1h"; };
    };
  };
}
