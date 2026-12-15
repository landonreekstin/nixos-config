# ~/nixos-config/modules/nixos/hardware/private-local.nix
{ config, lib, pkgs, utils, ... }:

# A local LUKS-encrypted partition that is only ever unlocked by hand.
#
# The local counterpart of `private-share` (modules/nixos/homelab/nas-client.nix): there is
# no `fileSystems` entry, no crypttab line and no automount, so nothing unlocks it at boot
# or on access. `private-local` asks for the volume's OWN passphrase (never the sudo one,
# never stored on this host), opens and mounts it, then starts `private-local.target`.
# `private-local -u` puts it away again.
#
# Services that keep private data on it (e.g. Open WebUI, modules/nixos/programs/local-llm.nix)
# are `wantedBy = [ "private-local.target" ]` and `bindsTo` the mount unit, so they start on
# unlock and are stopped before the unmount. Nothing personal can land on `/` while it is
# locked, because the mountpoint directory itself only exists while it is mounted.
let
  cfg = config.customConfig.hardware.privateLocal;
  fileManager = config.customConfig.apps.programs.fileManager.command;
  mountUnit = "${utils.escapeSystemdPath cfg.mountPoint}.mount";

  privateLocalCmd = pkgs.writeShellScriptBin "private-local" ''
    #!${pkgs.stdenv.shell}
    set -uo pipefail

    MOUNTPOINT_BIN=${pkgs.util-linux}/bin/mountpoint
    MOUNT=${pkgs.util-linux}/bin/mount
    CRYPTSETUP=${pkgs.cryptsetup}/bin/cryptsetup
    SYSTEMCTL=${config.systemd.package}/bin/systemctl
    DF=${pkgs.coreutils}/bin/df
    DEV=${lib.escapeShellArg cfg.device}
    MAPPER=${lib.escapeShellArg cfg.mapperName}
    DIR=${lib.escapeShellArg cfg.mountPoint}
    MOUNT_UNIT=${lib.escapeShellArg mountUnit}
    FILEMANAGER=${lib.escapeShellArg fileManager}
    NO_OPEN=0

    # The store copy of sudo isn't setuid — only the NixOS security wrapper works.
    SUDO=/run/wrappers/bin/sudo
    [ -x "$SUDO" ] || SUDO=sudo

    usage() {
      cat <<'USAGE'
    Usage: private-local        unlock the private partition and open it
           private-local -n     unlock it without opening the file manager
           private-local -u     lock it again
           private-local -s     is it unlocked?
           private-local -h     this help

    Nothing here happens automatically: it is never unlocked at boot or on access,
    only when this command is run, and it stays unlocked until you lock it.
    It asks for the partition's own passphrase, not your sudo password.
    USAGE
    }

    is_mounted() { "$MOUNTPOINT_BIN" -q "$DIR"; }
    is_open() { [ -e "/dev/mapper/$MAPPER" ]; }

    open_in_file_manager() {
      [ "$NO_OPEN" = 1 ] && return 0
      [ -n "''${DISPLAY-}''${WAYLAND_DISPLAY-}" ] || return 0
      [ -n "$FILEMANAGER" ] || return 0
      # shellcheck disable=SC2086
      $FILEMANAGER "$DIR" >/dev/null 2>&1 &
    }

    start_services() {
      "$SUDO" "$SYSTEMCTL" start private-local.target \
        || echo "Unlocked, but some services that use it failed to start (systemctl status private-local.target)." >&2
    }

    do_unlock() {
      if is_mounted; then
        echo "Already unlocked at $DIR"
        start_services
        open_in_file_manager
        exit 0
      fi
      if [ ! -e "$DEV" ]; then
        echo "The private partition ($DEV) isn't there — nothing unlocked." >&2
        exit 1
      fi

      # Authorise sudo first, so its prompt can't interleave with the passphrase prompt.
      "$SUDO" ${pkgs.coreutils}/bin/mkdir -p "$DIR" || exit 1

      if ! is_open; then
        if ! { : </dev/tty; } 2>/dev/null; then
          echo "private-local needs a terminal to ask for the passphrase." >&2
          "$SUDO" ${pkgs.coreutils}/bin/rmdir "$DIR" 2>/dev/null || true
          exit 1
        fi
        opened=0
        for attempt in 1 2 3; do
          PW=
          IFS= read -r -s -p "Passphrase for the private partition: " PW </dev/tty || PW=
          echo >/dev/tty
          if [ -z "$PW" ]; then
            echo "No passphrase entered." >&2
            continue
          fi
          # On stdin (--key-file=-), never as an argument: arguments are world-readable
          # in /proc. printf is a builtin, so it never shows in a process list.
          if printf '%s' "$PW" | "$SUDO" "$CRYPTSETUP" open --key-file=- "$DEV" "$MAPPER"; then
            opened=1
            break
          fi
          echo "Wrong passphrase? Attempt $attempt of 3." >&2
        done
        PW=
        unset PW
        if [ "$opened" -ne 1 ]; then
          "$SUDO" ${pkgs.coreutils}/bin/rmdir "$DIR" 2>/dev/null || true
          exit 1
        fi
      fi

      if ! "$SUDO" "$MOUNT" -o nosuid,nodev "/dev/mapper/$MAPPER" "$DIR"; then
        echo "Unlocked, but mounting failed — locking it again." >&2
        "$SUDO" "$CRYPTSETUP" close "$MAPPER" 2>/dev/null || true
        "$SUDO" ${pkgs.coreutils}/bin/rmdir "$DIR" 2>/dev/null || true
        exit 1
      fi

      echo "Unlocked at $DIR"
      start_services
      echo "Lock it when you're done with:  private-local -u"
      open_in_file_manager
    }

    # Desktop apps that keep their data on it (closeOnLock, e.g. SimpleX) would make the
    # unmount below refuse. Ask them to quit (SIGTERM: a normal quit, so they save on the
    # way out), but only processes that are actually holding the mount AND whose program
    # is exactly one of them: never by name alone, never this script. "Program" is the
    # executable's file name or the process name: SimpleX's AppImage starts it through an
    # `AppRun` symlink, so its process name is AppRun while its executable is usr/bin/simplex.
    close_apps() {
      local names=(${lib.escapeShellArgs cfg.closeOnLock})
      [ ''${#names[@]} -gt 0 ] || return 0
      local pid name exe comm pids=() shown=()
      for pid in $(${pkgs.psmisc}/bin/fuser -m "$DIR" 2>/dev/null); do
        [ "$pid" = "$$" ] && continue
        exe=$(${pkgs.coreutils}/bin/readlink "/proc/$pid/exe" 2>/dev/null) || exe=
        exe=''${exe% (deleted)}; exe=''${exe##*/}
        comm=$(${pkgs.coreutils}/bin/cat "/proc/$pid/comm" 2>/dev/null) || comm=
        for name in "''${names[@]}"; do
          if [ "$exe" = "$name" ] || [ "$comm" = "$name" ]; then
            pids+=("$pid")
            [[ " ''${shown[*]-} " == *" $name "* ]] || shown+=("$name")
            break
          fi
        done
      done
      [ ''${#pids[@]} -gt 0 ] || return 0
      echo "Closing ''${shown[*]} first (it keeps its data on $DIR)..."
      kill "''${pids[@]}" 2>/dev/null || true
      local _ alive
      for _ in $(${pkgs.coreutils}/bin/seq 30); do
        alive=0
        for pid in "''${pids[@]}"; do kill -0 "$pid" 2>/dev/null && alive=1; done
        [ "$alive" -eq 0 ] && return 0
        ${pkgs.coreutils}/bin/sleep 0.5
      done
      echo "''${shown[*]} did not close within 15 s." >&2
    }

    do_lock() {
      if is_mounted; then
        close_apps
        # Stopping the mount unit stops everything that BindsTo it first (Open WebUI, ...)
        # and then unmounts.
        if ! "$SUDO" "$SYSTEMCTL" stop "$MOUNT_UNIT" || is_mounted; then
          echo "Could not unmount $DIR — something is still using it:" >&2
          "$SUDO" ${pkgs.psmisc}/bin/fuser -vm "$DIR" >&2 || true
          echo "Close it (e.g. quit opencode, or a terminal sitting in $DIR) and run private-local -u again." >&2
          exit 1
        fi
      fi
      if is_open; then
        "$SUDO" "$CRYPTSETUP" close "$MAPPER" || { echo "Could not lock the partition." >&2; exit 1; }
      fi
      "$SUDO" ${pkgs.coreutils}/bin/rmdir "$DIR" 2>/dev/null || true
      echo "Locked."
    }

    case "''${1-}" in
      -h|--help)  usage; exit 0 ;;
      -u|--lock|--unmount)  do_lock; exit 0 ;;
      -s|--status)
        if is_mounted; then
          echo "Unlocked at $DIR"
          "$DF" -h --output=used,avail,size "$DIR" | ${pkgs.coreutils}/bin/tail -1 | ${pkgs.gawk}/bin/awk '{print "  used " $1 ", " $2 " free of " $3}'
        elif is_open; then
          echo "Opened but not mounted (run private-local to mount, or -u to lock)."
        else
          echo "Locked."
        fi
        exit 0
        ;;
      -n|--no-open)  NO_OPEN=1; do_unlock; exit 0 ;;
      "")  do_unlock; exit 0 ;;
      *)   usage >&2; exit 1 ;;
    esac
  '';
