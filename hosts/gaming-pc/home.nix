# ~/nixos-config/hosts/gaming-pc/home.nix
{ inputs, pkgs, lib, config, unstablePkgs, ... }:

{
  customConfig.homeManager = {
    enable = true;
    services.updateNotification.enable = true;
    # The TV (HDMI-A-1) has no PC-settable brightness and is already on its
    # darkest preset, so dim its picture in software.
    services.screenDim.enable = true;
    # The right speaker (LG monitor's 3.5mm out) is quieter; 70/100 set by ear. The LG is a
    # DP pro-audio sink with no ports, so it is picked by EDID name rather than by port.
    services.audioBalance = {
      enable = true;
      match = "LG ULTRAGEAR";
      left = 70;
      right = 100;
    };
    # century-series behind the plain "Hyprland" entry at Ly, the Xbox 360 dashboard
    # as its own "Xbox 360 Dashboard" entry.
    hyprland.desktops = {
      enabled = [ "century-series" "xbox360" ];
      default = "century-series";
    };
    # App layouts: Super+F1-F4, and buttons at the end of the launcher bar. Workspaces
    # are per monitor (slot 1 = the one it shows now, 2 = a new empty one); apps
    # already open are moved instead of started again.
    hyprland.presets = {
      gaming = {
        key = "F1";
        label = "SORTIE";
        audioSink = "S27R65x";   # headphones, on the right monitor's jack
        apps = [
          { command = config.customConfig.apps.programs.browser.command; class = "firefox"; monitor = "main"; }
          { command = "steam"; class = "steam"; monitor = "main"; slot = 2; }
          { command = config.customConfig.apps.programs.chat.command; class = "vesktop"; monitor = "right"; }
          { command = "signal-desktop"; class = "signal"; monitor = "right"; }
        ];
      };
    };
    themes = {
      xbox360 = {
        transmissionUrl = "http://transmission.lan/transmission/rpc";
        jellyfinUrl = "http://jellyfin.lan";
        # Guide -> Audio. Outputs by EDID name, as in desktop.nix audioSinkMappings.
        audioDevices = let mic = "USB_Condenser_Microphone"; in [
          { label = "Speakers";   icon = "audio-speakers";   output = "LG ULTRAGEAR"; input = mic; }
          { label = "Headphones"; icon = "audio-headphones"; output = "S27R65x";      input = mic; }
          { label = "TV";         icon = "video-television"; output = "4Series43";    input = mic; }
          # The USB headset on the long extension cable, for the TV from bed: any
          # USB output (the condenser mic and the webcam are input-only).
          # TODO: narrow to its own name once it has been plugged in here.
          { label = "Headset"; icon = "audio-headset"; output = "alsa_output.usb-"; input = "same"; keepOnTv = true; }
        ];
      };
      xfce = "windows7";   # X11 desktop option; pick "Xfce Session" at the Ly greeter
      wallpaper = ../../assets/wallpapers/windows7-wallpaper.jpg;
      xfcePanel.trayApplets = [ "network" "bluetooth" "power" "clipboard" "nightlight" ];
      xfcePanel.nightlight = { tempDay = 6500; tempNight = 1500; };
      # gaming-pc's own pinned set (icon-only, left→right). Librewolf uses the Win7 Aero
      # "internet-web-browser" icon (the Internet Explorer blue-e in this theme). Spotify
      # forces X11 ozone since XFCE is an X11 session (its default .desktop has a Wayland
      # ozone flag that fails under X11).
      xfcePanel.pinnedApps = [
        { name = "Terminal";        exec = "kitty";                  icon = "kitty"; }
        { name = "System Settings"; exec = "xfce4-settings-manager"; icon = "preferences-system"; }
        { name = "Files";           exec = "thunar";                 icon = "system-file-manager"; }
        { name = "Librewolf";       exec = "librewolf";              icon = "internet-web-browser"; }
        { name = "Firefox";         exec = "firefox";                icon = "firefox"; }
        { name = "Chromium";        exec = "chromium";               icon = "chromium"; }
        { name = "Heroic";          exec = "heroic";                 icon = "com.heroicgameslauncher.hgl"; }
        { name = "Steam";           exec = "steam";                  icon = "steam"; }
        { name = "Vesktop";         exec = config.customConfig.apps.programs.chat.command; icon = "vesktop"; }
        { name = "Signal";          exec = "signal-desktop";         icon = "signal-desktop"; }
        { name = "Spotify";         exec = "env NIXOS_OZONE_WL=0 spotify"; icon = "spotify-client"; }
        { name = "VS Code";         exec = "code";                   icon = "vscode"; }
      ];
    };

    # Firefox is the primary browser here (Super+B, and the default for
    # text/html and every xdg-open). It replaced LibreWolf on 2026-09-15 after
    # the docs/browsers.md checklist passed on this machine — chrome theme,
    # Widevine/Prime playback, .lan, saved logins surviving a restart, search
    # keywords, and the sops-backed bookmarks.
    #
    # LibreWolf stays installed as a fallback (apps.nix) but is NOT managed by
    # this module: nothing here touches ~/.librewolf, so its hand-configured
    # profile is still there untouched if Firefox ever disappoints.
    #
    # The profile is the existing ~/.mozilla/firefox/lando directory, left over
    # from the old (never-imported, therefore inert)
    # modules/home-manager/programs/firefox.nix.
    browser.firefox = {
      enable = true;

      # century-series is this host's Hyprland rice; the chrome follows it.
      personal.chromeTheme = "century-series";

      # The Homelab dashboard on the NAS, rather than Firefox Home. It is served
      # over HTTP, so anything added to it (feeds, status widgets) works without
      # a rebuild here and shows up on every device that opens it.
      #
      # Note this is the Home button and new windows, NOT startup: restoreSession
      # keeps browser.startup.page = 3, so launching Firefox reopens the previous
      # session. Not set as a module default — .lan does not resolve for
      # restricted VPN peers, so blaney-pc must not inherit it.
      personal.startup.homepage = "http://home.lan/";

      # Substitute the two tokened bookmark URLs from the sops secrets declared
      # in apps.nix.
      personal.bookmarks.secrets.enable = true;

      # Bitwarden is the password manager here (the extension comes from the
      # personal preset), so Firefox must not offer to save or fill logins too.
      privacy.rememberPasswords = false;
    };
  };

  # Home Manager configuration for this Host
  home-manager = lib.mkIf config.customConfig.homeManager.enable {
    extraSpecialArgs = { inherit inputs unstablePkgs; customConfig = config.customConfig; };
    users.${config.customConfig.user.name} = {
      # Spotify itself comes from customConfig.apps.programs.music; this entry only
      # adds the Wayland/Ozone flags to its desktop launcher.
      xdg.desktopEntries.spotify = {
        name = "Spotify";
        genericName = "Music Player";
        exec = "spotify --enable-features=UseOzonePlatform --ozone-platform=wayland %U";
        icon = "spotify";
        terminal = false;
        categories = [ "Audio" "Music" "Player" "AudioVideo" ];
        mimeType = [ "x-scheme-handler/spotify" ];
      };
      # Start-menu entry for the `webcam` wrapper (see apps.nix). Lands under Multimedia in
      # the Whisker menu. accessories-camera is a real icon in the Windows 7 Aero set (present
      # in every size tier), so it resolves at all menu/panel sizes.
      xdg.desktopEntries.webcam = {
        name = "Webcam";
        genericName = "Webcam Viewer";
        exec = "webcam";
        icon = "accessories-camera";
        terminal = false;
        categories = [ "AudioVideo" "Video" ];
      };
      # Override guvcview's own .desktop purely to fix its Start-menu icon. Upstream ships
      # `Icon=/nix/store/…/pixmaps/guvcview.png` — an ABSOLUTE PATH, which bypasses icon-theme
      # lookup entirely, so the alias_icon entry in windows7-xfce-gtk.nix cannot reach it (that
      # alias still earns its keep for the WM_CLASS-based taskbar button and titlebar icon).
      # Naming this entry `guvcview` shadows the system copy: /etc/profiles/per-user/lando/share
      # precedes /run/current-system/sw/share in XDG_DATA_DIRS, so this one wins.
      xdg.desktopEntries.guvcview = {
        name = "Webcam Controls";
        genericName = "Webcam Viewer";
        comment = "Capture and adjust exposure, focus and white balance";
        exec = "guvcview";
        icon = "accessories-camera";
        terminal = false;
        categories = [ "AudioVideo" "Video" ];
      };

      # Super+Shift+P: Android-style autofill for apps that aren't browsers. Linux has no
      # OS autofill service, so rofi-rbw searches the Bitwarden vault (via rbw, the
      # unofficial CLI) and types the username/password/TOTP into the focused window
      # with wtype. Super+P still opens the desktop app. See docs/browsers.md.
      programs.rbw = {
        enable = true;
        settings = {
          email = "landonreekstin@gmail.com";
          base_url = "https://vaultwarden.lan";   # trusted via homelab.localCA.trustCA
          lock_timeout = 3600;
          pinentry = pkgs.pinentry-qt;
        };
      };
      home.packages = [ pkgs.rofi-rbw pkgs.wtype ];
      xdg.configFile."rofi-rbw.rc".text = ''
        action = type
        typer = wtype
        clipboarder = wl-copy
      '';
      wayland.windowManager.hyprland.settings.bind = [ "SUPER SHIFT, P, exec, rofi-rbw" ];

      # Discord's and Vesktop's voice keybinds. On Wayland both register them through
      # the GlobalShortcuts portal, and xdg-desktop-portal-hyprland has no approval
      # dialog (Vesktop's "Configure global shortcuts" opens nothing) and ignores the key
      # the app asks for: a shortcut fires only once a Hyprland `global` bind points at
      # it (until then Discord says "your desktop hasn't allowed this shortcut yet").
      # IDs are `<app-id>:<shortcut-id>`; `hyprctl globalshortcuts` lists what each app
      # has registered. Each extra Push to Mute keybind in Discord registers another
      # `-N` id, so C and V fire all of them; Vesktop's ids are fixed. Both clients get
      # the same keys, so whichever is running answers. `bindn` passes the key on to the
      # focused window too, so C and V still type and still work in games.
      # (First landed in be38f6c, which only ever reached update/2026-W46.)
      wayland.windowManager.hyprland.settings.bindn = let
        discord = "com.discordapp.Discord";
        discordPushToMute = [ "discord-push-to-mute" "discord-push-to-mute-8" "discord-push-to-mute-9" ];
      in [
        ", F8, global, ${discord}:discord-toggle-mute"
        ", F9, global, ${discord}:discord-toggle-deafen"
        ", F8, global, vesktop:toggleMute"
        ", F9, global, vesktop:toggleDeafen"
      ] ++ lib.concatMap (key:
        map (s: ", ${key}, global, ${discord}:${s}") discordPushToMute
        ++ [ ", ${key}, global, vesktop:pushToMute" ]
      ) [ "c" "v" ];

      # Discord (Flatpak) decodes H.264 Go Live streams through an OpenH264 library it
      # downloads into its own cache. Its voice engine asks for the ABI-7 file
      # (libopenh264-2.5.1-linux64.7.so), but the client's "OpenH264 cleanup" swapped the
      # cache to 2.7.0 (ABI 8) and deleted that file — so every stream connected and
      # never decoded a frame ("error 2012", `Failed to initialize decoder` in
      # logs/discord-webrtc_0). Supply nixpkgs' openh264, which is ABI 7 too, under the
      # name the engine asks for, and put it back whenever the cleanup deletes it again.
      # It is copied, not symlinked: the sandbox cannot follow a link into /nix/store,
      # and the runtime provides the libc/libstdc++ it links against.
      systemd.user = let
        dir = "%h/.var/app/com.discordapp.Discord/config/discord/discord_asset_cache/openh264";
        file = "libopenh264-2.5.1-linux64.7.so";
        lib' = "${pkgs.openh264}/lib/libopenh264.so.7";
      in {
        services.discord-openh264 = {
          Unit.Description = "Keep Discord's ABI-7 OpenH264 library in place";
          Service = {
            Type = "oneshot";
            ExecStart = "${pkgs.bash}/bin/sh -c '${pkgs.diffutils}/bin/cmp -s ${lib'} \"${dir}/${file}\" || ${pkgs.coreutils}/bin/install -m 0644 ${lib'} \"${dir}/${file}\"'";
          };
          Install.WantedBy = [ "default.target" ];
        };
        paths.discord-openh264 = {
          Unit.Description = "Watch Discord's OpenH264 cache";
          Path = {
            PathChanged = dir;
            MakeDirectory = true;
          };
          Install.WantedBy = [ "default.target" ];
        };
      };
    };
  };
}
