# ~/nixos-config/modules/nixos/programs/local-llm.nix
{ config, pkgs, lib, ... }:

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
# `modelsDir`. Chat history lives in /var/lib/open-webui (local disk). See docs/local-llm.md.
#
# Access: Open WebUI listens on every address, but its port is NOT opened generally. Like
# ComfyUI it is accepted only on `interfaces` and only from `allowedSources`. Ollama's own
# API is localhost-only.
let
  cfg = config.customConfig.programs.localLlm;
  userName = config.customConfig.user.name;
  webuiPort = toString cfg.webuiPort;
  ollamaPort = toString cfg.ollamaPort;

  ollamaPkg = pkgs.ollama-cuda.override { inherit (cfg) cudaArches; };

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

  llmStatus = pkgs.writeShellApplication {
    name = "llm-status";
    runtimeInputs = [ ollamaPkg pkgs.iproute2 pkgs.gawk ];
    text = ''
      export OLLAMA_HOST=127.0.0.1:${ollamaPort}
      for u in ollama ollama-maintenance open-webui; do
        printf '%-20s %s\n' "$u" "$(systemctl is-active "$u" || true)"
      done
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

    corsAddresses = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "10.10.0.11" ];
      description = "This host's addresses that VPN clients open Open WebUI on (for CORS).";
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
    };
  };

  config = lib.mkIf cfg.enable {
    services.ollama = {
      enable = true;
      package = ollamaPkg;
      host = "127.0.0.1";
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

    systemd.services.ollama = {
      unitConfig.RequiresMountsFor = [ cfg.modelsDir ];
      serviceConfig = {
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ];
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

    systemd.services.open-webui = {
      after = [ "ollama.service" ];
      serviceConfig = {
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ] ++ cfg.allowedSources;
      };
    };

    # Open WebUI's port only on `interfaces`, only from `allowedSources` (as for ComfyUI).
    networking.firewall.extraCommands = lib.concatMapStrings (iface:
      lib.concatMapStrings (src: ''
        iptables -A nixos-fw -i ${iface} -s ${src} -p tcp --dport ${webuiPort} -j nixos-fw-accept
      '') cfg.allowedSources
    ) cfg.interfaces;

    environment.systemPackages = [ ollamaPkg llmPull llmStatus ];

    home-manager.users.${userName} = lib.mkIf
      (cfg.opencode.enable && config.customConfig.homeManager.enable) {
        programs.opencode = {
          enable = true;
          package = opencodePkg;
          settings = {
            autoupdate = false;
            share = "disabled";
            enabled_providers = [ "ollama" ];
            provider.ollama = {
              npm = "@ai-sdk/openai-compatible";
              name = "Ollama (local)";
              options.baseURL = "http://127.0.0.1:${ollamaPort}/v1";
              models = opencodeModels;
            };
          } // lib.optionalAttrs (cfg.opencode.models != [ ]) {
            model = "ollama/${builtins.head cfg.opencode.models}";
            small_model = "ollama/${builtins.head cfg.opencode.models}";
          };
        };
      };
  };
}
