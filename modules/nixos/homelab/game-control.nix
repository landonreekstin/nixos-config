# ~/nixos-config/modules/nixos/homelab/game-control.nix
{ config, lib, pkgs, private, ... }:

let
  cfg = config.customConfig.homelab.gameControl;

  pythonEnv = pkgs.python3.withPackages (ps: with ps; [
    fastapi
    uvicorn
    jinja2
  ]);

  appSrc = pkgs.callPackage ../../../pkgs/game-control { };

  # The servers the dashboard may touch. Keep in step with SERVERS in the app and
  # check_server below.
  rconContainers = [ "minecraft-survival" "minecraft-minigames" ];
  bedrockContainers = [ "minecraft-bedrock" "minecraft-bedrock-landon" "minecraft-bedrock-venator" ];
  containers = [ "astroneer-server" ] ++ rconContainers ++ bedrockContainers;
  units = map (c: "docker-${c}") containers ++ [ "prin-rpg" ];

  astroneerIni = "/var/lib/game-servers/astroneer/Astro/Saved/Config/WindowsServer/AstroServerSettings.ini";

  # The dashboard runs as its own user and reaches root only through this, via sudo.
  # It accepts exactly the argv the app builds (status, list, save-all/stop, and
  # start/stop/is-active of a known unit) and refuses everything else, so a bug or
  # a leaked token can start or stop a game server but not run code as root.
  helper = pkgs.writeShellScript "game-control-helper" ''
    set -eu
    oneof() { local x="$1"; shift; for y in "$@"; do [ "$x" = "$y" ] && return 0; done; return 1; }
    deny() { echo "game-control-helper: refused" >&2; exit 64; }
    containers=(${lib.escapeShellArgs containers})
    rcon=(${lib.escapeShellArgs rconContainers})
    bedrock=(${lib.escapeShellArgs bedrockContainers})
    units=(${lib.escapeShellArgs units})

    [ $# -ge 3 ] || deny
    case "$1" in
      docker)
        [ $# -eq 5 ] || deny
        if [ "$2" = inspect ] && [ "$3" = --format ] && [ "$4" = '{{.State.Status}}' ] && oneof "$5" "''${containers[@]}"; then :
        elif [ "$2" = exec ] && oneof "$3" "''${rcon[@]}" && [ "$4" = rcon-cli ] && oneof "$5" list save-all stop; then :
        elif [ "$2" = exec ] && oneof "$3" "''${bedrock[@]}" && [ "$4" = send-command ] && [ "$5" = list ]; then :
        else deny; fi
        shift; exec ${pkgs.docker_29}/bin/docker "$@" ;;
      systemctl)
        [ $# -eq 3 ] && oneof "$2" start stop is-active && oneof "$3" "''${units[@]}" || deny
        shift; exec ${pkgs.systemd}/bin/systemctl "$@" ;;
      *) deny ;;
    esac
  '';

  watchdogScript = pkgs.writeShellScript "game-watchdog" ''
    set -euo pipefail

    IDLE_THRESHOLD_SECS=${toString cfg.idleThresholdSecs}
    STATE_DIR="${cfg.stateDir}"
    NOW=$(date +%s)

    log() { echo "[watchdog] $(date '+%Y-%m-%d %H:%M:%S') $*"; }

    container_running() {
      local status
      status=$(docker inspect --format '{{.State.Status}}' "$1" 2>/dev/null || echo "missing")
      [[ "$status" == "running" ]]
    }

    # Prints integer player count, or -1 if unknown/error.
    get_players() {
      local name="$1" container="$2" mode="$3"
      case "$mode" in
        rcon)
          local out
          out=$(docker exec "$container" rcon-cli list 2>/dev/null || true)
          local n
          n=$(echo "$out" | grep -oP 'There are \K\d+' || echo "-1")
          echo "$n"
          ;;
        bedrock)
          local out
          out=$(docker exec "$container" send-command list 2>/dev/null || true)
          local n
          n=$(echo "$out" | grep -oP '(\d+)/\d+' | grep -oP '^\d+' | head -1 || echo "-1")
          echo "''${n:--1}"
          ;;
        astroneer)
          local found
          found=$(docker logs --since="''${IDLE_THRESHOLD_SECS}s" "$container" 2>&1 \
            | grep -ciE 'LOGIN|Player.*joined|PlayerConnected' || true)
          if [[ "''${found:-0}" -gt 0 ]]; then
            echo "1"
          else
            echo "0"
          fi
          ;;
      esac
    }

    check_server() {
      local name="$1" container="$2" mode="$3"
      local ts_file="$STATE_DIR/''${name}.last_active"

      if ! container_running "$container"; then
        return
      fi

      local players
      players=$(get_players "$name" "$container" "$mode")

      if [[ "$players" -gt 0 ]]; then
        echo "$NOW" > "$ts_file"
        log "$name: $players player(s) online — idle timer reset"
        return
      fi

      if [[ ! -f "$ts_file" ]]; then
        echo "$NOW" > "$ts_file"
        log "$name: no players, idle timer started"
        return
      fi

      local last_active idle_secs
      last_active=$(cat "$ts_file")
      idle_secs=$(( NOW - last_active ))

      if [[ "$idle_secs" -ge "$IDLE_THRESHOLD_SECS" ]]; then
        log "$name: idle ''${idle_secs}s — shutting down"

        if [[ "$mode" == "rcon" ]]; then
          docker exec "$container" rcon-cli save-all 2>/dev/null || true
          sleep 5
          docker exec "$container" rcon-cli stop 2>/dev/null || true
          sleep 10
        fi

        docker stop "$container"
        rm -f "$ts_file"
        log "$name: stopped"
      else
        local remaining=$(( IDLE_THRESHOLD_SECS - idle_secs ))
        log "$name: idle ''${idle_secs}s — will stop in ''${remaining}s if no one joins"
      fi
    }

    check_server "astroneer"                 "astroneer-server"          "astroneer"
    check_server "minecraft-survival"        "minecraft-survival"        "rcon"
    check_server "minecraft-minigames"       "minecraft-minigames"       "rcon"
    check_server "minecraft-bedrock"         "minecraft-bedrock"         "bedrock"
    check_server "minecraft-bedrock-landon"  "minecraft-bedrock-landon"  "bedrock"
    check_server "minecraft-bedrock-venator" "minecraft-bedrock-venator" "bedrock"
  '';
