# ~/nixos-config/modules/home-manager/de-wm-components/waybar/functional.nix
{ config, pkgs, lib, customConfig, ... }:

let

  isHyprlandHost = lib.elem "hyprland" customConfig.desktop.environments;
  launcherEnabled = customConfig.desktop.hyprland.launcher.enable;
  # Launcher buttons: the pinned apps, then one per app preset (hyprland/presets.nix).
  pinnedApps = customConfig.desktop.hyprland.launcher.pinnedApps
    ++ lib.mapAttrsToList (n: p: {
      inherit (p) label;
      command = "hypr-preset ${n}";
      tooltip = "${lib.optionalString (p.key != null) "SUPER+${p.key} — "}${n} layout";
    }) customConfig.homeManager.hyprland.presets;
  hasScreenBacklight = customConfig.hardware.display.backlight.enable;
  hasKbdBacklight = customConfig.hardware.kbdBacklight.enable;
  hasBattery = customConfig.hardware.battery.enable;
  hasVpnClient = customConfig.services.wireguard.client.enable;
  hasWeather = customConfig.desktop.hyprland.weather.enable;
  hasHyprsunset = customConfig.homeManager.services.hyprsunset.enable;
  # The widget calls `century-night`, which only exists when the century-series
  # theme is active AND its night mode is on.
  hasCenturyNight = customConfig.homeManager.hyprland.desktops.default == "century-series"
    && customConfig.homeManager.themes.centurySeries.night.enable;
  # Comms-log notification widget; defined by the century-series waybar module
  # (it drives dunst, which only that desktop runs).
  hasCenturyNotif = customConfig.homeManager.hyprland.desktops.default == "century-series";
  hyprsunsetDayTemp = toString customConfig.homeManager.services.hyprsunset.dayTemp;
  systemctlUser = "${pkgs.systemd}/bin/systemctl --user";
  # The same day/night predicate the schedule timer uses, so the widget and the
  # timer can never disagree about which side of the boundary we are on.
  hyprsunsetIsDay = "${import ../../scripts/hyprsunset-solar.nix {
    inherit pkgs;
    cfg = customConfig.homeManager.services.hyprsunset;
  }}/bin/hyprsunset-isday";
  hasCkbNext = customConfig.hardware.peripherals.ckb-next.enable;
  hasBluetoothWidget = customConfig.hardware.bluetooth.waybar.enable;
  hasWifiWidget = customConfig.hardware.wifi.waybar.enable;
  ckbScripts = import ../../hyprland/desktops/century-series/ckb-scripts.nix { inherit pkgs; };
  hasCaseRgb = customConfig.hardware.peripherals.caseRgb.enable;
  caseRgbScripts = import ../../hyprland/desktops/century-series/case-rgb-scripts.nix { inherit pkgs; };
  # Keyboard + case-fan RGB switches; left side normally, right side on century-series.
  rgbModules = lib.optionals hasCkbNext [ "custom/ckb-color" ] ++ lib.optionals hasCaseRgb [ "custom/case-rgb" ];
  weatherLocation = customConfig.desktop.hyprland.weather.location;
  weatherUseFahrenheit = customConfig.desktop.hyprland.weather.useFahrenheit;
  sinkMappings = customConfig.desktop.hyprland.audioSinkMappings;

  vpnInterface = customConfig.services.wireguard.client.interfaceName;
  vpnHomeEndpoint = customConfig.services.wireguard.client.peer.homeEndpoint;
  vpnAwayUnit = "wg-quick-${vpnInterface}.service";
  vpnHomeUnit = if vpnHomeEndpoint == null then null else "wg-quick-${vpnInterface}-home.service";
  vpnHomeHost = if vpnHomeEndpoint == null then "" else lib.head (lib.splitString ":" vpnHomeEndpoint);
  # With userToggle, polkit lets the user manage the units directly; otherwise ask.
  vpnCtl = if customConfig.services.wireguard.client.userToggle then "" else "pkexec";

  # Shell case statements for sink name|description|device → icon/class, Nix-interpolated at build time
  # Match patterns can target the sink name (e.g. "pro-output-7"), the description, or the
  # device's own name (alsa.name — the display's EDID name on HDMI/DP, e.g. "LG ULTRAGEAR").
  audioMappingCases = lib.concatMapStrings (m: ''
    *"${m.match}"*)
      ICON="${m.icon}"; CLASS="${m.class}" ;;
  '') sinkMappings;

  weatherScript = pkgs.writeShellScript "waybar-weather" ''
    LOC="${weatherLocation}"
    URL="https://wttr.in/''${LOC}?format=j1"

    DATA=$(${pkgs.curl}/bin/curl -sf --max-time 10 "$URL" 2>/dev/null)
    if [ -z "$DATA" ]; then
      printf '{"text":"WX ERR","class":"error","tooltip":"Weather data unavailable"}'
      exit 0
    fi

    CODE=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.current_condition[0].weatherCode')
    TEMP_F=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.current_condition[0].temp_F')
    TEMP_C=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.current_condition[0].temp_C')
    FEELS_F=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.current_condition[0].FeelsLikeF')
    HUMIDITY=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.current_condition[0].humidity')
    WIND=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.current_condition[0].windspeedMiles')
    WIND_DIR=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.current_condition[0].winddir16Point')
    DESC=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.current_condition[0].weatherDesc[0].value')
    AREA=$(printf '%s' "$DATA" | ${pkgs.jq}/bin/jq -r '.nearest_area[0].areaName[0].value // "UNKNOWN"')

    case "$CODE" in
      113)            ICON="☀";  CLASS="clear" ;;
      116)            ICON="⛅"; CLASS="partly-cloudy" ;;
      119|122)        ICON="☁";  CLASS="cloudy" ;;
      143|248|260)    ICON="≡";  CLASS="fog" ;;
      200|386|389)    ICON="⛈"; CLASS="storm" ;;
      179|182|185|281|284|311|314|317|320|323|326|329|332|335|338|350|371|374|377|392|395)
                      ICON="❄";  CLASS="snow" ;;
      176|263|266|293|296|299|302|305|308|353|356|359)
                      ICON="⛆"; CLASS="rain" ;;
      *)              ICON="?";  CLASS="unknown" ;;
    esac

    if [ "${toString weatherUseFahrenheit}" = "1" ]; then
      TEMP="''${TEMP_F}°F"
      FEELS="''${FEELS_F}°F"
    else
      TEMP="''${TEMP_C}°C"
      FEELS="''${FEELS_F}°F"
    fi

    TEXT="''${ICON} ''${TEMP}"
    # Unit-less reading ("☀ 44°") for themes that leave the unit implied.
    ALT="''${TEMP%[FC]}"; ALT="''${ICON} ''${ALT}"
    TOOLTIP="WX: ''${DESC}\nTEMP: ''${TEMP_F}°F / ''${TEMP_C}°C\nFEELS: ''${FEELS}\nHUMID: ''${HUMIDITY}%\nWIND: ''${WIND}mph ''${WIND_DIR}\nLOC: ''${AREA}"

    printf '{"text":"%s","alt":"%s","tooltip":"%s","class":"%s"}' "$TEXT" "$ALT" "$TOOLTIP" "$CLASS"
  '';

  # Clicking the weather widget opens a full wttr.in forecast in the terminal.
  # Same source as the widget; empty location auto-detects by IP. ?u/?m sets units.
  weatherClickScript = pkgs.writeShellScript "waybar-weather-click" ''
    LOC="${weatherLocation}"
    UNIT="${if weatherUseFahrenheit then "u" else "m"}"
    ${pkgs.curl}/bin/curl -s "https://wttr.in/''${LOC}?''${UNIT}"
    echo
    read -p "Press enter to close..." _
  '';

  audioStatusScript = pkgs.writeShellScript "waybar-audio-status" ''
    # Single-shot polling script (interval=2 + signal=11 for immediate scroll refresh).
    #
    # Volume is read from wpctl, i.e. the WirePlumber software volume the scroll handlers
    # and the media keys write. An HDMI pro-audio sink can report the hardware level
    # (1.00) before WirePlumber has initialized its mixer node; initializing it is the
    # job of the login `paplay --volume=0` in hyprland/functional.nix, which the
    # sink-switch scripts replay on every switch.
    #
    # This script must never write a volume back. A suspended sink sitting at a genuine
    # 100% is indistinguishable from an uninitialized one, so "restoring" the stored level
    # whenever the reading is 100% silently overwrites the real volume every time an app
    # lets the sink go idle. That is what dropped playback to 15% on each stream reload:
    # the value came from this card's stale hdmi-output-1 route, which is not even the
    # route these pro-audio sinks use (they report device.routes = "0").

    SINK=$(${pkgs.pulseaudio}/bin/pactl get-default-sink 2>/dev/null)
    WPVOL=$(${pkgs.wireplumber}/bin/wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null)
    # Loudest channel, not wpctl's number: wpctl reports channel 0 alone, which on a sink
    # with an audioBalance is the attenuated side (70% shown while the volume is 100%).
    VOLUME=$(${pkgs.pulseaudio}/bin/pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | head -n1 \
      | grep -oE '[0-9]+%' | tr -d '%' | sort -n | tail -n1)
    VOLUME="''${VOLUME:-0}"
    if echo "$WPVOL" | grep -q "MUTED"; then MUTED=1; else MUTED=0; fi

    # L/R flip active: the default sink is the virtual "flip-lr-sink". Resolve the
    # icon/description from the wrapped real sink so the widget keeps the correct
    # device icon; the flip state is surfaced in the class and tooltip below.
    FLIP=0
    if [ -f "$XDG_RUNTIME_DIR/audio-flip-lr.state" ]; then
      FLIP=1
      REAL=$(cat "$XDG_RUNTIME_DIR/audio-flip-lr.state" 2>/dev/null)
      [ -n "$REAL" ] && SINK="$REAL"
    fi

    # Description plus the device's own name. On an HDMI/DP sink alsa.name is the
    # display's EDID name (e.g. "LG ULTRAGEAR"), which is the stable thing to match a
    # mapping on: it follows the physical panel, while the pro-output-N index renumbers
    # whenever the card's PCM enumeration shifts.
    SINK_INFO=$(${pkgs.pulseaudio}/bin/pactl list sinks | ${pkgs.gawk}/bin/awk -v sink="$SINK" '
      /^[[:space:]]*Name:/ { found = ($2 == sink); next }
      !found { next }
      /^[[:space:]]*Description:/ {
        sub(/^[[:space:]]*Description:[[:space:]]*/, "")
        desc = $0; next
      }
      /^[[:space:]]*alsa\.name = / {
        match($0, /"[^"]*"/)
        dev = substr($0, RSTART + 1, RLENGTH - 2); exit
      }
      END { print desc "|" dev }
    ')
    DESC="''${SINK_INFO%%|*}"
    DEVNAME="''${SINK_INFO#*|}"

    if   [ "$VOLUME" -eq 0 ]; then ICON="󰸈"; CLASS="muted"
    elif [ "$VOLUME" -le 33 ]; then ICON="󰕿"; CLASS="default"
    elif [ "$VOLUME" -le 66 ]; then ICON="󰖀"; CLASS="default"
    else ICON="󰕾"; CLASS="default"
    fi

    case "$SINK|$DESC|$DEVNAME" in
      ${audioMappingCases}
      *) ;;
    esac

    if [ "$MUTED" -gt 0 ]; then
      TEXT="󰸈 MUTE"
      CLASS="muted"
    else
      TEXT="$ICON $VOLUME%"
    fi

    TOOLTIP="Sink: $SINK\nDesc: $DESC''${DEVNAME:+\nDev: $DEVNAME}\nVol: $VOLUME%"
    if [ "$FLIP" -eq 1 ]; then
      CLASS="$CLASS flipped"
      TEXT="$TEXT ⇄"
      TOOLTIP="$TOOLTIP\nFlip L/R: ON"
    fi
    printf '{"text":"%s","class":"%s","tooltip":"%s"}' "$TEXT" "$CLASS" "$TOOLTIP"
  '';

  vpnStatusScript = pkgs.writeShellScript "waybar-vpn-status" ''
    if systemctl is-active --quiet ${vpnAwayUnit}; then
      printf '{"text":"VPN ON","class":"active","tooltip":"WireGuard active (away tunnel) — click to disconnect"}'
    elif ${if vpnHomeUnit == null then "false" else "systemctl is-active --quiet ${vpnHomeUnit}"}; then
      printf '{"text":"VPN HOME","class":"active","tooltip":"WireGuard active (home-LAN tunnel) — click to disconnect"}'
    else
      printf '{"text":"VPN OFF","class":"inactive","tooltip":"WireGuard inactive — click to connect"}'
    fi
  '';

  # Click: stop whichever tunnel is up; otherwise start one. With a home variant, pick it
  # when the firewall's LAN address is on-link here and answers (we're at home); the WAN
  # endpoint can't be reached from inside, the router doesn't hairpin.
  vpnToggleScript = pkgs.writeShellScript "waybar-vpn-toggle" ''
    ctl() { ${vpnCtl} systemctl "$@"; }
    if systemctl is-active --quiet ${vpnAwayUnit}; then
      ctl stop ${vpnAwayUnit}
    ${lib.optionalString (vpnHomeUnit != null) ''
    elif systemctl is-active --quiet ${vpnHomeUnit}; then
      ctl stop ${vpnHomeUnit}
    elif ! ${pkgs.iproute2}/bin/ip -4 route get ${vpnHomeHost} 2>/dev/null | grep -q ' via ' \
         && ${pkgs.iputils}/bin/ping -c1 -W1 -q ${vpnHomeHost} >/dev/null 2>&1; then
      ctl start ${vpnHomeUnit}
    ''}
    else
      ctl start ${vpnAwayUnit}
    fi
    pkill -RTMIN+9 waybar
  '';

  gammastepStatusScript = pkgs.writeShellScript "gammastep-waybar-status" ''
    STATE_FILE="$HOME/.cache/hyprsunset-state"

    [ ! -f "$STATE_FILE" ] && echo "2500:auto" > "$STATE_FILE"

    STATE=$(cat "$STATE_FILE")
    TEMP="''${STATE%%:*}"
    MODE="''${STATE##*:}"
    [ "$MODE" = "enabled" ] && MODE="auto"

    IS_DAY=$(${hyprsunsetIsDay})

    temp_class() {
      T=$1
      if   [ "$T" -ge 5501 ]; then echo "temp-cool"
      elif [ "$T" -ge 4501 ]; then echo "temp-neutral"
      elif [ "$T" -ge 3501 ]; then echo "temp-amber"
      elif [ "$T" -ge 2001 ]; then echo "temp-warm"
      else                         echo "temp-hot"
      fi
    }

    if [ "$MODE" = "disabled" ]; then
      TEXT="OFF"
      CLASS="inactive"
      ALT="off"
      TOOLTIP="Night light off (''${TEMP}K preset) — click to enable"
    elif [ "$MODE" = "manual" ]; then
      TEXT="''${TEMP}K"
      # The band class rides along so a theme can show where a manual
      # value sits on the gradient, not just that it is manual.
      BAND="$(temp_class ''${TEMP})"
      CLASS="manual $BAND"
      ALT="''${BAND#temp-}"
      TOOLTIP="Manual override: ''${TEMP}K — scroll to adjust — click to disable — right-click for auto"
    elif [ "$IS_DAY" = "1" ]; then
      TEXT="''${TEMP}K"
      CLASS="temp-day"
      ALT="day"
      TOOLTIP="Auto day (${hyprsunsetDayTemp}K active) — night preset: ''${TEMP}K — scroll to adjust — right-click for manual override"
    else
      ACTIVE=$(cat "$HOME/.cache/hyprsunset-active-temp" 2>/dev/null || echo "''${TEMP}")
      TEXT="''${ACTIVE}K"
      CLASS="$(temp_class ''${ACTIVE})"
      ALT="''${CLASS#temp-}"
      TOOLTIP="Auto night: ''${ACTIVE}K — preset: ''${TEMP}K — scroll to adjust — click to disable — right-click for manual"
    fi

    # "alt" (off/day/cool/neutral/amber/warm/hot) lets a theme pick an icon
    # per state via format-icons; the default "{}" format still shows TEXT.
    printf '{"text":"%s","alt":"%s","class":"%s","tooltip":"%s"}' "$TEXT" "$ALT" "$CLASS" "$TOOLTIP"
  '';

  gammastepAdjustScript = pkgs.writeShellScript "gammastep-waybar-adjust" ''
    STATE_FILE="$HOME/.cache/hyprsunset-state"
    ACTIVE_FILE="$HOME/.cache/hyprsunset-active-temp"

    [ ! -f "$STATE_FILE" ] && echo "2500:auto" > "$STATE_FILE"

    STATE=$(cat "$STATE_FILE")
    TEMP="''${STATE%%:*}"
    MODE="''${STATE##*:}"
    [ "$MODE" = "enabled" ] && MODE="auto"

    STEP=250
    if [ "''${1:-up}" = "up" ]; then
      TEMP=$((TEMP + STEP))
      [ "$TEMP" -gt 6500 ] && TEMP=6500
    else
      TEMP=$((TEMP - STEP))
      [ "$TEMP" -lt 1000 ] && TEMP=1000
    fi

    echo "''${TEMP}:''${MODE}" > "$STATE_FILE"

    # Cancel any in-progress gradual transition — user input wins
    ${systemctlUser} stop hyprsunset-transition.service 2>/dev/null || true

    IS_DAY=$(${hyprsunsetIsDay})

    # Apply immediately in manual mode, or in auto mode during nighttime.
    # In auto daytime, just save the preset — display stays at dayTemp.
    if [ "$MODE" = "manual" ] || { [ "$MODE" = "auto" ] && [ "$IS_DAY" = "0" ]; }; then
      SOCK="''${XDG_RUNTIME_DIR}/hypr/''${HYPRLAND_INSTANCE_SIGNATURE}/.hyprsunset.sock"
      if [ -S "$SOCK" ]; then
        echo "temperature ''${TEMP}" | ${pkgs.socat}/bin/socat - UNIX-CONNECT:"$SOCK" 2>/dev/null || true
      else
        pkill -9 -x hyprsunset 2>/dev/null || true
        ${pkgs.hyprsunset}/bin/hyprsunset -t "''${TEMP}" &
      fi
      echo "''${TEMP}" > "$ACTIVE_FILE"
    fi

    pkill -RTMIN+12 waybar 2>/dev/null || true
  '';

  # Left-click: toggle disabled ↔ auto
  gammastepToggleScript = pkgs.writeShellScript "gammastep-waybar-toggle" ''
    STATE_FILE="$HOME/.cache/hyprsunset-state"
    ACTIVE_FILE="$HOME/.cache/hyprsunset-active-temp"

    [ ! -f "$STATE_FILE" ] && echo "2500:auto" > "$STATE_FILE"

    STATE=$(cat "$STATE_FILE")
    TEMP="''${STATE%%:*}"
    MODE="''${STATE##*:}"
    [ "$MODE" = "enabled" ] && MODE="auto"

    # Cancel any in-progress gradual transition — user input wins
    ${systemctlUser} stop hyprsunset-transition.service 2>/dev/null || true

    IS_DAY=$(${hyprsunsetIsDay})

    if [ "$MODE" = "disabled" ]; then
      # Enable in auto mode, apply correct time-of-day temp immediately
      echo "''${TEMP}:auto" > "$STATE_FILE"
      pkill -9 -x hyprsunset 2>/dev/null || true
      if [ "$IS_DAY" = "1" ]; then
        ${pkgs.hyprsunset}/bin/hyprsunset -t ${toString customConfig.homeManager.services.hyprsunset.dayTemp} &
        echo "${toString customConfig.homeManager.services.hyprsunset.dayTemp}" > "$ACTIVE_FILE"
      else
        ${pkgs.hyprsunset}/bin/hyprsunset -t "''${TEMP}" &
        echo "''${TEMP}" > "$ACTIVE_FILE"
      fi
    else
      # Disable — kill hyprsunset, Hyprland resets CTM to identity
      echo "''${TEMP}:disabled" > "$STATE_FILE"
      pkill -x hyprsunset 2>/dev/null || true
    fi

    pkill -RTMIN+12 waybar 2>/dev/null || true
  '';

  # Right-click: toggle auto ↔ manual
  gammastepModeScript = pkgs.writeShellScript "gammastep-waybar-mode" ''
    STATE_FILE="$HOME/.cache/hyprsunset-state"
    ACTIVE_FILE="$HOME/.cache/hyprsunset-active-temp"

    [ ! -f "$STATE_FILE" ] && echo "2500:auto" > "$STATE_FILE"

    STATE=$(cat "$STATE_FILE")
    TEMP="''${STATE%%:*}"
    MODE="''${STATE##*:}"
    [ "$MODE" = "enabled" ] && MODE="auto"

    [ "$MODE" = "disabled" ] && exit 0  # no-op when disabled

    # Cancel any in-progress gradual transition — user input wins
    ${systemctlUser} stop hyprsunset-transition.service 2>/dev/null || true

    IS_DAY=$(${hyprsunsetIsDay})

    SOCK="''${XDG_RUNTIME_DIR}/hypr/''${HYPRLAND_INSTANCE_SIGNATURE}/.hyprsunset.sock"
    if [ "$MODE" = "auto" ]; then
      # Switch to manual — if daytime, snap to night preset so night light turns on NOW
      echo "''${TEMP}:manual" > "$STATE_FILE"
      if [ "$IS_DAY" = "1" ]; then
        if [ -S "$SOCK" ]; then
          echo "temperature ''${TEMP}" | ${pkgs.socat}/bin/socat - UNIX-CONNECT:"$SOCK" 2>/dev/null || true
        else
          pkill -9 -x hyprsunset 2>/dev/null || true
          ${pkgs.hyprsunset}/bin/hyprsunset -t "''${TEMP}" &
        fi
        echo "''${TEMP}" > "$ACTIVE_FILE"
      fi
      # If nighttime: already at TEMP, no change needed
    else
      # Switch to auto — snap to correct time-of-day temp immediately
      echo "''${TEMP}:auto" > "$STATE_FILE"
      if [ -S "$SOCK" ]; then
        if [ "$IS_DAY" = "1" ]; then
          echo "temperature ${toString customConfig.homeManager.services.hyprsunset.dayTemp}" | ${pkgs.socat}/bin/socat - UNIX-CONNECT:"$SOCK" 2>/dev/null || true
          echo "${toString customConfig.homeManager.services.hyprsunset.dayTemp}" > "$ACTIVE_FILE"
        else
          echo "temperature ''${TEMP}" | ${pkgs.socat}/bin/socat - UNIX-CONNECT:"$SOCK" 2>/dev/null || true
          echo "''${TEMP}" > "$ACTIVE_FILE"
        fi
      else
        pkill -9 -x hyprsunset 2>/dev/null || true
        if [ "$IS_DAY" = "1" ]; then
          ${pkgs.hyprsunset}/bin/hyprsunset -t ${toString customConfig.homeManager.services.hyprsunset.dayTemp} &
          echo "${toString customConfig.homeManager.services.hyprsunset.dayTemp}" > "$ACTIVE_FILE"
        else
          ${pkgs.hyprsunset}/bin/hyprsunset -t "''${TEMP}" &
          echo "''${TEMP}" > "$ACTIVE_FILE"
        fi
      fi
    fi

    pkill -RTMIN+12 waybar 2>/dev/null || true
  '';

  specialWorkspaceScript = pkgs.writeShellScript "waybar-special-workspace" ''
    WINDOWS=$(${pkgs.hyprland}/bin/hyprctl workspaces -j 2>/dev/null \
      | ${pkgs.jq}/bin/jq '[.[] | select(.name == "special:ckb")] | .[0].windows // 0')
    if [ "''${WINDOWS:-0}" -gt 0 ]; then
      printf '{"text":"UTIL","class":"occupied","tooltip":"Special workspace: %s window(s) — SUPER+` to toggle"}' "$WINDOWS"
    else
      printf '{"text":"UTIL","class":"empty","tooltip":"Special workspace empty — SUPER+` to open"}'
    fi
  '';

  bluetoothStatusScript = pkgs.writeShellScript "waybar-bluetooth-status" ''
    POWERED=$(${pkgs.bluez}/bin/bluetoothctl show 2>/dev/null | grep "Powered:" | awk '{print $2}')

    if [ -z "$POWERED" ]; then
      printf '{"text":"BT N/A","class":"unavailable","tooltip":"No Bluetooth adapter detected"}'
      exit 0
    fi

    if [ "$POWERED" != "yes" ]; then
      printf '{"text":"BT OFF","class":"off","tooltip":"Bluetooth off — right-click to enable"}'
      exit 0
    fi

    CONNECTED=$(${pkgs.bluez}/bin/bluetoothctl devices Connected 2>/dev/null)
    if [ -n "$CONNECTED" ]; then
      FIRST=$(echo "$CONNECTED" | head -1 | cut -d' ' -f3-)
      COUNT=$(echo "$CONNECTED" | wc -l)
      SHORT=$(echo "$FIRST" | cut -c1-12)
      if [ "$COUNT" -gt 1 ]; then
        TOOLTIP="Connected: $FIRST (+$((COUNT-1)) more) — click to manage"
        TEXT="BT ''${SHORT}+"
      else
        TOOLTIP="Connected: $FIRST — click to manage"
        TEXT="BT ''${SHORT}"
      fi
      printf '{"text":"%s","class":"connected","tooltip":"%s"}' "$TEXT" "$TOOLTIP"
    else
      printf '{"text":"BT ON","class":"on","tooltip":"Bluetooth on — no devices connected — click to manage"}'
    fi
  '';

  bluetoothToggleScript = pkgs.writeShellScript "waybar-bluetooth-toggle" ''
    POWERED=$(${pkgs.bluez}/bin/bluetoothctl show 2>/dev/null | grep "Powered:" | awk '{print $2}')
    if [ "$POWERED" = "yes" ]; then
      ${pkgs.bluez}/bin/bluetoothctl power off
    else
      ${pkgs.bluez}/bin/bluetoothctl power on
    fi
    pkill -RTMIN+15 waybar
  '';

  # Generate custom module configurations for launcher buttons
  generateLauncherModules = apps:
    lib.listToAttrs (lib.imap0 (idx: app: {
      name = "custom/launcher${toString idx}";
      value = {
        format = app.label;
        on-click = app.command;
        tooltip = lib.mkIf (app.tooltip != null) true;
        tooltip-format = if app.tooltip != null then app.tooltip else app.label;
      };
    }) apps);

