# ~/nixos-config/modules/nixos/homelab/hermes.nix
#
# Hermes Agent (Nous Research) as an always-on personal assistant on mini-server. See
# docs/hermes.md. Three parts:
#
#   hermes-agent       the upstream gateway (inputs.hermes-agent.nixosModules.default),
#                      native mode, state in /var/lib/hermes
#   signal-cli         a linked device on lando's own Signal account, HTTP on localhost;
#                      Hermes only takes instructions from Note to Self
#   ollama (CPU)       the fallback brain, jailed to localhost like gaming-pc's
#
# The main brain is gaming-pc's Ollama over its wg-nas address. When gaming-pc is off,
# Hermes falls back to the small CPU model here (fallback_providers, turn-scoped).
#
# Secrets: one dotenv-style sops key `hermes-env` in the private mini-server file, merged
# into $HERMES_HOME/.env by the upstream module. Keys it must hold are in docs/hermes.md.
{ config, lib, pkgs, inputs, private, ... }:

let
  cfg = config.customConfig.homelab.hermes;
  system = pkgs.stdenv.hostPlatform.system;

  stateDir = "/var/lib/hermes";
  signalDir = "${stateDir}/signal-cli";
  ollamaUrl = "http://127.0.0.1:${toString cfg.fallback.port}";

  # The only way the jailed fallback Ollama gets a model: swap in the same server with
  # internet, pull, swap back. Same pattern as gaming-pc's llm-pull (programs/local-llm.nix).
  hermesLlmPull = pkgs.writeShellApplication {
    name = "hermes-llm-pull";
    runtimeInputs = [ config.services.ollama.package pkgs.systemd pkgs.curl ];
    text = ''
      if [ "$#" -eq 0 ]; then
        echo "usage: hermes-llm-pull <model> [<model> ...]   (e.g. hermes-llm-pull ${cfg.fallback.model})" >&2
        exit 2
      fi
      asroot() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }
      restore() { asroot systemctl stop ollama-maintenance; asroot systemctl start ollama; }
      trap restore EXIT
      asroot systemctl start ollama-maintenance   # Conflicts= stops the offline one
      for _ in $(seq 1 60); do
        curl -fs ${ollamaUrl}/api/version >/dev/null && break
        sleep 1
      done
      for m in "$@"; do
        OLLAMA_HOST=${ollamaUrl} ollama pull "$m"
      done
    '';
  };

  # Gmail for the himalaya skill. The address and app password come from the sops env file
  # (GMAIL_ADDRESS / GMAIL_APP_PASSWORD), so the config is written at start-up, not in Nix.
  # These names are deliberately not EMAIL_*: those would switch on Hermes' email *gateway*,
  # which polls the whole inbox for commands.
  himalayaConfigScript = pkgs.writeShellScript "hermes-himalaya-config" ''
    set -eu
    : "''${GMAIL_ADDRESS:?GMAIL_ADDRESS missing from hermes-env}"
    dir=${stateDir}/.config/himalaya
    install -d -m 0750 -o hermes -g hermes ${stateDir}/.config "$dir"
    cat > "$dir/config.toml" <<EOF
    [accounts.gmail]
    email = "$GMAIL_ADDRESS"
    default = true
    backend.type = "imap"
    backend.host = "imap.gmail.com"
    backend.port = 993
    backend.encryption.type = "tls"
    backend.login = "$GMAIL_ADDRESS"
    backend.auth.type = "password"
    backend.auth.cmd = "cat ${stateDir}/.config/himalaya/password"
    message.send.backend.type = "smtp"
    message.send.backend.host = "smtp.gmail.com"
    message.send.backend.port = 465
    message.send.backend.encryption.type = "tls"
    message.send.backend.login = "$GMAIL_ADDRESS"
    message.send.backend.auth.type = "password"
    message.send.backend.auth.cmd = "cat ${stateDir}/.config/himalaya/password"
    folder.aliases.inbox = "INBOX"
    folder.aliases.sent = "[Gmail]/Sent Mail"
    folder.aliases.drafts = "[Gmail]/Drafts"
    folder.aliases.trash = "[Gmail]/Trash"
    EOF
    printf '%s' "''${GMAIL_APP_PASSWORD:?GMAIL_APP_PASSWORD missing from hermes-env}" > "$dir/password"
    chown hermes:hermes "$dir/config.toml" "$dir/password"
    chmod 0600 "$dir/config.toml" "$dir/password"
  '';
