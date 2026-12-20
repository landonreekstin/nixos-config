# ~/nixos-config/modules/nixos/common/auto-update.nix
{ config, lib, pkgs, ... }:

let
  cfg = config.customConfig.services.autoUpdate;
  userName = config.customConfig.user.name;
  nixosConfigDir = "${config.customConfig.user.home}/nixos-config";
  hostName = config.customConfig.system.hostName;
  privateCheckout = config.customConfig.private.checkout;

  # The private config repo (modules/nixos/common/private.nix) is pulled alongside, and a new
  # commit there counts as an update too. Without the checkout the run aborts rather than
  # activating a stub build.
  privatePull = lib.optionalString (privateCheckout != null) ''
    PRIVATE_DIR="${privateCheckout}"
    if [ ! -d "$PRIVATE_DIR/.git" ]; then
      log "ERROR: private config repo missing at $PRIVATE_DIR. Aborting."
      exit 1
    fi
    PRIV_BEFORE=$(runuser -l "$GIT_USER" -c "git -C '$PRIVATE_DIR' rev-parse HEAD")
    runuser -l "$GIT_USER" -c "git -C '$PRIVATE_DIR' pull --ff-only" || {
      log "ERROR: pulling $PRIVATE_DIR failed. Aborting rebuild."
      exit 1
    }
    PRIV_AFTER=$(runuser -l "$GIT_USER" -c "git -C '$PRIVATE_DIR' rev-parse HEAD")
    log "private HEAD: $PRIV_BEFORE -> $PRIV_AFTER"
    # Treat a private-only change as new commits for the check below.
    [ "$PRIV_BEFORE" = "$PRIV_AFTER" ] || HEAD_AFTER="$HEAD_AFTER+private:$PRIV_AFTER"
  '';
  privateFlags = lib.optionalString (privateCheckout != null)
    "--override-input private git+file://${privateCheckout}";

  autoUpdateScript = pkgs.writeShellScript "nixos-auto-update" ''
    set -euo pipefail

    log() { echo "[auto-update] $(date '+%Y-%m-%d %H:%M:%S') $*"; }

    NIXOS_CONFIG_DIR="${nixosConfigDir}"
    HOSTNAME="${hostName}"
    GIT_USER="${userName}"
    GIT_SSH_COMMAND="ssh -i /home/$GIT_USER/.ssh/id_ed25519 -o StrictHostKeyChecking=accept-new -o BatchMode=yes"

    if [ ! -d "$NIXOS_CONFIG_DIR" ]; then
      log "ERROR: Config dir '$NIXOS_CONFIG_DIR' not found. Aborting."
      exit 1
    fi

    ${lib.optionalString cfg.skipIfActiveSession ''
    # Skip only if a user session is present AND actively in use. A session that is
    # idle (screen locked / no recent input, per logind's IdleHint) still allows the
    # update to proceed. Uses process substitution so `exit` leaves the whole script.
    while read -r _sid _rest; do
      [ -z "$_sid" ] && continue
      if [ "$(loginctl show-session "$_sid" --property=IdleHint --value 2>/dev/null)" = "no" ]; then
        log "Active (non-idle) user session detected — skipping update."
        exit 0
      fi
    done < <(loginctl list-sessions --no-legend 2>/dev/null)
    ''}

    HEAD_BEFORE=$(runuser -l "$GIT_USER" -c "git -C '$NIXOS_CONFIG_DIR' rev-parse HEAD")
    log "HEAD before pull: $HEAD_BEFORE"

    log "Fetching remote changes..."
    runuser -l "$GIT_USER" -c "GIT_SSH_COMMAND='$GIT_SSH_COMMAND' git -C '$NIXOS_CONFIG_DIR' fetch"

    log "Pulling latest changes..."
    runuser -l "$GIT_USER" -c "GIT_SSH_COMMAND='$GIT_SSH_COMMAND' git -C '$NIXOS_CONFIG_DIR' pull --rebase" || {
      log "ERROR: git pull --rebase failed. Aborting rebuild."
      exit 1
    }

    HEAD_AFTER=$(runuser -l "$GIT_USER" -c "git -C '$NIXOS_CONFIG_DIR' rev-parse HEAD")
    log "HEAD after pull: $HEAD_AFTER"
