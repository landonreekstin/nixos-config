# ~/nixos-config/modules/home-manager/hyprland/screen-light.nix
# Screen lighting that follows the sun and the weather
# (customConfig.homeManager.services.screenLight).
#
# A small user daemon, re-evaluated every 5 s:
#   - time of day: real sunrise/sunset from Open-Meteo (no API key) at the configured
#     coordinates; bright and neutral by day, dimmer and warmer at night, with a three-hour
#     ramp centred on sunrise and sunset;
#   - weather (fetched every 15 min, same request): a gentle nudge by cloud cover (clear
#     a little brighter, overcast a little dimmer/warmer, rain a bit more), averaged over
#     about an hour so passing clouds do nothing. Weather only matters in daylight;
#   - every change glides in tiny steps every 5 s (at most ~0.6 % brightness and 20 K a
#     minute) so it is barely noticed; a fullscreen game/movie starting or ending fades
#     over ~5 s;
#   - a fullscreen window on any screen: a video player or browser ("movie") keeps the
#     brightness but caps the warmth; anything else ("game") gets true colours and a
#     brightness boost.
#
# Brightness goes to the real backlight over DDC/CI (ddcutil) on the first screen that
# answers; screens that don't get software dimming instead. Warmth is software on every
# screen. Both software parts go through wl-gammarelay-rs (screen-dim.nix), whose gamma
# ramps stack with — so must not be combined with — hyprsunset's colour matrix.
#
# DDC needs /dev/i2c-* access for the logged-in user: the host adds ddcutil's udev rules.
# Last applied state is written to $XDG_STATE_HOME/screen-light/status for debugging.
{ config, pkgs, lib, customConfig, ... }:

