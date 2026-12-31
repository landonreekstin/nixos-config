# ~/nixos-config/modules/home-manager/hyprland/desktops/glade/desktop.nix
#
# The structural half of the glade Hyprland desktop: the glade
# (pkgs/glade) as the desktop on every monitor, and a session that can be driven with
# the mouse alone (or steered from the keyboard), everything labelled in plain words.
# Built for insideabush on blaney-pc, who asked for exactly that.
#
# What runs and what each click or key does. Everything visual — colours, fonts,
# bar/title-bar styling — is in the other files of this desktop. Its Hyprland
# settings go to hyprDesktops.glade, which keeps them out of every other desktop
# (../../desktops.nix).
{ config, pkgs, lib, customConfig, ... }:

let
  desktop = (import ../lib.nix { inherit lib; }).state customConfig "glade";

  glade = pkgs.callPackage ../../../../../pkgs/glade (import ../../../../../pkgs/vibe-local-src.nix customConfig "glade");
  colors = import ./colors.nix;
  rgb = c: "rgb(${lib.removePrefix "#" c})";

  # Right-click on the volume board: a small menu of every sound output that works right
  # now (a plugged-in jack, a connected screen, a Bluetooth speaker), the one in use
  # marked with a dot. Picking one makes it the default and moves playing sound onto it.
  soundOutputs = pkgs.writeShellScript "glade-sound-outputs" ''
    export PATH=${lib.makeBinPath [ pkgs.pulseaudio pkgs.jq pkgs.rofi pkgs.coreutils ]}:$PATH
    def=$(pactl get-default-sink)
    cur=$(pactl -f json list sinks | jq -r --arg d "$def" \
      '.[] | select(.name == $d) | "\(.properties["device.name"])/\(.active_port)"')
    # card<TAB>port<TAB>profile to switch to<TAB>label, one line per working output.
    # A Bluetooth headset has two output ports (music "headset-output" and phone-call
    # "headset-hf-output"); show it once, on the music port unless a call is running.
    list=$(pactl -f json list cards | jq -r '
      .[] | . as $c
      | [ .ports | to_entries[]
          | select(.value.direction == "output" or (.value.direction == null and (.key | test("output"))))
          | select(.value.availability == "available"
                   or (($c.name | startswith("bluez")) and .value.availability != "not available")) ]
      | if ($c.name | startswith("bluez")) and length > 1
        then [ (map(select(.value.profiles | index($c.active_profile))) + map(select(.value.profiles | any(startswith("a2dp")))) + .)[0] ]
        else . end
      | .[]
      | (if (.value.profiles | index($c.active_profile)) then $c.active_profile
         else ([.value.profiles[] | select($c.profiles[.].available) | {n: ., p: $c.profiles[.].priority}]
               | max_by(.p) | .n // empty) end) as $prof
      | [ $c.name, .key, $prof,
          (if ($c.name | startswith("bluez")) then $c.properties["device.description"]
           elif .value.type == "HDMI" then "Screen: \(.value.properties["device.product.name"] // .value.description)"
           elif .key == "analog-output-headphones" then "Headphones"
           elif .key == "analog-output-lineout" then "Speakers"
           else .value.description end) ] | @tsv')
    [ -n "$list" ] || exit 0
    n=$(printf '%s\n' "$list" | wc -l)
    h=$(( n * 60 + 60 ))
    pick=$(printf '%s\n' "$list" | while IFS=$'\t' read -r card port prof label; do
        if [ "$card/$port" = "$cur" ]; then echo "●  $label"; else echo "    $label"; fi
      done | rofi -dmenu -i -format i -no-custom -p "" \
        -theme-str "mainbox { margin: calc(50% - $(( h / 2 ))px) calc(50% - 200px); } inputbar { enabled: false; } listview { columns: 1; lines: $n; fixed-height: false; }")
    [ -n "$pick" ] || exit 0
    IFS=$'\t' read -r card port prof label < <(printf '%s\n' "$list" | sed -n "$(( pick + 1 ))p")
    [ "$prof" = "$(pactl -f json list cards | jq -r --arg c "$card" '.[] | select(.name == $c) | .active_profile')" ] \
      || pactl set-card-profile "$card" "$prof"
    sink=""
    for _ in $(seq 20); do
      sink=$(pactl -f json list sinks | jq -r --arg c "$card" '[.[] | select(.properties["device.name"] == $c)][0].name // empty')
      [ -n "$sink" ] && break
      sleep 0.1
    done
    [ -n "$sink" ] || exit 1
    pactl set-sink-port "$sink" "$port" 2>/dev/null || true
    pactl set-default-sink "$sink"
    for s in $(pactl list short sink-inputs | cut -f1); do pactl move-sink-input "$s" "$sink"; done
  '';

  # The homelab VPN board in the bar: "VPN on" / "VPN off", and a click switches it.
  vpn = customConfig.services.wireguard.nmClient;
  nmcli = "${pkgs.networkmanager}/bin/nmcli";
  vpnIsUp = "${nmcli} -t -f NAME connection show --active | grep -qx '${vpn.connectionName}'";
  vpnStatus = pkgs.writeShellScript "glade-vpn-status" ''
    if ${vpnIsUp}; then
      echo '{"text":"🔒 VPN on","class":"on","tooltip":"Connected to the homelab VPN. Click to disconnect"}'
    else
      echo '{"text":"🔓 VPN off","class":"off","tooltip":"Not connected to the VPN. Click to connect"}'
    fi
  '';
  vpnToggle = pkgs.writeShellScript "glade-vpn-toggle" ''
    if ${vpnIsUp}; then
      ${nmcli} connection down '${vpn.connectionName}'
    else
      ${nmcli} connection up '${vpn.connectionName}'
    fi
    ${pkgs.procps}/bin/pkill -RTMIN+9 waybar # show the change straight away
  '';

  # Which branch of this config the computer is on, for the bar (his ask, 2026-12-09). Normally a
  # calm cyan board with the branch name; pink when there is more to it (changes not saved yet,
  # GitHub out of step, behind main, a rebase stopped half way, work put aside), and pointing at
  # it says what. Reads only what is on this computer (no fetching), so it is cheap every few seconds.
  branchStatus = pkgs.writeShellScript "glade-branch-status" ''
    export PATH=${lib.makeBinPath [ pkgs.git pkgs.jq pkgs.coreutils ]}
    repo=${config.home.homeDirectory}/nixos-config
    [ -d "$repo/.git" ] || [ -f "$repo/.git" ] || { echo '{"text":""}'; exit 0; }
    g() { git -C "$repo" --no-optional-locks "$@" 2>/dev/null; }
    branch=$(g symbolic-ref --short -q HEAD) || branch="(no branch)"
    notes=()
    gd=$(g rev-parse --absolute-git-dir)
    if [ -d "$gd/rebase-merge" ] || [ -d "$gd/rebase-apply" ]; then notes+=("A rebase stopped half way: it needs finishing"); fi
    [ -f "$gd/MERGE_HEAD" ] && notes+=("A merge stopped half way: it needs finishing")
    [ "$branch" = "(no branch)" ] && notes+=("Not on any branch right now")
    changed=$(g status --porcelain | wc -l)
    [ "$changed" -gt 0 ] && notes+=("$changed changed file(s) not saved to the branch yet")
    if g rev-parse -q --verify '@{upstream}' >/dev/null; then
      ahead=$(g rev-list --count '@{upstream}..HEAD'); behind=$(g rev-list --count 'HEAD..@{upstream}')
      [ "$ahead" -gt 0 ] && notes+=("$ahead change(s) not on GitHub yet")
      [ "$behind" -gt 0 ] && notes+=("GitHub has $behind newer change(s) for this branch")
    elif [ "$branch" != "(no branch)" ]; then
      notes+=("This branch is not on GitHub yet")
    fi
    if [ "$branch" != main ] && g rev-parse -q --verify origin/main >/dev/null; then
      old=$(g rev-list --count HEAD..origin/main)
      [ "$old" -gt 0 ] && notes+=("main has $old newer change(s) this branch does not have")
    fi
    # the bar shows a short name (no "blaney/", long ones trimmed) so the clock never gets pushed off;
    # pointing at it still gives the whole name
    short=''${branch#blaney/}; [ ''${#short} -gt 16 ] && short="''${short:0:15}…"
    stashes=$(g stash list | wc -l)
    [ "$stashes" -gt 0 ] && notes+=("$stashes bit(s) of work put aside (stashed)")
    if [ ''${#notes[@]} -eq 0 ]; then
      jq -cn --arg b "$branch" --arg s "$short" '{text: ("⎇ " + $s), class: "calm", tooltip: ("On branch " + $b + "\nEverything is saved and up to date")}'
    else
      tip=$(printf '• %s\n' "''${notes[@]}")
      jq -cn --arg b "$branch" --arg s "$short" --arg t "$tip" '{text: ("⎇ " + $s + " ✦"), class: "nuance", tooltip: ("On branch " + $b + "\n" + ($t | rtrimstr("\n")))}'
    fi
  '';

  # The bar goes on the main monitor only, like the XFCE taskbar: the glade's lower
  # monitor is the ground in front of the scene, and a bar along its top would cut
  # across the path where it carries on from the screen above. waybar takes an output
  # name or a description, so a `desc:` identifier works with its prefix dropped.
  monitors = lib.filter (m: m.enabled) customConfig.desktop.monitors;
  mainMonitor = lib.findFirst (m: m.name == "main") null monitors;
  barOutput = if mainMonitor != null then lib.removePrefix "desc:" mainMonitor.identifier else null;

  # Keep the glade up: if it ever exits it comes back after a moment, rather than
  # leaving a bare desktop with nothing to click. Hyprland ends the loop at logout.
  # Each time round it starts the glade that is installed *now*, so after a rebuild the glade can
  # switch itself to the new version when his Thunderstorm button is pressed (resume.py in pkgs/glade)
  # and come back where it was, instead of needing a restart by hand.
  # XWayland (Steam, Proton games) lays the screens out side by side in the order Hyprland
  # found them, not where they really sit. With the lower screen found first, the main
  # screen's X position was 1600 pixels off its real one, so Steam's drop-down menus
  # opened on the lower screen where they could not be clicked. Switching the other
  # screens off and on once at login puts the main screen first, at the same spot in
  # both layouts. Runs before the glade starts, so its lower-screen board is not lost.
  monitorLine = m: "${m.identifier},${m.resolution},${m.position},${toString m.scale}"
    + lib.optionalString (m.transform != null) ",transform,${m.transform}";
  mainFirst = pkgs.writeShellScript "glade-main-monitor-first" ''
    hc=hyprctl
    first=$($hc monitors -j | ${pkgs.jq}/bin/jq -r '.[0] | .name, .description')
    printf '%s\n' "$first" | ${pkgs.gnugrep}/bin/grep -qxF ${lib.escapeShellArg barOutput} && exit 0
    ${lib.concatMapStrings (m: ''
      $hc keyword monitor ${lib.escapeShellArg "${m.identifier},disable"} >/dev/null
      sleep 1
      $hc keyword monitor ${lib.escapeShellArg (monitorLine m)} >/dev/null
    '') (lib.filter (m: m.name != "main") monitors)}
    sleep 1
  '';

  gladeDesktop = pkgs.writeShellScriptBin "glade-desktop" ''
    ${lib.optionalString (mainMonitor != null && lib.length monitors > 1) mainFirst}
    # Tell the dock (dock.nix) the screens are settled: it picks the lowest screen when it
    # starts, and a screen switching off under it sent it to the top one.
    touch "''${XDG_RUNTIME_DIR:-/tmp}/hypr/$HYPRLAND_INSTANCE_SIGNATURE/glade-monitors-ready"
    while true; do
      exe="/etc/profiles/per-user/$USER/bin/glade"
      [ -x "$exe" ] || exe="${glade}/bin/glade"
      "$exe" > "''${XDG_RUNTIME_DIR:-/tmp}/glade.log" 2>&1
      # The glade stepped aside (his Thunderstorm button, or a crash): restart the dock
      # with it, so it picks up a rebuild too (his ask, 2026-12-31). Its loop in dock.nix
      # brings it back; the window watcher ("dock.py watch") is left running.
      ${pkgs.procps}/bin/pkill -u "$USER" -f 'share/glade/dock\.py \[' || true
      sleep 1
    done
  '';

  # The bar's "Glade" button. Hyprland has no "minimise", so instead every monitor that
  # has windows on it moves to a fresh, empty workspace: the glade shows, and the
  # windows wait where they were — one click away in the bar's window list, which
  # switches back to them. Empty workspaces disappear by themselves once left.
  # Fresh ids start at 100 so no workspace rule bound to a low number catches them.
  gladeShow = pkgs.writeShellApplication {
    name = "glade-show";
    runtimeInputs = [ pkgs.hyprland pkgs.jq ];
    text = ''
      focused=$(hyprctl -j monitors | jq -r '.[] | select(.focused) | .name')
      next=$(hyprctl -j workspaces | jq '[.[].id, 99] | max + 1')
      hyprctl -j monitors | jq -r '.[] | "\(.name) \(.activeWorkspace.id)"' |
        while read -r mon ws; do
          windows=$(hyprctl -j workspaces | jq --argjson ws "$ws" '[.[] | select(.id == $ws) | .windows] | add // 0')
          if [ "$windows" -gt 0 ]; then
            hyprctl --batch "dispatch focusmonitor $mon ; dispatch workspace $next" > /dev/null
            next=$((next + 1))
          fi
        done
      hyprctl dispatch focusmonitor "$focused" > /dev/null
    '';
  };

  # Hands a keyboard command to the running glade, through the pipe it reads
  # (wayland.py in pkgs/glade). Gives up after a second if no glade is listening.
  # Alt+Tab like Windows: back to the window used just before this one, whichever screen
  # it is on (Hyprland's own cyclenext stays on one screen's workspace, and his windows
  # are usually on different screens). Alt+Shift+Tab goes to the one used longest ago,
  # so pressing it again and again visits every window. Minimised windows are skipped.
  altTab = pkgs.writeShellScript "glade-alt-tab" ''
    pick=$(hyprctl clients -j | ${pkgs.jq}/bin/jq -r --arg how "$1" '
      [.[] | select(.mapped and (.workspace.name | startswith("special") | not) and .focusHistoryID > 0)]
      | sort_by(.focusHistoryID) | (if $how == "back" then first else last end) | .address // empty')
    [ -n "$pick" ] && hyprctl --batch "dispatch focuswindow address:$pick; dispatch alterzorder top"
  '';

  # Win+Tab, as he asked: every full-screen or maximised window on screen goes down into
  # the dock (the same as its title bar's – button), so he can see what is behind it.
  # A click on it in the dock or the top bar brings it back.
  peekBehind = pkgs.writeShellScript "glade-peek-behind" ''
    hyprctl clients -j | ${pkgs.jq}/bin/jq -r '
      .[] | select(.mapped and .fullscreen != 0 and (.workspace.name | startswith("special") | not)) | .address' |
      while read -r addr; do ${glade}/bin/glade-dock minimize "$addr"; done
  '';

  gladeCtl = pkgs.writeShellScriptBin "glade-ctl" ''
    pipe="''${XDG_RUNTIME_DIR:-/tmp}/glade.ctl"
    [ -p "$pipe" ] || exit 0
    timeout 1 sh -c 'printf "%s\n" "$1" > "$2"' _ "$1" "$pipe"
  '';

  # The keys that steer the glade while the "glade" submap is on: arrows (or WASD)
  # walk along the path that goes that way, Tab / Shift+Tab choose a board, Enter or
  # Space opens it, Home (or H) goes back to the glade, Backspace to the place before.
  # Esc or Super+Home hands the keyboard back; so does any window taking the focus.
  steer = lib.concatStringsSep "\n" (lib.mapAttrsToList (key: cmd: "bind = ${key}, exec, glade-ctl ${cmd}") {
    ", left" = "left"; ", A" = "left";
    ", right" = "right"; ", D" = "right";
    ", up" = "up"; ", W" = "up";
    ", down" = "down"; ", S" = "down";
    ", tab" = "next"; "SHIFT, tab" = "prev";
    ", return" = "open"; ", KP_Enter" = "open"; ", space" = "open";
    ", home" = "home"; ", H" = "home";
    ", BackSpace" = "back";
  });

  # While the moon listens (a click on it in the glade), letters go to the glade instead
  # of the windows, for its easter egg (pkgs/glade: apex.py). The glade turns this submap
  # on itself and off again once it has heard the word, after ten seconds, or as soon as
  # a window takes the focus.
  moonLetters = lib.concatMapStringsSep "\n" (c: "bind = , ${c}, exec, glade-ctl key-${c}")
    (lib.stringToCharacters "abcdefghijklmnopqrstuvwxyz");

  # Shut down through the same "update first?" check as every other shutdown path on
  # a host that has it (modules/home-manager/services/shutdown-guard.nix).
  guarded = action:
    if customConfig.homeManager.services.shutdownGuard.enable
    then "shutdown-guard && ${action}" else action;
in
{
  config = lib.mkMerge [ (lib.mkIf desktop.enabled {
    home.packages = [ glade gladeDesktop gladeShow gladeCtl pkgs.blueman ];
    # Searching the Apps menu for "wifi" found nothing: the Wi-Fi picker was called
    # "NetworkManager Dmenu". Same file name, so this replaces the stock entry.
    xdg.desktopEntries.networkmanager_dmenu = {
      name = "Wi-Fi";
      genericName = "Join a Wi-Fi network";
      exec = "networkmanager_dmenu";
      icon = "nm-device-wireless";
      categories = [ "Network" "Settings" ];
      settings.Keywords = "wifi;wi-fi;wireless;internet;network;";
    };

    hyprDesktops.glade = {
      # Title bars on every window: drag to move, double-click to maximise, and the
      # two buttons below. Built against the same nixpkgs Hyprland, so the ABI matches.
      # Patched to run a command when a drag starts and ends, for snap.nix.
      plugins = [ (pkgs.hyprlandPlugins.hyprbars.overrideAttrs (old: {
        # click-raise: a click on a title bar always brings that window to the front, even
        # right beside another window's edge (whose resize grab used to take the click).
        patches = (old.patches or [ ]) ++ [ ./hyprbars-drag-hooks.patch ./hyprbars-click-raise.patch ];
      })) ];

      settings = {
        general = {
          resize_on_border = true; # drag any edge or corner to resize
          extend_border_grab_area = 25; # wide enough to find without aiming
          hover_icon_on_border = true;
        };
        # Focus follows clicks, like Windows: hovering scrolls a window without
        # stealing the keyboard from the one he is typing in.
        input.follow_mouse = lib.mkForce 2;
        # Clicking a window in the bar's list must bring it forward even when it is
        # on another workspace.
        misc.focus_on_activate = true;
        # Never move the pointer on a focus change: Steam's menus (STORE, LIBRARY...) kept
        # flinging it around on hover. Together with the steam popup rules below (2026-11-18).
        cursor.no_warps = true;

        # Every window floats: opens over the glade at its own size and can overlap,
        # like Windows. (The maximise button fills the monitor when wanted.)
        windowrule = [
          "float true, match:class .*"
          # The terminal's own default (640x400) is cramped for the Claude sessions he
          # spends his time in.
          "size 1100 700, match:class ^(kitty)$"
          # Gwenview (the picture viewer) opened half above the top of the screen, out of
          # reach of the mouse (2026-12-18): put it in the middle of the screen it opens on.
          "center true, match:class ^(org.kde.gwenview)$"
          # Steam's drop-down menus are untitled windows: keep them from fighting the main
          # window for focus, which flickered them and threw the pointer around.
          "stay_focused true, match:class ^(steam)$, match:title ^()$"
          "no_initial_focus true, match:class ^(steam)$, match:title ^()$"
        ] ++ lib.optionals (mainMonitor != null) [
          # Games open on the main (top) screen. On the lower one, Windows games under
          # Proton put his clicks in the wrong place: XWayland lays the two screens out
          # side by side, not one above the other. steam_app_* is Steam and Heroic (umu)
          # games, *.exe is Lutris's wine games.
          "monitor ${mainMonitor.identifier}, match:class ^(steam_app_.*|.*\\.exe)$"
        ] ++ [
          # War Thunder's own launcher opens the game as a plain floating window, so
          # the top bar covered its top edge; open it full screen instead.
          "fullscreen true, match:class ^(War Thunder.*)$"
        ];

        plugin.hyprbars = {
          bar_title_enabled = true;
          on_double_click = "hyprctl dispatch fullscreen 1";
          # R -> L: the close button sits in the far right corner, where he expects it,
          # then maximise, then minimise (into the dock: dock.nix).
          "hyprbars-button" = [
            "${rgb colors.pink}, 22, ✕, hyprctl dispatch killactive, ${rgb colors.ink}"
            "${rgb colors.moss}, 22, ▢, hyprctl dispatch fullscreen 1, ${rgb colors.ink}"
            "${rgb colors.amber}, 22, –, glade-dock minimize, ${rgb colors.ink}"
          ];
        };
      };

      # exec-once is additive in hyprlang, so this joins the functional list.
      # Super+Home: show the glade and let the keyboard steer it (Super+G is Steam).
      extraConfig = ''
        exec-once = glade-desktop
        # Notifications (update reminders, rebuild results). swaync's unit is only
        # WantedBy graphical-session.target, which this session never reaches, so
        # start it explicitly, as century-series does for its own units.
        exec-once = systemctl --user start swaync
        # Bluetooth in the bar's tray, next to the network icon (nm-applet).
        exec-once = ${pkgs.blueman}/bin/blueman-applet

        # The shortcuts his hands know from Windows and macOS: Alt+Tab to switch windows,
        # Alt+F4 to close one, Win+E for files, Print Screen to snip a part of the screen
        # (same as Super+Shift+S, saved to Pictures/Screenshots).
        bind = ALT, Tab, exec, ${altTab} back
        bind = ALT SHIFT, Tab, exec, ${altTab} round
        bind = ALT, F4, killactive,
        # Win+Tab: put away the full-screen window to see behind it (in place of the
        # window overview the other desktops have there).
        unbind = SUPER, Tab
        bind = SUPER, Tab, exec, ${peekBehind}
        bind = SUPER, E, exec, ${pkgs.kdePackages.dolphin}/bin/dolphin
        bind = , Print, exec, ${pkgs.grim}/bin/grim -g "$(${pkgs.slurp}/bin/slurp)" ${config.home.homeDirectory}/Pictures/Screenshots/$(date +%Y-%m-%d_%H-%M-%S).png

        bind = SUPER, home, exec, glade-show && glade-ctl keys
        submap = glade
        ${steer}
        bind = , escape, submap, reset
        bind = SUPER, home, submap, reset
        submap = glademoon
        ${moonLetters}
        bind = , escape, submap, reset
        submap = reset
      '';
    };
  })

  # The global app configs belong to the default desktop alone.
  (lib.mkIf desktop.isDefault {
    # The bar: big labelled buttons on the left, the open windows in the middle,
    # volume / tray / clock / power on the right. Replaces the keyboard-centric layout
    # (workspace numbers, CPU, memory) — he finds his windows in the list instead.
    programs.waybar.settings.mainBar = {
      output = lib.mkIf (barOutput != null) barOutput;
      modules-left = lib.mkForce [ "custom/glade-home" "custom/glade-apps" "custom/glade-games" ];
      modules-center = lib.mkForce [ "wlr/taskbar" ];
      modules-right = lib.mkForce ([ "custom/branch" "pulseaudio" "tray" ]
        ++ lib.optional vpn.enable "custom/vpn" ++ [ "clock" "custom/power" ]);

      "custom/glade-home" = {
        format = "🌿 Glade";
        tooltip-format = "Show the glade — your windows wait in the list in the middle";
        on-click = "glade-show";
      };
      "custom/glade-apps" = {
        format = "✿ Apps";
        tooltip-format = "Every app on the computer — click one to open it";
        on-click = "glade-dock apps -show drun -show-icons"; # a click outside closes it (dock.py)
      };
      "custom/glade-games" = {
        format = "🎮 Games";
        tooltip-format = "Every game on the computer — click one to play it";
        on-click = "glade-games"; # games.nix
      };
      "wlr/taskbar" = {
        # just the picture (his pick, 2026-12-14): with names, a busy day pushed the clock off
        # the bar. Pointing at one shows its title.
        format = "{icon}";
        icon-size = 18;
        all-outputs = true;
        on-click = "activate";
        on-click-middle = "close";
        tooltip-format = "{title}\nClick to bring it forward, middle-click to close it";
      };
      pulseaudio = {
        format = "🔊 {volume}%";
        format-muted = "🔇 muted";
        tooltip-format = "Volume — scroll to change it, click for sound settings, right-click to pick where sound plays";
        on-click = "${pkgs.pavucontrol}/bin/pavucontrol";
        on-click-right = "${soundOutputs}";
        scroll-step = 5;
      };
      "custom/branch" = {
        exec = "${branchStatus}";
        return-type = "json";
        interval = 5;
      };
      "custom/vpn" = lib.mkIf vpn.enable {
        exec = "${vpnStatus}";
        return-type = "json";
        interval = 5;
        signal = 9;
        on-click = "${vpnToggle}";
      };
      "custom/power" = {
        on-click = lib.mkForce "wlogout -b 3";
        format = lib.mkForce "⏻ Power";
        tooltip-format = lib.mkForce "Lock, log out, restart or shut down";
      };
    };

    # Clicking an app in the menu opens it straight away (rofi's default is a
    # double-click), and the list follows the pointer.
    programs.rofi.extraConfig = {
      me-select-entry = "MouseSecondary";
      me-accept-entry = "MousePrimary";
      # a click outside the menu closes it (the menu fills the screen, rofi.nix)
      kb-cancel = "Escape,Control+g,Control+bracketleft,MousePrimary";
      hover-select = true;
      # apps that run inside a terminal (btop, ...) need to know which one
      terminal = customConfig.apps.programs.terminal.command;
    };

    # The power menu, in words. Styling is wlogout.nix.
    programs.wlogout = {
      enable = true;
      layout = [
        { label = "lock"; action = "swaylock"; text = "Lock"; keybind = "l"; }
        { label = "logout"; action = "hyprctl dispatch exit"; text = "Log out"; keybind = "e"; }
        { label = "suspend"; action = "systemctl suspend"; text = "Sleep"; keybind = "s"; }
        { label = "reboot"; action = "systemctl reboot"; text = "Restart"; keybind = "r"; }
        { label = "shutdown"; action = guarded "systemctl poweroff"; text = "Shut down"; keybind = "p"; }
        # The way back out with the mouse alone: wlogout closes after any action.
        { label = "cancel"; action = "true"; text = "Never mind"; keybind = "n"; }
      ];
    };
  }) ];
}