${privatePull}
    if [ "$HEAD_BEFORE" = "$HEAD_AFTER" ]; then
      log "No new commits — skipping rebuild."
      exit 0
    fi

    log "New commits pulled ($HEAD_BEFORE -> $HEAD_AFTER). Running nixos-rebuild switch..."
    # The service runs as root but the flake repo is owned by $GIT_USER. Nix's git
    # fetcher rejects a repo not owned by the current user (and ignores git's
    # safe.directory). Setting SUDO_UID to the repo owner makes the ownership check
    # pass — exactly how interactive `sudo nixos-rebuild` works.
    export SUDO_UID="$(id -u "$GIT_USER")"
    ${lib.optionalString cfg.lowPriority "nice -n 19 ionice -c 3"} nixos-rebuild switch \
      --flake "$NIXOS_CONFIG_DIR#$HOSTNAME" --impure --max-jobs auto --cores 0 \
      ${privateFlags}
    log "Rebuild complete."
    ${lib.optionalString cfg.shutdownAfterRebuild ''
    log "shutdownAfterRebuild is set — powering off."
    systemctl poweroff
    ''}
  '';
in
{
  options.customConfig.services.autoUpdate = with lib; {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable weekly automated git pull + nixos-rebuild on this host.";
    };
    day = mkOption {
      type = types.enum [ "Mon" "Tue" "Wed" "Thu" "Fri" "Sat" "Sun" ];
      default = "Mon";
      description = "Day of the week to run (systemd OnCalendar weekday).";
      example = "Sun";
    };
    time = mkOption {
      type = types.str;
      default = "03:00";
      description = "Time of day in HH:MM 24-hour format.";
      example = "04:30";
    };
    randomizedDelaySec = mkOption {
      type = types.str;
      default = "30min";
      description = "Max random delay to stagger multiple hosts.";
      example = "1h";
    };
    persistent = mkOption {
      type = types.bool;
      default = true;
      description = "Run the update after a missed schedule (e.g. on next boot). Set false on desktops to avoid a mid-session rebuild firing unexpectedly.";
    };
    skipIfActiveSession = mkOption {
      type = types.bool;
      default = false;
      description = "Skip the update if a user session is actively in use (logind IdleHint=no). An idle session (locked screen / no recent input) still allows the update. Recommended for desktop hosts. Note: IdleHint reliability depends on the desktop environment reporting idle to logind.";
    };
    lowPriority = mkOption {
      type = types.bool;
      default = false;
      description = "Run nixos-rebuild with nice/ionice to reduce impact on foreground work. Recommended for desktop hosts.";
    };
    onlyOnAC = mkOption {
      type = types.bool;
      default = false;
      description = "Only run the update when on AC power (ConditionACPower). Recommended for laptops.";
    };
    shutdownAfterRebuild = mkOption {
      type = types.bool;
      default = false;
      description = "Power the system off after a successful automated rebuild. Only fires when a rebuild actually occurred (new commits pulled and rebuild succeeded).";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.nixos-auto-update = {
      description = "Weekly automated NixOS config update and rebuild";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [ config.system.build.nixos-rebuild ]
        ++ (with pkgs; [ git openssh nix coreutils util-linux systemd ]);
      environment.NIXPKGS_ALLOW_UNFREE = "1";
      unitConfig = lib.optionalAttrs cfg.onlyOnAC {
        ConditionACPower = true;
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = autoUpdateScript;
        TimeoutStartSec = 7200;
        SyslogIdentifier = "nixos-auto-update";
      };
    };

    systemd.timers.nixos-auto-update = {
      description = "Timer for weekly automated NixOS update and rebuild";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "${cfg.day} *-*-* ${cfg.time}:00";
        RandomizedDelaySec = cfg.randomizedDelaySec;
        Persistent = cfg.persistent;
      };
    };
  };
}
