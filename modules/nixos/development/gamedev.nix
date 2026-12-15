# ~/nixos-config/modules/nixos/development/gamedev.nix
{ config, pkgs, lib, ... }:

# Game development with Claude Code: the awesome-gamedev-agent-skills catalog (a router
# skill + 77 engine/discipline/genre/workflow skills) loaded as a per-session plugin, plus
# engine toolchains and Blender (with its MCP server), behind a `gd` launcher and a
# ~/gamedev workspace. The counterpart of ./reverse-engineering.nix and built the same
# way. See docs/gamedev.md.

let
  cfg = config.customConfig.profiles.development.gamedev;
  userHome = config.customConfig.user.home;
  workspace = "${userHome}/gamedev";

  # Bump rev + hash together (see docs/gamedev.md). The skill list is read from the
  # repo's own marketplace.json at build time, so a bump that adds skills needs nothing
  # else here.
  skillsSrc = pkgs.fetchFromGitHub {
    owner = "gamedev-skills";
    repo = "awesome-gamedev-agent-skills";
    rev = "19d93f97c9c1ea0f8b306e77aa81e0d3e352d3e9";
    hash = "sha256-e3Wf/0h2qKqw01TH2kwJMDYqpO+G8x1gIsUl1Z9S1ok=";
  };

  # The repo is a plugin *marketplace* (marketplace.json, no plugin.json), and
  # --plugin-dir wants a plugin. Its `gamedev` entry ("router + every skill") becomes the
  # plugin manifest. The tree keeps its layout so the router's `skills/<category>/<name>`
  # paths and each skill's references/ still resolve. Loaded only by `gd`, so no other
  # session gets 78 skill descriptions in its context.
  skillsPlugin = pkgs.runCommand "gamedev-claude-plugin" { nativeBuildInputs = [ pkgs.jq ]; } ''
    mkdir -p $out
    cp -r ${skillsSrc}/router ${skillsSrc}/skills ${skillsSrc}/LICENSE ${skillsSrc}/NOTICE $out/
    mkdir -p $out/.claude-plugin
    jq '.plugins[] | select(.name == "gamedev")
        | { name, description, skills, version: "${builtins.substring 0 7 skillsSrc.rev}" }' \
      ${skillsSrc}/.claude-plugin/marketplace.json > $out/.claude-plugin/plugin.json
    # Fail the build rather than ship a plugin with no skills if upstream renames the entry.
    [ "$(jq '.skills | length' $out/.claude-plugin/plugin.json)" -gt 0 ]

    # Our own additions, in the same plugin so they read as `gamedev:<name>`: the
    # blender-modeling skill (under skills/local/, a folder upstream doesn't use) and the
    # Blender MCP server, as reaPlugin in ./reverse-engineering.nix ships REA's.
    chmod u+w $out/skills   # cp -r kept the store's read-only mode
    mkdir -p $out/skills/local
    cp -r ${./gamedev-files/blender-modeling} $out/skills/local/blender-modeling
    jq '.skills += ["./skills/local/blender-modeling"]' $out/.claude-plugin/plugin.json > plugin.json
    mv plugin.json $out/.claude-plugin/plugin.json
    cat > $out/.mcp.json <<'EOF'
    ${builtins.toJSON {
      mcpServers.blender.command = lib.getExe blenderMcpServer;
    }}
    EOF
  '';

  # --- Blender ------------------------------------------------------------------------
  # Blender for 3D models, the official Blender Lab MCP server so a session can drive it,
  # and the `blender-modeling` skill (gamedev-files/blender-modeling) that says how.
  # See docs/gamedev.md#blender.

  # Plain Blender is in the binary cache; a CUDA one is not (see the `blender.cudaArch`
  # option). The override builds Cycles' kernels for that one card only, against that
  # arch's CUDA set; every other dependency stays the cached build.
  blender =
    if cfg.blender.cudaArch == null then pkgs.blender
    else pkgs.blender.override {
      cudaSupport = true;
      cudaPackages = pkgs.pkgsForCudaArch.${cfg.blender.cudaArch}.cudaPackages;
    };

  # Bump rev + hash together (docs/gamedev.md#blender). Both halves come from this one
  # checkout, so the add-on and the server always speak the same protocol.
  blenderMcpSrc = pkgs.fetchgit {
    url = "https://projects.blender.org/lab/blender_mcp.git";
    rev = "dbbf836ad4b1025f14a2b3b504c43903f39e0b04"; # 2026-09-29, server 1.0.2
    hash = "sha256-7+v0AzVpDvDqddnDdCObQRirUpo6gF6aMiUFCsyrW3E=";
  };

  # The MCP server (stdio). Claude Code starts it from the plugin's .mcp.json. It relays
  # to the add-on's TCP socket (localhost:9876) and runs `blender --background` itself
  # for its *_for_cli tools, hence BLENDER_PATH.
  blenderMcpServer = pkgs.python3Packages.buildPythonApplication {
    pname = "blender-mcp";
    version = "1.0.2-${builtins.substring 0 7 blenderMcpSrc.rev}";
    src = "${blenderMcpSrc}/mcp";
    pyproject = true;
    build-system = [ pkgs.python3Packages.setuptools ];
    dependencies = with pkgs.python3Packages; [ mcp docutils pyyaml ];
    makeWrapperArgs = [ "--set" "BLENDER_PATH" "${blenderEnv}/bin/blender" ];
    meta.mainProgram = "blender-mcp";
  };

  # The add-on as a read-only "system" extension repository, which is what
  # BLENDER_SYSTEM_EXTENSIONS points at: <dir>/system/<id>/. Enabled per run with
  # `--addons bl_ext.system.mcp`, so nothing is written to anyone's Blender config.
  blenderMcpAddon = pkgs.runCommand "blender-mcp-addon" { } ''
    mkdir -p $out/system
    cp -r ${blenderMcpSrc}/addon/blender_mcp_addon $out/system/mcp
  '';

  blenderEnv = pkgs.symlinkJoin {
    name = "blender-with-mcp-${blender.version}";
    paths = [ blender ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      rm $out/bin/blender
      makeWrapper ${blender}/bin/blender $out/bin/blender \
        --set-default BLENDER_SYSTEM_EXTENSIONS ${blenderMcpAddon}
    '';
    inherit (blender) version meta;
  };

  # A Blender window with the MCP bridge running, for watching (or helping) a session
  # work. --online-mode: the add-on refuses to open its socket without online access.
  # The add-on is enabled by live.py, not --addons (why: see that file).
  blenderLive = pkgs.writeShellApplication {
    name = "blender-live";
    runtimeInputs = [ blenderEnv ];
    text = ''exec blender --online-mode "$@" --python ${./gamedev-files/blender/live.py}'';
  };

  # The same bridge with no window: a persistent scene a session can drive through the
  # MCP's execute_blender_code. Optional .blend to open first. Ctrl+C / kill to stop.
  blenderBridge = pkgs.writeShellApplication {
    name = "blender-bridge";
    runtimeInputs = [ blenderEnv ];
    text = ''
      if [ "$#" -gt 1 ]; then echo "usage: blender-bridge [file.blend]" >&2; exit 2; fi
      exec blender -b "$@" --online-mode --addons bl_ext.system.mcp --command blender_mcp
    '';
  };

  # Report on a model: triangles, size, origin, transforms, mesh and material problems.
  # Exit 0 clean, 1 problems found, 2 usage or Blender error.
  blenderCheck = pkgs.writeShellApplication {
    name = "blender-check";
    runtimeInputs = [ blenderEnv pkgs.gnused pkgs.gnugrep ];
    text = ''
      if [ "$#" -ne 1 ]; then echo "usage: blender-check <model.glb|.gltf|.blend|.obj|.fbx>" >&2; exit 2; fi
      [ -f "$1" ] || { echo "blender-check: no such file: $1" >&2; exit 2; }
      rc=0
      out=$(blender -b --factory-startup --python ${./gamedev-files/blender/check.py} -- "$1" 2>&1) || rc=$?
      if ! grep -q '^BLENDER_CHECK_JSON ' <<<"$out"; then printf '%s\n' "$out" >&2; exit 2; fi
      sed -n '/^BLENDER_CHECK_JSON /,/^}/p' <<<"$out" | sed '1s/^BLENDER_CHECK_JSON //'
      exit "$rc"
    '';
  };

  # Render a model from fixed angles into one labelled contact sheet, to look at with Read.
  blenderPreview = pkgs.writeShellApplication {
    name = "blender-preview";
    runtimeInputs = [ blenderEnv pkgs.imagemagick pkgs.coreutils ];
    text = ''
      usage() {
        echo "usage: blender-preview <model.glb|.blend|...> <out.png> [--views front,right,top,iso] [--size 384] [--engine eevee|workbench|cycles]" >&2
        echo "views: front back left right top iso iso_back (front looks from -Y, the model's front)" >&2
        exit 2
      }
      [ "$#" -ge 2 ] || usage
      in="$1" out="$2"; shift 2
      views=front,right,top,iso size=384 engine=eevee
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --views) views="$2"; shift 2 ;;
          --size) size="$2"; shift 2 ;;
          --engine) engine="$2"; shift 2 ;;
          *) usage ;;
        esac
      done
      [ -f "$in" ] || { echo "blender-preview: no such file: $in" >&2; exit 2; }
      tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
      if ! blender -b --factory-startup --python ${./gamedev-files/blender/preview.py} \
          -- "$in" "$tmp" "$views" "$size" "$engine" >"$tmp/log" 2>&1; then
        cat "$tmp/log" >&2; exit 1
      fi
      files=(); IFS=, read -ra vs <<<"$views"
      for v in "''${vs[@]}"; do
        [ -f "$tmp/$v.png" ] || { cat "$tmp/log" >&2; exit 1; }
        files+=("$tmp/$v.png")
      done
      mkdir -p "$(dirname "$out")"
      magick montage "''${files[@]}" -tile "''${#files[@]}x1" -geometry +2+2 \
        -background '#222' -fill '#ddd' -pointsize 14 -set label '%t' "$out"
      echo "$out"
    '';
  };

  blenderTools = [ blenderEnv blenderLive blenderBridge blenderCheck blenderPreview ];

  # Engines the router covers that also run here. Unity, Unreal and Roblox have no
  # NixOS path; Bevy, Ebitengine and Defold are left out until wanted (each needs its
  # own native toolchain). The rules tell sessions so, rather than letting them guess.
  python = pkgs.python3.withPackages (ps: with ps; [
    pygame-ce  # pygame-core skill (2.5.8 = its baseline)
    pillow     # create-game-assets' scripts
    numpy
  ]);

  # Puts a game on a user's real screen from a session that runs as someone else —
  # Blaney's `vibe` sessions are root, and he is the one who has to play it. A root shell
  # has no usable display env of its own, so this borrows it from any process of the
  # user's that has one, then runs the game as that user, detached.
  #   play-on-desktop <user> <command...>
  playOnDesktop = pkgs.writeShellApplication {
    name = "play-on-desktop";
    runtimeInputs = with pkgs; [ coreutils procps gnugrep util-linux ];
    text = ''
      if [ "$#" -lt 2 ]; then
        echo "usage: play-on-desktop <user> <command...>" >&2; exit 2
      fi
      user="$1"; shift
      uid=$(id -u "$user")
      vars=()
      for pid in $(pgrep -u "$uid"); do
        env=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null) || continue
        grep -q '^WAYLAND_DISPLAY=' <<<"$env" || grep -q '^DISPLAY=' <<<"$env" || continue
        mapfile -t vars < <(grep -E '^(WAYLAND_DISPLAY|DISPLAY|XAUTHORITY|XDG_RUNTIME_DIR|DBUS_SESSION_BUS_ADDRESS|XDG_CURRENT_DESKTOP|XDG_SESSION_TYPE|HYPRLAND_INSTANCE_SIGNATURE)=' <<<"$env")
        break
      done
      if [ "''${#vars[@]}" -eq 0 ]; then
        echo "play-on-desktop: $user has no desktop session running" >&2; exit 1
      fi
      home=$(getent passwd "$user" | cut -d: -f6)
      log="/tmp/play-on-desktop-$user.log"
      # Redirect inside the user's shell: root cannot write a file the user owns in
      # sticky /tmp (protected_regular).
      # shellcheck disable=SC2016 # expanded by the inner sh, on purpose
      runuser -u "$user" -- env HOME="$home" PATH="$PATH" "''${vars[@]}" \
        sh -c 'exec setsid -f "$@" >"$0" 2>&1 </dev/null' "$log" "$@"
      echo "Started on $user's screen (output: $log)"
    '';
  };

  gameTools = blenderTools ++ (with pkgs; [
    playOnDesktop
    unstable.godot_4 # 4.7.x, the skills' baseline; stable 26.05 ships 4.6
    love             # LÖVE 11.5
    python
    nodejs_24        # Phaser / PixiJS / three.js, via npm + vite per project
    imagemagick
    libresprite      # pixel-art editor
    sox
    ffmpeg
    xvfb-run         # run a game with no display, for screenshots
    xdotool          # send it key presses there
    gnumake
    git
  ]);

  # --- Shared projects -----------------------------------------------------------------
  # Games that more than one of us works on (prin-rpg, sub-of-seas), on GitHub or on our
  # own Forgejo (docs/forgejo.md). `gd` and Blaney's `vibe` both list them, cloning on
  # first open. The rules for working in one live in its own CLAUDE.md, committed to its
  # repo, so every clone reads the same text.
  fjCfg = cfg.forgejo;
  sharedProjects = lib.mapAttrsToList (name: p:
    let onForgejo = p.forge == "forgejo"; in p // {
      inherit name;
      webUrl = if onForgejo then "${fjCfg.url}/${p.repo}" else "https://github.com/${p.repo}";
      cloneUrl = if onForgejo then "${fjCfg.url}/${p.repo}.git" else "https://github.com/${p.repo}.git";
      # git's credential.helper: gh's login on GitHub, our token file on Forgejo.
      credentialHelper = if onForgejo then "homelab" else "!gh auth git-credential";
    }) cfg.sharedProjects;

  # `credential.helper = homelab` runs this. It only answers git's `get`, with this host's
  # Forgejo user and the token from `forgejo.tokenFile` (a sops secret the user can read).
  # A stable name on PATH, so clones never hold a store path that a rebuild moves.
  homelabCredential = pkgs.writeShellScriptBin "git-credential-homelab" ''
    [ "''${1:-}" = get ] || exit 0
    [ -r ${lib.escapeShellArg (toString fjCfg.tokenFile)} ] || exit 0
    printf 'username=%s\npassword=%s\n' ${lib.escapeShellArg fjCfg.user} \
      "$(cat ${lib.escapeShellArg (toString fjCfg.tokenFile)})"
  '';

  # git hooks that refuse a commit on, or a push to, `main`. Only Blaney's clones get them
  # (vibe points core.hooksPath here on every open): his changes go through a PR that lando
  # merges. A private repo on a free GitHub plan has no server-side branch rules, so this
  # is the enforcement, and his rules forbid `--no-verify`.
  mainGuardHooks = pkgs.runCommand "gd-main-guard-hooks" { } ''
    mkdir -p $out
    cat > $out/pre-commit <<'EOF'
    #!/bin/sh
    if [ "$(git symbolic-ref --short -q HEAD)" = main ]; then
      echo "No commits on main here. Make a blaney/ branch, commit there, push it and open a PR." >&2
      exit 1
    fi
    EOF
    cat > $out/pre-push <<'EOF'
    #!/bin/sh
    while read -r _lref _lsha rref _rsha; do
      if [ "$rref" = refs/heads/main ]; then
        echo "Never push to main here. Push your blaney/ branch and open a PR (gh pr create)." >&2
        exit 1
      fi
    done
    EOF
    chmod +x $out/pre-commit $out/pre-push
  '';

  # --- Project scaffold ---------------------------------------------------------------
  projectGitignore = pkgs.writeText "gd-gitignore" ''
    # Godot
    .godot/
    *.import.tmp
    # Builds
    export/
    build/
    dist/
    # Node
    node_modules/
    # Python
    __pycache__/
    *.py[cod]
    .venv/
    # Blender's backup and in-progress saves
    *.blend1
    *.blend@
    # Screenshots taken while testing
    screenshots/
    .direnv/
  '';

  projectClaudeMd = pkgs.writeText "gd-project-CLAUDE.md" ''
    *Created by `gd new`. The rules for every game project are in `../CLAUDE.md`.*

    ## The game

    *(What it is, how it plays, what it looks like.)*

    ## How it is built

    *(Engine and version, how the files are laid out, how to run it and test it.)*
  '';

  # Blaney's way into a gamedev session: the game mode of `vibe` (modules/nixos/programs/vibe-projects.nix), which runs it under `sudo`
  # — so the PATH has to be set after sudo, by this script, not before.
  launcher = pkgs.writeShellScript "gd-claude" ''
    export PATH=${lib.makeBinPath gameTools}:"$PATH"
    export DEV_ENV_NAME="gamedev"
    exec claude --plugin-dir ${skillsPlugin} "$@"
  '';

  # `claude` inside the dev shell (direnv in ~/gamedev): the real claude, found
  # further down PATH, plus the gamedev skills plugin. So `cd` into a project and run `claude` (or
  # `claude -c` / `-r`) as anywhere else. Only these sessions load it.
  devClaude = pkgs.writeShellScriptBin "claude" ''
    for c in $(type -ap claude); do
      [ "$(readlink -f "$c")" = "$(readlink -f "$0")" ] && continue
      exec "$c" --plugin-dir ${skillsPlugin} "$@"
    done
    echo "claude: no claude found on PATH besides this dev-shell wrapper" >&2
    exit 127
  '';

  # Lays out a project directory. Shared with `vibe` for the same reason as `launcher`;
  # each caller writes its own CLAUDE.md and runs its own `git init`. No engine files:
  # the session picks the engine.
  scaffold = pkgs.writeShellScript "gd-scaffold" ''
    set -eu
    dir="$1"
    mkdir -p "$dir"/assets "$dir"/docs
    install -m 644 ${projectGitignore} "$dir/.gitignore"
  '';

  gd = pkgs.writeShellApplication {
    name = "gd";
    runtimeInputs = with pkgs; [ coreutils git findutils gawk gnused gh ];
    text = ''
      ws=${lib.escapeShellArg workspace}
      mkdir -p "$ws"

      usage() {
        cat <<'EOF'
      gd new <name>      create ~/gamedev/<name> (or clone it, for a shared project)
      gd ls              list games, shared ones included

      Then: cd ~/gamedev/<name> && claude   (direnv loads the engines and the skills)
      EOF
      }

      # name<TAB>clone URL<TAB>credential helper for each shared project (`sharedProjects` above).
      shared() {
        cat <<'EOF'
      ${lib.concatMapStrings (p: "${p.name}\t${p.cloneUrl}\t${p.credentialHelper}\n") sharedProjects}EOF
      }
      shared_field() { shared | awk -F'\t' -v n="$1" -v f="$2" '$1 == n { print $f }'; }

      create() {
        local name="$1" dir="$ws/$1" url helper
        if [[ ! "$name" =~ ^[A-Za-z0-9._-]+$ ]]; then
          echo "gd: project names are letters, digits, '.', '_' and '-' only" >&2; exit 1
        fi
        if [ -e "$dir" ]; then echo "gd: $dir already exists" >&2; exit 1; fi
        url=$(shared_field "$name" 2)
        if [ -n "$url" ]; then
          # HTTPS, so it needs no SSH key: gh's login for GitHub, the `homelab` helper
          # (our Forgejo token) for Forgejo. The helper stays in the clone for later pushes.
          helper=$(shared_field "$name" 3)
          echo "Cloning $url into $dir"
          git -c credential.helper= -c credential.helper="$helper" clone -q "$url" "$dir"
          git -C "$dir" config --replace-all credential.helper ""
          git -C "$dir" config --add credential.helper "$helper"
        else
          ${scaffold} "$dir"
          install -m 644 ${projectClaudeMd} "$dir/CLAUDE.md"
          git -C "$dir" init -q -b main
          echo "Created $dir"
        fi
        echo "Then: cd $dir && claude"
      }

      projects() {
        find "$ws" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -printf '%f\n' | sort
        shared | while IFS=$'\t' read -r n r _; do
          if [ -n "$n" ] && [ ! -d "$ws/$n" ]; then echo "$n  (shared: $r, not cloned — gd new $n)"; fi
        done
      }

      case "''${1:-}" in
        ls) projects ;;
        new)
          [ -n "''${2:-}" ] || { usage; exit 1; }
          create "$2"
          ;;
        -h|--help|help|"") usage ;;
        *) usage; exit 1 ;;
      esac
    '';
  };
