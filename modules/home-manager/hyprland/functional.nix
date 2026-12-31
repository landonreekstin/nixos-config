# ~/nixos-config/modules/home-manager/hyprland/functional.nix

{ config, pkgs, lib, customConfig, ... }:

let
  apps = customConfig.apps.programs;
  # Super+Tab window overview (pkgs/hypr-overview): live thumbnails of every
  # window on every monitor, from all workspaces. Click one, or hold Super and
  # tap Tab, letting go to switch. A functional exec-once line, so the daemon
  # lives as long as the compositor and survives `hypr-desktop switch`.
  hyprOverview = pkgs.callPackage ../../../pkgs/hypr-overview { };
  desktopLib = import ./desktops/lib.nix { inherit lib; };

  # Laptop Fn brightness keys (hardware.display.backlight / hardware.kbdBacklight).
  # Screen: exponential steps (fine at the dark end) with a 1 % floor so it never
  # goes fully black, plus an OSD in the swaync "brightness" style. The Waybar
  # backlight module follows the sysfs value on its own.
  brightnessStep = pkgs.writeShellScript "brightness-step" ''
    bc=${pkgs.brightnessctl}/bin/brightnessctl
    max=$($bc max)
    # The floor is a raw value: `-n 1%` (with a space) leaves -n's optional
    # argument empty, and `--min-value=1%` under -e floors at ~0.005 %, i.e. black.
    floor=$(( max / 100 ))
    case "$1" in
      +*) $bc -q -e --min-value="$floor" set "''${1#+}%+" ;;
      -*) $bc -q -e --min-value="$floor" set "''${1#-}%-" ;;
    esac
    # Linear percent, the same figure the Waybar backlight module shows.
    pct=$(( $($bc get) * 100 / max ))
    ${pkgs.libnotify}/bin/notify-send -a brightness -t 1500 \
      -h string:x-canonical-private-synchronous:brightness -h "int:value:$pct" \
      "Screen brightness" "$pct%" || true
  '';
  kbdBrightness = dir: "${pkgs.brightnessctl}/bin/brightnessctl -q -d asus::kbd_backlight set ${dir} && pkill -RTMIN+8 waybar";

  # Hyprland desktops that run without the shared waybar (desktops/lib.nix `waybar`).
  barless = lib.filter (n: n != customConfig.homeManager.hyprland.desktops.default
    && !config.hyprDesktops.${n}.waybar) customConfig.homeManager.hyprland.desktops.enabled;

  # XWayland's primary output, by the same rule as xfce/monitors.nix: the monitor
  # named "main", else the first enabled one. XWayland sets no primary itself and
  # lists outputs in its own order, so Wine games (War Thunder) opened fullscreen on
  # whichever came first — on gaming-pc a portrait side monitor. Connector names only:
  # xrandr can't resolve a `desc:` identifier.
  xwaylandPrimary =
    let
      enabled = lib.filter (m: m.enabled) customConfig.desktop.monitors;
      main = lib.findFirst (m: m.name == "main") null enabled;
      mon = if main != null then main else if enabled != [ ] then lib.head enabled else null;
    in
    if mon != null && !(lib.hasPrefix "desc:" mon.identifier) then mon.identifier else null;

  # KDE apps resolve a file's default handler through ksycoca — KDE's binary
  # service cache — and NOT through mimeapps.list. kbuildsycoca6 enumerates the
  # installed applications by walking ''${XDG_MENU_PREFIX}applications.menu, so
  # with no prefix set it looks for a plain "applications.menu", which neither
  # plasma-workspace nor KF6 kservice ships. It then silently builds a cache
  # holding ZERO applications, KApplicationTrader::preferredService() returns
  # null for every MIME type, and Dolphin falls back to the "Open With" dialog on
  # every double-click. (Links keep working because those leave through xdg-open
  # / the GTK portal, which reads mimeapps.list directly and never uses ksycoca.)
  #
  # Plasma sessions set this to "plasma-" and XFCE to "xfce-"; Hyprland sets
  # nothing. Point it at whichever menu file this host actually installs. A host
  # with neither DE gets a generic /etc/xdg/menus/applications.menu from
  # modules/nixos/desktop/hyprland.nix instead, and wants no prefix here.
  xdgMenuPrefix =
    if lib.elem "kde" customConfig.desktop.environments then "plasma-"
    else if lib.elem "xfce" customConfig.desktop.environments then "xfce-"
    else null;

  # Generates the keybinds for one user application from customConfig.apps.programs.
  #
  # Every app gets "<mods>, <key>" to launch it, plus (unless newWs = false) a
  # "<mods> SHIFT, <key>" variant that jumps to an empty workspace first.
  #
  # An app whose command is empty is skipped entirely, so removing an application
  # from customConfig removes its keybind too rather than leaving a bind that
  # fails silently.
  mkAppBinds =
    { key
    , role
    , mods ? "$mainMod"
    , shiftMods ? "${mods} SHIFT"
    , inTerminal ? false
    , newWs ? true
    }:
    let
      app = apps.${role};
      cmd = if inTerminal then "$terminal -e ${app.command}" else app.command;
    in
      lib.optionals (app.command != "") (
        [ "${mods}, ${key}, exec, ${cmd}" ]
        ++ lib.optionals newWs [
          "${shiftMods}, ${key}, workspace, emptym"
          "${shiftMods}, ${key}, exec, ${cmd}"
        ]
      );

  # Helper function to generate Hyprland monitor configuration
  generateMonitorConfig = monitor:
    let
      # Determine if identifier should use desc: prefix
      identifierString = 
        if lib.strings.hasPrefix "desc:" monitor.identifier
        then monitor.identifier
        else if (lib.strings.hasInfix " " monitor.identifier) || (lib.strings.hasInfix "." monitor.identifier)
        then "desc:${monitor.identifier}"
        else monitor.identifier;
      
      # Build transform string
      transformString = if monitor.transform != null then ", transform,${monitor.transform}" else "";
    in
    "${identifierString}, ${monitor.resolution}, ${monitor.position}, ${monitor.scale}${transformString}";

  # A 0.1-second silent WAV (48kHz stereo 16-bit) built at eval time.
  # Played at login to initialize WirePlumber's mixer node for HDMI pro-audio sinks.
  # Without an audio stream, wpctl get-volume returns hardware level (1.00) instead of
  # the WirePlumber software volume, causing the waybar audio widget to show 100%.
  initSilenceWav = pkgs.runCommand "init-silence.wav" {
    buildInputs = [ pkgs.sox ];
  } ''
    ${pkgs.sox}/bin/sox -n -r 48000 -c 2 -b 16 $out trim 0 0.1
  '';

  # Script to move the active window to a new workspace on the same monitor.
  # When Hyprland creates a new workspace via movetoworkspace, it may assign it
  # to the TV (which has no workspaces) rather than the current monitor.
  # Fix: move silently, then only relocate to the correct monitor if it drifted.
  moveToNewWsOnMonitor = pkgs.writeShellScriptBin "move-to-new-ws-on-monitor" ''
    monitor=$(${pkgs.hyprland}/bin/hyprctl -j activeworkspace | ${pkgs.jq}/bin/jq -r '.monitor')
    workspaces_json=$(${pkgs.hyprland}/bin/hyprctl -j workspaces)
    last_ws=$(echo "$workspaces_json" | ${pkgs.jq}/bin/jq -r \
      --arg mon "$monitor" \
      '[.[] | select(.monitor == $mon) | .id] | sort | last // 0')
    next_ws=$((last_ws + 1))
    # Skip any workspace IDs that already exist (on any monitor) to avoid
    # dragging another monitor's workspace and its windows to this monitor.
    while echo "$workspaces_json" | ${pkgs.jq}/bin/jq -e --argjson id "$next_ws" 'map(.id) | contains([$id])' > /dev/null 2>&1; do
      next_ws=$((next_ws + 1))
    done
    ${pkgs.hyprland}/bin/hyprctl dispatch movetoworkspacesilent "$next_ws"
    ${pkgs.hyprland}/bin/hyprctl dispatch workspace "$next_ws"
  '';

  # Stream-wall workspaces. A Hyprland named workspace lives on exactly one
  # monitor, so a wall per monitor means a workspace per wall. Wall 1 keeps the
  # bare name `streams` it was introduced with; the rest are suffixed. The same
  # ordering numbers the windows for stream-audio — see scripts/stream-wall.nix.
  streamWallWorkspace = n: if n == 1 then "streams" else "streams-${toString n}";

  launcherEnabled = customConfig.desktop.hyprland.launcher.enable;

  # Filter autostart entries for Hyprland and build exec-once commands
  hyprlandAutostart = lib.filter (app:
    app.desktops == [] || lib.elem "hyprland" app.desktops
  ) customConfig.desktop.autostart;

  # Use [workspace N silent] prefix only when no windowClass is provided.
  # When windowClass is set, workspace assignment is handled by windowrule (more reliable for XWayland).
  mkExecOnce = app:
    if app.workspace != null && app.windowClass == null
    then "[workspace ${toString app.workspace} silent] ${app.command}"
    else app.command;

  # Generate windowrule lines for apps with both windowClass and workspace set
  autostartWindowRules = lib.concatMapStrings (app:
    lib.optionalString (app.windowClass != null && app.workspace != null)
      "windowrule = workspace ${toString app.workspace} silent, match:class ^(${app.windowClass})$\n"
  ) hyprlandAutostart;

  # Generate windowrule lines for utility workspace apps
  utilityWindowRules = lib.concatMapStrings (app:
    "windowrule = workspace special:ckb silent, match:class ^(${app.windowClass})$\n"
  ) customConfig.desktop.hyprland.utilityApps;

  # Empty submap activated while hyprland-keys is open.
  # Prevents all Hyprland keybinds from firing so the user can explore
  # binds safely. The app activates/deactivates it via hyprctl IPC.
  # Emergency fallback bind: Escape resets + kills a stale process.
  hyprlandKeysSubmap = ''
    submap = hyprland-keys
    bind = , escape, exec, hyprctl dispatch submap reset && pkill -f hyprland-keys
    submap = reset
  '';

  # Get the wayvnc target monitor description
  wayvncTargetMonitor =
    if customConfig.desktop.wayvnc.enable && customConfig.desktop.wayvnc.targetMonitor != null
    then 
      let 
        targetMon = lib.findFirst 
          (m: m.name == customConfig.desktop.wayvnc.targetMonitor) 
          null 
          customConfig.desktop.monitors;
      in
        if targetMon != null 
        then if lib.strings.hasPrefix "desc:" targetMon.identifier
             then targetMon.identifier
             else if (lib.strings.hasInfix " " targetMon.identifier) || (lib.strings.hasInfix "." targetMon.identifier)
             then "desc:${targetMon.identifier}"
             else targetMon.identifier
        else null
    else null;

