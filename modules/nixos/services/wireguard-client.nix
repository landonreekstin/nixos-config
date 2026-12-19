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

  config = mkIf cfg.enable {
    assertions = [ {
      assertion = (cfg.peer.endpoint == null) != (cfg.peer.endpointFile == null);
      message = "wireguard.client: set exactly one of peer.endpoint and peer.endpointFile.";
    } ];

    networking.wg-quick.interfaces.${cfg.interfaceName} = {
      address = [ cfg.address ];
      dns = cfg.dns;
      privateKeyFile = cfg.privateKeyFile;
      peers = [
        {
          publicKey = cfg.peer.publicKey;
          allowedIPs = cfg.peer.allowedIPs;
          endpoint = cfg.peer.endpoint;
          persistentKeepalive = cfg.peer.persistentKeepalive;
          presharedKeyFile = cfg.peer.presharedKeyFile;
        }
      ];
      postUp = optional (cfg.peer.endpointFile != null)
        "${pkgs.wireguard-tools}/bin/wg set ${cfg.interfaceName} peer ${cfg.peer.publicKey} endpoint \"$(cat ${cfg.peer.endpointFile})\"";
    };

    systemd.services."wg-quick-${cfg.interfaceName}" = mkIf (!cfg.autoStart) {
      wantedBy = mkForce [];
    };
  };
}