in
{
  options.customConfig.homelab.gameControl = with lib; {
    enable = mkEnableOption "Game Control dashboard (FastAPI + uvicorn)";
    port = mkOption {
      type = types.port;
      default = 8080;
      description = "Port for the Game Control web dashboard.";
    };
    tokenFile = mkOption {
      type = types.path;
      default = "/run/secrets/game-control-token";
      description = "Path to file containing the GAME_CONTROL_TOKEN secret.";
    };
    stateDir = mkOption {
      type = types.str;
      default = "/var/lib/game-control";
      description = "Directory for watchdog idle-timer state files (*.last_active).";
    };
    idleThresholdSecs = mkOption {
      type = types.int;
      default = 3600;
      description = "Seconds of zero players before the watchdog shuts down a server (default: 60 min).";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets."game-control-token" = {
      sopsFile = private.secret "mini-server";
    };

    users.users.game-control = { isSystemUser = true; group = "game-control"; };
    users.groups.game-control = { };

    # Root only through the helper, and only with these exact argument shapes.
    security.sudo.extraRules = [{
      users = [ "game-control" ];
      commands = [{ command = "${helper}"; options = [ "NOPASSWD" ]; }];
    }];

    # The dashboard rewrites the Astroneer save choice in place (the file stays the
    # game's, lando-owned); group write is all it needs.
    systemd.tmpfiles.rules = [ "z ${astroneerIni} 0664 lando game-control - -" ];

    # VPN players (restricted peers included, see optiplex-fw pf.conf) use the dashboard.
    networking.firewall.allowedTCPPorts = [ cfg.port ];

    systemd.services.game-control = {
      description = "Game Control dashboard";
      after = [ "network.target" "docker.service" ];
      wants = [ "docker.service" ];
      wantedBy = [ "multi-user.target" ];
      path = [ "/run/wrappers" ];   # sudo
      environment = {
        PYTHONPATH = "${appSrc}";
        GAME_CONTROL_HELPER = "${helper}";
      };
      serviceConfig = {
        Type = "simple";
        User = "game-control";
        Group = "game-control";
        # Owns the idle-timer files. The root watchdog also writes here: setgid plus
        # its UMask keep those group-writable for the dashboard.
        StateDirectory = lib.removePrefix "/var/lib/" cfg.stateDir;
        StateDirectoryMode = "2775";
        EnvironmentFile = config.sops.secrets."game-control-token".path;
        # No access log: the token travels in the query string, so every request
        # would write it to the journal.
        ExecStart = "${pythonEnv}/bin/uvicorn app:app --host 0.0.0.0 --port ${toString cfg.port} --no-access-log";
        WorkingDirectory = "${appSrc}";
        Restart = "on-failure";
        SyslogIdentifier = "game-control";

        # Sandbox. Not NoNewPrivileges, PrivateUsers, RestrictSUIDSGID or a capability
        # bounding set: sudo (setuid) must still work for the helper.
        ProtectSystem = "strict";
        ReadWritePaths = [ "-${astroneerIni}" "-/run/sudo" ];
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectHostname = true;
        ProtectClock = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        LockPersonality = true;
        RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK" ];
        SystemCallArchitectures = "native";
      };
    };

    systemd.timers.game-watchdog = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*:0/5";
        Persistent = true;
      };
    };

    systemd.services.game-watchdog = {
      description = "Game server idle-shutdown watchdog";
      path = [ pkgs.docker_29 pkgs.coreutils pkgs.gnugrep ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        UMask = "0002";   # idle-timer files stay writable by the dashboard's group
        ExecStart = watchdogScript;
        SyslogIdentifier = "game-watchdog";
      };
    };
  };
}
