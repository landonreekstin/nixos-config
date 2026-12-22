# ~/nixos-config/hosts/gaming-pc/apps.nix
{ config, pkgs, lib, private, ... }:

{
  customConfig = {

    apps = {
      defaultSet = "kde";
      defaults.kde.browser = "firefox.desktop";

      # Firefox is the primary browser (Super+B) as of the 2026-09-15 checklist
      # pass in docs/browsers.md: chrome theme, Widevine/Prime playback, .lan,
      # saved logins surviving a restart, search keywords and the sops-backed
      # bookmarks were all verified on this machine.
      #
      # It is configured by customConfig.homeManager.browser.firefox in home.nix,
      # which builds its own wrapped package — so the collision guard in
      # modules/home-manager/system/apps.nix drops this package from
      # home.packages and the role's command resolves `firefox` from PATH. See
      # docs/browsers.md "ownsAppRole".
      programs.browser = {
        package = pkgs.firefox;
        exe = "firefox";
      };

      # Spotify tracks unstable here; the desktop entry with the Ozone/Wayland
      # flags is defined in the home-manager block in home.nix.
      programs.music.package = pkgs.unstable.spotify;

      # Vesktop is the chat role: its screen share can stream ONE app's audio via
      # venmic/PipeWire (the official Linux client only offers the whole system
      # mix). This role is the single switch for Super+C, the COMM launcher button
      # (desktop.nix), the Super+F1 preset, the XFCE panel pin and the XFCE
      # autostart (home.nix).
      #
      # Built at 1.7.2 (pkgs/vesktop): 1.7.0 added keybinds, and Vencord nags (and
      # refuses support to) anything below 1.6.9 while 26.05 ships 1.6.5. Based on
      # pkgs.unstable directly, not unstable-override, which would swap pkgs.vesktop
      # for every consumer.
      #
      # The Discord Flatpak stays installed (services.flatpak list below) as the
      # official-client fallback: `flatpak run com.discordapp.Discord`.
      programs.chat = {
        package = pkgs.callPackage ../../pkgs/vesktop { vesktop = pkgs.unstable.vesktop; };
        exe = "vesktop";
      };

      # Alternative browser (Super+Alt+B) is Chromium here rather than the
      # default Brave. ungoogled-chromium's binary is named `chromium`, so `exe`
      # must be set alongside the package. It used to be installed via
      # packages.homeManager; the role owns the install now, so it is not listed
      # in both places.
      #
      # ungoogled-chromium blocks Web Store downloads, so the ExtensionInstallForcelist
      # policy that installs Bitwarden in Brave cannot work here. This flag makes an
      # extension's .crx link offer to install instead, which is how Bitwarden and
      # Chromium Web Store (which keeps extensions updated) were installed by hand.
      # See docs/browsers.md.
      programs.browserAlt = {
        package = pkgs.ungoogled-chromium.override {
          commandLineArgs = "--extension-mime-request-handling=always-prompt-for-install";
        };
        exe = "chromium";
      };

      # Alternative gaming platform (Super+Alt+G) is Heroic rather than Lutris.
      # Both come from customConfig.profiles.gaming, so this role carries no
      # package and resolves `heroic` from PATH.
      programs.gamingAlt.command = "heroic";
    };

    programs = {
      # Off since KDE was dropped from this host. partydeck is not built against KWin,
      # but its `enable_kwin_script` setting defaults to on and its launch path calls
      # KWin over D-Bus with `?` — so without Plasma a launch aborts, and unticking the
      # setting leaves you hand-positioning every split-screen window. Nobody was using
      # it, so it is off rather than half-working. See modules/nixos/programs/partydeck.nix.
      partydeck.enable = false;

      # R62D, insideabush's tactical 5v5 browser game (`r62d` + menu entry).
      r62d.enable = true;

      # The Batman (JAKKS TV game, native), and hosting its online co-op: players join
      # 192.168.1.76:7845, which optiplex-fw forwards to this host through wg-nas
      # (see modules/nixos/programs/batman.nix and networking.nix).
      batman = {
        enable = true;
        host = true;
        hostInterfaces = [ "wg-nas" ];
      };

      # Sub of Seas, Lando's co-op submarine game, and hosting it: players join
      # 192.168.1.76:7845 (the Batman forward, so not both at once). Built from the pinned
      # source (pkgs/sub-of-seas). modules/nixos/programs/sub-of-seas.nix.
      # Principia RPG's pinned release, as the friends play it on the online server (pkgs/prin-rpg/release.nix).
      # modules/nixos/programs/prin-rpg.nix.
      prin-rpg.enable = true;

      sub-of-seas = {
        enable = true;
        host = true;
        hostInterfaces = [ "wg-nas" ];
      };

      # ComfyUI in a GPU container; web UI only for gaming-pc's own VPN peer and the
      # phone's private tunnel (10.10.0.18, not its everyday 10.10.0.3), through
      # wg-nas at http://10.10.0.11:8188. Models live in /var/lib/comfyui/models, not
      # in Nix. modules/nixos/programs/comfyui.nix, docs/comfyui.md.
      comfyui = {
        enable = true;
        interfaces = [ "wg-nas" ];
        allowedSources = [ "10.10.0.2/32" "10.10.0.18/32" ];
        # Uploads, outputs (prompts embedded), workflows and logs live on the NAS's
        # encrypted share; ComfyUI only runs while `private-share` has it mounted.
        private.dir = "/mnt/nas-private/generated";
        # Off this machine it asks for a password (user lando). Read it with
        # `sudo cat /run/secrets/comfyui-password`.
        auth.htpasswdFile = config.sops.secrets.comfyui-htpasswd.path;
      };

      # Local LLM, offline: Ollama + Open WebUI (http://localhost:8080, and over wg-nas at
      # http://10.10.0.11:8080) + opencode. Weights live on /mnt/games (/ is nearly full),
      # pulled with `llm-pull`, never in Nix. Chats (Open WebUI + opencode) live on the
      # encrypted private-local partition: unlock it with `private-local` first, until then
      # Open WebUI is off and opencode refuses to start. modules/nixos/programs/local-llm.nix,
      # docs/local-llm.md.
      localLlm = {
        enable = true;
        modelsDir = "/mnt/games/llm/ollama";
        private.dir = "/mnt/private-local/llm";
        interfaces = [ "wg-nas" ];
        allowedSources = [ "10.10.0.2/32" "10.10.0.18/32" ];
        corsAddresses = [ "10.10.0.11" ];   # wg-nas
        # The Ollama API (not Open WebUI) for mini-server's Hermes agent. optiplex-fw NATs
        # mini-server's calls to 10.10.0.11:11434 onto its own wg address 10.10.0.1, so they
        # arrive inside wg-nas's existing allowed IPs (docs/hermes.md, "The brain").
        remoteClients = [ "10.10.0.1/32" ];
        # Tags only (pull with llm-pull first); the first is opencode's default.
        opencode.models = [ "gpt-oss:20b" "qwen4:35b-a3b" "gemma4:26b" ];
      };

      # SimpleX Chat, with everything (database, files, settings) on the private-local
      # partition: it refuses to open while that is locked, and from the app menu offers
      # to unlock it. modules/nixos/programs/simplex.nix, docs/simplex.md.
      simplex = { enable = true; private.dir = "/mnt/private-local/simplex"; };

      # PC ports and recomps from the Quiver catalog (modules/nixos/programs/quiver.nix).
      quiver.enable = true;

      # IW4x needs a full MW2 (2009) install under it; `mw2-install` builds one from the
      # two ISOs on the NAS. /mnt/games has the room -- / is at 83%, and the install plus
      # its unpacking staging wants ~25 GB. See docs/runbooks/mw2-iw4x-source.md.
      iw4x = {
        enable = true;
        installDir = "/mnt/games/mw2";
        # The LG ULTRAGEAR (DP-1) is the gaming monitor: 2560x1440 native, 180 Hz.
        # MW2 renders at its 1080p ceiling and gamescope upscales to fill it.
        gamescope = {
          outputWidth = 2560;
          outputHeight = 1440;
        };
        mediaDir = "/mnt/nas/games/installers/Call Of Duty Modern Warfare 2 [English][PC][2DVDs][WwW.GamesTorrents.CoM]";
      };

      # `vault-install`: Gamarr PC grabs from the NAS -> /mnt/games/vault -> Heroic.
      # vaultDir defaults to /mnt/nas/games/vault, which nasClient already mounts here.
      vaultInstall = {
        enable = true;
        installDir = "/mnt/games/vault";
      };

      claudeCode = {
        enable = true;
        # Merging to main needs `--admin` (branch ruleset), which auto mode otherwise
        # blocks every time. gaming-pc only: blaney-pc must never merge.
        permissions.allow = [ "Bash(gh pr merge:*)" ];
        # lando's hyprland-keys working clone lives alongside nixos-config on this host.
        extraChownPaths = [ "/home/lando/hyprland-keys" ];
        remoteControl = {
          atStartup = true;
          server = {
            enable = true;
            directories = [
              # nixos-config stays root: `rebuild` needs it, and the settings.json
              # hooks already chown its files back to lando.
              "/home/lando/nixos-config"
              # analogue-pocket needs no root, so serve it as its owner — files stay
              # lando-owned and no chown hook is involved.
              { path = "/home/lando/emulation/analogue-pocket"; user = "lando"; }
            ];
          };
        };
      };
    };

    packages = {
      nixos = with pkgs; [
        kitty
        pavucontrol
        gnome-disk-utility
        mgba

        # pupdate and flashgbx now live in the `emulation` devShell, not here:
        #   nix develop ~/nixos-config#emulation   (or just cd ~/emulation, via direnv)
        # See modules/nixos/development/emulation.nix. flashgbx still needs no udev
        # rule — the CH340 lands in group dialout, which lando is already in.

        # rom archive handling; general-purpose enough to stay global
        zip
        unzip
        p7zip

        # smbclient and kio-extras for Dolphin network shares
        kdePackages.kio-extras
        cifs-utils
        samba

        # The Jellyfin desktop client (formerly Jellyfin Media Player): the full
        # Jellyfin app in every session. "TV" mode is its own couch interface;
        # the xbox360 rice also browses the server natively (Media -> Videos).
        jellyfin-desktop

        # Webcam (Logitech C920e on /dev/video0). guvcview is the GUI app — resolution/format
        # picker plus exposure/focus/white-balance sliders; v4l-utils provides v4l2-ctl for
        # enumerating what the camera actually supports (`v4l2-ctl --list-formats-ext`).
        guvcview
        v4l-utils

        # Quick low-latency webcam preview. Usage: webcam [WxH] [fps]  (default 1280x720 30)
        #
        # Tuned for the XFCE-over-xrdp session (see CLAUDE.md "Remote XFCE via RDP"):
        #   --vo=x11    xorgxrdp has NO hardware GL, so mpv's default vo=gpu would silently
        #               fall back to llvmpipe software GL. Force the software X11 path instead
        #               so the render pipeline is predictable rather than accidental.
        #   input_format=mjpeg
        #               The C920e only reaches 720p/1080p at 30fps in MJPEG; the driver default
        #               is raw YUYV, which caps out low and pushes a far larger USB stream.
        #   --untimed --profile=low-latency
        #               Live source — don't buffer for A/V sync.
        #   --no-audio  There is no audio over xrdp on this host (needs pulseaudio-module-xrdp,
        #               not wired up), so the webcam mic is never audible. Don't stall on it.
        # mpv is referenced by absolute store path: it comes from the per-user profile, which a
        # systemPackages script must not depend on being present.
        (writeShellScriptBin "webcam" ''
          set -euo pipefail
          RES="''${1:-1280x720}"
          FPS="''${2:-30}"
          DEV="''${WEBCAM_DEV:-/dev/video0}"

          if [ ! -e "$DEV" ]; then
            echo "webcam: no capture device at $DEV" >&2
            echo "Plugged in? Check: ls /dev/video*  and  v4l2-ctl --list-devices" >&2
            exit 1
          fi
          if [ ! -r "$DEV" ]; then
            echo "webcam: $DEV exists but is not readable by $(id -un)" >&2
            echo "The 'video' group grants access — check: id -nG" >&2
            exit 1
          fi

          # A v4l2 capture device is exclusive; a browser tab or the other desktop session
          # holding it makes mpv fail with an opaque ioctl error. Name the real cause.
          if ${pkgs.psmisc}/bin/fuser "$DEV" >/dev/null 2>&1; then
            echo "webcam: $DEV is already in use by another program:" >&2
            ${pkgs.psmisc}/bin/fuser -v "$DEV" >&2 || true
            echo "Close it (browser tab, other desktop session) and retry." >&2
            exit 1
          fi

          exec ${pkgs.mpv}/bin/mpv \
            --title="Webcam" \
            --vo=x11 \
            --profile=low-latency \
            --untimed \
            --no-audio \
            --demuxer-lavf-o=input_format=mjpeg,video_size="$RES",framerate="$FPS" \
            "av://v4l2:$DEV"
        '')

        # Build all host configs and push their store paths to the NAS binary cache.
        # Run after a big nixpkgs update to warm the cache for all machines.
        # Usage: cache-push-all
        (writeShellScriptBin "cache-push-all" ''
          set -euo pipefail
          NAS="ssh://lando@192.168.1.76"
          FLAKE="/home/lando/nixos-config"
          HOSTS="gaming-pc optiplex blaney-pc justus-pc asus-laptop asus-m15 atl-mini-pc optiplex-nas"

          for host in $HOSTS; do
            echo "==> [$host] evaluating..."
            # The real private repo, so lando's hosts build what they will actually run.
            drv=$(NIXPKGS_ALLOW_UNFREE=1 nix eval --impure --raw \
              --override-input private git+file:///home/lando/nixos-private \
              "$FLAKE#nixosConfigurations.$host.config.system.build.toplevel" 2>/dev/null) || {
              echo "    SKIP: eval failed for $host"
              continue
            }
            echo "==> [$host] building $drv"
            nix build "$drv" --no-link || {
              echo "    SKIP: build failed for $host"
              continue
            }
            echo "==> [$host] pushing to NAS cache..."
            nix copy --to "$NAS" "$drv"
            echo "==> [$host] done"
          done

          echo ""
          echo "cache-push-all complete."
        '')
      ];
      unstable-override = [
        "obs-studio"
        "vscode"
        "brave"
        "ungoogled-chromium"
        "claude-code"
        "gurk-rs"
        "vlc"
        "signal-desktop"
      ];
      # vscode, firefox, discord and signal-desktop now come from
      # customConfig.apps.programs (ide, browser, chat, chatAlt). browserAlt is
      # Chromium here, so brave is listed below to keep it installed.
      homeManager = with pkgs; [
        # Kept installed alongside Firefox, but no longer on the browser role and
        # deliberately NOT managed by customConfig.homeManager.browser — its
        # hand-configured ~/.librewolf profile is untouched and stays as a
        # fallback. It used to need an unstable-override because 25.11 marked
        # librewolf insecure so Hydra never built it; 26.05 ships a cached
        # 156.0-1, so it comes from stable now.
        librewolf

        jamesdsp
        remmina
        md-tui
        brave  # no longer installed by the browserAlt role (now Chromium)
        qbittorrent
        obs-studio
        kdePackages.konversation
        kdePackages.kdenlive
        claude-code
        (callPackage ../../pkgs/worldmonitor { })
        # insideabush's news-briefing app, from its github:cblaney00/f-117 pin
        (callPackage ../../pkgs/f-117 { })
        zoom-us
        gurk-rs
        vlc
        keepassxc
      ];
      # Declared here rather than installed by hand, so nix-flatpak owns it and a
      # fresh deploy reinstalls it.
      #
      # mcpelauncher (Minecraft Bedrock) comes from Flathub rather than
      # pkgs.mcpelauncher-ui-qt for the same reason as Discord: it has to track the
      # game. Flathub is on 1.8.3 while nixpkgs sits at 1.7.6/1.6.4, and an outdated
      # launcher refuses to open the current Bedrock build. Note it needs Bedrock
      # bought on Google Play — a Windows/Xbox purchase grants no entitlement to the
      # Android APK the launcher downloads, and the Windows build is UWP so Wine and
      # Proton are not an alternative.
      flatpak = {
        enable = true;
        packages = [
          "com.discordapp.Discord"
          "io.mrarm.mcpelauncher"
        ];
      };
    };

  };


  # Two bookmarks in the shared tree embed a credential in their URL. Home
  # Manager renders bookmarks.html into the Nix store, which is world-readable,
  # and this repo is public — so the tokens live only here and are substituted
  # into a copy under $HOME at activation. owner is required: the substitution
  # runs in the user's Home Manager activation, not as root.
  # Consumed by customConfig.homeManager.browser.firefox.personal.bookmarks.secrets.
  sops.secrets = {
    browser-dashboard-token = {
      sopsFile = private.secret "gaming-pc";
      owner = config.customConfig.user.name;
      mode = "0400";
    };
    browser-reader-hash = {
      sopsFile = private.secret "gaming-pc";
      owner = config.customConfig.user.name;
      mode = "0400";
    };
    # ComfyUI's login (customConfig.programs.comfyui.auth above): the bcrypt line nginx
    # checks, and the password itself so it can be looked up.
    comfyui-htpasswd = {
      sopsFile = private.secret "gaming-pc";
      owner = "nginx";
      mode = "0400";
      restartUnits = [ "nginx.service" ];
    };
    comfyui-password = {
      sopsFile = private.secret "gaming-pc";
      mode = "0400";
    };
  };

  # The Discord Flatpak ships with `devices=all` (every webcam, USB and input device).
  # It is only the fallback client here (Vesktop is the daily one), so it gets the GPU
  # and nothing else; voice still works through PipeWire. Re-add "all" if video calls
  # from the fallback client are ever needed.
  services.flatpak.overrides."com.discordapp.Discord".Context.devices = [ "!all" "dri" ];

  programs.zoom-us.enable = true;

  # Bitwarden is the password manager on this machine (see docs/browsers.md).
  #
  # The role installs bitwarden-desktop per user, which keeps its polkit action out
  # of /run/current-system/sw/share/polkit-1. "Unlock with system authentication"
  # needs that action (it can't pkexec it into /usr/share on NixOS), so the same
  # package goes into the system profile too.
  environment.systemPackages = [ config.customConfig.apps.programs.passwordManager.package ];

  # Chromium and Brave are not managed by customConfig.homeManager.browser, so they
  # get the Bitwarden extension and lose their own password manager through managed
  # policies. The shared attrset keeps the two files from drifting apart.
  # The force-install is Brave-only: ungoogled-chromium cannot fetch from the Web Store
  # (see the browserAlt comment above), so there Bitwarden is installed by hand.
  environment.etc = let
    builtinManagersOff = {
      PasswordManagerEnabled = false;
      AutofillAddressEnabled = false;
      AutofillCreditCardEnabled = false;
    };
  in {
    "chromium/policies/managed/bitwarden.json".text = builtins.toJSON builtinManagersOff;
    "brave/policies/managed/bitwarden.json".text = builtins.toJSON (builtinManagersOff // {
      ExtensionInstallForcelist = [
        "nngceckbapebfimnlniiiahkandclblb;https://clients2.google.com/service/update2/crx"
      ];
    });
  };
}
