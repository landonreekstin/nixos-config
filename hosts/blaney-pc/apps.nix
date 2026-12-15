# ~/nixos-config/hosts/blaney-pc/apps.nix
{ config, pkgs, lib, ... }:

{
  # KDE System Monitor, kept when Plasma was dropped from this host. It only draws what
  # ksystemstats reports, and ksystemstats is D-Bus-activated (org.kde.ksystemstats1 →
  # plasma-ksystemstats.service), so it has to be registered with dbus and systemd, not
  # just installed — plasma6 used to do that. Without it the app opens with empty graphs.
  environment.systemPackages = [ pkgs.kdePackages.plasma-systemmonitor pkgs.kdePackages.ksystemstats ];
  services.dbus.packages = [ pkgs.kdePackages.ksystemstats ];
  systemd.packages = [ pkgs.kdePackages.ksystemstats ];

  # n8n for his vibin8n app (~/projects/vibin8n/docs/n8n.md): n8n's official image, because
  # n8n is unfree in nixpkgs, so services.n8n would compile it here. Localhost only on 5678,
  # where vibin8n expects it; his account, API key and workflows live in the n8n_data
  # volume. Pinned: bump the tag by hand (3.5.8 was "stable" on 2026-12-15).
  virtualisation.oci-containers.containers.n8n = {
    # from GitHub's registry: Docker Hub rate-limits anonymous pulls and refused the first one
    image = "ghcr.io/n8n-io/n8n:3.5.8";
    autoStart = true;
    ports = [ "127.0.0.1:5678:5678" ];
    volumes = [ "n8n_data:/home/node/.n8n" ];
    environment = {
      GENERIC_TIMEZONE = config.time.timeZone;
      TZ = config.time.timeZone;
      N8N_SECURE_COOKIE = "false"; # plain http on localhost
      N8N_DIAGNOSTICS_ENABLED = "false";
      N8N_PERSONALIZATION_ENABLED = "false";
    };
  };
  # vibin8n serves his Claude sign-in to n8n on 5679; the container reaches the host over
  # podman's bridge (host.containers.internal = 10.88.0.1), so open it there only
  networking.firewall.interfaces.podman0.allowedTCPPorts = [ 5679 ];

  # Game downloads must never make the desktop lag. ananicy-cpp keeps the download and
  # install work of game launchers below everything else: the CachyOS rules already push
  # Steam's shader building (fossilize_replay) and Heroic's GOG/Epic downloaders down and
  # lift known games up; these add Steam, Lutris and Amazon's downloader. steam gets a
  # little CPU priority too (its downloading, unpacking and disk work all happen inside
  # it), lutris only disk priority because it also runs the games. Download speed is not
  # capped: he chose full speed (2026-11-18), and these priorities keep the desktop smooth.
  services.ananicy = {
    enable = true;
    package = pkgs.ananicy-cpp;
    rulesProvider = pkgs.ananicy-rules-cachyos;
    extraRules = [
      { name = "steam"; nice = 5; ioclass = "best-effort"; ionice = 7; }
      { name = "lutris"; ioclass = "best-effort"; ionice = 7; }
      { name = "nile"; type = "BG_CPUIO"; }
    ];
  };

  customConfig = {

    apps = {
      defaultSet = "kde";
      defaults.kde.browser = "org.chromium.Chromium.desktop";

      programs = {
        # Chromium comes from Flatpak here, so no native browser is installed.
        # Super+B still works and matches the NAV launcher entry.
        browser = {
          package = null;
          command = "flatpak run org.chromium.Chromium";
        };
        # Discord also comes from Flatpak; vesktop is the native client used.
        chat = { package = pkgs.vesktop; exe = "vesktop"; };
      };
    };

    programs = {
      # Off since KDE was dropped from this host. partydeck is not built against KWin,
      # but its `enable_kwin_script` setting defaults to on and its launch path calls
      # KWin over D-Bus with `?` — so without Plasma a launch aborts, and unticking the
      # setting leaves you hand-positioning every split-screen window. Nobody was using
      # it, so it is off rather than half-working. See modules/nixos/programs/partydeck.nix.
      partydeck.enable = false;
      claudeCode.enable = true;
      # SimpleX Chat, its chats on his encrypted private-local USB stick: it only opens
      # while that is unlocked (and offers to unlock it). Until the stick is set up
      # (blaney-todo runbook 16, Part 2) it just says the drive is locked.
      # modules/nixos/programs/simplex.nix, docs/simplex.md.
      simplex = { enable = true; private.dir = "/mnt/private-local/simplex"; };
      # His R62D game (github.com/cblaney00/r62d) as an app; port 6262 open so friends can join his games.
      r62d = { enable = true; openFirewall = true; };
      # His VibeNote notes app (github.com/cblaney00/vibenote): "VibeNote" in the start menu.
      vibenote.enable = true;
      # His own private AI (docs/local-llm.md, runbook 16). RTX 3060 = compute 8.6. Models stay on
      # the internal disk (/ has room); chats live only on his encrypted USB stick. Localhost only.
      # No qwen4:35b-a3b: it is 36 GB and he has 31 GB of RAM + 12 GB of VRAM.
      localLlm = {
        enable = true;
        cudaArches = [ "sm_86" ];
        private.dir = "/mnt/private-local/llm";
        opencode.models = [ "gpt-oss:20b" "gemma4:26b" ];
      };
      # His soft gold ripple on the G915 keys (github.com/cblaney00/keyripple), over the
      # teal that g915-replug sets in hardware.nix. Resting teal at full strength: he
      # wanted it brighter than the app's own 40 %.
      keyripple = { enable = true; baseColor = "00B4A0"; };
      # His own vibe-coded app projects: the `vibe` command, ~/projects, and the dev
      # shells its .envrc files point at (customConfig.profiles.development.vibe-* in
      # ./profiles.nix). See docs/hosts/blaney-vibe-projects.md.
      vibeProjects = {
        enable = true;
        # His packaged apps are built from his project folders here, so a rebuild always
        # installs his newest work. Their pins are only *releases* for Lando's machines and
        # are never bumped to get a change onto this one (docs/companion-repos.md).
        localApps = { glade = "glade"; r62d = "r62d"; vibenote = "vibenote"; keyripple = "keyripple"; };
      };
      # The Batman (JAKKS TV game) with Lando: "The Batman: Join Online Game" in the start
      # menu, with the homelab VPN on. modules/nixos/programs/batman.nix.
      batman.enable = true;
      # Steel Horizon RTS, Lando's naval battle game on the PSP game's assets: "Steel Horizon"
      # in the start menu. The first run downloads the ISO from the NAS drop (homelab VPN
      # on). modules/nixos/programs/steel-horizon.nix.
      steel-horizon.enable = true;
      # Sub of Seas, Lando's co-op submarine game: "Sub of Seas" in the start menu, then Join
      # (the address is filled in), with the homelab VPN on. Built from the pinned source
      # (pkgs/sub-of-seas). modules/nixos/programs/sub-of-seas.nix.
      sub-of-seas.enable = true;
      # Principia RPG's pinned release, as the friends play it on lando's online server: "Principia RPG — Live Server" in
      # the start menu, with the homelab VPN on (pkgs/prin-rpg/release.nix). modules/nixos/programs/prin-rpg.nix.
      prin-rpg.enable = true;
      # PC ports and recomps from the Quiver catalog, under Games in the start menu.
      # modules/nixos/programs/quiver.nix.
      quiver.enable = true;
      # Call of Duty: Modern Warfare 2 (2009) on community servers. The game itself is
      # not packaged -- the module ships `mw2-install` (builds MW2 from its install ISOs)
      # and `iw4x` (syncs the IW4x client, then launches it). installDir defaults to
      # ~/Games/mw2 and no mediaDir is set: this host fetches the media over HTTP from the
      # NAS public drop rather than from a mount, so the path is passed on the command line
      # (docs/runbooks/mw2-iw4x-source.md).
      #
      # gamescope.output{Width,Height} stay unset deliberately. They only matter above
      # 1080p, and this host tops out at 1920x1080 (DP-1 1920x1080 + HDMI-0 1600x900), so
      # gamescope using the native mode is already correct.
      iw4x.enable = true;
    };

    packages = {
      nixos = with pkgs; [
      ];
      unstable-override = [
        "obs-studio"
        "vscode"
        # "firefox" comes from unstable while stable's 158.0.1 (2026-W44 update) is
        # not in the cache yet and would source-build. Drop it once stable is cached.
        "firefox"
        # "firefox" was overridden here because 25.11's pin (152.0.4) had fallen
        # out of the cache and source-rebuilt until the flake-updater timed out
        # on W39. 26.05 ships a cached 156.0, so stable is fine again.
        #"librewolf"
        #"brave"
        #"chromium"
        "desmume"
        "mgba"
        "claude-code"
        "signal-desktop"
      ];
      # kitty, vscode, vesktop and signal-desktop come from
      # customConfig.apps.programs (terminal, ide, chat, chatAlt).
      homeManager = with pkgs; [
        obs-studio
        notes
        CuboCore.corepaint
        kdePackages.kolourpaint
        kdePackages.kdenlive
        desmume
        mgba
        # Minecraft launcher; opens CurseForge modpacks (the CurseForge app has no Linux build).
        prismlauncher
        claude-code
        wireguard-ui
        (callPackage ../../pkgs/worldmonitor { })
      ];
      flatpak = {
        enable = true;
        packages = [
          "com.spotify.Client"
          "com.discordapp.Discord"
          "org.chromium.Chromium"
        ];
      };
    };

  };
}
