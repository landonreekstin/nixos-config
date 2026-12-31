# ~/nixos-config/modules/nixos/homelab/hermes.nix
#
# Hermes Agent (Nous Research) as an always-on personal assistant on mini-server. See
# docs/hermes.md. Two parts:
#
#   hermes-agent       the upstream gateway (inputs.hermes-agent.nixosModules.default),
#                      native mode, state in /var/lib/hermes
#   signal-cli         a linked device on lando's own Signal account, HTTP on localhost;
#                      Hermes only takes instructions from Note to Self
#
# The brain is gaming-pc's Ollama over its wg-nas address. There is no fallback: when
# gaming-pc is off, Hermes can't answer (a CPU model here was too slow, and Hermes' 64k
# context floor doesn't fit in this host's RAM). Kept fully local on purpose.
#
# Secrets: one dotenv-style sops key `hermes-env` in the private mini-server file, merged
# into $HERMES_HOME/.env by the upstream module. Keys it must hold are in docs/hermes.md.
#
# Webapp (`hermes.webapp`): the gateway also serves the Desktop workspace in a browser on
# 127.0.0.1:<port>, published as https://<domain> by reverse-proxy-mini.nix. Hermes Desktop
# (gaming-pc) and Hermes Mobile connect to it too. A non-loopback public_url turns on
# upstream's sign-in gate. The credentials are HERMES_DASHBOARD_* keys in hermes-env: a basic
# username, scrypt hash and signing secret, plus a session token for Desktop. If they are
# missing, the gate fails closed: the Webapp stays off and Signal carries on. Anyone signed in
# acts as lando. nginx refuses the host-terminal route, which would give a shell as `hermes`
# outside the sandbox and the approvals.
{ config, lib, pkgs, inputs, private, ... }:

let
  cfg = config.customConfig.homelab.hermes;
  system = pkgs.stdenv.hostPlatform.system;

  stateDir = "/var/lib/hermes";
  signalDir = "${stateDir}/signal-cli";

  # himalaya's folder on the host, and where the agent's commands see it: the terminal
  # sandbox (hermes-sandbox.nix) mounts it read-only at the container user's home.
  himalayaDir = "${stateDir}/.config/himalaya";
  himalayaAgentDir = if cfg.sandbox.enable then "/root/.config/himalaya" else himalayaDir;

  # Gmail for the himalaya skill. The address and app password come from the sops env file
  # (GMAIL_ADDRESS / GMAIL_APP_PASSWORD), so the config is written at start-up, not in Nix.
  # These names are deliberately not EMAIL_*: those would switch on Hermes' email *gateway*,
  # which polls the whole inbox for commands.
  himalayaConfigScript = pkgs.writeShellScript "hermes-himalaya-config" ''
    set -eu
    : "''${GMAIL_ADDRESS:?GMAIL_ADDRESS missing from hermes-env}"
    dir=${himalayaDir}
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
    backend.auth.cmd = "cat ${himalayaAgentDir}/password"
    message.send.backend.type = "smtp"
    message.send.backend.host = "smtp.gmail.com"
    message.send.backend.port = 465
    message.send.backend.encryption.type = "tls"
    message.send.backend.login = "$GMAIL_ADDRESS"
    message.send.backend.auth.type = "password"
    message.send.backend.auth.cmd = "cat ${himalayaAgentDir}/password"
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

    contextLength = mkOption {
      type = types.ints.positive;
      default = 65536;
      description = ''
        Context window Hermes assumes for the primary model (64k is Hermes' floor). Must
        match the num_ctx built into primary.model.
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

    webapp = {
      enable = mkEnableOption ''
        the Hermes Webapp (browser, Hermes Desktop and Hermes Mobile) behind sign-in, at
        https://<domain> through nginx (credentials in hermes-env, see docs/hermes.md)
      '';
      domain = mkOption {
        type = types.str;
        default = "hermes.lan";
        description = "Name the Webapp is served at (its vhost is in reverse-proxy-mini.nix).";
      };
      port = mkOption {
        type = types.port;
        default = 9120;
        description = "Loopback port of the gateway's Webapp listener (upstream default).";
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
        }
        # `settings` is rendered as-is (no module merging), so no mkIf in here.
        // lib.optionalAttrs cfg.webapp.enable {
          webapp = {
            enabled = true;
            # Loopback only, so nginx is the only way in. public_url engages the sign-in
            # gate and is the only Host/Origin accepted besides loopback. Loopback proxies
            # are trusted for X-Forwarded-Proto without being listed.
            host = "127.0.0.1";
            port = cfg.webapp.port;
            public_url = "https://${cfg.webapp.domain}";
          };
        };
      };

      # Hardening beyond upstream's (ProtectSystem=strict, NoNewPrivileges, PrivateTmp):
      # the agent's terminal tool runs as `hermes`, so keep it out of /home and /root.
      # Not ProtectHome=true: that also hides /run/user, and the gateway needs its own
      # user bus there (/run/user/<uid>/bus) for restart-safe cron jobs.
      systemd.services.hermes-agent = {
        after = lib.optional cfg.signal.enable "signal-cli.service";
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

    (lib.mkIf cfg.webapp.enable {
      # `hermes-webapp-keys` asks for the Webapp password (no echo) and prints the
      # HERMES_DASHBOARD_* lines to paste into hermes-env. The password itself is never stored:
      # only upstream's scrypt hash (plugins/dashboard_auth/basic) is.
      environment.systemPackages = [
        (pkgs.writeShellScriptBin "hermes-webapp-keys" ''
          set -eu
          user=''${1:-lando}
          printf 'Webapp password for %s: ' "$user" >&2; IFS= read -rs pw; echo >&2
          printf 'Again: ' >&2; IFS= read -rs pw2; echo >&2
          [ -n "$pw" ] && [ "$pw" = "$pw2" ] || { echo "Passwords empty or different." >&2; exit 1; }
          hash=$(printf '%s\n' "$pw" | ${config.services.hermes-agent.package.hermesVenv}/bin/python3 -I -c \
            'import sys; from plugins.dashboard_auth.basic import hash_password; print(hash_password(sys.stdin.readline().rstrip("\n")))')
          echo "# Paste into hermes-env (sops secrets/mini-server.yaml in ~/nixos-private):" >&2
          echo "HERMES_DASHBOARD_BASIC_AUTH_USERNAME=$user"
          # Single-quoted: the hash is full of $, which a dotenv reader must not expand.
          echo "HERMES_DASHBOARD_BASIC_AUTH_PASSWORD_HASH='$hash'"
          echo "HERMES_DASHBOARD_BASIC_AUTH_SECRET=$(${pkgs.openssl}/bin/openssl rand -base64 32)"
          echo "HERMES_DASHBOARD_SESSION_TOKEN=$(${pkgs.openssl}/bin/openssl rand -base64 33 | tr '+/' '-_')"
        '')
      ];
    })

    (lib.mkIf cfg.email.enable {
      customConfig.homelab.hermes.sandbox = {
        extraPackages = [ pkgs.himalaya ];
        mounts = [ "${himalayaDir}:${himalayaAgentDir}:ro" ];
      };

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