in
{
  options.customConfig.profiles.development.gamedev = with lib; {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Install game-engine toolchains (Godot, LÖVE, pygame-ce, Node), Blender with the
        Blender Lab MCP server, and the awesome-gamedev-agent-skills catalog for Claude Code, the `gd` launcher that
        opens Claude with those skills, and the `gamedev` dev shell used by ~/gamedev.
      '';
    };

    blender.cudaArch = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "sm_89";
      description = ''
        Build Blender with CUDA/OptiX (GPU Cycles) for this one CUDA architecture
        (`pkgsForCudaArch` name: sm_89 is the RTX 4070 Ti SUPER). null: the cached
        build, which still renders EEVEE and Workbench on the GPU. A CUDA Blender is not
        in any public cache: the NAS's weekly flake-updater compiles it (watch its
        180-minute per-host limit) and serves it, and the first one should be seeded by
        hand. See docs/gamedev.md#blender.
      '';
    };

    workspace.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install the `gd` command and create the ~/gamedev workspace. Turn this off where
        game projects are only reached through `vibe` (blaney-pc): `gd` runs Claude
        without sudo, and that user's Claude login exists only for root.
      '';
    };

    sharedProjects = mkOption {
      type = types.attrsOf (types.submodule {
        options = {
          repo = mkOption {
            type = types.str;
            example = "landonreekstin/prin-rpg";
            description = "`owner/repo` on `forge`, cloned over HTTPS.";
          };
          forge = mkOption {
            type = types.enum [ "github" "forgejo" ];
            default = "github";
            description = ''
              Where the repo lives: GitHub (credentials from gh's login) or our own Forgejo
              at `forgejo.url` (credentials from `forgejo.tokenFile`).
            '';
          };
          blaneyCommitsToMain = mkOption {
            type = types.bool;
            default = false;
            description = ''
              Blaney commits and pushes straight to `main`, like lando. Off: his clone gets
              `mainGuardHooks` and his changes go through `blaney/` branches and PRs.
            '';
          };
          title = mkOption {
            type = types.str;
            description = "Plain-English name shown in Blaney's `vibe` menu.";
          };
        };
      });
      default = { };
      description = ''
        Games several people work on, keyed by folder name. `gd` lists them and clones one
        into ~/gamedev on first open. `vibe` lists them as well and clones into its projects
        folder (with git hooks that keep the user off `main`, unless `blaneyCommitsToMain`).
        The rules for working in one are in its own CLAUDE.md.
      '';
    };

    forgejo = {
      url = mkOption {
        type = types.str;
        default = "http://192.168.1.76:3000";
        description = "Our Forgejo (modules/nixos/homelab/forgejo.nix), no trailing slash.";
      };
      user = mkOption {
        type = types.str;
        default = config.customConfig.user.name;
        defaultText = literalExpression "config.customConfig.user.name";
        description = "This host's Forgejo username.";
      };
      tokenFile = mkOption {
        type = types.nullOr types.path;
        default = null;
        description = ''
          File holding this host's Forgejo access token, readable by the user (a sops
          secret). Installs the `homelab` git credential helper that hands it to git.
        '';
      };
    };

    sharedProjectsResolved = mkOption {
      type = types.listOf types.attrs;
      internal = true;
      readOnly = true;
      default = sharedProjects;
      description = "`sharedProjects` as a list, with name, webUrl, cloneUrl and credentialHelper.";
    };

    mainGuardHooks = mkOption {
      type = types.package;
      internal = true;
      readOnly = true;
      default = mainGuardHooks;
      description = "core.hooksPath directory refusing commits on and pushes to main.";
    };

    devShell = mkOption {
      type = types.package;
      internal = true;
      description = "Dev shell for the ~/gamedev workspace.";
    };

    # Read-only hooks for `vibe`, so its game projects open in exactly the environment
    # `gd` sets up.
    launcher = mkOption {
      type = types.package;
      internal = true;
      readOnly = true;
      default = launcher;
      description = "`claude` wrapper with the gamedev skills plugin and engines on PATH.";
    };

    scaffold = mkOption {
      type = types.package;
      internal = true;
      readOnly = true;
      default = scaffold;
      description = "Script that lays out a game project directory.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      pkgs.unstable.godot_4 # the editor, for opening a project by hand
      pkgs.libresprite
      blenderEnv            # Blender, with the MCP add-on available (not enabled)
      blenderLive           # Blender with the MCP bridge running, to watch a session
    ] ++ lib.optional cfg.workspace.enable gd
      ++ lib.optional (fjCfg.tokenFile != null) homelabCredential;

    customConfig.profiles.development.gamedev.devShell = pkgs.mkShell {
      name = "gamedev";
      packages = [ devClaude ] ++ gameTools;
      shellHook = ''
        export DEV_ENV_NAME="gamedev"
      '';
    };
  };
}
