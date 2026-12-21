# ~/nixos-config/modules/nixos/programs/local-llm.nix
{ config, pkgs, lib, inputs, utils, ... }:

# A local LLM stack that never talks to the internet: Ollama (CUDA) serves the models,
# Open WebUI is the chat UI, and opencode is a terminal coding agent pointed at Ollama.
#
# Privacy model: prompts and replies stay on this machine. Both services run behind
# systemd's per-unit IP firewall (IPAddressDeny=any, an eBPF filter on the unit's cgroup,
# so nothing they spawn can get round it either):
#   ollama       talks to localhost only
#   open-webui   talks to localhost and `allowedSources` (the VPN clients allowed to use it)
# The only way out is `llm-pull`, which briefly swaps ollama for `ollama-maintenance` (the
# same server without the IP jail) to download weights, then swaps back. No chat goes
# through it.
#
# Models are never declared in Nix: pull them with `llm-pull <tag>`. They live in
# `modelsDir`. Chats are kept in `private.dir` when that is set: an encrypted partition that
# is only unlocked by hand (gaming-pc: `private-local`). Then Open WebUI is not started at
# boot, runs only while it is unlocked and is stopped on lock (BindsTo its mount unit), and
# opencode refuses to start while it is locked, so no prompt or reply is ever written to an
# unencrypted disk. Without `private.dir` they live in /var/lib/open-webui and
# ~/.local/share/opencode. See docs/local-llm.md.
#
# Access: Open WebUI listens on every address, but its port is NOT opened generally. Like
# ComfyUI it is accepted only on `interfaces` and only from `allowedSources`. Ollama's own
# API is localhost-only.
let
  cfg = config.customConfig.programs.localLlm;
  userName = config.customConfig.user.name;
  userHome = config.customConfig.user.home;

  priv = cfg.private;
  usePrivate = priv.dir != null;
  privMountUnit = "${utils.escapeSystemdPath priv.mountPoint}.mount";
  webuiStateDir = "${priv.dir}/open-webui";
  # opencode's sessions/logs (~/.local/share/opencode) and prompt state (~/.local/state/
  # opencode) are symlinked here by home-manager when `private.dir` is set.
  opencodePrivDirs = { share = "${priv.dir}/opencode/share"; state = "${priv.dir}/opencode/state"; };

  # Run first by both opencode wrappers: no unlocked partition, no opencode.
  requirePrivate = lib.optionalString usePrivate ''
    if ! ${pkgs.util-linux}/bin/mountpoint -q ${lib.escapeShellArg priv.mountPoint}; then
      echo "opencode: ${priv.mountPoint} is locked, and opencode keeps its chats there." >&2
      echo "          Unlock it first: ${priv.unlockCommand}" >&2
      exit 1
    fi
    ${pkgs.coreutils}/bin/mkdir -p ${lib.escapeShellArg opencodePrivDirs.share} ${lib.escapeShellArg opencodePrivDirs.state}
  '';
  webuiPort = toString cfg.webuiPort;
  ollamaPort = toString cfg.ollamaPort;

  # mcp-nixos (nixpkgs/NixOS/home-manager lookups, the same server Claude Code has) runs
  # as its own localhost HTTP service, OUTSIDE the sandbox: it needs the network
  # (search.nixos.org, NixHub, the wiki), opencode doesn't. Only the lookup terms the
  # model sends it leave the machine.
  nixosMcp = cfg.opencode.nixosMcp;
  useNixosMcp = cfg.opencode.enable && nixosMcp.enable;
  nixosMcpPort = toString nixosMcp.port;

  # localhost ports bridged into the offline sandbox, one unix socket each.
  bridgedPorts = [ ollamaPort ] ++ lib.optional useNixosMcp nixosMcpPort;

  # Newest Ollama we can get: new model architectures (Qwen4 needs 0.40.21+) land in
  # Ollama long before the stable channel picks them up. inputs.nixpkgs-ollama is a
  # floor; nixpkgs-unstable wins once it is at least as new.
  ollamaFloor = (import inputs.nixpkgs-ollama {
    system = pkgs.stdenv.hostPlatform.system;
    config = pkgs.config;
  }).ollama-cuda;
  ollamaBase =
    if lib.versionAtLeast pkgs.unstable.ollama-cuda.version ollamaFloor.version
    then pkgs.unstable.ollama-cuda
    else ollamaFloor;
  ollamaPkg = ollamaBase.override { inherit (cfg) cudaArches; };

  # opencode with the remote bits off: no models.dev catalogue fetch, no LSP downloads, no
  # default (cloud-auth) plugins. nixpkgs' own wrapper already disables autoupdate.
  opencodePkg = pkgs.symlinkJoin {
    name = "opencode-local-${pkgs.opencode.version}";
    paths = [ pkgs.opencode ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/opencode \
        --set OPENCODE_DISABLE_MODELS_FETCH 1 \
        --set OPENCODE_DISABLE_LSP_DOWNLOAD 1 \
        --set OPENCODE_DISABLE_DEFAULT_PLUGINS 1 \
        --set OPENCODE_DISABLE_AUTOUPDATE 1
    '';
    inherit (pkgs.opencode) meta;
  };

  # `opencode` = opencode inside a bubblewrap sandbox; `opencode-unsafe` = without one.
  # Local models make more mistakes than Claude, so the agent only sees:
  #   - the project (git top level of $PWD, else $PWD), read-write
  #   - /nix/store, /etc, /run/current-system, read-only (tools still work, and a dev shell
  #     entered *before* starting opencode is inherited), and the nix daemon socket
  #   - its own state (~/.config, ~/.local/share, ~/.local/state, ~/.cache opencode dirs)
  #   - ~/.gitconfig read-only, so commits get your name
  # Not the rest of $HOME: no ~/.ssh, no other projects, no nixos-config, no
  # /run/user (no ssh-agent, D-Bus or Wayland). No network either, unless `--net` is given:
  # Ollama is reached through a unix-socket bridge (socat) into the sandbox's own loopback.
  # It guards against mistakes, not a hostile agent: the nix daemon can still fetch things.
  opencodeUnsafe = pkgs.writeShellScriptBin "opencode-unsafe" ''
    ${requirePrivate}
    exec ${opencodePkg}/bin/opencode "$@"
  '';

  opencodeSandbox = pkgs.writeShellApplication {
    name = "opencode";
    # The bash -c body is single-quoted on purpose: it expands inside the sandbox.
    excludeShellChecks = [ "SC2016" ];
    runtimeInputs = [ pkgs.bubblewrap pkgs.socat pkgs.git pkgs.coreutils ];
    text = ''
      net=0
      args=()
      for a in "$@"; do
        case "$a" in
          --net) net=1 ;;
          *) args+=("$a") ;;
        esac
      done

      if [ "$(id -u)" -eq 0 ]; then
        echo "opencode: run it as your own user, not root (or use opencode-unsafe)." >&2
        exit 1
      fi

      ${requirePrivate}

      proj=$(git rev-parse --show-toplevel 2>/dev/null || pwd -P)
      home=$(realpath "$HOME")
      case "$home/" in
        "$proj"/*)
          echo "opencode: '$proj' contains your home directory; run it inside a project folder." >&2
          exit 1 ;;
      esac

      state=("$HOME/.config/opencode" "$HOME/.local/share/opencode"
             "$HOME/.local/state/opencode" "$HOME/.cache/opencode")
      mkdir -p "''${state[@]}"

      bw=(
        --unshare-all --die-with-parent --cap-drop ALL
        --ro-bind /nix/store /nix/store
        --ro-bind /nix/var/nix/daemon-socket /nix/var/nix/daemon-socket
        --ro-bind /etc /etc
        --ro-bind /bin /bin
        --ro-bind /usr /usr
        --proc /proc --dev /dev --tmpfs /tmp
        --tmpfs /run
        --ro-bind /run/current-system /run/current-system
        --tmpfs /home
        --dir "$HOME"
        --setenv OPENCODE_SANDBOX 1
        --unsetenv SSH_AUTH_SOCK --unsetenv GPG_AGENT_INFO
        --unsetenv DBUS_SESSION_BUS_ADDRESS --unsetenv XDG_RUNTIME_DIR
        --unsetenv WAYLAND_DISPLAY --unsetenv DISPLAY
      )
      # Read-only reference trees first, so a project inside one is still read-write
      # (later binds win).
      ro_paths=(${lib.escapeShellArgs cfg.opencode.readOnlyPaths})
      for p in "''${ro_paths[@]}"; do
        bw+=(--ro-bind-try "$p" "$p")
      done
      bw+=(--bind "$proj" "$proj" --chdir "$PWD")
      for d in "''${state[@]}"; do bw+=(--bind "$d" "$d"); done
      for f in "$HOME/.gitconfig" "$HOME/.config/git"; do bw+=(--ro-bind-try "$f" "$f"); done

      if [ "$net" -eq 1 ]; then
        echo "opencode: sandboxed, network ON (--net), project: $proj" >&2
        exec bwrap "''${bw[@]}" --share-net ${opencodePkg}/bin/opencode "''${args[@]}"
      fi

      # No network: bridge Ollama (and mcp-nixos) in, one unix socket per localhost port.
      ports=(${lib.escapeShellArgs bridgedPorts})
      bridge=$(mktemp -d)
      socat_pids=()
      trap 'kill "''${socat_pids[@]}" 2>/dev/null; rm -rf "$bridge"' EXIT
      for port in "''${ports[@]}"; do
        socat "UNIX-LISTEN:$bridge/$port.sock,fork" "TCP:127.0.0.1:$port" 2>/dev/null &
        socat_pids+=("$!")
      done
      for port in "''${ports[@]}"; do
        for _ in $(seq 1 50); do [ -S "$bridge/$port.sock" ] && break; sleep 0.05; done
      done

      echo "opencode: sandboxed, network OFF (only Ollama${lib.optionalString useNixosMcp " + mcp-nixos"}; --net to allow), project: $proj" >&2
      bwrap "''${bw[@]}" --bind "$bridge" /run/ollama-bridge \
        ${pkgs.bash}/bin/bash -c '
          for port in ${lib.concatStringsSep " " bridgedPorts}; do
            ${pkgs.socat}/bin/socat TCP-LISTEN:$port,bind=127.0.0.1,reuseaddr,fork \
              UNIX-CONNECT:/run/ollama-bridge/$port.sock &
          done
          for port in ${lib.concatStringsSep " " bridgedPorts}; do
            for _ in $(seq 1 50); do
              (exec 3<>/dev/tcp/127.0.0.1/$port) 2>/dev/null && break
              sleep 0.05
            done
          done
          ${opencodePkg}/bin/opencode "$@"
        ' opencode "''${args[@]}"
    '';
  };

  opencodeHmPkg = if cfg.opencode.sandbox then
    pkgs.symlinkJoin {
      name = "opencode-sandboxed-${pkgs.opencode.version}";
      paths = [ opencodeSandbox opencodeUnsafe ];
      meta.mainProgram = "opencode";
    }
  else opencodePkg;

  printUrls = ''
    echo "  here:        http://localhost:${webuiPort}"
    ifaces=(${lib.escapeShellArgs cfg.interfaces})
    for iface in "''${ifaces[@]}"; do
      addr=$(ip -4 -o addr show "$iface" 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | head -1)
      if [ -n "$addr" ]; then echo "  over VPN:    http://$addr:${webuiPort}"; fi
    done
  '';

  waitForOllama = ''
    for _ in $(seq 1 60); do
      curl -sf -o /dev/null "http://127.0.0.1:${ollamaPort}/api/version" && break
      sleep 1
    done
  '';

  # llm-pull: the only way a model gets downloaded. Swaps the jailed server for the
  # unjailed maintenance one, pulls, and always swaps back (trap), even on Ctrl+C.
  llmPull = pkgs.writeShellApplication {
    name = "llm-pull";
    runtimeInputs = [ ollamaPkg pkgs.curl ];
    text = ''
      if [ $# -eq 0 ]; then
        echo "usage: llm-pull <model> [<model> ...]" >&2
        echo "  e.g. llm-pull qwen3:14b" >&2
        echo "       llm-pull hf.co/<org>/<repo>-GGUF:Q4_K_M" >&2
        exit 1
      fi
      SUDO=/run/wrappers/bin/sudo
      restore() {
        echo "Back to offline mode..."
        "$SUDO" systemctl stop ollama-maintenance
        "$SUDO" systemctl start ollama
      }
      trap restore EXIT
      echo "Ollama maintenance mode (internet on, for downloading only)..."
      "$SUDO" systemctl start ollama-maintenance   # Conflicts= stops the offline one
      ${waitForOllama}
      export OLLAMA_HOST=127.0.0.1:${ollamaPort}
      for model in "$@"; do
        ollama pull "$model"
      done
    '';
  };

  privateStatus = lib.optionalString usePrivate ''
    if mountpoint -q ${lib.escapeShellArg priv.mountPoint}; then
      printf '%-20s %s\n' "chats (encrypted)" "unlocked: ${priv.mountPoint}"
    else
      printf '%-20s %s\n' "chats (encrypted)" "LOCKED: Open WebUI and opencode are off until ${priv.unlockCommand}"
    fi
  '';

  llmStatus = pkgs.writeShellApplication {
    name = "llm-status";
    runtimeInputs = [ ollamaPkg pkgs.iproute2 pkgs.gawk pkgs.util-linux ];
    text = ''
      export OLLAMA_HOST=127.0.0.1:${ollamaPort}
      for u in ollama ollama-maintenance open-webui; do
        printf '%-20s %s\n' "$u" "$(systemctl is-active "$u" || true)"
      done
      ${privateStatus}
      echo
      echo "Installed models:"; ollama list || true
      echo
      echo "Loaded now (using VRAM):"; ollama ps || true
      if command -v nvidia-smi >/dev/null; then
        echo "GPU memory: $(nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)"
      fi
      echo
      echo "Open WebUI:"
      ${printUrls}
      echo "Free VRAM now: ollama stop <model>   (it also unloads itself after ${cfg.keepAlive} idle)"
    '';
  };

  # Every opencode model entry: { "<tag>" = { name = "<tag>"; }; }
  opencodeModels = lib.genAttrs cfg.opencode.models (m: { name = m; });
in
{
  options.customConfig.programs.localLlm = with lib; {
    enable = mkEnableOption "a local, offline LLM stack (Ollama + Open WebUI + opencode)";

    modelsDir = mkOption {
      type = types.str;
      default = "/var/lib/ollama/models";
      description = "Where Ollama keeps model weights (tens of GB each). Not in Nix.";
    };

    cudaArches = mkOption {
      type = types.listOf types.str;
      default = [ "sm_89" ];
      description = ''
        CUDA architectures to build ollama-cuda for. It is not in the binary cache, so
        building only for this GPU (Ada, sm_89 for an RTX 40xx) cuts the build a lot.
      '';
    };

    keepAlive = mkOption {
      type = types.str;
      default = "5m";
      description = "How long Ollama keeps an idle model in VRAM (OLLAMA_KEEP_ALIVE).";
    };

    contextLength = mkOption {
      type = types.ints.positive;
      default = 32768;
      description = ''
        Default context window in tokens (OLLAMA_CONTEXT_LENGTH). Bigger costs VRAM; agents
        like opencode need at least ~16k to keep track of a task.
      '';
    };

    ollamaPort = mkOption {
      type = types.port;
      default = 11434;
      description = "Ollama API port (localhost only).";
    };

    webuiPort = mkOption {
      type = types.port;
      default = 8080;
      description = "Open WebUI port.";
    };

    interfaces = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "wg-nas" ];
      description = "Interfaces on which `allowedSources` may reach Open WebUI.";
    };

    allowedSources = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "10.10.0.2/32" ];
      description = "IPv4 addresses/CIDRs allowed to reach Open WebUI on `interfaces`.";
    };

    remoteClients = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "192.168.100.103/32" ];
      description = ''
        Hosts allowed to call the Ollama API itself (port `ollamaPort`) on `interfaces`,
        e.g. mini-server's Hermes agent (docs/hermes.md). Empty = Ollama stays bound to
        127.0.0.1. Ollama still can't reach the internet; this only lets these hosts in.
      '';
    };

    corsAddresses = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "10.10.0.11" ];
      description = "This host's addresses that VPN clients open Open WebUI on (for CORS).";
    };

    private = {
      dir = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "/mnt/private-local/llm";
        description = ''
          Where the chats live: Open WebUI's whole state (accounts, chats, uploads, document
          embeddings) and opencode's sessions and prompt history. Must be under
          `private.mountPoint`. When set, Open WebUI is not started at boot, runs only while
          that is mounted (it is started by `private-local.target` and stopped on unmount),
          and opencode refuses to start without it. Ollama is unaffected: it stores no prompts.
        '';
      };
      mountPoint = mkOption {
        type = types.str;
        default = config.customConfig.hardware.privateLocal.mountPoint;
        defaultText = literalExpression "config.customConfig.hardware.privateLocal.mountPoint";
        description = "The (manually unlocked) filesystem `private.dir` lives on.";
      };
      unlockCommand = mkOption {
        type = types.str;
        default = "private-local";
        description = "What to tell the user to run when it is locked.";
      };
    };

    opencode = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Install opencode for the primary user, pointed at the local Ollama.";
      };
      models = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "qwen3-coder:30b" ];
        description = ''
          Ollama model tags opencode offers (pull them first with `llm-pull`). The first
          one is the default. Only names go here, never weights.
        '';
      };
      sandbox = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Make `opencode` run inside a bubblewrap sandbox (project folder only, no network
          unless `--net`). `opencode-unsafe` runs it without one.
        '';
      };
      readOnlyPaths = mkOption {
        type = types.listOf types.str;
        default = [ "${config.customConfig.user.home}/nixos-config" ];
        defaultText = literalExpression ''[ "''${customConfig.user.home}/nixos-config" ]'';
        description = ''
          Paths the sandboxed opencode can read but not change, wherever it is started
          (e.g. this config, so the agent knows how the machine is set up). Missing ones
          are skipped. A project inside one of them is still read-write.
        '';
      };
      allowedCommands = mkOption {
        type = types.listOf types.str;
        default = [
          "ls*" "pwd" "cat *" "head *" "tail *" "wc *" "grep *" "rg *" "find *" "tree*"
          "git status*" "git diff*" "git log*" "git show*" "git branch" "git blame *"
        ];
        description = ''
          opencode bash patterns that run without asking (read-only commands). Everything
          else, and every file edit, asks first.
        '';
      };
      nixosMcp = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = ''
            Give opencode the mcp-nixos MCP server (nixpkgs packages, NixOS/home-manager
            options, the wiki), run as a localhost-only HTTP service and bridged into the
            sandbox. It queries search.nixos.org, NixHub and the NixOS wiki, so the lookup
            terms the model sends it leave the machine (never chats).
          '';
        };
        port = mkOption {
          type = types.port;
          default = 8765;
          description = "localhost port of the mcp-nixos HTTP service.";
        };
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = !usePrivate || lib.hasPrefix "${priv.mountPoint}/" priv.dir;
      message = "customConfig.programs.localLlm.private.dir must be under private.mountPoint.";
    }];

    services.ollama = {
      enable = true;
      package = ollamaPkg;
      # All addresses only when another host calls the API (remoteClients); the firewall
      # rules below and the IP filter still admit only those hosts, on `interfaces`.
      host = if cfg.remoteClients == [ ] then "127.0.0.1" else "0.0.0.0";
      port = cfg.ollamaPort;
      # A static user so the models directory has a stable owner.
      user = "ollama";
      group = "ollama";
      models = cfg.modelsDir;
      environmentVariables = {
        OLLAMA_KEEP_ALIVE = cfg.keepAlive;
        # Agents need a long context, and opencode's OpenAI-compatible calls can't set
        # num_ctx per request, so set it server-wide. Flash attention + a q8 KV cache keep
        # the extra context's VRAM cost down.
        OLLAMA_CONTEXT_LENGTH = toString cfg.contextLength;
        OLLAMA_FLASH_ATTENTION = "1";
        OLLAMA_KV_CACHE_TYPE = "q8_0";
      };
    };

    systemd.services.mcp-nixos = lib.mkIf useNixosMcp {
      description = "mcp-nixos MCP server for opencode (localhost HTTP)";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      environment = {
        MCP_NIXOS_TRANSPORT = "http";
        MCP_NIXOS_HOST = "127.0.0.1";
        MCP_NIXOS_PORT = nixosMcpPort;
        MCP_NIXOS_PATH = "/mcp";
        MCP_NIXOS_STATELESS_HTTP = "1";
        HOME = "/var/cache/mcp-nixos";
        XDG_CACHE_HOME = "/var/cache/mcp-nixos";
      };
      serviceConfig = {
        ExecStart = "${pkgs.mcp-nixos}/bin/mcp-nixos";
        Restart = "on-failure";
        DynamicUser = true;
        CacheDirectory = "mcp-nixos";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
      };
    };

    systemd.services.ollama = {
      unitConfig.RequiresMountsFor = [ cfg.modelsDir ];
      serviceConfig = {
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ] ++ cfg.remoteClients;
      };
    };

    # modelsDir has to exist before either ollama unit starts: their sandbox bind-mounts it
    # (ReadWritePaths), and that happens even for a `+` ExecStartPre. Not tmpfiles either:
    # it refuses an "unsafe path transition" under a user-owned parent (/mnt/games is lando's).
    systemd.services.ollama-models-dir = {
      description = "Create Ollama's models directory";
      requiredBy = [ "ollama.service" "ollama-maintenance.service" ];
      before = [ "ollama.service" "ollama-maintenance.service" ];
      unitConfig.RequiresMountsFor = [ cfg.modelsDir ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = [
          "${pkgs.coreutils}/bin/install -d -m 0755 ${dirOf cfg.modelsDir}"
          "${pkgs.coreutils}/bin/install -d -m 0750 -o ollama -g ollama ${cfg.modelsDir}"
        ];
      };
    };

    # The same server with internet, for `llm-pull` only. Built from the jailed unit's final
    # settings minus the IP filter, so the two can't drift apart.
    systemd.services.ollama-maintenance = {
      description = "Ollama with internet access, for downloading models (llm-pull)";
      conflicts = [ "ollama.service" ];
      unitConfig.RequiresMountsFor = [ cfg.modelsDir ];
      inherit (config.systemd.services.ollama) environment;
      serviceConfig = builtins.removeAttrs config.systemd.services.ollama.serviceConfig
        [ "IPAddressDeny" "IPAddressAllow" ];
    };

    services.open-webui = {
      enable = true;
      stateDir = lib.mkIf usePrivate webuiStateDir;
      host = "0.0.0.0";
      port = cfg.webuiPort;
      # Replaces the module's default attrset, so its three telemetry switches are repeated.
      environment = {
        SCARF_NO_ANALYTICS = "True";
        DO_NOT_TRACK = "True";
        ANONYMIZED_TELEMETRY = "False";

        OLLAMA_BASE_URL = "http://127.0.0.1:${ollamaPort}";
        ENABLE_OPENAI_API = "False";
        ENABLE_WEB_SEARCH = "False";
        ENABLE_COMMUNITY_SHARING = "False";
        ENABLE_VERSION_UPDATE_CHECK = "False";
        # No Hugging Face downloads (embedding/STT models) at start-up or on first use.
        OFFLINE_MODE = "True";
        HF_HUB_OFFLINE = "1";
        TRANSFORMERS_OFFLINE = "1";
        # Document chat embeds through Ollama instead of a downloaded sentence-transformer:
        # `llm-pull nomic-embed-text` once to use it.
        RAG_EMBEDDING_ENGINE = "ollama";
        RAG_EMBEDDING_MODEL = "nomic-embed-text";
        # Reachable over VPN, so keep logins. The first account created is the admin;
        # later sign-ups wait for the admin's approval.
        WEBUI_AUTH = "True";
        # Only its own addresses may make cross-origin calls (the default is '*').
        CORS_ALLOW_ORIGIN = lib.concatStringsSep ";" (
          [ "http://localhost:${webuiPort}" "http://127.0.0.1:${webuiPort}" ]
          ++ map (a: "http://${a}:${webuiPort}") cfg.corsAddresses
        );
      };
    };

    systemd.services.open-webui = lib.mkMerge [
      {
        after = [ "ollama.service" ];
        serviceConfig = {
          IPAddressDeny = "any";
          IPAddressAllow = [ "localhost" ] ++ cfg.allowedSources;
        };
      }

      # Chats on the encrypted partition: start on unlock, never at boot, stop on lock.
      (lib.mkIf usePrivate {
        wantedBy = lib.mkForce [ "private-local.target" ];
        bindsTo = [ privMountUnit ];
        after = [ privMountUnit "open-webui-state-dir.service" ];
        requires = [ "open-webui-state-dir.service" ];
        # Checked before anything is written, so a missing mount can never put a chat on /.
        preStart = lib.mkBefore ''
          if ! ${pkgs.util-linux}/bin/mountpoint -q ${lib.escapeShellArg priv.mountPoint}; then
            echo "open-webui: ${priv.mountPoint} is not mounted; run ${priv.unlockCommand} first" >&2
            exit 1
          fi
        '';
        serviceConfig = {
          # A DynamicUser can only own files inside its StateDirectory, and this state is
          # elsewhere. No StateDirectory either, so nothing (and no old copy) sits in /var/lib.
          DynamicUser = lib.mkForce false;
          User = "open-webui";
          Group = "open-webui";
          StateDirectory = lib.mkForce [ ];
          # DynamicUser implied these; keep them with a static user.
          ProtectSystem = "strict";
          RemoveIPC = true;
          NoNewPrivileges = true;
          RestrictSUIDSGID = true;
          ReadWritePaths = [ webuiStateDir ];
        };
      })
    ];

    # Open WebUI's port only on `interfaces`, only from `allowedSources` (as for ComfyUI).
    networking.firewall.extraCommands = lib.concatMapStrings (iface:
      lib.concatMapStrings (src: ''
        iptables -A nixos-fw -i ${iface} -s ${src} -p tcp --dport ${webuiPort} -j nixos-fw-accept
      '') cfg.allowedSources
      # The Ollama API itself, for remoteClients only (mini-server's Hermes, docs/hermes.md).
      + lib.concatMapStrings (src: ''
        iptables -A nixos-fw -i ${iface} -s ${src} -p tcp --dport ${ollamaPort} -j nixos-fw-accept
      '') cfg.remoteClients
    ) cfg.interfaces;

    environment.systemPackages = [ ollamaPkg llmPull llmStatus ];

    # `ollama run` would otherwise keep every typed prompt in ~/.ollama/history.
    environment.sessionVariables.OLLAMA_NOHISTORY = "1";

    users.users.open-webui = lib.mkIf usePrivate {
      isSystemUser = true;
      group = "open-webui";
      description = "Open WebUI";
    };
    users.groups.open-webui = lib.mkIf usePrivate { };

    # Open WebUI's state dir on the partition, created only once it is mounted (the same
    # pattern as ollama-models-dir: tmpfiles would race the mount). The parent `private.dir`
    # is lando's, so opencode can make its own dirs there.
    systemd.services.open-webui-state-dir = lib.mkIf usePrivate {
      description = "Create Open WebUI's state directory on the private partition";
      bindsTo = [ privMountUnit ];
      after = [ privMountUnit ];
      unitConfig.ConditionPathIsMountPoint = priv.mountPoint;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        # open-webui (its own user) must pass through the partition root and `private.dir`
        # to reach its state: traverse-only (o+x) for others, never listable.
        ExecStart = [
          "${pkgs.coreutils}/bin/chmod o=x ${priv.mountPoint}"
          "${pkgs.coreutils}/bin/install -d -m 0711 -o ${userName} -g users ${priv.dir}"
          "${pkgs.coreutils}/bin/install -d -m 0700 -o open-webui -g open-webui ${webuiStateDir}"
        ];
      };
    };

    home-manager.users.${userName} = lib.mkIf
      (cfg.opencode.enable && config.customConfig.homeManager.enable) ({ config, ... }: {
        # Sessions, logs and prompt history on the encrypted partition. The wrappers refuse
        # to start while it is locked, so these links are never written through dangling.
        xdg.dataFile.opencode = lib.mkIf usePrivate {
          source = config.lib.file.mkOutOfStoreSymlink opencodePrivDirs.share;
        };
        xdg.stateFile.opencode = lib.mkIf usePrivate {
          source = config.lib.file.mkOutOfStoreSymlink opencodePrivDirs.state;
        };

        programs.opencode = {
          enable = true;
          package = opencodeHmPkg;
          settings = {
            autoupdate = false;
            share = "disabled";
            # Ask before every edit and shell command, except read-only ones. opencode
            # applies the LAST matching bash pattern, and Nix sorts keys, so "*" comes first.
            permission = {
              edit = "ask";
              webfetch = "deny";
              # Outside the project only the read-only reference trees (writes there fail on
              # the read-only mount anyway).
              external_directory = { "*" = "deny"; } // lib.genAttrs
                (lib.concatMap (p: [ p "${p}/*" ]) cfg.opencode.readOnlyPaths) (_: "allow");
              bash = {
                "*" = "ask";
              } // lib.genAttrs cfg.opencode.allowedCommands (_: "allow");
            };
            enabled_providers = [ "ollama" ];
            provider.ollama = {
              npm = "@ai-sdk/openai-compatible";
              name = "Ollama (local)";
              options.baseURL = "http://127.0.0.1:${ollamaPort}/v1";
              models = opencodeModels;
            };
          } // lib.optionalAttrs useNixosMcp {
            mcp.nixos = {
              type = "remote";
              url = "http://127.0.0.1:${nixosMcpPort}/mcp";
              enabled = true;
            };
          } // lib.optionalAttrs (cfg.opencode.models != [ ]) {
            model = "ollama/${builtins.head cfg.opencode.models}";
            small_model = "ollama/${builtins.head cfg.opencode.models}";
          };
        };
      });
  };
}
