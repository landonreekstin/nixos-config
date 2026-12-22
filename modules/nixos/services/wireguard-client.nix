# ~/nixos-config/modules/nixos/services/wireguard-client.nix
{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.customConfig.services.wireguard.client;
in
{
  options.customConfig.services.wireguard.client = with lib; {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Enable the WireGuard client configuration.";
    };

    autoStart = mkOption {
      type = types.bool;
      default = true;
      description = "Whether to automatically start the WireGuard client on boot.";
    };

    interfaceName = mkOption {
      type = types.str;
      default = "wg0";
      description = "The name of the WireGuard network interface.";
    };

    address = mkOption {
      type = types.str;
      example = "10.10.0.3/32";
      description = "The IP address for this client within the tunnel.";
    };

    dns = mkOption {
      type = with types; listOf str;
      default = [];
      description = "DNS servers to use when the tunnel is active.";
    };

    privateKeyFile = mkOption {
      type = types.path;
      description = "Absolute path to the file containing the client's private key.";
    };

    routesViaTunnel = mkOption {
      type = with types; listOf str;
      default = [];
      example = [ "192.168.1.76/32" ];
      description = ''
        Extra routes added on the away tunnel while it is up. A /32 for a home address wins
        over a same-numbered subnet on a foreign network. Never on the home variant: at home
        those addresses are on-link, and routing them through the tunnel makes replies to
        LAN connections (e.g. ssh from gaming-pc) go out via the firewall, so they stall.
        The home variant takes homeRoutesViaTunnel instead.
      '';
    };

    homeRoutesViaTunnel = mkOption {
      type = with types; listOf str;
      default = [];
      example = [ "192.168.1.76/32" ];
      description = ''
        Extra routes added on the home tunnel (`<interfaceName>-home`) while it is up, for
        on-link LAN addresses that must still go through the tunnel: the NAS's legacy
        192.168.1.76, which the firewall forwards only a few ports of from the LAN (no Samba)
        but all of from wg0. Only addresses that never open connections to this host.
      '';
    };

    userToggle = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Let the main user start and stop the tunnel units without a password (polkit),
        so the Waybar VPN widget can toggle it.
      '';
    };

    peer = {
      publicKey = mkOption {
        type = types.str;
        description = "The public key of the WireGuard server.";
      };
      allowedIPs = mkOption {
        type = with types; listOf str;
        default = [ "0.0.0.0/0" ];
        description = "IP ranges to route through the tunnel.";
      };
      endpoint = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "The server endpoint as host:port. Leave null to use endpointFile.";
      };
      endpointFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "/run/secrets/wg-endpoint";
        description = ''
          File holding the endpoint (host:port), set on the peer when the tunnel comes up.
          For hosts that keep the home address in their own sops file instead of this public
          repo or the private one.
        '';
      };
      persistentKeepalive = mkOption {
        type = types.int;
        default = 25;
        description = "Keepalive interval in seconds (0 to disable).";
      };
      homeEndpoint = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "192.168.1.189:51822";
        description = ''
          The server's address on the home LAN. When set, a second interface
          `<interfaceName>-home` uses it, for when the WAN endpoint can't be reached
          from inside (no hairpin NAT). Never started on boot; the Waybar VPN widget
          picks it when the firewall answers on the local subnet.
        '';
      };
      presharedKeyFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "/run/secrets/wireguard-psk";
        description = ''
          File holding the peer's preshared key (`wg genpsk`), matching the
          `preshared-key` file on optiplex-fw. Adds a symmetric layer that a future
          quantum attack on the X25519 handshake does not break.
        '';
      };
    };
  };

  config = mkIf cfg.enable (let
    ip = "${pkgs.iproute2}/bin/ip";
    homeIface = "${cfg.interfaceName}-home";
    # One wg-quick interface. The home variant differs only in its endpoint.
    mkIface = iface: endpoint: let
      tunnelRoutes = if iface == cfg.interfaceName then cfg.routesViaTunnel else cfg.homeRoutesViaTunnel;
    in {
      address = [ cfg.address ];
      dns = cfg.dns;
      privateKeyFile = cfg.privateKeyFile;
      peers = [
        {
          publicKey = cfg.peer.publicKey;
          allowedIPs = cfg.peer.allowedIPs;
          inherit endpoint;
          persistentKeepalive = cfg.peer.persistentKeepalive;
          presharedKeyFile = cfg.peer.presharedKeyFile;
        }
      ];
      postUp = optional (endpoint == null && cfg.peer.endpointFile != null)
          "${pkgs.wireguard-tools}/bin/wg set ${iface} peer ${cfg.peer.publicKey} endpoint \"$(cat ${cfg.peer.endpointFile})\""
        ++ map (r: "${ip} route add ${r} dev ${iface}") tunnelRoutes;
      preDown = map (r: "${ip} route del ${r} dev ${iface} || true") tunnelRoutes;
    };
    units = [ "wg-quick-${cfg.interfaceName}.service" ]
      ++ optional (cfg.peer.homeEndpoint != null) "wg-quick-${homeIface}.service";
  in {
    assertions = [ {
      assertion = (cfg.peer.endpoint == null) != (cfg.peer.endpointFile == null);
      message = "wireguard.client: set exactly one of peer.endpoint and peer.endpointFile.";
    } ];

    networking.wg-quick.interfaces = {
      ${cfg.interfaceName} = mkIface cfg.interfaceName cfg.peer.endpoint;
    } // optionalAttrs (cfg.peer.homeEndpoint != null) {
      ${homeIface} = mkIface homeIface cfg.peer.homeEndpoint;
    };

    systemd.services = {
      "wg-quick-${cfg.interfaceName}" = mkIf (!cfg.autoStart) {
        wantedBy = mkForce [];
      };
    } // optionalAttrs (cfg.peer.homeEndpoint != null) {
      # Same key and address as the away tunnel, so never both at once.
      "wg-quick-${homeIface}" = {
        wantedBy = mkForce [];
        conflicts = [ "wg-quick-${cfg.interfaceName}.service" ];
      };
    };

    # Lets the main user switch the tunnel from the Waybar widget with no password
    # prompt: start/stop/restart of exactly these units, nothing else.
    security.polkit.extraConfig = mkIf cfg.userToggle ''
      polkit.addRule(function(action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            subject.user == "${config.customConfig.user.name}" &&
            ${builtins.toJSON units}.indexOf(action.lookup("unit")) >= 0 &&
            ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0) {
          return polkit.Result.YES;
        }
      });
    '';
  });
}