in
{
  options.customConfig.hardware.privateLocal = with lib; {
    enable = mkEnableOption ''
      the `private-local` command: a manually unlocked LUKS partition with its own
      passphrase. Never unlocked at boot or on access'';
    device = mkOption {
      type = types.str;
      default = "/dev/disk/by-partlabel/private-local";
      description = "The LUKS partition.";
    };
    mapperName = mkOption {
      type = types.str;
      default = "private-local";
      description = "Name of the opened device under /dev/mapper.";
    };
    mountPoint = mkOption {
      type = types.str;
      default = "/mnt/private-local";
      description = ''
        Where `private-local` mounts it. Created on unlock and removed on lock, so no
        empty directory is left for a stray write to land on the root disk.
      '';
    };
    closeOnLock = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "simplex" "kiwix-serve" ];
      description = ''
        Desktop apps that keep data on the partition, so `private-local -u` quits them
        (SIGTERM) before unmounting instead of refusing. Each entry must equal the file
        name of the executable (`/proc/<pid>/exe`) or the process name (`/proc/<pid>/comm`)
        of a process holding the mount; nothing else is touched. A nixpkgs-wrapped binary
        shows as `.<name>-wrapped` in both.
        Services don't belong here: they `bindsTo` the mount unit and stop with it. Apps
        add themselves (programs/simplex.nix).
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ privateLocalCmd pkgs.cryptsetup ];

    # Reached only by `private-local`, never at boot. BindsTo the mount so it goes
    # inactive on lock, and the next unlock starts everything again.
    systemd.targets.private-local = {
      description = "Services that keep their data on the private-local partition";
      bindsTo = [ mountUnit ];
      after = [ mountUnit ];
    };
  };
}