in
{
  imports = [
    # Relative path from de-wm-components/waybar/ to scripts/
    ../../scripts/audio-switcher.nix    # Audio sink switcher script
    ../../scripts/audio-flip.nix        # Left/right channel flip toggle
    ../../scripts/hyprsunset-control.nix # Hyprsunset control scripts
  ];

  config = lib.mkIf isHyprlandHost {
    # The themes style #custom-launcher0 through #custom-launcher9 only.
    assertions = [{
      assertion = !launcherEnabled || lib.length pinnedApps <= 10;
      message = "The launcher bar holds at most 10 buttons (pinnedApps plus hyprland presets); this host has ${toString (lib.length pinnedApps)}.";
    }];

    programs.waybar = {
      enable = true;
      systemd.enable = false; # Ensures Waybar must be launched implicitly by the wayland compositor such as Hyprland

      settings = lib.mkMerge [
        # Main bar configuration (always present)
        {
          mainBar = {
            layer = "top";
            position = "top";
            height = 30; # Base height, can be overridden by theme if needed
            spacing = 4; # Base spacing, can be overridden
            # Note: omitting 'output' field means show on all monitors

            # century-series (hasCenturyNotif = it is the default desktop) uses
            # its own layout to fit the portrait monitors: the Claude RWR and
            # the app tray sit beside the workspaces, the KBD/CASE glyphs move
            # right beside the night-light controls, weather sits by the clock,
            # and VPN/BT/notifications fold into "group/systray". Those modules
            # are defined in its waybar.nix. Every other desktop keeps the
            # classic layout.
            modules-left = [
              "hyprland/workspaces"
            ]
              # century-series: the UTIL special workspace joins the tabs
              ++ lib.optionals (hasCenturyNotif && hasCkbNext) [ "custom/special-workspace" ]
              ++ lib.optionals hasCenturyNotif [ "custom/claude-rwr" "tray" ]
              ++ [ "hyprland/mode" ]
              ++ lib.optionals (!hasCenturyNotif && hasCkbNext) [ "custom/special-workspace" ]
              ++ lib.optionals (!hasCenturyNotif) rgbModules;
            modules-center = [
              "hyprland/window"
            ];
            modules-right = lib.optionals hasScreenBacklight [ "backlight" ]
              ++ lib.optionals hasKbdBacklight [ "custom/kbd-brightness" ]
              ++ lib.optionals hasWifiWidget [ "network" ]
              ++ (if hasCenturyNotif then [ "group/systray" ] else
                    lib.optionals hasVpnClient [ "custom/vpn" ]
                    ++ lib.optionals hasBluetoothWidget [ "custom/bluetooth" ])
              ++ lib.optionals hasBattery [ "battery" ]
              ++ lib.optionals (!hasCenturyNotif && hasWeather) [ "custom/weather" ]
              ++ lib.optionals hasCenturyNotif rgbModules
              # century-series per-screen brightness gauge (screen-dim), beside the night light
              ++ lib.optionals (hasCenturyNotif && customConfig.homeManager.services.screenDim.enable)
                   [ "custom/screen-dim" ]
              ++ lib.optionals hasHyprsunset [ "custom/hyprsunset" ]
              ++ lib.optionals hasCenturyNight [ "custom/century-night" ]
              ++ [
              "custom/audio-sink"
              "cpu"
              "memory"
            ] ++ lib.optionals (hasCenturyNotif && hasWeather) [ "custom/weather" ] ++ [
              "clock"
            ] ++ lib.optionals (!hasCenturyNotif) [ "tray" ] ++ [
              "custom/power"
            ];

          # === Functional Module Settings ===
          "hyprland/window" = {
            max-length = 50; # Functional constraint
            separate-outputs = true;
          };

          clock = {
            # Basic tooltip, specific clock format string is in rice
            tooltip-format = "<big>{:%Y %B}</big>\n<tt><small>{calendar}</small></tt>";
          };

          cpu = {
            tooltip = true; # Enable tooltip, specific format is in rice
          };

          memory = {
            # Specific format is in rice
          };

          backlight = lib.mkIf hasScreenBacklight {
            format = "{percent}%";  # Theme will override with cockpit label
            on-scroll-up = "${pkgs.brightnessctl}/bin/brightnessctl set +5%";
            on-scroll-down = "${pkgs.brightnessctl}/bin/brightnessctl set 5%-";
            smooth-scrolling-threshold = 1;
          };

          "custom/kbd-brightness" = lib.mkIf hasKbdBacklight {
            exec = "${pkgs.brightnessctl}/bin/brightnessctl -d asus::kbd_backlight get";
            interval = 3;
            signal = 8;
            format = "{}";  # Theme will override with cockpit label
            on-scroll-up = "${pkgs.brightnessctl}/bin/brightnessctl -d asus::kbd_backlight set +1 && pkill -RTMIN+8 waybar";
            on-scroll-down = "${pkgs.brightnessctl}/bin/brightnessctl -d asus::kbd_backlight set 1- && pkill -RTMIN+8 waybar";
          };

          "custom/vpn" = lib.mkIf hasVpnClient {
            exec = "${vpnStatusScript}";
            return-type = "json";
            interval = 5;
            signal = 9;
            on-click = "${vpnToggleScript}";
          };

          "custom/hyprsunset" = lib.mkIf hasHyprsunset {
            exec = "${gammastepStatusScript}";
            return-type = "json";
            interval = 60;
            signal = 12;  # pkill -RTMIN+12 waybar forces an immediate refresh
            on-click = "${gammastepToggleScript}";
            on-click-right = "${gammastepModeScript}";
            on-scroll-up = "${gammastepAdjustScript} up";
            on-scroll-down = "${gammastepAdjustScript} down";
            smooth-scrolling-threshold = 1;
          };

          # century-series day/night palette. Sits next to the hyprsunset widget
          # on purpose: the two are the layered halves of the same idea, and
          # seeing both states side by side is how you tell which one is
          # responsible for what you are looking at.
          "custom/century-night" = lib.mkIf hasCenturyNight {
            exec = "century-night json";
            return-type = "json";
            # The switcher pokes RTMIN+17 on every phase change, so the interval
            # is only a safety net for a missed signal.
            interval = 300;
            signal = 17;
            on-click = "century-night toggle";
            on-click-right = "century-night auto";
          };

          battery = lib.mkIf hasBattery {
            interval = 30;
            states = {
              warning = 20;
              critical = 10;
            };
            format = lib.mkDefault "{capacity}%";
            format-charging = lib.mkDefault "CHG {capacity}%";
            format-plugged = lib.mkDefault "PLG {capacity}%";
            format-full = lib.mkDefault "FULL";
            tooltip = true;
            tooltip-format = "{timeTo} — {capacity}% ({power:.1f}W)";
          };

          "custom/audio-sink" = {
            exec = "${audioStatusScript}";
            return-type = "json";
            interval = 2;
            signal = 11;  # pkill -RTMIN+11 waybar forces an immediate refresh
            on-click = "switch-audio-sink";
            on-click-middle = "toggle-audio-flip";
            on-click-right = "${pkgs.pavucontrol}/bin/pavucontrol";
            on-scroll-up = "volume-step +5";
            on-scroll-down = "volume-step -5";
          };

          tray = {
            spacing = 10; # Functional spacing for tray items
            # icon-size is ricing
          };

          "custom/weather" = lib.mkIf hasWeather {
            exec = "${weatherScript}";
            return-type = "json";
            interval = 300; # Refresh every 5 minutes
            signal = 10;
            format = lib.mkDefault "{}";
            on-click = "${customConfig.apps.programs.terminal.command} -e ${weatherClickScript}";
          };

          "custom/power" = {
            format = lib.mkDefault "⏻";  # Unicode power symbol, theme can override
            tooltip = true;
            tooltip-format = lib.mkDefault "Power Menu";
            on-click = "wlogout";
          };

          "hyprland/mode" = {
            # Potentially no specific functional config needed if defaults are fine
            # The rice file can add styling or format if required
          };

          "custom/special-workspace" = lib.mkIf hasCkbNext {
            exec = "${specialWorkspaceScript}";
            return-type = "json";
            interval = 2;
            signal = 13;  # pkill -RTMIN+13 waybar forces an immediate refresh
          };

          "custom/ckb-color" = lib.mkIf hasCkbNext {
            exec = "${ckbScripts.colorStatusScript}";
            return-type = "json";
            interval = 30;  # infrequent poll; cycle/brightness scripts signal on change
            signal = 14;    # pkill -RTMIN+14 waybar forces an immediate refresh
          };

          # Case fans (RGB Fusion 2 D_LED1). Actions are set by the theme, like ckb-color.
          "custom/case-rgb" = lib.mkIf hasCaseRgb {
            exec = "${caseRgbScripts.statusScript}";
            return-type = "json";
            interval = 30;  # infrequent poll; the action scripts signal on change
            signal = 18;    # pkill -RTMIN+18 waybar forces an immediate refresh
          };

          "custom/bluetooth" = lib.mkIf hasBluetoothWidget {
            exec = "${bluetoothStatusScript}";
            return-type = "json";
            interval = 5;
            signal = 15;  # pkill -RTMIN+15 waybar forces an immediate refresh
            on-click = "${pkgs.blueman}/bin/blueman-manager";
            on-click-right = "${bluetoothToggleScript}";
          };

          # Waybar's built-in network module, scoped to the wireless interface only.
          # `interface = "wl*"` is deliberate: without it the module reports ethernet
          # state on wired hosts, duplicating the nm-applet tray icon — the reason the
          # earlier version of this widget was removed in d815714.
          network = lib.mkIf hasWifiWidget {
            interface = "wl*";
            # Functional formats without icons; rice can override with icons
            format-wifi = "{essid} ({signalStrength}%)";
            format-disconnected = "Disconnected";
            tooltip-format = "{ifname} via {gwaddr}";
            tooltip-format-wifi = "{essid} ({signalStrength}%) — {ipaddr}/{cidr} via {gwaddr}";
            # Left-click: rofi network picker (scan, connect, saved connections, rescan).
            on-click = "${pkgs.networkmanager_dmenu}/bin/networkmanager_dmenu";
            # Right-click: full NM TUI for what the picker can't do — hidden SSIDs,
            # enterprise auth, editing saved connections.
            on-click-right = "${customConfig.apps.programs.terminal.command} -e ${pkgs.networkmanager}/bin/nmtui";
          };

          "hyprland/workspaces" = {
            # Most settings like format-icons are pure rice.
            # persistent_workspaces could be functional if you always want a fixed number.
            # persistent_workspaces = { "*": 5 }; # Example: uncomment if desired functionally
          };
        }; # End mainBar
        }

        # Launcher bar configuration (conditional)
        (lib.mkIf launcherEnabled {
          launcherBar = {
            name = "launcherBar"; # Required so CSS class window#waybar.launcherBar matches
            layer = "bottom";
            position = "bottom";
            height = 48; # Base height for launcher
            spacing = 8; # Spacing between launcher items

            modules-left = [];
            modules-center = map (idx: "custom/launcher${toString idx}") (lib.lists.range 0 ((lib.length pinnedApps) - 1));
            modules-right = [];
          } // (generateLauncherModules pinnedApps);
        })
      ]; # End settings mkMerge
    }; # End programs.waybar

    # networkmanager_dmenu backs the network module's left-click picker.
    # This is functional config, not rice: the rofi *styling* already comes from
    # programs.rofi (hyprland/desktops/century-series/rofi.nix), which `rofi -dmenu` picks up
    # from ~/.config/rofi/config.rasi automatically.
    #
    # `obscure = True` is required, not cosmetic — it is what makes the passphrase
    # prompt pass rofi's `-password` flag. Without it the WiFi password is typed in
    # cleartext on screen. Note the key is `highlight`, not the `rofi_highlight` of
    # older releases (2.6.x renamed it; the old name parses but does nothing).
    xdg.configFile."networkmanager-dmenu/config.ini" = lib.mkIf hasWifiWidget {
      text = ''
        [dmenu]
        dmenu_command = rofi -dmenu
        highlight = True
        list_saved = True
        wifi_chars = ▂▄▆█

        [dmenu_passphrase]
        obscure = True

        [editor]
        terminal = ${customConfig.apps.programs.terminal.command}
        gui_if_available = True
      '';
    };

    home.packages = with pkgs; [
      # Dependencies for functional aspects of Waybar modules
      networkmanagerapplet  # For nm-applet system tray (exec-once in hyprland)
      pavucontrol           # For pulseaudio module on-click-right
      brightnessctl        # For backlight and kbd-brightness modules
      curl                 # For weather module HTTP requests
      jq                   # For weather module JSON parsing
      # audio-switcher script dependencies should be handled by its own module if it has any non-pkgs ones
    ] ++ lib.optionals hasBluetoothWidget [ pkgs.blueman ]
      ++ lib.optionals hasWifiWidget [ pkgs.networkmanager_dmenu ];

    systemd.user.services.waybar = {
      # These options are added to the [Unit] section of the systemd service file.
      UnitConfig = {
        # This tells systemd: "Only start this service if the
        # XDG_CURRENT_DESKTOP environment variable is present and set to Hyprland".
        # This check happens at login time, not at build time.
        ConditionEnvironment = "XDG_CURRENT_DESKTOP=Hyprland";
      };
    };
  };
}