in
{
  imports = [
    # Import scripts
    ../scripts/set-wayvnc-output.nix
    ../scripts/hyprland-keys.nix
    ../scripts/toggle-monitor.nix
    ../scripts/stream-wall.nix
  ];

  config = lib.mkIf ((customConfig.desktop.enable) && (lib.elem "hyprland" customConfig.desktop.environments)) {

    # KDE's kded6 "gtkconfig" module rewrites ~/.gtkrc-2.0, gtk-{3,4}.0/colors.css,
    # gtk-3.0/gtk.css and xsettingsd.conf each time kded6 starts, and any KDE app
    # opened under Hyprland (Ark, Dolphin, ...) starts it. Every running GTK client
    # reloads on that and crashed in the file-monitor callback (2026-10-19: both
    # waybars, nm-applet and the GTK portal at once). It also replaces home-manager's
    # ~/.gtkrc-2.0 symlink, so the next activation trips over the backup. GTK theming
    # is home-manager's job here (gtk.*), so switch the module off. kwriteconfig6
    # sets the one key and keeps the file writable for the rest of KDE. Note that
    # kded6 (KF 6.26) still reads kded5rc: the same key in kded6rc is ignored.
    home.activation.disableKdedGtkconfig = lib.mkIf config.gtk.enable (
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        run ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 --file kded5rc \
          --group Module-gtkconfig --key autoload false
      ''
    );

    # -------------------------------------------------------------------------- #
    # Functional Services
    # -------------------------------------------------------------------------- #
    services.swaync = {
      enable = true;
    };

    services.cliphist = {
      enable = true;
    };

    # -------------------------------------------------------------------------- #
    # Hyprland Functional Configuration
    # -------------------------------------------------------------------------- #
    wayland.windowManager.hyprland = {
      enable = true;
      package = null; # Assuming you manage Hyprland package via NixOS config

      #enableNvidiaPatches = true; no longer has any effect

      systemd.enable = false;

      extraConfig = autostartWindowRules + utilityWindowRules + hyprlandKeysSubmap;

      settings = {
        # Variables for tools and modifiers
        "$mainMod" = "SUPER";
        "$altMod" = "ALT";
        "$ctrlMod" = "CONTROL";
        "$terminal" = lib.mkDefault apps.terminal.command;
        "$fileManager" = lib.mkDefault apps.fileManager.command;
        "$menu" = "rofi -show drun";

        # Monitor configuration from customConfig
        monitor = lib.mkDefault (
          let
            enabledMonitors = lib.filter (m: m.enabled) customConfig.desktop.monitors;
          in
            if (lib.length enabledMonitors) > 0
            then map generateMonitorConfig enabledMonitors
            else [ ",preferred,auto,1" ] # Default catch-all for single monitor systems
        );

        # exec-once: For functional startup applications
        "exec-once" = lib.mkDefault (
          (lib.optionals customConfig.desktop.wayvnc.enable [
            "${pkgs.wayvnc}/bin/wayvnc --render-cursor localhost 5900"
          ] ++ lib.optionals (customConfig.desktop.wayvnc.enable && wayvncTargetMonitor != null) [
            "set-wayvnc-output \"${wayvncTargetMonitor}\" > /tmp/set-wayvnc-output.log 2>&1"
          ])
          ++ (map mkExecOnce hyprlandAutostart)
          ++ (map (app: app.command) customConfig.desktop.hyprland.utilityApps)
          ++ lib.optionals customConfig.homeManager.services.hyprsunset.enable [
            "hyprsunset-init"
          ]
          ++ [ "${hyprOverview}/bin/hypr-overview > /tmp/hypr-overview.log 2>&1" ]
          ++ [
            # Import Wayland session vars into systemd/dbus so user services can use them
            "dbus-update-activation-environment --systemd WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP XDG_MENU_PREFIX"
            # Launch waybar via wrapper — splits main/launcher into separate processes
            "sleep 1 && $HOME/.local/bin/waybar-start > /tmp/waybar-start.log 2>&1"
            # Re-apply persisted monitor on/off state (runs after waybar so it can restart cleanly)
            "sleep 2 && restore-monitors"
            # Keep persisted monitor state applied across config reloads (e.g. after a rebuild),
            # not just at startup — watches Hyprland's event socket for configreloaded events.
            "monitor-state-watcher > /tmp/monitor-state-watcher.log 2>&1 &"
            # Initialize WirePlumber mixer by playing silent audio, then refresh waybar.
            # Without this, wpctl get-volume returns 1.00 on HDMI pro-audio sinks until
            # real audio plays, causing the volume widget to display 100% at boot.
            "sleep 3 && ${pkgs.pulseaudio}/bin/paplay --volume=0 ${initSilenceWav} && pkill -RTMIN+11 waybar"
            # Wallpaper daemon. Which one is a functional decision — see
            # customConfig.desktop.hyprland.wallpaperEngine. A theme that wants
            # to change wallpaper at runtime needs awww, because hyprpaper 0.8.x
            # dropped its IPC socket and can only be restarted.
            (if customConfig.desktop.hyprland.wallpaperEngine == "awww"
             then "${pkgs.awww}/bin/awww-daemon &"
             else "${pkgs.hyprpaper}/bin/hyprpaper &")
            "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1 &"
            "${pkgs.networkmanagerapplet}/bin/nm-applet &"
          ]
          ++ lib.optionals (xwaylandPrimary != null) [
            "sleep 3 && ${pkgs.xrandr}/bin/xrandr --output ${xwaylandPrimary} --primary"
          ]
        );

        # XWayland fractional scaling fix — render at native pixels, not logical resolution.
        # Without this, XWayland apps (Steam, games) render at the scaled logical size
        # and get upscaled by Hyprland, causing blurry UI and wrong game resolutions.
        xwayland = {
          force_zero_scaling = true;
        };

        # Environment variables
        env = [
          "XCURSOR_SIZE,24"

          # Which platform-theme plugin Qt loads. This decides whether KDE apps
          # (Dolphin, Gwenview, Okular, Kate, Konsole) get a palette at all: name a
          # plugin that is not installed and Qt silently applies NONE, leaving every
          # Qt app in the default LIGHT Fusion colours next to this session's dark GTK
          # ones. That is exactly what happened — this said "qt6ct" and the theme layer
          # then overrode it with "qt5ct", and NEITHER qt6ct nor qt5ct is packaged on any
          # host here, so both were dead and the light look read as deliberate.
          #
          # "kde" is registered by plasma-integration, which every host running Hyprland
          # here has: from Plasma on the KDE hosts, and from customConfig.apps.kdeSuite
          # on the ones that dropped it. It reads the colour scheme from kdeglobals, so
          # the theme layer only has to pick the widget style.
          "QT_QPA_PLATFORMTHEME,kde"
          "LIBVA_DRIVER_NAME,nvidia"
          "__GLX_VENDOR_LIBRARY_NAME,nvidia"
          # Tell GTK/Steam to not apply their own scaling on top of XWayland's native pixels
          "GDK_SCALE,1"
          "STEAM_FORCE_DESKTOPUI_SCALING,1"
          # NixOS sets this to force xdg-open through the portal, but the portal
          # shows an app-chooser dialog even when mimeapps.list has a clear default.
          # Unsetting it restores the direct mimeapps.list lookup which works correctly.
          "NIXOS_XDG_OPEN_USE_PORTAL,"
        ] ++ lib.optional (xdgMenuPrefix != null) "XDG_MENU_PREFIX,${xdgMenuPrefix}"
          ++ lib.optional (customConfig.desktop.hyprland.drmDevice != null)
            "AQ_DRM_DEVICES,${customConfig.desktop.hyprland.drmDevice}";

        # Input settings
        input = {
          kb_layout = "us";
          kb_variant = "";
          kb_model = "";
          kb_options = "";
          kb_rules = "";
          follow_mouse = 1;
          touchpad = {
            natural_scroll = lib.mkDefault customConfig.hardware.touchpad.naturalScroll;
          };
          sensitivity = 0;
        };

        # Functional general settings
        general = {
          layout = "dwindle"; # Default layout
          allow_tearing = false;
        };

        # Layout-specific settings (functional behavior)
        # dwindle:pseudotile was removed in Hyprland 0.55 — pseudotiling is now
        # only a per-window thing (the `pseudo` window-rule effect and the
        # togglepseudo dispatcher, which SUPER+P below still uses).
        dwindle = {
          preserve_split = true;
        };
        master = {
          # new_is_master = true; # Example if you used this
        };

        # Gestures settings (removed in newer Hyprland versions)
        # gestures = {
        #   workspace_swipe = false;
        # };

        # Miscellaneous functional settings
        misc = {
          force_default_wallpaper = -1; # Important if another tool handles wallpaper
          disable_hyprland_logo = true;
        };

        # vfr moved from misc: to debug: in Hyprland 0.55. Kept off for the same
        # reason it always was — it prevents damage-tracking artifacts here (black
        # lines, stale pixels). Upstream now labels this a debug-only knob, so if
        # a later version fixes the artifacts this should go back to the default
        # (true) rather than being carried forever.
        debug = {
          vfr = false;
        };

        # Held-key repeat: dim/brighten the focused screen (screen-dim.nix).
        binde = lib.optionals customConfig.homeManager.services.screenDim.enable [
          "$ctrlMod $mainMod, Next, exec, screen-dim -5"
          "$ctrlMod $mainMod, Prior, exec, screen-dim +5"
          # The numpad's PgDn/PgUp (NumLock off) are different keysyms.
          "$ctrlMod $mainMod, KP_Next, exec, screen-dim -5"
          "$ctrlMod $mainMod, KP_Prior, exec, screen-dim +5"
        ];

        # Laptop Fn brightness keys: repeat while held, and work on the lock screen.
        # Shift + an "up" key goes down instead: asus-laptop's Fn+F7 and Fn+F2 (the
        # "down" keys) are dead in hardware and send no keysym at all.
        bindel = lib.optionals customConfig.hardware.display.backlight.enable [
          ", XF86MonBrightnessUp, exec, ${brightnessStep} +5"
          ", XF86MonBrightnessDown, exec, ${brightnessStep} -5"
          "SHIFT, XF86MonBrightnessUp, exec, ${brightnessStep} -5"
        ] ++ lib.optionals customConfig.hardware.kbdBacklight.enable [
          ", XF86KbdBrightnessUp, exec, ${kbdBrightness "+1"}"
          ", XF86KbdBrightnessDown, exec, ${kbdBrightness "1-"}"
          "SHIFT, XF86KbdBrightnessUp, exec, ${kbdBrightness "1-"}"
        ];

        # Keybindings
        bind = [
          # Launcher and rebuild — infrastructure, not user applications.
          "$mainMod, SPACE, exec, $menu"
          "$ctrlMod $mainMod, R, exec, $terminal -e rebuild"
          # Window overview. While it is open it holds the keyboard, but these
          # binds still fire, so a further Tab steps the highlight.
          "$mainMod, Tab, exec, ${hyprOverview}/bin/hypr-overview-ipc open"
          "$mainMod SHIFT, Tab, exec, ${hyprOverview}/bin/hypr-overview-ipc prev"
        ]
        # User application binds, generated from customConfig.apps.programs so
        # that dropping an app from a host also drops its keybind.
        ++ lib.concatMap mkAppBinds [
          { key = "RETURN"; role = "terminal"; }
          { key = "I";      role = "ide"; }
          { key = "T";      role = "editor"; }
          { key = "F";      role = "fileManagerTUI"; inTerminal = true; }
          { key = "F";      role = "fileManager";    mods = "$mainMod $altMod"; shiftMods = "$mainMod SHIFT $altMod"; }
          { key = "B";      role = "browser"; }
          { key = "B";      role = "browserAlt";     mods = "$mainMod $altMod"; shiftMods = "$mainMod SHIFT $altMod"; }
          { key = "M";      role = "music"; }
          { key = "C";      role = "chat"; }
          { key = "G";      role = "gaming"; }
          { key = "G";      role = "gamingAlt";      mods = "$mainMod $altMod"; shiftMods = "$mainMod SHIFT $altMod"; }

          # No new-workspace variant for these.
          { key = "ESCAPE"; role = "taskManager";     mods = "$ctrlMod SHIFT";   inTerminal = true; newWs = false; }
          { key = "C";      role = "chatAlt";         mods = "$mainMod $altMod"; newWs = false; }
          { key = "M";      role = "audioVisualizer"; mods = "$mainMod $altMod"; inTerminal = true; newWs = false; }
          { key = "P";      role = "passwordManager"; newWs = false; }
        ]
        ++ [

          # Window Management
          "$mainMod, Q, killactive,"
          "$mainMod $ctrlMod, F, togglefloating,"
          "$mainMod, left, swapwindow, l"
          "$mainMod, right, swapwindow, r"
          "$mainMod, up, swapwindow, u"
          "$mainMod, down, swapwindow, d"
          "$mainMod, H, movefocus, l"
          "$mainMod, J, movefocus, d"
          "$mainMod, K, movefocus, u"
          "$mainMod, L, movefocus, r"
          "$mainMod, A, movefocus, l"
          "$mainMod, S, movefocus, d"
          "$mainMod, W, movefocus, u"
          "$mainMod, D, movefocus, r"
          "r:CONTROL, left, movefocus, l"
          "r:CONTROL, right, movefocus, r"
          "r:CONTROL, up, movefocus, u"
          "r:CONTROL, down, movefocus, d"
          "$mainMod, F11, fullscreen,"
          "$mainMod, bracketleft, exec, hyprctl keyword general:layout dwindle"
          "$mainMod, bracketright, exec, hyprctl keyword general:layout master"

          # Resize active window
          "$mainMod SHIFT, H, resizeactive, -20 0"
          "$mainMod SHIFT, J, resizeactive, 0 20"
          "$mainMod SHIFT, K, resizeactive, 0 -20"
          "$mainMod SHIFT, L, resizeactive, 20 0"

        ] ++ (lib.lists.concatMap (ws: [
            "$mainMod, ${toString ws}, workspace, ${toString ws}"
            "$mainMod SHIFT, ${toString ws}, movetoworkspace, ${toString ws}"
          ]) (lib.lists.range 1 9)
        ) ++ [
          "$mainMod, 0, workspace, 10"
          "$mainMod SHIFT, 0, movetoworkspace, 10"
          # Focus adjacent monitor
          "$ctrlMod $mainMod, right, focusmonitor, +1"
          "$ctrlMod $mainMod, left, focusmonitor, -1"
          # Workspace navigation (active monitor only)
          "$ctrlMod $mainMod, up, workspace, m+1"
          "$ctrlMod $mainMod, down, workspace, m-1"

          # Move window to adjacent monitor
          "$mainMod SHIFT, right, movewindow, mon:+1"
          "$mainMod SHIFT, left, movewindow, mon:-1"
          # Move window to new workspace on same monitor / prev workspace on same monitor
          "$mainMod SHIFT, up, exec, ${moveToNewWsOnMonitor}/bin/move-to-new-ws-on-monitor"
          "$mainMod SHIFT, down, movetoworkspace, m-1"

          # Stream wall: gapless named workspaces holding grids of video
          # windows, plus stream-wall to snap them to exact quadrants.
          "$mainMod $ctrlMod, S, workspace, name:streams"
          "$mainMod $ctrlMod SHIFT, S, movetoworkspace, name:streams"
          "$mainMod $ctrlMod, W, exec, stream-wall"
          "$mainMod $ctrlMod SHIFT, W, exec, stream-wall off"
        ]
        ++ (
          # One wall per monitor: a named workspace lives on exactly one
          # monitor, so a second wall needs a second workspace. SHIFT+<n> sends
          # the focused window to wall n, which is how a PiP window reaches a
          # monitor other than the one new windows auto-route to.
          lib.concatMap (n: [
            "$mainMod $altMod SHIFT, ${toString n}, movetoworkspace, name:${streamWallWorkspace n}"
          ]) (lib.range 1 3)
        )
        ++ (
          # Pick which single video is audible. Numbering runs walls in order
          # then row-major within a wall, so 1-4 is the first wall and 5-8 the
          # second. Firefox mixes every video into ONE PipeWire stream, so this
          # cannot be done with wpctl -- see scripts/stream-wall.nix.
          lib.map (n: "$mainMod $altMod, ${toString n}, exec, stream-audio ${toString n}")
            (lib.range 1 8)
        )
        ++ [
          "$mainMod $altMod, 0, exec, stream-audio none"

          # Special workspace toggle (hidden utility apps like ckb-next)
          "$mainMod, grave, togglespecialworkspace, ckb"
          "$mainMod SHIFT, grave, movetoworkspace, special:ckb"
          "$mainMod $altMod, UP, movetoworkspace, special:ckb"

          # System & Utility Bindings
          "$mainMod, slash, exec, hyprland-keys"
          "$mainMod, ESCAPE, exec, swaylock"
          "$mainMod, BackSpace, exec, wlogout"
          "$mainMod, V, exec, ${pkgs.cliphist}/bin/cliphist list | rofi -dmenu -p 'CLIPBOARD' | ${pkgs.cliphist}/bin/cliphist decode | ${pkgs.wl-clipboard}/bin/wl-copy"
          "$mainMod SHIFT, S, exec, ${pkgs.grim}/bin/grim -g \"$(${pkgs.slurp}/bin/slurp)\" ${config.home.homeDirectory}/Pictures/Screenshots/$(date +'%Y-%m-%d_%H-%M-%S').png"
          "$mainMod SHIFT, R, exec, hyprctl reload"
          "$mainMod SHIFT, Q, exit,"
        ] ++ lib.optionals customConfig.homeManager.services.screenDim.enable [
          # Back to full software brightness on the focused screen (screen-dim.nix).
          "$ctrlMod $mainMod, Home, exec, screen-dim reset"
          "$ctrlMod $mainMod, KP_Home, exec, screen-dim reset"
        ] ++ lib.optionals (lib.length customConfig.homeManager.hyprland.desktops.enabled > 1) [
          # Switch to another Hyprland desktop without logging out (hyprland/desktops.nix).
          "$mainMod SHIFT, D, exec, hypr-desktop pick"
        ] ++ [

          # Media Keys. Volume goes through volume-step (services/audio-balance.nix), not
          # `wpctl set-volume`, which flattens a sink's per-channel balance.
          ", XF86AudioPlay, exec, ${pkgs.playerctl}/bin/playerctl --player=spotify play-pause"
          ", XF86AudioNext, exec, ${pkgs.playerctl}/bin/playerctl --player=spotify next"
          ", XF86AudioPrev, exec, ${pkgs.playerctl}/bin/playerctl --player=spotify previous"
          ", XF86AudioMute, exec, ${pkgs.wireplumber}/bin/wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle && sleep 0.1 && pkill -RTMIN+11 waybar"
          ", XF86AudioLowerVolume, exec, volume-step -5"
          ", XF86AudioRaiseVolume, exec, volume-step +5"

          # Audio sink cycling — uses bind (not binde) to prevent rapid-fire concurrent calls
          "$mainMod, XF86AudioRaiseVolume, exec, cycle-audio-sink next"
          "$mainMod, XF86AudioLowerVolume, exec, cycle-audio-sink prev"
          "$ctrlMod $mainMod, A, exec, cycle-audio-sink next"
          "$ctrlMod $mainMod, L, exec, toggle-audio-flip"

        ] ++ (lib.imap1 (i: mon:
          let
            monId =
              if lib.strings.hasPrefix "desc:" mon.identifier
              then mon.identifier
              else if (lib.strings.hasInfix " " mon.identifier) || (lib.strings.hasInfix "." mon.identifier)
              then "desc:${mon.identifier}"
              else mon.identifier;
            configStr = generateMonitorConfig mon;
          in
          "$ctrlMod $mainMod, ${toString i}, exec, toggle-monitor \"${monId}\" \"${configStr}\""
        ) customConfig.desktop.monitors)
        ++ lib.optionals launcherEnabled [
          # Toggle bottom launchbar on/off, state persists across reboots
          "$ctrlMod $mainMod, B, exec, $HOME/.local/bin/toggle-launchbar"
        ];

        # Mouse bindings
        bindm = [
          "$mainMod, mouse:272, movewindow"
          "$mainMod, mouse:273, resizewindow"
        ];

        # Workspace rules
        # The stream wall is strictly a video grid, so it drops every pixel that
        # is not picture. That matters more than it sounds: on a 1920x1080 panel
        # a quadrant is exactly 960x540 (16:9), but gaps_in=4 + gaps_out=8 leaves
        # 942x522 (aspect 1.8046) and Firefox PiP letterboxes the difference on
        # all four tiles. Zeroing gaps and border restores an exact 16:9 quadrant.
        #
        # This governs the windows while they are TILED. `stream-wall` floats
        # them to place them by pixel (see that script for why), so the rule is
        # what keeps the workspace sane before/after a wall is arranged.
        #
        # NOTE the spelling: workspace rules take `gapsin:`/`gapsout:` with NO
        # underscore. `gaps_in`/`gaps_out` are the *general* option names, and
        # passing those here is accepted silently — `hyprctl configerrors` stays
        # empty and the rule just does not register. `hyprctl workspacerules` is
        # the only way to see which keys actually took.
        workspace = lib.map
          (n: "name:${streamWallWorkspace n}, gapsin:0, gapsout:0, bordersize:0, border:false, rounding:false, decorate:false")
          (lib.range 1 3);

        # Window rules
        # Hyprland 0.55 replaced windowrulev2 with a unified `windowrule` that
        # takes `<effect> <value>` pairs and prefixes matchers with `match:`.
        # Several effects were renamed at the same time: noborder -> border_size,
        # noshadow -> no_shadow, stayfocused -> stay_focused.
        windowrule = [
          # hyprland-keys overlay: float, cover full screen, stay on top
          "float true,          match:class ^(land.lando.hyprland-keys)$"
          "center true,         match:class ^(land.lando.hyprland-keys)$"
          "size 1440 820,       match:class ^(land.lando.hyprland-keys)$"
          "pin true,            match:class ^(land.lando.hyprland-keys)$"
          "border_size 0,       match:class ^(land.lando.hyprland-keys)$"
          "no_shadow true,      match:class ^(land.lando.hyprland-keys)$"
          "stay_focused true,   match:class ^(land.lando.hyprland-keys)$"

          # Steam games: force real compositor fullscreen. "immediate" requests
          # tearing page-flips, which only take effect if general:allow_tearing is
          # on (it is off), so it is inert for now -- it does not affect mouse capture.
          "fullscreen true,     match:class ^(steam_app_.*)$"
          "immediate true,      match:class ^(steam_app_.*)$"
          # Source 2 games set their own class: CS2 is `cs2`, never steam_app_730,
          # so the rules above missed it. As a borderless window on a 3-monitor
          # setup with follow_mouse = 1, a focus blip dropped XWayland's pointer
          # lock and left aim stuck in a small radius until CS2 was restarted.
          "fullscreen true,     match:class ^(cs2)$"
          "immediate true,      match:class ^(cs2)$"

          # Keep the display awake while ANY window is fullscreen (games from any
          # launcher, plus fullscreen video). swayidle only counts keyboard/pointer
          # events from the Wayland seat: a gamepad is evdev-only and never resets
          # the idle timer, so a controller game blanked the screen mid-match at
          # desktop.idle.sleepTimeout. The lock timeout escapes that via the audio
          # check in lock-if-idle, but the DPMS timeout has no such guard, so it
          # has to be inhibited at the compositor instead.
          # The rule is `idle_inhibit` in Hyprland 0.55 (was `idleinhibit`), and
          # its `fullscreen` mode only holds while the window is fullscreen on a
          # visible workspace, so a backgrounded game stops keeping the screen on.
          "idle_inhibit fullscreen, match:class ^(.*)$"

          # Send every Picture-in-Picture window to the stream wall, so a grid
          # assembles itself regardless of which tab or workspace it was popped
          # from. `silent` moves the window without dragging focus along.
          # Firefox allows many concurrent PiP windows (one per video); Chromium
          # permits exactly one process-wide and tears the previous one down, so
          # the wall only works in Firefox.
          # Drop this line to place PiP windows by hand with $mainMod $ctrlMod SHIFT, S.
          "workspace name:streams silent, match:title ^(Picture-in-Picture)$"

          # stream-wall butts the tiles against each other, so any rounding or
          # shadow shows up as a notch/seam along the interior edges.
          "rounding 0,     match:title ^(Picture-in-Picture)$"
          "no_shadow true, match:title ^(Picture-in-Picture)$"

          # Float every PiP window on arrival. Without this a PiP created AFTER
          # a wall is arranged lands tiled, and because stream-wall has floated
          # all the others it becomes the only tiled window on the workspace --
          # so dwindle hands it the entire monitor and it reads as one stream
          # going fullscreen behind the grid. Firefox re-creates these windows
          # on its own (a video ending and the next starting is enough), so it
          # is not something the user can avoid by being careful.
          # Floating also costs nothing: stream-wall has to float them anyway in
          # order to place them by pixel and to escape the bars' reserved area.
          "float true,     match:title ^(Picture-in-Picture)$"
        ];
      }; # End of wayland.windowManager.hyprland.settings
    }; # End of wayland.windowManager.hyprland

    # -------------------------------------------------------------------------- #
    # Swaylock - Default configuration (themes can override)
    # -------------------------------------------------------------------------- #
    programs.swaylock = {
      enable = lib.mkDefault true;
      # Basic swaylock package; themes may override with swaylock-effects
      package = lib.mkDefault pkgs.swaylock;
    };

    # -------------------------------------------------------------------------- #
    # Waybar Wrapper Script
    # -------------------------------------------------------------------------- #
    home.file.".local/bin/waybar-start" = {
      text = ''
        #!/usr/bin/env bash
        # Launch waybar, splitting launcherBar into a separate process so it can be
        # toggled independently with toggle-launchbar (SUPER+CTRL+B).

        CONFIG_SOURCE="$HOME/.config/waybar/config"
        STYLE="$HOME/.config/waybar/style.css"
        # A desktop with its own bar (hyprland/desktop-apps.nix): its session
        # exports HYPR_DESKTOP_APPS; a restart from a systemd unit asks instead.
        APPS="''${HYPR_DESKTOP_APPS:-}"
        if [ -z "$APPS" ]; then
          CUR="${desktopLib.current}"
          [ -n "$CUR" ] && APPS="$HOME/.config/hypr/desktops/$CUR"
        fi
        if [ -n "$APPS" ] && [ -f "$APPS/waybar/config" ]; then
          CONFIG_SOURCE="$APPS/waybar/config"
          STYLE="$APPS/waybar/style.css"
          # Its buttons start that desktop's rofi and wlogout.
          [ -r "$APPS/env" ] && . "$APPS/env"
        fi
        MAIN_CONFIG="/tmp/waybar-main-config.json"
        LAUNCHER_CONFIG="/tmp/waybar-launcher-config.json"
        STATE_FILE="$HOME/.local/state/hypr/launchbar-hidden"

        if ${pkgs.jq}/bin/jq -e 'type == "object" and has("launcherBar")' "$CONFIG_SOURCE" > /dev/null 2>&1; then
          # Object format — extract each bar as a flat config (not wrapped in a named key;
          # waybar only uses multi-bar format when given 2+ top-level keys)
          ${pkgs.jq}/bin/jq '.mainBar' "$CONFIG_SOURCE" > "$MAIN_CONFIG"
          ${pkgs.jq}/bin/jq '.launcherBar' "$CONFIG_SOURCE" > "$LAUNCHER_CONFIG"

          # Start launcher bar only if not hidden
          if [ ! -f "$STATE_FILE" ]; then
            ${pkgs.waybar}/bin/waybar --config "$LAUNCHER_CONFIG" --style "$STYLE" &
          fi

          # Start main bar (exec replaces this shell — keeps process alive for logging)
          exec ${pkgs.waybar}/bin/waybar --config "$MAIN_CONFIG" --style "$STYLE"

        elif ${pkgs.jq}/bin/jq -e 'type == "array"' "$CONFIG_SOURCE" > /dev/null 2>&1; then
          # Array format (home-manager default) — extract each element as a flat config
          ARRAY_LENGTH=$(${pkgs.jq}/bin/jq 'length' "$CONFIG_SOURCE")
          if [ "$ARRAY_LENGTH" -gt 1 ]; then
            # .[0] = launcherBar, .[1] = mainBar (order from HM config generation)
            ${pkgs.jq}/bin/jq '.[0]' "$CONFIG_SOURCE" > "$LAUNCHER_CONFIG"
            ${pkgs.jq}/bin/jq '.[1]' "$CONFIG_SOURCE" > "$MAIN_CONFIG"
            if [ ! -f "$STATE_FILE" ]; then
              ${pkgs.waybar}/bin/waybar --config "$LAUNCHER_CONFIG" --style "$STYLE" &
            fi
            exec ${pkgs.waybar}/bin/waybar --config "$MAIN_CONFIG" --style "$STYLE"
          else
            ${pkgs.jq}/bin/jq '.[0]' "$CONFIG_SOURCE" > "$MAIN_CONFIG"
            exec ${pkgs.waybar}/bin/waybar --config "$MAIN_CONFIG" --style "$STYLE"
          fi

        else
          # Single bar object — use as-is
          exec ${pkgs.waybar}/bin/waybar "$@"
        fi
      '';
      executable = true;
    };

    # The ONE place that kills and relaunches the bars. Three callers need to:
    # the century-series night-mode palette swap, `toggle-monitor`, and
    # `restore-monitors` (which runs on every `configreloaded`, i.e. after every
    # rebuild). They each used to roll their own, they disagreed, and the result
    # was duplicate bars: a caller doing `pkill waybar` + a bare `waybar &`
    # replaced the main+launcher pair with a single argument-less process
    # reading ~/.config/waybar/config directly, which then matched nobody else's
    # pkill pattern and survived every later restart as an extra bar.
    home.file.".local/bin/waybar-restart" = {
      text = ''
        #!/usr/bin/env bash
        # Restart waybar through waybar-start. Never launch a bare `waybar`:
        # the wrapper is what splits the config into the main and launcher bars.

        # No waybar in a desktop with its own shell (hyprDesktops.<name>.waybar =
        # false, e.g. xbox360): its config never starts one, so neither does this.
        ${lib.optionalString (barless != [ ]) ''
          case "${desktopLib.current}" in ${lib.concatStringsSep "|" barless}) exit 0 ;; esac
        ''}
        # Serialize — two callers at once (a monitor toggle during a palette
        # ramp) would otherwise each spawn their own waybar-start.
        #
        # -w 10 rather than an unbounded wait: a lock this script cannot get is
        # a bug in this script, and the right failure is a possible duplicate
        # bar, not a palette ramp wedged forever at its midpoint.
        exec 9>"''${XDG_RUNTIME_DIR:-/tmp}/waybar-restart.lock"
        ${pkgs.util-linux}/bin/flock -w 10 9 || true

        # Both patterns are load-bearing:
        #   bin/waybar-start   catches the wrapper in the window between
        #                      backgrounding the launcher and exec'ing the main bar.
        #   bin/waybar( |$)    matches a bar however it was launched. `waybar
        #                      --config` misses an argument-less one; `pkill
        #                      waybar` additionally hits the wrapper and any
        #                      shell whose argv merely mentions waybar; and
        #                      `pkill -x waybar` matches nothing at all, because
        #                      the comm of the wrapped binary is .waybar-wrapped.
        BARS=$(${pkgs.procps}/bin/pgrep -f 'bin/waybar( |$)' 2>/dev/null || true)
        ${pkgs.procps}/bin/pkill -f 'bin/waybar-start' 2>/dev/null || true
        ${pkgs.procps}/bin/pkill -f 'bin/waybar( |$)' 2>/dev/null || true

        # Wait for them to actually exit — a new bar that starts while the old
        # one still holds its layer surface comes up mis-sized.
        #
        # Wait on the PIDs we just killed, NOT on the pattern. Any process whose
        # argv merely contains "bin/waybar " — a grep, an editor, a Claude shell
        # — keeps a pattern re-check true and burns the whole 4s budget on every
        # single restart, which is most of what made a manual toggle feel slow.
        # Measured: 0.67s to kill, then nothing on screen until 5.61s.
        # A zombie counts as gone; it holds no layer surface.
        for _ in $(${pkgs.coreutils}/bin/seq 1 40); do
          alive=0
          for p in $BARS; do
            state=$(${pkgs.gnused}/bin/sed -e 's/.*) //' -e 's/ .*//' \
              /proc/"$p"/stat 2>/dev/null || true)
            [ -n "$state" ] && [ "$state" != Z ] && alive=1
          done
          [ "$alive" = 0 ] && break
          ${pkgs.coreutils}/bin/sleep 0.1
        done

        # setsid so the bars outlive whatever invoked us (a systemd unit's
        # cgroup still needs KillMode=process; setsid only detaches the session).
        #
        # `9>&-` is NOT optional. flock's lock belongs to the open file
        # description, not to this process, so a child that inherits FD 9 keeps
        # holding it — the bars themselves would own the lock for as long as
        # they run, and the NEXT restart would block until the processes it
        # wanted to kill exited. That is a true deadlock, and it is exactly what
        # stalled a night→day ramp at phase 5/10 with `flock` parked in
        # locks_lock_inode_wait. Verified via /proc/<bar-pid>/fd/9.
        ${pkgs.util-linux}/bin/setsid "$HOME/.local/bin/waybar-start" \
          > "''${XDG_RUNTIME_DIR:-/tmp}/waybar-start.log" 2>&1 9>&- &

        # Give the bars time to come up and install their RTMIN handlers before
        # the caller returns; an unhandled realtime signal would kill them.
        ${pkgs.coreutils}/bin/sleep 1.5
      '';
      executable = true;
    };

    home.file.".local/bin/toggle-launchbar" = {
      text = ''
        #!/usr/bin/env bash
        # Toggle the bottom launchbar on/off, persisting state across reboots.
        # State: ~/.local/state/hypr/launchbar-hidden — presence means hidden.

        STATE_FILE="$HOME/.local/state/hypr/launchbar-hidden"
        LAUNCHER_CONFIG="/tmp/waybar-launcher-config.json"
        STYLE="$HOME/.config/waybar/style.css"

        mkdir -p "$(dirname "$STATE_FILE")"

        if [ -f "$STATE_FILE" ]; then
          # Currently hidden — show it
          rm "$STATE_FILE"
          ${pkgs.waybar}/bin/waybar --config "$LAUNCHER_CONFIG" --style "$STYLE" &
          disown
          ${pkgs.libnotify}/bin/notify-send -t 1500 -i desktop "Launchbar" "Panel ONLINE"
        else
          # Currently visible — hide it
          touch "$STATE_FILE"
          pkill -f "waybar --config $LAUNCHER_CONFIG"
          ${pkgs.libnotify}/bin/notify-send -t 1500 -i desktop "Launchbar" "Panel OFFLINE"
        fi
      '';
      executable = true;
    };

    # -------------------------------------------------------------------------- #
    # Home Manager Packages for Functional Elements
    #
    # Compositor infrastructure only. User applications (browser, editors, file
    # manager, media players, chat, ...) are declared in customConfig.apps.programs
    # and installed by modules/home-manager/system/apps.nix, so a host can see and
    # override its own application set instead of inheriting a hidden bundle from
    # whichever window manager it happens to enable.
    # -------------------------------------------------------------------------- #
    home.packages = with pkgs; [
      moveToNewWsOnMonitor
      rofi         # backs the $menu variable and the cliphist picker

      # swaylock provided by programs.swaylock (theme or default)
      grim
      slurp
      wl-clipboard # For cliphist/rofi integration
      playerctl
      pulseaudio # For pactl
    ] ++ lib.optionals customConfig.desktop.wayvnc.enable [
      wayvnc
    ];
  };
}