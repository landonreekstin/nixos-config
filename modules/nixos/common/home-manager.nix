# ~/nixos-config/modules/nixos/common/home-manager.nix
{ inputs, lib, config, ... }:

let
  # Option tree shared by customConfig.homeManager.browser.{firefox,librewolf}.
  # The two Home Manager browser modules are generated from the same upstream
  # mkFirefoxModule.nix and expose identical options, so the presets in
  # modules/home-manager/programs/browser/ drive both from one definition and
  # the host-facing options are declared once here.
  #
  # Declared on the NixOS side because Home Manager receives customConfig as a
  # plain attrset through extraSpecialArgs rather than as its own option tree,
  # so HM modules in this repo cannot declare options at all — see the header
  # of modules/nixos/apps/programs.nix.
  mkBrowserOptions = { browserName, defaultProfilePath }: with lib; {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Whether to enable the declarative ${browserName} profile presets.";
    };

    profilePath = mkOption {
      type = types.str;
      default = defaultProfilePath;
      description = ''
        Profile directory name under the browser's config dir. An existing
        profile is adopted rather than replaced — run `ls ~/.mozilla/firefox/`
        or `ls ~/.librewolf/` to find the current value.
      '';
    };

    overrideConfig = mkOption {
      type = types.bool;
      default = true;
      description = ''
        When true, preset prefs are written to the profile's user.js and
        re-enforced at every browser start, so a change made in the browser UI
        reverts on restart.

        When false, they are compiled into the package's autoconfig as
        defaultPref(), so they act as defaults and a UI change persists. This
        is the same mechanism LibreWolf uses for its own settings.

        Extensions, userChrome.css, bookmarks, search and containers are
        managed declaratively either way.
      '';
    };

    ownsAppRole = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Whether this browser is the one on customConfig.apps.programs.browser.

        When true, the role's `command` is forced to the bare binary name so
        Super+B and the launcher buttons reach the *wrapped* build this module
        produces rather than the unwrapped store path (see the config block in
        modules/nixos/apps/programs.nix).

        Set false when a host configures this browser but drives the role with
        a different one — gaming-pc manages Firefox declaratively while Super+B
        still opens its hand-configured LibreWolf.

        This cannot be detected automatically: deciding it from
        apps.programs.browser.package would make defining browser.command
        depend on reading a sibling of the same submodule, which is infinite
        recursion.
      '';
    };

    extraSettings = mkOption {
      type = with types; attrsOf (oneOf [ bool int str ]);
      default = { };
      description = "Extra about:config prefs, merged over both presets.";
      example = literalExpression ''{ "browser.tabs.inTitlebar" = 0; }'';
    };

    # ── Privacy layer ──────────────────────────────────────────────────────
    privacy = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Apply the LibreWolf-equivalent hardening preset: telemetry and
          studies off, strict tracking protection, Global Privacy Control, no
          speculative connections, trimmed referers, TLS hardening,
          geolocation off, no sponsored content, plus the privacy extensions.
        '';
      };

      sanitizeOnShutdown = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Clear cookies and site storage when the browser closes, as LibreWolf
          does. Off by default: it is the single biggest usability cost, since
          every login dies with the browser.
        '';
      };

      disableSafeBrowsing = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Strip Safe Browsing entirely, as LibreWolf does. Off by default — it
          removes malware and phishing protection, not just the Google lookups.
        '';
      };

      promptDownloadDir = mkOption {
        type = types.bool;
        default = false;
        description = "Ask where to save every download instead of using downloadDir.";
      };

      downloadDir = mkOption {
        type = types.str;
        default = "${config.customConfig.user.home}/Downloads";
        defaultText = literalExpression ''"''${customConfig.user.home}/Downloads"'';
        description = "Fixed download directory, used when promptDownloadDir is false.";
      };

      resistFingerprinting = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Enable privacy.resistFingerprinting. Off by default: it forces a
          light theme and a fixed window size, and breaks canvas and font
          rendering on many sites.
        '';
      };

      httpsOnlyMode = mkOption {
        type = types.bool;
        default = false;
        description = ''
          Enable HTTPS-only mode. Off by default because the homelab
          (jellyfin.lan, radarr.lan, …) is served over plain HTTP.
        '';
      };

      useSystemDNS = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Set network.trr.mode = 5 — DoH explicitly off, use the system
          resolver. Required for .lan: DoH bypasses the local Unbound resolver
          and .lan stops resolving.
        '';
      };

      rememberPasswords = mkOption {
        type = types.bool;
        default = true;
        description = "Let the browser save and autofill logins. LibreWolf disables this.";
      };

      enableDRM = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Enable EME/Widevine so Netflix, Prime Video and similar play.
          LibreWolf blocks the GMP manager outright.
        '';
      };

      allowAutoplay = mkOption {
        type = types.bool;
        default = true;
        description = "Allow media autoplay. LibreWolf blocks it entirely.";
      };

      extraExtensions = mkOption {
        type = with types; listOf package;
        default = [ ];
        description = "Extra add-on packages installed alongside the privacy set.";
        example = literalExpression ''
          with pkgs.nur.repos.rycee.firefox-addons; [ privacy-badger ]
        '';
      };
    };

    # ── Personal layer ─────────────────────────────────────────────────────
    personal = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Apply the personal preset: bookmarks, chrome theme, search engines,
          containers and startup behaviour. Independent of the privacy layer —
          either can be enabled without the other.
        '';
      };

      chromeTheme = mkOption {
        type = types.enum [ "catppuccin-mocha" "century-series" "windows7" "none" ];
        default = "catppuccin-mocha";
        description = ''
          userChrome.css theme for the toolbar, urlbar and tabs. The files live
          in modules/home-manager/programs/browser/chrome/.
        '';
      };

      bookmarks = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Manage the bookmarks toolbar declaratively.";
        };

        toolbarVisibility = mkOption {
          type = types.enum [ "always" "never" "newtab" ];
          default = "always";
          description = "When to show the bookmarks toolbar.";
        };

        sharedTree = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Include the shared bookmark tree from
            modules/home-manager/programs/browser/bookmarks.nix.

            That tree is lando's, read out of his LibreWolf profile — his
            homelab, his mail, and two URLs whose tokens only exist in
            secrets/gaming-pc.yaml. Set false on a host belonging to someone
            else and supply their own set through `extra`.
          '';
        };

        extra = mkOption {
          type = types.anything;
          default = [ ];
          description = "Host-specific bookmarks, appended to the shared tree when sharedTree is on.";
        };

        secrets = {
          enable = mkOption {
            type = types.bool;
            default = false;
            description = ''
              Substitute the @PLACEHOLDER@ tokens in the shared bookmark tree
              from sops secrets at activation.

              Two bookmarks embed a credential in their URL. Home Manager
              renders bookmarks.html into the Nix store, which is
              world-readable — and this repo is public — so the tokens live
              only in sops and are written into a copy under $HOME.

              The host must declare the matching sops.secrets with
              owner = <user> so the user-level activation can read them.
            '';
          };

          directory = mkOption {
            type = types.str;
            default = "/run/secrets";
            description = "Directory sops-nix renders the bookmark secrets into.";
          };
        };
      };

      containers = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Manage the container set declaratively. This writes
            containers.json with force, replacing any containers created in
            the browser, so it is worth turning off on a host whose profile
            was set up by hand.
          '';
        };
      };

      search = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Manage search engines and the default engine declaratively.";
        };

        default = mkOption {
          type = types.str;
          default = "DuckDuckGo No-AI";
          description = ''
            Name of the default engine. Must be a key of the engine set in
            modules/home-manager/programs/browser/personal.nix.
          '';
        };
      };

      startup = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Manage startup, new-tab and dark-theme prefs.";
        };

        restoreSession = mkOption {
          type = types.bool;
          default = true;
          description = "Reopen the previous session's windows and tabs on start.";
        };

        homepage = mkOption {
          type = types.str;
          default = "about:home";
          description = ''
            Homepage URL. Used by the home button, and on start when
            restoreSession is false.
          '';
        };

        newTabPage = mkOption {
          type = types.enum [ "firefox-home" "blank" ];
          default = "firefox-home";
          description = ''
            What a new tab shows. Sponsored tiles and stories are off either
            way — that is handled by the privacy layer.
          '';
        };
      };

      extraExtensions = mkOption {
        type = with types; listOf package;
        default = [ ];
        description = "Extra add-on packages installed alongside the personal set.";
      };
    };
  };

  # Every directory under modules/home-manager/hyprland/desktops/ is a desktop, plus any
  # a downstream repo registers through hyprland.desktops.extra.
  hyprlandDesktopNames = lib.attrNames (lib.filterAttrs (_: t: t == "directory")
    (builtins.readDir ../../home-manager/hyprland/desktops))
    ++ lib.attrNames config.customConfig.homeManager.hyprland.desktops.extra;
