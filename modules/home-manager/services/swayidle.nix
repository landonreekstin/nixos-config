# ~/nixos-config/modules/home-manager/services/swayidle.nix
{ config, pkgs, lib, customConfig, ... }:

let
  isHyprland = lib.elem "hyprland" customConfig.desktop.environments;
  idleCfg = customConfig.desktop.idle;
  # Reference the configured swaylock package (may be swaylock-effects from theme).
  # Idle/explicit locks run in background (&) so swayidle's -w flag doesn't block it
  # from firing subsequent timeouts (e.g. dpms off) or resume commands while locked.
  # before-sleep is the one exception: see lockBeforeSleep.
  swaylockBin = "${config.programs.swaylock.package}/bin/swaylock";
  playerctlBin = "${pkgs.playerctl}/bin/playerctl";
  pactlBin = "${pkgs.pulseaudio}/bin/pactl";
  grepBin = "${pkgs.gnugrep}/bin/grep";
  pidofBin = "${pkgs.procps}/bin/pidof";
  # Lock now: with the live Hyprland desktop's own lock screen when it has one
  # (hyprDesktops.<name>.lockCommand, e.g. xbox360's shell), else swaylock.
  desktopLib = import ../hyprland/desktops/lib.nix { inherit lib; };
  desktopLocks = lib.filter (n: config.hyprDesktops.${n}.lockCommand or null != null)
    customConfig.homeManager.hyprland.desktops.enabled;
  # Already locked by swaylock (a desktop's own swaylock wrapper included): done.
  lockScript = pkgs.writeShellScript "lock-now" ''
    ${pidofBin} swaylock >/dev/null && exit 0
    ${lib.optionalString (desktopLocks != [ ]) ''
      case "${desktopLib.current}" in
        ${lib.concatMapStrings (n: "${n}) exec ${config.hyprDesktops.${n}.lockCommand} ;;\n") desktopLocks}
      esac
    ''}
    exec ${swaylockBin}
  '';
  # before-sleep (lid close): upstream swaylock, not the theme's swaylock-effects.
  # After an s2idle resume swaylock-effects 1.7.0.0 stopped redrawing on Hyprland
  # (no ring or key feedback, while still taking input); upstream swaylock redraws
  # fine (asus-laptop, 2026-12-31). It reads the live theme config (night-mode
  # swaps it) filtered to the options upstream knows, since it refuses unknown
  # ones; clock, blur, screenshots, fade and grace are effects-only.
  # It blocks until the screen is really locked (-f forks only once the session
  # lock is acquired), so swayidle -w holds the suspend until then, and the ring
  # stays visible while idle so the lock shows before anything is typed.
  # A desktop's own lockCommand has no -f, so it stays backgrounded.
  upstreamSwaylockOptions = [
    "color" "ignore-empty-password" "show-failed-attempts" "image" "scaling" "tiling"
    "show-keyboard-layout" "hide-keyboard-layout" "disable-caps-lock-text"
    "indicator-caps-lock" "indicator-idle-visible" "no-unlock-indicator"
    "font" "font-size" "indicator-radius" "indicator-thickness"
    "indicator-x-position" "indicator-y-position" "line-uses-inside" "line-uses-ring"
  ] ++ lib.concatMap (part: map (state: "${part}${state}-color") [ "" "-clear" "-caps-lock" "-ver" "-wrong" ])
    [ "inside" "line" "ring" "text" ]
  ++ [ "bs-hl-color" "caps-lock-bs-hl-color" "caps-lock-key-hl-color" "key-hl-color"
       "layout-bg-color" "layout-border-color" "layout-text-color" "separator-color" ];
  liveSwaylockConfig = "${config.xdg.configHome}/swaylock/config";
  lockBeforeSleep = pkgs.writeShellScript "lock-before-sleep" ''
    ${pidofBin} swaylock >/dev/null && exit 0
    ${lib.optionalString (desktopLocks != [ ]) ''
      case "${desktopLib.current}" in
        ${lib.concatMapStrings (n: "${n}) ${config.hyprDesktops.${n}.lockCommand} & exit 0 ;;\n") desktopLocks}
      esac
    ''}
    conf="''${XDG_RUNTIME_DIR:-/tmp}/swaylock-sleep.conf"
    {
      [ -r "${liveSwaylockConfig}" ] && ${grepBin} -E '^(${lib.concatStringsSep "|" upstreamSwaylockOptions})(=|$)' "${liveSwaylockConfig}"
      echo indicator-idle-visible
    } > "$conf"
    exec ${pkgs.swaylock}/bin/swaylock -C "$conf" -f
  '';
  # Script that skips locking if any MPRIS player is active (Spotify, browser media,
  # Jellyfin in Librewolf, etc.), if audio is actively playing, or if a mic is open.
  # All binaries use full nix store paths — swayidle runs with a minimal PATH (bash only).
  lockIfIdle = pkgs.writeShellScript "lock-if-idle" ''
    # Skip if any MPRIS player is currently playing (Spotify, browser media sessions)
    ${playerctlBin} -a status 2>/dev/null | ${grepBin} -q Playing && exit 0
    # Skip if any sink-input is actively running (playing audio, not just paused/corked)
    ${pactlBin} list sink-inputs 2>&1 | ${grepBin} -q "State: RUNNING" && exit 0
    # Skip if any app has an active microphone input (Discord/video calls)
    ${pactlBin} list short source-outputs 2>/dev/null | ${grepBin} -q . && exit 0
    # Lock if not already locked
    ${lockScript} &
  '';
  # Unconditional lock (before-sleep, explicit lock events)
  lockNow = "${lockScript} &";
in
{
  # On Hyprland with systemd.enable=false, WAYLAND_DISPLAY isn't in the systemd environment
  # at boot. After hyprland/functional.nix imports it via dbus-update-activation-environment,
  # we explicitly start the service so the ConditionEnvironment check passes.
  wayland.windowManager.hyprland.extraConfig = lib.mkIf (isHyprland && (idleCfg.lockTimeout != null || idleCfg.sleepTimeout != null)) ''
    exec-once = systemctl --user start swayidle
  '';

  # Prevent swayidle from auto-starting in non-Hyprland sessions (e.g. KDE).
  # The service is started explicitly by Hyprland's exec-once instead.
  systemd.user.services.swayidle.Install.WantedBy = lib.mkIf (isHyprland && (idleCfg.lockTimeout != null || idleCfg.sleepTimeout != null)) (lib.mkForce []);

  services.swayidle = lib.mkIf (isHyprland && (idleCfg.lockTimeout != null || idleCfg.sleepTimeout != null)) {
    enable = true;
    timeouts =
      lib.optional (idleCfg.lockTimeout != null) {
        timeout = idleCfg.lockTimeout;
        # Use media-aware lock: skip if media is playing or mic is active
        command = "${lockIfIdle}";
      }
      ++ lib.optional (idleCfg.sleepTimeout != null) {
        timeout = idleCfg.sleepTimeout;
        command = "/run/current-system/sw/bin/hyprctl dispatch dpms off";
        resumeCommand = "/run/current-system/sw/bin/hyprctl dispatch dpms on";
      };
    # HM 26.05 takes events as an attrset keyed by event name; the old list form
    # is still coerced, but with a warning on every eval.
    events = {
      # Lock unconditionally on sleep/explicit lock — don't skip for media
      before-sleep = "${lockBeforeSleep}";
      lock = lockNow;
    };
  };
}
