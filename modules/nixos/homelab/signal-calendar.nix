# ~/nixos-config/modules/nixos/homelab/signal-calendar.nix
#
# signal-calendar (pkgs/signal-calendar, its own repo): watches lando's 1:1 Signal chats
# through Hermes' signal-cli daemon. For a settled plan it asks in Note to Self, and a 👍
# adds the event to Radicale. See docs/signal-calendar.md.
#
# It is deliberately not part of Hermes. Other people's messages are untrusted text, and
# Hermes has a terminal and Gmail. This service's model call has no tools, and the unit
# below can reach exactly three things: signal-cli and the CalDAV gate on localhost, and
# gaming-pc's Ollama.
#
# The CalDAV gate: Radicale has no create-only permission, and its `w` includes DELETE
# (measured). So the service holds no Radicale password at all. A localhost-only nginx
# listener holds it and passes only a `PUT` with `If-None-Match: *` of a
# `signal-cal-*.ics` into the one calendar. Anything else gets 403 there, and Radicale's
# own port answers 401 without the credential. The voice assistant adds its events through the
# same gate, as `assistant-*.ics` (phone-assistant.nix).
{ config, lib, pkgs, private, ... }:

let
  cfg = config.customConfig.homelab.signalCalendar;
  hermes = config.customConfig.homelab.hermes;
  radicale = config.customConfig.homelab.radicale;
  package = pkgs.callPackage ../../../pkgs/signal-calendar { };
  ollamaHost = lib.head (lib.match "https?://([^:/]+).*" cfg.ollamaUrl);
  gatePath = "/${radicale.owner}/${cfg.calendar}/";
in
{
  options.customConfig.homelab.signalCalendar = with lib; {
    enable = mkEnableOption "signal-calendar: propose calendar events from Signal chats";

    ollamaUrl = mkOption {
      type = types.str;
      default = lib.removeSuffix "/v1" hermes.primary.baseUrl;
      defaultText = literalExpression ''removeSuffix "/v1" homelab.hermes.primary.baseUrl'';
      description = "Ollama's native API (not the /v1 OpenAI one): it needs `format` for JSON output.";
    };

    model = mkOption {
      type = types.str;
      default = hermes.primary.model;
      defaultText = literalExpression "homelab.hermes.primary.model";
      description = "Ollama model. Hermes' model by default, so the one already loaded is reused.";
    };

    calendar = mkOption {
      type = types.str;
      default = "personal";
      description = ''
        Collection id of the owner's Radicale calendar that approved events go into
        (https://cal.lan/<owner>/<calendar>/). The service account can write there and
        nowhere else.
      '';
    };

    gatePort = mkOption {
      type = types.port;
      default = 5233;
      description = "Localhost port of the create-only CalDAV gate (nginx) the service writes through.";
    };

    minConfidence = mkOption {
      type = types.float;
      default = 0.7;
      description = "Plans the model is less sure of than this are not proposed.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = hermes.enable && hermes.signal.enable;
        message = "signal-calendar reads Signal through Hermes' signal-cli (homelab.hermes.signal).";
      }
      {
        assertion = radicale.enable;
        message = "signal-calendar writes to Radicale (homelab.radicale.enable).";
      }
    ];

    customConfig.homelab.radicale.serviceWriters.signal-calendar = cfg.calendar;

    # SIGNAL_ACCOUNT only. The service holds no CalDAV credential.
    sops.secrets.signal-calendar-env = {
      sopsFile = private.secret "mini-server";
      restartUnits = [ "signal-calendar.service" ];
    };

    # base64("signal-calendar:<its htpasswd password>"), read only by nginx.
    sops.secrets.signal-calendar-caldav-basic.sopsFile = private.secret "mini-server";
    sops.templates."signal-calendar-caldav-auth.conf" = {
      content = ''
        proxy_set_header Authorization "Basic ${config.sops.placeholder.signal-calendar-caldav-basic}";
      '';
      owner = config.services.nginx.user;
      reloadUnits = [ "nginx.service" ];
    };

    services.nginx = {
      enable = true;
      virtualHosts.signal-calendar-caldav-gate = {
        listen = [{ addr = "127.0.0.1"; port = cfg.gatePort; }];
        locations."~ ^${gatePath}(signal-cal|assistant)-[0-9a-f-]+\\.ics$".extraConfig = ''
          limit_except PUT { deny all; }
          if ($http_if_none_match != "*") { return 403; }
          client_max_body_size 64k;
          include ${config.sops.templates."signal-calendar-caldav-auth.conf".path};
          proxy_pass http://127.0.0.1:${toString radicale.port};
        '';
        locations."/".return = "403";
      };
    };

    systemd.services.signal-calendar = {
      description = "Propose calendar events from Signal chats";
      wantedBy = [ "multi-user.target" ];
      after = [ "signal-cli.service" "radicale.service" "nginx.service" "network-online.target" ];
      wants = [ "signal-cli.service" "network-online.target" ];
      environment = {
        SIGNAL_URL = "http://127.0.0.1:${toString hermes.signal.port}";
        OLLAMA_URL = cfg.ollamaUrl;
        OLLAMA_MODEL = cfg.model;
        CALDAV_COLLECTION_URL = "http://127.0.0.1:${toString cfg.gatePort}${gatePath}";
        TIMEZONE = config.time.timeZone;
        MIN_CONFIDENCE = toString cfg.minConfidence;
      };
      serviceConfig = {
        ExecStart = lib.getExe package;
        EnvironmentFile = config.sops.secrets.signal-calendar-env.path;
        Restart = "always";
        RestartSec = 30;

        # Sandbox: no identity, no files, no privileges, three network peers.
        DynamicUser = true;
        StateDirectory = "signal-calendar";
        StateDirectoryMode = "0700";
        UMask = "0077";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        PrivateUsers = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" "~@privileged" "~@resources" ];
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ollamaHost ];
      };
    };
  };
}