let
  cfg = customConfig.homeManager.services.screenLight;
  on = lib.elem "hyprland" customConfig.desktop.environments && cfg.enable;
  desktopLib = import ./desktops/lib.nix { inherit lib; };

  screenLight = pkgs.writeShellApplication {
    name = "screen-light";
    runtimeInputs = with pkgs; [ curl jq ddcutil systemd hyprland gawk coreutils ];
    text = ''
      state="''${XDG_STATE_HOME:-$HOME/.local/state}/screen-light"
      mkdir -p "$state"
      wx="$state/weather.json"
      url='https://api.open-meteo.com/v1/forecast?latitude=${cfg.latitude}&longitude=${cfg.longitude}&current=weather_code,cloud_cover&daily=sunrise,sunset&timezone=auto&forecast_days=1'
      bus=rs.wl-gammarelay
      iface=rs.wl.gammarelay

      # The DDC-capable screen: its i2c bus and its connector name (e.g. DP-1).
      ddc_bus=""; ddc_out=""
      find_ddc() {
        local info
        info=$(ddcutil detect --terse 2>/dev/null \
          | awk '/^Display/ { d = 1 } d && /I2C bus:/ { sub(/.*i2c-/, ""); b = $0 }
                 d && /DRM connector:/ { sub(/.*card[0-9]+-/, ""); print b, $0; exit }') || true
        ddc_bus=''${info%% *}; ddc_out=''${info#* }
        [ -n "$info" ] || { ddc_bus=""; ddc_out=""; }
      }

      fetch_weather() {
        if [ -z "$(find "$wx" -mmin -15 2>/dev/null)" ]; then
          if curl -sf --max-time 10 "$url" > "$wx.tmp"; then mv "$wx.tmp" "$wx"; else rm -f "$wx.tmp"; fi
        fi
      }

      # What is fullscreen on any screen: "game", "movie" or "normal". Looks at every
      # screen's visible workspace, not just the focused one, so moving the mouse to the
      # other screen never changes anything.
      mode_now() {
        local ws classes c mode=normal
        ws=$(hyprctl monitors -j 2>/dev/null | jq -c '[.[].activeWorkspace.id]' 2>/dev/null) || ws='[]'
        classes=$(hyprctl clients -j 2>/dev/null | jq -r --argjson ws "''${ws:-[]}" '
          .[] | select((.fullscreen | tostring) as $f | $f == "2" or $f == "3" or $f == "true")
              | select(.workspace.id as $w | $ws | index($w)) | .class | ascii_downcase' 2>/dev/null) || classes=""
        for c in $classes; do
          case "$c" in
            ${cfg.movieClasses}) [ "$mode" = game ] || mode=movie ;;
            *) mode=game ;;
          esac
        done
        echo "$mode"
      }

      # One tick of the lighting maths. Prints:
      #   <brightness> <temp K> <weather offset b> <weather offset t> <target b> <target t> <label>
      # Brightness is fractional so software dimming glides; the weather offset is
      # averaged over about an hour so passing clouds do nothing.
      tick_math() {
        local now sr ss code cloud
        now=$(date +%s)
        if [ -s "$wx" ]; then
          sr=$(date -d "$(jq -r '.daily.sunrise[0]' "$wx")" +%s 2>/dev/null || echo "")
          ss=$(date -d "$(jq -r '.daily.sunset[0]' "$wx")" +%s 2>/dev/null || echo "")
          code=$(jq -r '.current.weather_code // 0' "$wx")
          cloud=$(jq -r '.current.cloud_cover // 50' "$wx")
        fi
        # No weather yet (offline): fixed 7:00 sunrise / 18:00 sunset, no weather effect.
        [ -n "''${sr:-}" ] || sr=$(date -d 07:00 +%s)
        [ -n "''${ss:-}" ] || ss=$(date -d 18:00 +%s)
        code=''${code:-0}; cloud=''${cloud:-50}

        awk -v now="$now" -v sr="$sr" -v ss="$ss" -v code="$code" -v cloud="$cloud" \
            -v mode="$1" -v cb="$2" -v ct="$3" -v wb="$4" -v wt="$5" -v first="$6" -v dt_s="$7" '
          function clamp(x, lo, hi) { return x < lo ? lo : (x > hi ? hi : x) }
          function toward(a, b, s) { d = b - a; if (d > s) d = s; if (d < -s) d = -s; return a + d }
          BEGIN {
            # Daylight 0..1, ramping over the three hours centred on sunrise and on sunset.
            f = clamp((now - (sr - 5400)) / 10800, 0, 1)
            g = clamp(((ss + 5400) - now) / 10800, 0, 1)
            if (g < f) f = g
            # Weather: a gentle nudge, smooth in cloud cover (0 % = +8, 100 % = -6),
            # a little more for rain/snow/storms.
            db = 8 - 14 * clamp(cloud, 0, 100) / 100
            dw = -250 * clamp(cloud, 0, 100) / 100
            if (code >= 51) { db -= 4; dw -= 150 }
            sky = code >= 51 ? "wet" : (cloud >= 70 ? "cloudy" : (cloud < 30 ? "sunny" : "partly-cloudy"))
            # Average the weather over ~1 h (exponential, per elapsed second).
            if (first == 1) { wb = db; wt = dw }
            else { k = 1 - exp(-dt_s / 3600); wb += (db - wb) * k; wt += (dw - wt) * k }
            b = ${toString cfg.nightBrightness} + f * (${toString cfg.dayBrightness} - ${toString cfg.nightBrightness}) + f * wb
            t = ${toString cfg.nightTemp} + f * (6500 - ${toString cfg.nightTemp}) + f * wt
            when = f >= 1 ? "day" : (f <= 0 ? "night" : "sunrise/sunset")
            if (mode == "game")  { t = 6500; b = clamp(b + 15, 0, 90) }
            if (mode == "movie") { if (t < 5500) t = 5500 }
            b = clamp(b, 10, 100); t = clamp(t, 2500, 6500)
            # Drift at most ~0.6 % brightness and 20 K a minute: below what the eye notices.
            if (first == 1) { nb = b; nt = t }
            else { nb = toward(cb, b, 0.6 * dt_s / 60); nt = toward(ct, t, 20 * dt_s / 60) }
            printf "%.3f %.1f %.3f %.1f %.1f %d %s,%s,%s\n", nb, nt, wb, wt, b, t + 0.5, when, sky, mode
          }'
      }

      # Send brightness (fractional %) and warmth to the screens, skipping repeats.
      last_soft=""; last_t=""
      apply() {
        local b=$1 t out soft db force=''${3:-}
        t=$(awk -v x="$2" 'BEGIN { printf "%d", x + 0.5 }')
        db=$(awk -v x="$b" 'BEGIN { printf "%d", x + 0.5 }')
        if [ -n "$ddc_bus" ] && { [ "$db" != "$last_ddc" ] || [ -n "$force" ]; }; then
          if ddcutil --bus "$ddc_bus" setvcp 10 "$db" >/dev/null 2>&1; then last_ddc=$db; else find_ddc; fi
        fi
        # Screens without DDC: software dimming, gentler than a real backlight.
        soft=$(awk -v b="$b" 'BEGIN { printf "%.4f", 0.6 + 0.4 * b / 100 }')
        if [ -z "$force" ] && [ "$soft" = "$last_soft" ] && [ "$t" = "$last_t" ]; then return 0; fi
        for out in $(hyprctl monitors -j 2>/dev/null | jq -r '.[].name'); do
          busctl --user set-property "$bus" "/outputs/''${out//-/_}" "$iface" Temperature q "$t" 2>/dev/null || true
          if [ "$out" != "$ddc_out" ]; then
            busctl --user set-property "$bus" "/outputs/''${out//-/_}" "$iface" Brightness d "$soft" 2>/dev/null || true
          fi
        done
        last_soft=$soft; last_t=$t
      }

      # A game or movie starting/ending: fade to the new look over ~5 s.
      fade() {
        local i fb ft
        for i in $(seq 1 25); do
          fb=$(awk -v a="$1" -v b="$3" -v i="$i" 'BEGIN { x = i / 25; x = x * x * (3 - 2 * x); printf "%.3f", a + (b - a) * x }')
          ft=$(awk -v a="$2" -v b="$4" -v i="$i" 'BEGIN { x = i / 25; x = x * x * (3 - 2 * x); printf "%.1f", a + (b - a) * x }')
          apply "$fb" "$ft"
          sleep 0.2
        done
      }

      find_ddc
      cur_b=0; cur_t=6500; wb=0; wt=0; last_ddc=""; last_mode=""; tick=0; first=1; prev=$(date +%s)
      while true; do
        fetch_weather
        mode=$(mode_now)
        now=$(date +%s); dt_s=$((now - prev)); prev=$now
        if [ -n "$last_mode" ] && [ "$mode" != "$last_mode" ]; then
          # The target jumps, but the screens fade there.
          read -r nb nt wb wt tb tt label < <(tick_math "$mode" "$cur_b" "$cur_t" "$wb" "$wt" 1 "$dt_s")
          fade "$cur_b" "$cur_t" "$nb" "$nt"
        else
          read -r nb nt wb wt tb tt label < <(tick_math "$mode" "$cur_b" "$cur_t" "$wb" "$wt" "$first" "$dt_s")
          # Re-assert every 5 min: the gamma daemon or a screen may have restarted.
          if [ $((tick % 60)) -eq 0 ]; then apply "$nb" "$nt" force; else apply "$nb" "$nt"; fi
        fi
        cur_b=$nb; cur_t=$nt; last_mode=$mode; first=0; tick=$((tick + 1))
        echo "$(date '+%F %T') brightness=$nb temp=''${nt}K target=$tb/''${tt}K weather=$wb/''${wt}K ($label) ddc=''${ddc_out:-none}" > "$state/status"
        sleep 5
      done
    '';
  };
in
{
  config = lib.mkIf on {
    assertions = [{
      assertion = customConfig.homeManager.services.screenDim.enable
        && !customConfig.homeManager.services.hyprsunset.enable;
      message = "screenLight needs screenDim (wl-gammarelay) on and hyprsunset off.";
    }];

    home.packages = [ screenLight ];

    systemd.user.services.screen-light = {
      Unit = {
        Description = "Screen brightness and warmth from time of day and weather";
        BindsTo = [ "hypr-desktop-session.service" ];
        Wants = [ "wl-gammarelay.service" ];
        After = [ "hypr-desktop-session.service" "wl-gammarelay.service" ];
      };
      Service = {
        ExecStart = "${screenLight}/bin/screen-light";
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = map desktopLib.target customConfig.homeManager.hyprland.desktops.enabled;
    };
  };
}