in
{
  imports = [ inputs.hermes-agent.nixosModules.default ];

  options.customConfig.homelab.hermes = with lib; {
    enable = mkEnableOption "Hermes Agent, the always-on assistant (Signal, mail, calendar)";

    primary = {
      baseUrl = mkOption {
        type = types.str;
        default = "http://10.10.0.11:11434/v1";
        description = ''
          OpenAI-compatible endpoint of the main brain: gaming-pc's Ollama on its wg-nas
          address (gaming-pc must list this host in localLlm.remoteClients).
        '';
      };
      model = mkOption {
        type = types.str;
        default = "gpt-oss:20b-64k";
        description = ''
          Model tag on the primary endpoint. Hermes refuses any model served with less than
          64k context, and Ollama's OpenAI endpoint ignores a per-request num_ctx, so this
          is a variant with the window built in (made on gaming-pc, see docs/hermes.md):
          `FROM gpt-oss:20b` + `PARAMETER num_ctx 65536`, then `ollama create gpt-oss:20b-64k`.
        '';
      };
    };

    fallback = {
      model = mkOption {
        type = types.str;
        default = "qwen3:4b";
        description = ''
          Small model on this host's CPU Ollama, used whenever the primary is unreachable.
          Pull it once with `hermes-llm-pull <tag>`.
        '';
      };
      port = mkOption {
        type = types.port;
        default = 11434;
        description = "Port of the local fallback Ollama (localhost only).";
      };
    };

    contextLength = mkOption {
      type = types.ints.positive;
      default = 65536;
      description = ''
        Context window Hermes assumes for the primary model (64k is Hermes' floor). Must
        match the num_ctx built into primary.model.
      '';
    };

    fallback.contextLength = mkOption {
      type = types.ints.positive;
      default = 32768;
      description = ''
        OLLAMA_CONTEXT_LENGTH of this host's CPU Ollama. Kept at 32k because 64k of KV cache
        for even a 4B model doesn't fit beside Home Assistant and the game servers.
      '';
    };

    signal = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Run signal-cli as a linked device and let Hermes use it. Link it once by hand
          (docs/hermes.md); until then the gateway logs that Signal is unreachable.
        '';
      };
      port = mkOption {
        type = types.port;
        default = 8686;
        description = "signal-cli's HTTP daemon port (localhost only). 8080 is game-control.";
      };
    };

    email.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Give Hermes the himalaya CLI on lando's Gmail (IMAP read, drafts). Sending is
        denied outright; Hermes saves drafts that lando sends himself.
      '';
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      sops.secrets.hermes-env = {
        sopsFile = private.secret "mini-server";
        owner = "hermes";
        group = "hermes";
        mode = "0400";
        restartUnits = [ "hermes-agent.service" ];
      };

      services.hermes-agent = {
        enable = true;
        # Only the messaging extras (Signal needs none of its own) plus Google for the
        # google-workspace skill; the default package also bundles every cloud provider SDK.
        package = inputs.hermes-agent.packages.${system}.messaging;
        extraDependencyGroups = [ "google" ];
        inherit stateDir;
        addToSystemPackages = true;
        environmentFiles = [ config.sops.secrets.hermes-env.path ];
        environment = lib.optionalAttrs cfg.signal.enable {
          SIGNAL_HTTP_URL = "http://127.0.0.1:${toString cfg.signal.port}";
        };
        extraPackages = lib.optionals cfg.email.enable [ pkgs.himalaya ];

        settings = {
          model = {
            default = cfg.primary.model;
            provider = "custom";
            base_url = cfg.primary.baseUrl;
            api_key = "";
            context_length = cfg.contextLength;
          };
          # Turn-scoped: every new message tries gaming-pc first again.
          fallback_providers = [{
            provider = "custom";
            model = cfg.fallback.model;
            base_url = "${ollamaUrl}/v1";
          }];

          approvals = {
            mode = "manual";
            # Anything that leaves lando's account as a message waits for his "yes" in
            # Note to Self. `ask` holds even in YOLO mode, and blocks unattended cron runs.
            tools.send_message = "ask";
            # Hard deny, checked before any approval mode: no mail ever goes out from the
            # agent. It drafts; lando sends from his phone.
            deny = [
              "himalaya message send*"
              "himalaya message reply*"
              "himalaya message forward*"
              "himalaya template send*"
              "*smtp.gmail.com*"
            ];
          };

          platforms.signal.extra = {
            # Groups stay off (SIGNAL_GROUP_ALLOWED_USERS unset). Reactions would show up
            # on other people's phones as coming from lando.
            reactions = false;
            ignore_stories = true;
          };
        };
      };

      # Hardening beyond upstream's (ProtectSystem=strict, NoNewPrivileges, PrivateTmp):
      # the agent's terminal tool runs as `hermes`, so keep it out of /home and /root.
      # Not ProtectHome=true: that also hides /run/user, and the gateway needs its own
      # user bus there (/run/user/<uid>/bus) for restart-safe cron jobs.
      systemd.services.hermes-agent = {
        after = [ "ollama.service" ]
          ++ lib.optional cfg.signal.enable "signal-cli.service";
        wants = lib.optional cfg.signal.enable "signal-cli.service";
        serviceConfig = {
          InaccessiblePaths = [ "-/home" "-/root" ];
          PrivateDevices = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictSUIDSGID = true;
        };
      };

      # ── Fallback brain: CPU Ollama, localhost only, no internet ──────────────
      services.ollama = {
        enable = true;
        host = "127.0.0.1";
        port = cfg.fallback.port;
        user = "ollama";
        group = "ollama";
        environmentVariables = {
          OLLAMA_CONTEXT_LENGTH = toString cfg.fallback.contextLength;
          OLLAMA_KEEP_ALIVE = "30m";
        };
      };
      systemd.services.ollama.serviceConfig = {
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ];
      };
      systemd.services.ollama-maintenance = {
        description = "Ollama with internet access, for downloading models (hermes-llm-pull)";
        conflicts = [ "ollama.service" ];
        inherit (config.systemd.services.ollama) environment;
        serviceConfig = builtins.removeAttrs config.systemd.services.ollama.serviceConfig
          [ "IPAddressDeny" "IPAddressAllow" ];
      };

      environment.systemPackages = [ hermesLlmPull ];
    }

    (lib.mkIf cfg.signal.enable {
      # Multi-account daemon (no --account), so lando's number stays out of the unit and
      # the store. Hermes names the account itself (SIGNAL_ACCOUNT in hermes-env).
      systemd.services.signal-cli = {
        description = "signal-cli daemon (linked device for Hermes)";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        serviceConfig = {
          User = "hermes";
          Group = "hermes";
          ExecStart = lib.escapeShellArgs [
            "${pkgs.signal-cli}/bin/signal-cli"
            "--config" signalDir
            "daemon"
            "--http" "127.0.0.1:${toString cfg.signal.port}"
            "--receive-mode" "on-start"
          ];
          Restart = "always";
          RestartSec = 10;
          UMask = "0077";
          ReadWritePaths = [ signalDir ];
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          NoNewPrivileges = true;
        };
      };

      systemd.tmpfiles.rules = [ "d ${signalDir} 0700 hermes hermes - -" ];

      # `hermes-signal-link` prints the QR link for Signal → Linked devices.
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "hermes-signal-link" ''
          set -eu
          asroot() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }
          out=$(mktemp)
          asroot systemctl stop signal-cli
          trap 'asroot systemctl start signal-cli; rm -f "$out"' EXIT
          # `link` prints the sgnl:// URI, then blocks until the phone scans it.
          asroot ${pkgs.util-linux}/bin/runuser -u hermes -- ${pkgs.signal-cli}/bin/signal-cli --config ${signalDir} \
            link -n "Hermes (mini-server)" > "$out" &
          pid=$!
          until [ -s "$out" ]; do sleep 0.2; done
          echo "Scan this in Signal on the phone: Settings → Linked devices → +"
          head -n1 "$out" | ${pkgs.qrencode}/bin/qrencode -t ANSIUTF8
          wait "$pid"
          tail -n +2 "$out"
          echo "Linked. Put the number in hermes-env as SIGNAL_ACCOUNT and SIGNAL_ALLOWED_USERS."
        '')
      ];
    })

    (lib.mkIf cfg.email.enable {
      systemd.services.hermes-himalaya-config = {
        description = "Write himalaya's Gmail config for Hermes";
        requiredBy = [ "hermes-agent.service" ];
        before = [ "hermes-agent.service" ];
        restartTriggers = [ config.sops.secrets.hermes-env.sopsFile ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          EnvironmentFile = config.sops.secrets.hermes-env.path;
          ExecStart = himalayaConfigScript;
        };
        path = [ pkgs.coreutils ];
      };
    })
  ]);
}
