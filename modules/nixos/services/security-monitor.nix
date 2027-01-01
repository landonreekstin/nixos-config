# ~/nixos-config/modules/nixos/services/security-monitor.nix
{ config, pkgs, lib, ... }:

# Lightweight security monitoring that pushes to ntfy.sh (docs/security.md):
#   - SSH logins: every accepted login, named by the authorized-key label that was used.
#   - Listener drift: a port that starts listening on a non-loopback address.
#   - Kernel drift: the running kernel is older than the installed one (needs a reboot).
#   - Weekly report: CVEs new since last week (vulnix) and the Lynis hardening index.
#   - File drift: accounts, sudoers, sshd config and keys changing outside a rebuild.
# Alerts carry only the hostname and what changed. The topic name is the only secret.
let
  cfg = config.customConfig.services.securityMonitor;
  host = config.networking.hostName;
  stateDir = "/var/lib/security-monitor";
  activationMarker = "${stateDir}/last-activation";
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
    for f in /etc/ssh/authorized_keys.d/* /etc/claude-access.pub; do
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

  # File drift: content fingerprints of security-critical files, every 5 minutes.
  # "managed" files are rewritten by every rebuild (accounts, sudoers, sshd config),
  # so they only alert when they change while no activation ran; after a rebuild
  # their new state is taken as the baseline. An activation is seen by the marker
  # ${activationMarker}, bumped by every switch/test/boot: /run/current-system alone
  # misses a rebuild that re-activates the same toplevel, which still rewrites them.
  # "fixed" files (host keys, any authorized_keys in a home, secret keys) alert on
  # every change, rebuild or not. Each change alerts once: the baseline moves on
  # after the push. Not auditd on
  # purpose: activation rewrites /etc/passwd and friends on every switch, and the
  # kernel audit log would turn each rebuild into a burst of noise.
  fileSnapshot = paths: pkgs.writeShellScript "security-file-snapshot" ''
    shopt -s nullglob
    for pat in ${lib.escapeShellArgs paths}; do
      # A missing file yields no line, so it appearing later alerts as a new path.
      # shellcheck disable=SC2206
      matches=( $pat )
      for f in "''${matches[@]}"; do
        [ -f "$f" ] || continue
        echo "$(${pkgs.coreutils}/bin/sha256sum < "$f" | ${pkgs.coreutils}/bin/cut -c1-16) $f"
      done
    done | ${pkgs.coreutils}/bin/sort -u -k2
  '';

  fileCheck = pkgs.writeShellScript "security-file-check" ''
    set -eu
    export PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gawk ]}
    d=${stateDir}/files
    mkdir -p "$d"
    # The live system plus the last activation: either moving means a rebuild ran.
    sys="$(readlink /run/current-system) $(cat ${activationMarker} 2>/dev/null || true)"

    # changed <old> <new>: every path added, removed or modified.
    changed() { awk 'NR==FNR { old[$2] = $1; next } { seen[$2] = 1; if (old[$2] != $1) print $2 }
                     END { for (p in old) if (!(p in seen)) print p }' "$1" "$2" | sort -u; }

    managed=$(mktemp) fixed=$(mktemp); trap 'rm -f "$managed" "$fixed"' EXIT
    ${fileSnapshot cfg.fileDrift.managedPaths} > "$managed"
    ${fileSnapshot (cfg.fileDrift.fixedPaths ++ cfg.fileDrift.extraFixedPaths)} > "$fixed"

    if [ ! -e "$d/managed" ] || [ ! -e "$d/fixed" ]; then
      cp "$managed" "$d/managed"; cp "$fixed" "$d/fixed"; echo "$sys" > "$d/system"
      echo "baseline created: $(wc -l < "$d/managed") managed, $(wc -l < "$d/fixed") fixed entries"
      exit 0
    fi

    if [ "$(cat "$d/system")" = "$sys" ]; then
      c=$(changed "$d/managed" "$managed")
      if [ -n "$c" ]; then
        ${notify}/bin/security-notify high "File changed outside a rebuild" "$c
    Expected (e.g. you ran passwd)? Nothing to do; this alerts once."
      fi
    fi
    cp "$managed" "$d/managed"; echo "$sys" > "$d/system"

    c=$(changed "$d/fixed" "$fixed")
    if [ -n "$c" ]; then
      ${notify}/bin/security-notify urgent "Sensitive file changed" "$c
    These should never change on their own (host keys, authorized_keys, secret keys)."
    fi
    cp "$fixed" "$d/fixed"
  '';

  # Weekly: vulnix (CVEs matched against the running system's closure) and Lynis (a
  # hardening score). vulnix matches by package name and version, so most of its
  # hundreds of hits are false positives that never change; the signal is what is NEW
  # since last week. Full output stays in ${stateDir}/weekly for reading on the host.
  weeklyReport = pkgs.writeShellScript "security-weekly-report" ''
    set -u
    # Lynis audits with the system's own tools (ps, find, sysctl, ...), so it needs the full PATH.
    export PATH=${lib.makeBinPath (with pkgs; [ coreutils gnugrep gnused gawk jq vulnix lynis ])}:/run/current-system/sw/bin
    d=${stateDir}/weekly
    mkdir -p "$d"
    cd "$d"
    body="" prio=low

    # vulnix exits 2 when it found something, 0 when clean, anything else is a failure.
    rc=0
    vulnix -C /run/current-system -j -c "$d/vulnix-cache" > vulnix.json.new 2> vulnix.err || rc=$?
    if [ "$rc" = 0 ] || [ "$rc" = 2 ]; then
      jq -r '.[] | .name as $n | .cvssv3_basescore as $s | .affected_by[]
             | "\($s[.] // 0) \($n) \(.)"' vulnix.json.new | sort -u -k2 > cves.new
      pkgs=$(jq length vulnix.json.new)
      total=$(wc -l < cves.new)
      crit=$(awk '$1 >= 9' cves.new | wc -l)
      if [ -e cves.txt ]; then
        new=$(awk '{print $2, $3}' cves.txt | sort > cves.old.keys
              awk 'NR==FNR { old[$0] = 1; next } !(($2 " " $3) in old)' cves.old.keys cves.new | sort -rn)
        rm -f cves.old.keys
        nnew=$(printf '%s' "$new" | grep -c . || true)
        body="CVEs: $total matches in $pkgs packages ($crit scored 9+). New this week: $nnew"
        if [ "$nnew" -gt 0 ]; then
          body="$body
$(printf '%s\n' "$new" | head -8)"
          [ "$nnew" -gt 8 ] && body="$body
...and $((nnew - 8)) more"
          prio=default
          printf '%s\n' "$new" | awk '$1 >= 9 { f = 1 } END { exit !f }' && prio=high
        fi
      else
        body="CVEs: $total matches in $pkgs packages ($crit scored 9+). First run: this is the baseline, next week reports only new ones."
      fi
      mv cves.new cves.txt
      mv vulnix.json.new vulnix.json
    else
      body="vulnix failed (exit $rc): $(tail -1 vulnix.err)"
      prio=default
    fi

    # Lynis: hardening index and its warnings (suggestions are too noisy on NixOS).
    if lynis audit system --quick --no-colors --cronjob \
         --report-file lynis.dat.new --logfile lynis.log > /dev/null 2>&1; then
      idx=$(sed -n 's/^hardening_index=//p' lynis.dat.new)
      grep '^warning\[\]=' lynis.dat.new | cut -d'|' -f1,2 | sed 's/^warning\[\]=//' | sort > lynis-warnings.new
      line="Lynis: hardening index $idx"
      if [ -e lynis.dat ]; then
        old=$(sed -n 's/^hardening_index=//p' lynis.dat)
        [ -n "$old" ] && [ "$old" != "$idx" ] && line="$line (was $old)"
        neww=$(comm -13 lynis-warnings.txt lynis-warnings.new 2>/dev/null || cat lynis-warnings.new)
      else
        neww=$(cat lynis-warnings.new)
      fi
      line="$line, $(wc -l < lynis-warnings.new) warnings"
      [ -n "$neww" ] && line="$line. New: $(printf '%s' "$neww" | tr '\n' ';' | sed 's/;$//; s/;/; /g')"
      body="$body

$line"
      mv lynis.dat.new lynis.dat
      mv lynis-warnings.new lynis-warnings.txt
    else
      body="$body

Lynis failed; see $d/lynis.log"
    fi

    body="$body

Details: $d"
    ${notify}/bin/security-notify "$prio" "Weekly security report" "$body"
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
    weeklyReport.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Sunday report: CVEs new since last week (vulnix, against the running system) and
        the Lynis hardening index. Keeps a ~450 MB NVD cache in /var/lib/security-monitor.
      '';
    };
    fileDrift = {
      enable = mkOption { type = types.bool; default = true; description = "Alert when security-critical files change (every 5 minutes)."; };
      managedPaths = mkOption {
        type = types.listOf types.str;
        default = [
          "/etc/passwd" "/etc/group" "/etc/shadow" "/etc/sudoers"
          "/etc/ssh/sshd_config" "/etc/ssh/authorized_keys.d/*"
        ];
        description = "Files (globs allowed) that rebuilds rewrite: alert only on a change without a rebuild.";
      };
      fixedPaths = mkOption {
        type = types.listOf types.str;
        default = [
          "/etc/ssh/ssh_host_*_key" "/root/.ssh/authorized_keys" "/home/*/.ssh/authorized_keys"
          "/home/*/.config/sops/age/keys.txt" "/var/lib/sops-nix/key.txt"
        ];
        description = "Files (globs allowed) that should never change: alert on any change, appearance or removal.";
      };
      extraFixedPaths = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "/root/secrets/*" ];
        description = "Host-specific additions to fixedPaths.";
      };
    };
    notifyCommand = mkOption {
      type = types.str;
      readOnly = true;
      default = "${notify}/bin/security-notify";
      description = "`security-notify <priority> <title> <body>`, for other modules that alert on the same topic.";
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

    # Bumped on every activation, after accounts and /etc are rewritten, so fileCheck
    # counts a same-path re-activation as a rebuild too.
    system.activationScripts.security-monitor-activation-marker = lib.mkIf cfg.fileDrift.enable {
      deps = lib.filter (n: config.system.activationScripts ? ${n}) [ "users" "etc" ];
      text = ''
        mkdir -p ${stateDir} && chmod 0700 ${stateDir}
        date +%s.%N > ${activationMarker}
      '';
    };

    systemd.services.security-file-check = lib.mkIf cfg.fileDrift.enable {
      description = "Alert when security-critical files change";
      serviceConfig = { Type = "oneshot"; ExecStart = fileCheck; };
    };
    systemd.timers.security-file-check = lib.mkIf cfg.fileDrift.enable {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnBootSec = "3min"; OnUnitActiveSec = "5min"; AccuracySec = "30s"; };
    };

    systemd.services.security-weekly-report = lib.mkIf cfg.weeklyReport.enable {
      description = "Weekly CVE and hardening report";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = weeklyReport;
        Nice = 19;
        IOSchedulingClass = "idle";
        TimeoutStartSec = "2h";
      };
    };
    systemd.timers.security-weekly-report = lib.mkIf cfg.weeklyReport.enable {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnCalendar = "Sun 10:00"; Persistent = true; RandomizedDelaySec = "1h"; };
    };
  };
}