in
{
  options.customConfig.homeManager = with lib; {
    enable = mkOption {
      type = types.bool;
      default = true; # Generally, if using this structure, HM is enabled for the user.
      description = "Whether Home Manager is configured for the primary user.";
    };
    # modules/home-manager/system/bash.nix
    claudeShellShortcuts = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Define the ccn / ccnc / ccnr bash functions (open Claude in ~/nixos-config).
        Turn off on a host that ships its own commands under those names: a shell
        function would shadow them.
      '';
    };
    services = {
      # modules/home-manager/hyprland/screen-dim.nix
      screenDim = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Per-screen software dimming for Hyprland (wl-gammarelay-rs), for screens
            the PC can't set the backlight of. `screen-dim` and SUPER+CTRL+PageUp/
            PageDown/Home act on the focused screen.
          '';
        };
        minPercent = mkOption {
          type = types.ints.between 1 100;
          default = 20;
          description = "Lowest level screen-dim goes to, so a screen never turns fully black.";
        };
      };
      # modules/home-manager/hyprland/screen-light.nix
      screenLight = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Set screen brightness (DDC/CI where the screen answers, software otherwise) and
            warmth from the time of day and the weather at latitude/longitude, with true
            colours for fullscreen games. Needs screenDim on and hyprsunset off.
          '';
        };
        latitude = mkOption { type = types.str; example = "39.41"; description = "Decimal latitude for sun and weather."; };
        longitude = mkOption { type = types.str; example = "-77.41"; description = "Decimal longitude (west is negative)."; };
        dayBrightness = mkOption { type = types.ints.between 10 100; default = 70; description = "Daytime brightness % before weather."; };
        nightBrightness = mkOption { type = types.ints.between 10 100; default = 35; description = "Night brightness %."; };
        nightTemp = mkOption { type = types.ints.between 2500 6500; default = 3800; description = "Night warmth in Kelvin (6500 = neutral)."; };
        movieClasses = mkOption {
          type = types.str;
          default = "*mpv*|*vlc*|*celluloid*|*haruna*|*totem*|*jellyfin*|*firefox*|*librewolf*|*chrom*|*brave*|*freetube*";
          description = "Shell case pattern of lowercased window classes that count as a movie when fullscreen; any other fullscreen window is a game.";
        };
      };
      hyprsunset = {
        enable = mkOption {
          type = types.bool;
          default = (lib.elem "hyprland" config.customConfig.desktop.environments);
          description = "Whether to enable night light (hyprsunset) for Hyprland.";
        };
        nightTemp = mkOption {
          type = types.int;
          default = 2500;
          description = "Default night temperature in Kelvin (1000–6500). Adjustable at runtime via waybar scroll.";
        };
        dayTemp = mkOption {
          type = types.int;
          default = 6500;
          description = "Day temperature in Kelvin applied during daytime hours.";
        };
        transitionMinutes = mkOption {
          type = types.int;
          default = 30;
          description = "Duration of gradual day/night transitions in minutes (scheduled timer only).";
        };
        dayStartHour = mkOption {
          type = types.int;
          default = 7;
          description = ''
            Hour (0–23) when daytime begins and day temperature is applied.
            Fallback only: used when solar.enable = false, or if sunwait fails.
          '';
        };
        nightStartHour = mkOption {
          type = types.int;
          default = 20;
          description = ''
            Hour (0–23) when nighttime begins and night temperature is applied.
            Fallback only: used when solar.enable = false, or if sunwait fails.
          '';
        };
        # Fixed hours drift badly across the year: a 20:00 boundary is ~40 min
        # after sunset in late September and ~2h40m after it in December. With
        # solar tracking on, the boundary is the real sunset/sunrise at these
        # coordinates and the hours above are only a fallback.
        solar = {
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Follow real sunrise/sunset at latitude/longitude instead of dayStartHour/nightStartHour.";
          };
          latitude = mkOption {
            type = types.str;
            default = "32.78N";
            description = "Latitude in sunwait format: decimal degrees with N or S appended.";
            example = "51.48N";
          };
          longitude = mkOption {
            type = types.str;
            default = "96.80W";
            description = "Longitude in sunwait format: decimal degrees with E or W appended.";
            example = "0.00W";
          };
          twilight = mkOption {
            type = types.enum [ "daylight" "civil" "nautical" "astronomical" ];
            default = "daylight";
            description = ''
              Which twilight defines the boundary. "daylight" is the sun touching the
              horizon, so the warm shift starts at sunset; "civil" holds daytime until
              roughly 25 minutes past sunset, and the later types hold it longer still.
            '';
          };
        };
      };
      updateNotification = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = "Whether to enable a once-per-login desktop notification when the nixos-config repo has upstream updates.";
        };
      };
      maxVolume = mkOption {
        type = types.ints.between 100 400;
        default = 100;
        description = "Highest volume, in percent, that `volume-step` (the Hyprland volume keys and waybar scroll) will raise a sink to. Above 100 is a software boost.";
      };
      audioBalance = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Keep a left/right balance on one output. `volume-step` (the Hyprland volume keys
            and waybar scroll) holds the ratio at every volume, and a login unit re-applies it
            at the current loudest-channel level. WirePlumber remembers per-channel volumes
            between sessions; the login unit is the net for anything that flattened them
            (e.g. a raw `wpctl set-volume`).
          '';
        };
        port = mkOption {
          type = types.str;
          default = "analog-output-headphones";
          description = "PulseAudio port name the balance applies to; sinks whose active port differs are left alone. Ignored when `match` is set.";
        };
        match = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "LG ULTRAGEAR";
          description = ''
            Pick the sink by a substring of "<sink name>|<description>|<device name>" instead
            of by port — the same string `desktop.hyprland.audioSinkMappings` matches. Needed
            for HDMI/DP pro-audio sinks, which have no ports; the device name there is the
            display's EDID name. Takes precedence over `port`.
          '';
        };
        left = mkOption {
          type = types.ints.between 0 100;
          default = 100;
          description = "Relative left-channel level (Windows-style balance, e.g. 50).";
        };
        right = mkOption {
          type = types.ints.between 0 100;
          default = 100;
          description = "Relative right-channel level (Windows-style balance, e.g. 67).";
        };
      };
      rebuildShutdownNotify = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = "Show a critical desktop notification at next login if the last `rebuild-shutdown` failed. Enable on hosts where rebuild-shutdown is used unattended.";
        };
      };
      releaseNotes = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Pop up a short, plain-English "what's new" window at login whenever the build
            brings notes (or blaney-todo runbooks) the user hasn't seen yet, and install a
            `whats-new` command that shows them all again.
          '';
        };
        title = mkOption {
          type = types.str;
          default = "Lando's nix release notes for you";
          description = "Window title and heading of the release-notes popup.";
        };
        entries = mkOption {
          type = types.listOf (types.submodule {
            options = {
              date = mkOption { type = types.str; description = "YYYY-MM-DD the note was written."; };
              changes = mkOption { type = types.listOf types.str; description = "One plain-English line per change."; };
            };
          });
          default = [ ];
          description = ''
            Release notes, newest first, written inline. Shown after the notes in entriesDir.
            blaney-pc: hosts/blaney-pc/release-notes.nix, the frozen archive.
          '';
        };
        entriesDir = mkOption {
          type = types.nullOr types.path;
          default = null;
          description = ''
            Folder with one release note per file, named YYYY-MM-DD-<slug>.nix, each holding a
            list of plain-English lines (the date comes from the name). Shown newest first,
            ahead of `entries`. One file per note means two branches adding notes never
            conflict (blaney-pc: hosts/blaney-pc/release-notes/).
          '';
        };
        showNewTasks = mkOption {
          type = types.bool;
          default = false;
          description = "Also list blaney-todo runbooks (docs/runbooks/blaney) added since the last popup.";
        };
      };
      shutdownGuard = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Before a desktop shutdown, offer to install updates first whenever origin/main has
            commits the config checkout doesn't ("Update now, then shut down" runs
            `update-shutdown`). Silent (exits "go ahead") when there is nothing new.
          '';
        };
        offerTasks = mkOption {
          type = types.bool;
          default = false;
          description = ''
            Also show the dialog whenever blaney-todo runbooks are waiting, with a "Have Claude
            do a task, then shut down" button that runs `blaney-todo --unattended`. Only for
            hosts that have the blaney-todo command (blaney-pc).
          '';
        };
      };
    };
    # Hyprland desktops: each one a whole Hyprland session built from the shared
    # functional layer plus its own pieces (modules/home-manager/hyprland/desktops/
    # <name>/). Every enabled desktop gets a display-manager entry; `default` is the
    # plain "Hyprland" one and owns hyprland.conf. See docs/theming.md "Hyprland desktops".
    hyprland.desktops = {
      enabled = mkOption {
        type = types.listOf (types.enum hyprlandDesktopNames);
        default = [ ];
        example = [ "century-series" "xbox360" ];
        description = ''
          The Hyprland desktops this host offers, each as its own login entry: any
          directory under modules/home-manager/hyprland/desktops/. Must include
          `default`.
        '';
      };
      default = mkOption {
        type = types.nullOr (types.enum hyprlandDesktopNames);
        default = if config.customConfig.homeManager.hyprland.desktops.enabled == [ ] then null
          else lib.head config.customConfig.homeManager.hyprland.desktops.enabled;
        defaultText = literalExpression "head enabled, or null";
        description = ''
          The desktop behind the plain "Hyprland" login entry (the one
          ~/.config/hypr/hyprland.conf sources when the environment names no
          other). It is also the one whose app theming
          (waybar, rofi, kitty, GTK, ...) is installed, since those apps read one
          global config file each.
        '';
      };
      extra = mkOption {
        type = types.attrsOf types.path;
        default = { };
        example = literalExpression ''{ glade = ./modules/home-manager/desktops/glade; }'';
        description = ''
          Desktops that live outside this module library (in a downstream host repo),
          as name → directory. Each is imported and declared exactly like a directory
          under modules/home-manager/hyprland/desktops/, and can then be listed in
          `enabled`.
        '';
      };
    };
    # App presets: one keybind or launcher-bar button lays out a set of apps across
    # monitors and workspaces (`hypr-preset <name>`, modules/home-manager/hyprland/presets.nix).
    hyprland.presets = mkOption {
      default = { };
      description = ''
        Named Hyprland app layouts. Running one starts each app (or moves its already
        open windows) onto a workspace of the given monitor. Each preset is bound to
        Super+`key` and gets a button on the launcher bar when that is enabled.
      '';
      type = types.attrsOf (types.submodule {
        options = {
          key = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "F1";
            description = "Key bound with Super to run the preset, or null for none.";
          };
          label = mkOption {
            type = types.str;
            description = "Launcher-bar button text.";
          };
          audioSink = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "S27R65x";
            description = ''
              Audio output to switch to (moving playing streams with it): part of the
              sink's name, description or device name, as in
              customConfig.desktop.hyprland.audioSinkMappings. Null leaves audio alone.
            '';
          };
          apps = mkOption {
            description = "The apps the preset places.";
            type = types.listOf (types.submodule {
              options = {
                command = mkOption {
                  type = types.str;
                  description = "Command that starts the app when none of its windows are open.";
                };
                class = mkOption {
                  type = types.str;
                  description = "Case-insensitive regex for the app's Hyprland window class.";
                };
                monitor = mkOption {
                  type = types.str;
                  description = "The `name` of an entry in customConfig.desktop.monitors.";
                };
                slot = mkOption {
                  type = types.ints.positive;
                  default = 1;
                  description = ''
                    Which workspace on that monitor: 1 is the one it is showing when the
                    preset runs; 2, 3, ... are new empty workspaces created on it. Apps
                    with the same monitor and slot share a workspace.
                  '';
                };
              };
            });
          };
        };
      });
    };
    themes = {
      kde = mkOption {
        type = types.enum [ "windows7" "windows7-alt" "default" "bigsur" "none" ];
        default = "none";
        description = "Set the Plasma theme for Home Manager.";
      };
      plasmaOverride = mkEnableOption "Override user-session set Plasma configuration.";
      xbox360 = {
        devSource = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "/home/lando/xbox360-dashboard";
          description = ''
            Build the dashboard (pkgs/xbox360-dashboard) from this local checkout
            of github:landonreekstin/xbox360-dashboard instead of the pinned rev,
            to try a change before pushing it. Needs --impure, which `rebuild`
            always passes. Leave null in committed host config.
          '';
        };
        transmissionUrl = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "http://transmission.lan/transmission/rpc";
          description = ''
            Transmission RPC endpoint the xbox360 rice's Marketplace -> Downloads
            page polls. null hides the Downloads row.
          '';
        };
        jellyfinUrl = mkOption {
          type = types.nullOr types.str;
          default = null;
          example = "http://jellyfin.lan";
          description = ''
            Jellyfin server the xbox360 rice's Media -> Videos library browses.
            null hides the Videos library.
          '';
        };
        audioDevices = mkOption {
          type = types.listOf (types.submodule {
            options = {
              label = mkOption {
                type = types.str;
                example = "Headphones";
                description = "Name shown in the Guide's Audio list and in the switch toast.";
              };
              icon = mkOption {
                type = types.str;
                default = "audio-speakers";
                description = "Freedesktop icon name for the row.";
              };
              output = mkOption {
                type = types.str;
                example = "LG ULTRAGEAR";
                description = ''
                  Substring matched against "<sink name>|<description>|<alsa.name>" of
                  each sink, as in desktop.hyprland.audioSinkMappings. On HDMI/DP the
                  alsa.name is the display's EDID name, which survives the pro-output-N
                  renumbering.
                '';
              };
              input = mkOption {
                type = types.str;
                example = "USB_Condenser_Microphone";
                description = ''
                  The microphone that goes with this output: a substring matched
                  against "<source name>|<description>|<alsa.name>", or "same" for
                  the input of the output's own sound card (a USB headset's mic).
                '';
              };
              keepOnTv = mkOption {
                type = types.bool;
                default = false;
                description = ''
                  TV Mode moves the sound to the TV unless this device is the one
                  in use — for a headset, which goes wherever you sit.
                '';
              };
            };
          });
          default = [ ];
          description = ''
            The xbox360 rice's Audio choices (Guide -> Audio): each one sets the
            output AND the microphone in one go. Empty keeps the plain
            "Sound Output" cycle in Console Settings.
          '';
        };
      };
      centurySeries.night = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Swap the century-series theme to its night-mission stealth palette
            (F-117/B-2: red accents on near-black) at sunset, and back at
            sunrise. Independent of, and layered under, hyprsunset: that shifts
            colour temperature, this shifts the palette itself.

            Only has an effect when century-series is the default Hyprland desktop.
          '';
        };
        mode = mkOption {
          type = types.enum [ "auto" "day" "night" ];
          default = "auto";
          description = ''
            Initial mode, seeded into ~/.cache/century-night-state on first
            run. "auto" follows the sun; "day"/"night" pin a palette. Changed
            at runtime with `century-night day|night|auto`, and the runtime
            value wins from then on.
          '';
        };
        transitionSeconds = mkOption {
          type = types.int;
          default = 90;
          description = ''
            Wall-clock length of the ramp the SUN triggers. Nobody is watching
            this one, so it is long and cinematic.
          '';
        };
        manualTransitionSeconds = mkOption {
          type = types.int;
          default = 10;
          description = ''
            Wall-clock length of a ramp a PERSON triggered — the widget, the
            keybind, or `century-night day|night|toggle`. Separate from
            transitionSeconds because the two want opposite things: someone who
            just clicked is waiting for feedback. A manual ramp also crosses
            waybar over on its FIRST step rather than its midpoint, since the
            bar can only cross once and that is the part being watched. Use
            `century-night now day|night` to skip the ramp entirely.
          '';
        };
        steps = mkOption {
          type = types.int;
          default = 10;
          description = ''
            Interpolation steps in the ramp. Each step is a pre-built palette,
            waybar stylesheet and CRT shader in the store, so raising this
            costs store space and evaluation time, not runtime work. Set to 1
            for an effectively instant switch.
          '';
        };
        keyboard = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Put the ckb-next keyboard on its RED cycle entry at night and
            restore the previous one by day. Only has an effect when
            hardware.peripherals.ckb-next.enable is also set.

            A manual cycle with SUPER+CTRL+K still wins until the next
            boundary: this writes the same ~/.cache/ckb-color-state the cycle
            script uses, it does not lock it.
          '';
        };
        caseFans = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Put the case fans on RED at night and restore the previous colour by
            day, keeping their brightness and effect. Only has an effect when
            hardware.peripherals.caseRgb.enable is also set. A click on the CASE
            widget still wins until the next boundary.
          '';
        };
        brightnessCap = mkOption {
          type = types.nullOr (types.ints.between 1 100);
          default = 70;
          description = ''
            At the night switch, lower every screen (screen-dim), the ckb-next
            keyboard and the case fans to this percentage. Anything already at or
            below it is left alone. At the day switch every screen returns to
            its last daytime level (100 unless it was set lower during the
            day), whatever was done to it overnight. The keyboard and fans
            return to their pre-night level unless changed by hand overnight.
            Each part only applies when its feature is enabled
            (homeManager.services.screenDim, hardware.peripherals.ckb-next,
            hardware.peripherals.caseRgb). null turns this off.
          '';
        };
      };
      xfce = mkOption {
        type = types.enum [ "windows7" "none" ];
        default = "none";
        description = "Set the XFCE theme for Home Manager.";
      };
      xfcePanel = {
        pinnedApps = mkOption {
          type = with types; listOf (submodule {
            options = {
              name = mkOption { type = str; description = "Launcher label (shown as tooltip)."; };
              exec = mkOption { type = str; description = "Command to launch."; };
              icon = mkOption { type = str; description = "Icon name or absolute path."; };
            };
          });
          default = [];
          description = ''
            Icon-only app launchers pinned to the XFCE (windows7) taskbar, ordered
            left→right (the Win7 analog of homeManager.themes.pinnedApps for KDE).
          '';
          example = lib.literalExpression ''
            [ { name = "Files"; exec = "thunar"; icon = "system-file-manager"; } ]
          '';
        };
        trayApplets = mkOption {
          type = with types; listOf (enum [ "network" "bluetooth" "power" "clipboard" "nightlight" ]);
          default = [ "network" ];
          description = ''
            Status-notifier applets autostarted into the XFCE systray, left→right:
            network (nm-applet), bluetooth (blueman), power (xfce4-power-manager),
            clipboard (xfce4-clipman), nightlight (redshift-gtk — day/night color temp).
          '';
        };
        iconSize = mkOption {
          type = types.ints.between 16 48;
          default = 28;
          description = "Panel icon size (px) for the XFCE windows7 taskbar.";
        };
        nightlight = {
          tempDay = mkOption {
            type = types.ints.between 1000 25000;
            default = 6500;
            description = "Daytime color temperature (K) for the nightlight (redshift) applet.";
          };
          tempNight = mkOption {
            type = types.ints.between 1000 25000;
            default = 3500;
            description = "Nighttime color temperature (K); lower = warmer.";
          };
          latitude = mkOption {
            type = types.float;
            default = 41.88;
            description = "Latitude for redshift's manual day/night transition (default: Chicago).";
          };
          longitude = mkOption {
            type = types.float;
            default = -87.63;
            description = "Longitude for redshift's manual day/night transition.";
          };
        };
      };
      wallpaper = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = "Absolute path to the desktop wallpaper. If null, a default will be used.";
        example = "/path/to/my/wallpaper.png";
      };
      xfceWallpaper = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = ''
          Landscape wallpaper for the XFCE windows7 session only, overriding the global
          `wallpaper` there. Lets a host give XFCE a different (e.g. aviation) wallpaper than
          its KDE aerotheme without changing the shared `wallpaper`. Portrait monitors still
          use the vertical default (carrier-top); per-monitor `desktop.monitors.*.wallpaper`
          overrides both. If null, XFCE falls back to `wallpaper`.
        '';
        example = literalExpression "../../assets/wallpapers/f-15-satellite.jpg";
      };
      pinnedApps = mkOption {
        type = with types; listOf str;
        default = [
          "applications:systemsettings.desktop"
          "applications:org.kde.konsole.desktop"
          "applications:org.kde.kcalc.desktop"
          "applications:org.kde.dolphin.desktop"
          "applications:firefox.desktop"
          "applications:chromium-browser.desktop"
        ];
        description = "List of desktop file entries to pin to the taskbar/iconTasks widget.";
        example = ''
          [
            "applications:firefox.desktop"
            "applications:org.kde.konsole.desktop"
            "applications:code.desktop"
          ]
        '';
      };
    };
    # ── Browsers ───────────────────────────────────────────────────────────
    # Both entries take the same preset submodules, built by mkBrowserOptions
    # at the top of this file. Implemented by
    # modules/home-manager/programs/browser/.
    #
    # Firefox exists as the escape hatch from LibreWolf's packaging: nixpkgs
    # periodically marks LibreWolf insecure, Hydra then stops building it, and
    # any host that has not pinned it to unstable source-builds a Firefox fork —
    # which is what keeps stalling the weekly flake-update PRs.
    browser = {
      firefox = mkBrowserOptions {
        browserName = "Firefox";
        defaultProfilePath = config.customConfig.user.name;
      };

      librewolf = mkBrowserOptions {
        browserName = "LibreWolf";
        defaultProfilePath = "rbb3lgdy.default";
      };
    };
  };

  config = {
    home-manager = {
      # Overwrite existing .hm-backup files on each rebuild instead of failing.
      # Without this, HM fails when a backup file already exists from a previous run.
      overwriteBackup = true;

      useGlobalPkgs = true;
      useUserPackages = true;
      backupFileExtension = "hm-backup";

      # Load the shared HM module set for every managed user on every host.
      sharedModules = [
        inputs.plasma-manager.homeModules.plasma-manager
        ../../home-manager/default.nix
      ];
    };
  };
}
