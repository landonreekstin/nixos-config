# ~/nixos-config/modules/nixos/programs/simplex.nix
{ config, pkgs, lib, ... }:

# SimpleX Chat (desktop), with its whole state on a manually unlocked partition.
#
# With `private.dir` set (gaming-pc, blaney-pc: on `private-local`, see
# modules/nixos/hardware/private-local.nix), the app's two state folders are home-manager
# symlinks onto that partition:
#   ~/.local/share/simplex  ->  <private.dir>/data     (the database, files, keys)
#   ~/.config/simplex       ->  <private.dir>/config   (app settings)
# and its scratch folder (Java's /tmp/simplex: database exports, decrypted files) is moved
# to <private.dir>/tmp. Every way of starting it (app menu, `simplex-chat-desktop`) goes
# through a guard that refuses while the partition is locked: from a terminal it says so
# and exits; from the menu it asks whether to unlock it now (a terminal running
# `private-local -n`) and only starts SimpleX once it is mounted. The links are never
# written through dangling, and even if they were, the mountpoint itself only exists
# while it is mounted, so nothing can land on the unencrypted disk.
#
# SimpleX picks these paths itself (apps/multiplatform/.../Platform.desktop.kt:
# $XDG_DATA_HOME/simplex, $XDG_CONFIG_HOME/simplex; Files.desktop.kt: java.io.tmpdir).
# Symlinks rather than XDG_* overrides, so links it opens (xdg-open, browser) still see
# the user's normal config.
let
  cfg = config.customConfig.programs.simplex;
  priv = cfg.private;
  usePrivate = priv.dir != null;
  userName = config.customConfig.user.name;
  terminal = config.customConfig.apps.programs.terminal.command;
  dirs = { data = "${priv.dir}/data"; config = "${priv.dir}/config"; tmp = "${priv.dir}/tmp"; };

  base = pkgs.simplex-chat-desktop;

  guard = pkgs.writeShellScript "simplex-chat-desktop-guard" ''
    set -u
    MP=${lib.escapeShellArg priv.mountPoint}
    mounted() { ${pkgs.util-linux}/bin/mountpoint -q "$MP"; }

    if ! mounted; then
      if [ -t 0 ] || [ -z "''${DISPLAY-}''${WAYLAND_DISPLAY-}" ]; then
        echo "SimpleX: $MP is locked, and SimpleX keeps its chats there." >&2
        echo "         Unlock it first: ${priv.unlockCommand}" >&2
        exit 1
      fi
      ${lib.optionalString (priv.device != null) ''
        if [ ! -e ${lib.escapeShellArg priv.device} ]; then
          ${pkgs.zenity}/bin/zenity --error --title "SimpleX Chat" \
            --text "SimpleX keeps your chats on your private drive, and it isn't there.\n\nPlug it in, then open SimpleX again." 2>/dev/null
          exit 1
        fi
      ''}
      ${pkgs.zenity}/bin/zenity --question --title "SimpleX Chat" \
        --text "SimpleX keeps your chats on your private drive, and it is locked.\n\nUnlock it now?" \
        --ok-label "Unlock" --cancel-label "Cancel" 2>/dev/null || exit 1
      ${lib.optionalString (terminal != "") ''
        # shellcheck disable=SC2086
        ${terminal} ${priv.unlockCommand} -n 2>/dev/null
      ''}
      # The terminal may return before the unlock finishes (or never ran it): wait a bit.
      for _ in $(${pkgs.coreutils}/bin/seq 1 5); do
        mounted && break
        ${pkgs.coreutils}/bin/sleep 1
      done
      if ! mounted; then
        ${pkgs.zenity}/bin/zenity --error --title "SimpleX Chat" \
          --text "Your private drive is still locked, so SimpleX was not opened." 2>/dev/null
        exit 1
      fi
    fi

    ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg dirs.data} ${lib.escapeShellArg dirs.config} ${lib.escapeShellArg dirs.tmp} || exit 1
    ${pkgs.coreutils}/bin/chmod 0700 ${lib.escapeShellArg priv.dir}
    export JAVA_TOOL_OPTIONS="-Djava.io.tmpdir=${dirs.tmp}''${JAVA_TOOL_OPTIONS:+ $JAVA_TOOL_OPTIONS}"
    exec ${base}/bin/simplex-chat-desktop "$@"
  '';

  # Same package, but bin/simplex-chat-desktop is the guard. The .desktop file runs it by
  # name (Exec=simplex-chat-desktop), so the app menu goes through the guard as well.
  guarded = pkgs.symlinkJoin {
    name = "simplex-chat-desktop-private-${base.version}";
    paths = [ base ];
    postBuild = ''
      rm $out/bin/simplex-chat-desktop
      ln -s ${guard} $out/bin/simplex-chat-desktop
    '';
    inherit (base) meta;
  };
in
{
  options.customConfig.programs.simplex = with lib; {
    enable = mkEnableOption "SimpleX Chat (desktop)";
    private = {
      dir = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "/mnt/private-local/simplex";
        description = ''
          Where SimpleX keeps everything (database, files, settings). Must be under
          `private.mountPoint`: SimpleX then refuses to start while it is not mounted. null
          leaves it in ~/.local/share/simplex and ~/.config/simplex.
        '';
      };
      mountPoint = mkOption {
        type = types.str;
        default = config.customConfig.hardware.privateLocal.mountPoint;
        defaultText = literalExpression "config.customConfig.hardware.privateLocal.mountPoint";
        description = "The (manually unlocked) filesystem `private.dir` lives on.";
      };
      device = mkOption {
        type = types.nullOr types.str;
        default = if config.customConfig.hardware.privateLocal.enable
          then config.customConfig.hardware.privateLocal.device else null;
        defaultText = literalExpression "config.customConfig.hardware.privateLocal.device (when enabled)";
        description = ''
          The partition behind it. While it is absent (e.g. a USB stick not plugged in) the
          app menu says so instead of offering to unlock it. null skips that check.
        '';
      };
      unlockCommand = mkOption {
        type = types.str;
        default = "private-local";
        description = "What unlocks it (run as-is to tell the user, and with `-n` from the menu).";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = lib.optionals usePrivate [
      {
        assertion = lib.hasPrefix "${priv.mountPoint}/" priv.dir;
        message = "customConfig.programs.simplex.private.dir must be under ${priv.mountPoint}.";
      }
      {
        assertion = priv.unlockCommand != "private-local" || config.customConfig.hardware.privateLocal.enable;
        message = "customConfig.programs.simplex.private needs customConfig.hardware.privateLocal.enable.";
      }
      {
        assertion = config.customConfig.homeManager.enable;
        message = "customConfig.programs.simplex.private needs home-manager (it symlinks SimpleX's folders).";
      }
    ];

    environment.systemPackages = [ (if usePrivate then guarded else base) ];

    # `private-local -u` quits SimpleX instead of refusing to lock while it is open. Its
    # executable is the AppImage's usr/bin/simplex (process name AppRun; the JVM runs in it).
    customConfig.hardware.privateLocal.closeOnLock =
      lib.mkIf (usePrivate && priv.unlockCommand == "private-local") [ "simplex" ];

    home-manager.users.${userName} = lib.mkIf (usePrivate && config.customConfig.homeManager.enable)
      ({ config, ... }: {
        xdg.dataFile.simplex.source = config.lib.file.mkOutOfStoreSymlink dirs.data;
        xdg.configFile.simplex.source = config.lib.file.mkOutOfStoreSymlink dirs.config;
      });
  };
}
