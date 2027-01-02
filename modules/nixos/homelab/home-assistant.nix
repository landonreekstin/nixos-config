# ~/nixos-config/modules/nixos/homelab/home-assistant.nix
{ config, pkgs, lib, private, ... }:

let
  cfg = config.customConfig.homelab.homeAssistant;

  basePackage = if cfg.package != null then cfg.package else pkgs.home-assistant;
in
{
  options.customConfig.homelab.homeAssistant = with lib; {
    enable = mkEnableOption "Home Assistant Core smart home server";
    # HA no longer reads http.server_port from YAML — port is managed in the UI
    # (Settings > System > Network). Keep this value in sync with the UI if changed;
    # it is still consumed by the nginx reverse proxy (reverse-proxy-mini.nix).
    port = mkOption {
      type = types.port;
      default = 8123;
      description = "Port for Home Assistant to listen on.";
    };
    package = mkOption {
      type = types.nullOr types.package;
      default = null;
      description = "Override the Home Assistant package (e.g. to pin a newer version for backup restore compatibility).";
    };
    # docs/voice-assistant.md. The Ollama entry, the chain and the pipelines are HA storage.
    voiceFallback.enable = mkEnableOption ''
      the pieces for a local voice assistant with a cloud fallback: HA's Ollama integration
      and Entity Fallback, which puts several conversation agents behind one entity'';
    # docs/home-assistant.md "Claude's API access"
    apiToken.enable = mkEnableOption ''
      a long-lived HA admin token (sops `ha-claude-token`, root-only) plus the root
      commands `ha-api` (REST) and `ha-ws` (websocket), so Claude can set up
      integrations, users, people and dashboards without the UI'';
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [ {
    services.home-assistant = {
      enable = true;
      package = basePackage;
      openFirewall = true;
      # Copy configuration.yaml (rather than symlinking a read-only /nix/store file)
      # so preStart can strip the upstream module's http.server_host/server_port defaults —
      # see the sed below.
      configWritable = true;
      extraComponents = [
        "default_config"
        "met"
        "tplink"
        "cync"
        "wyoming"
        "radio_browser"
        "nws"
        "google_translate"
        "google_generative_ai_conversation"
        "mobile_app"
      ];
      config = {
        homeassistant = {
          name = "Home";
          unit_system = "us_customary";
          time_zone = "America/Chicago";
        };
        automation = "!include automations.yaml";
        # Companion app (iOS/Android). Not covered by default_config here: that
        # key is never written to configuration.yaml, so extraComponents only
        # installs its deps. mobile_app pulls in http, webhook, person, tag and
        # websocket_api itself; push notifications go via HA's free relay.
        mobile_app = { };
      };
    };

    # HA 2026.x moved http config (trusted_proxies, use_x_forwarded_for, port) to the UI
    # under Settings > System > Network and raises the "yaml_still_present_after_migration"
    # repair as long as any http: block is in configuration.yaml. Our Nix config no longer
    # sets any http.* keys, but nixpkgs' home-assistant module always emits defaults for
    # http.server_host and http.server_port from its option submodule. Strip the block
    # from the writable copy on every start.
    #
    # sed -i is blocked by the HA service's SystemCallFilter (fchown), so write to a temp
    # file and cat it back — cat doesn't fchown/chmod and preserves the original file's
    # owner and mode.
    systemd.services.home-assistant.preStart = lib.mkAfter ''
      _ha_cfg=${config.services.home-assistant.configDir}/configuration.yaml
      ${pkgs.gnused}/bin/sed '/^http:/,/^[a-z]/{ /^http:/d; /^[a-z]/!d; }' "$_ha_cfg" > "$_ha_cfg.new"
      cat "$_ha_cfg.new" > "$_ha_cfg"
      rm -f "$_ha_cfg.new"
    '';
  }

  (lib.mkIf cfg.voiceFallback.enable {
    services.home-assistant = {
      extraComponents = [ "ollama" ];
      customComponents = [ (pkgs.callPackage ../../../pkgs/ha-entity-fallback { }) ];
    };
  })

  (lib.mkIf cfg.apiToken.enable (let
    tokenFile = config.sops.secrets.ha-claude-token.path;
    base = "http://127.0.0.1:${toString cfg.port}";

    # ha-api <METHOD> <path under /api/> [json body]
    #   ha-api GET states | jq ...
    #   ha-api POST services/script/locate_lando '{}'
    #   ha-api POST config/config_entries/flow '{"handler":"mqtt"}'
    haApi = pkgs.writeShellScriptBin "ha-api" ''
      set -euo pipefail
      [ $# -ge 2 ] || { echo "usage: ha-api <METHOD> <path under /api/> [json body]" >&2; exit 2; }
      method=$1 path=''${2#/}; path=''${path#api/}
      token=$(tr -d '\n\r ' < ${tokenFile})
      args=(-fsS -X "$method" -H "Authorization: Bearer $token" -H "Content-Type: application/json")
      [ $# -ge 3 ] && args+=(--data "$3")
      exec ${pkgs.curl}/bin/curl "''${args[@]}" "${base}/api/$path"
    '';

    # ha-ws '<json message>' ['<json message>' ...]: one websocket session, one result
    # line per message (ids are filled in). For what REST can't do: users, people,
    # dashboards, entity registry.
    #   ha-ws '{"type":"person/list"}'
    #   ha-ws '{"type":"config/entity_registry/update","entity_id":"x.y","disabled_by":"user"}'
    haWsPy = pkgs.python3.withPackages (p: [ p.websockets ]);
    haWs = pkgs.writeShellScriptBin "ha-ws" ''
      exec ${haWsPy}/bin/python3 -I ${pkgs.writeText "ha-ws.py" ''
        import asyncio, json, sys
        import websockets

        async def main():
            token = open("${tokenFile}").read().strip()
            async with websockets.connect("ws://127.0.0.1:${toString cfg.port}/api/websocket", max_size=None) as ws:
                await ws.recv()
                await ws.send(json.dumps({"type": "auth", "access_token": token}))
                if json.loads(await ws.recv())["type"] != "auth_ok":
                    sys.exit("ha-ws: auth failed (token revoked?)")
                for i, raw in enumerate(sys.argv[1:], start=1):
                    msg = json.loads(raw)
                    msg["id"] = i
                    await ws.send(json.dumps(msg))
                    while True:
                        r = json.loads(await ws.recv())
                        if r.get("id") == i and r.get("type") == "result":
                            print(json.dumps({k: r.get(k) for k in ("success", "result", "error")}))
                            break

        asyncio.run(main())
      ''} "$@"
    '';
  in {
    # Root-only: anyone holding it is an HA admin.
    sops.secrets.ha-claude-token = {
      sopsFile = private.secret "mini-server";
      mode = "0400";
    };
    environment.systemPackages = [ haApi haWs ];
  }))
  ]);
}
