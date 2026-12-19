# ~/nixos-config/hosts/mini-server/networking.nix
{ config, pkgs, lib, ... }:

{
  customConfig = {

    networking = {
      networkmanager.enable = false;
      staticIP = {
        enable = true;
        interface = "enp1s0";
        address = "192.168.100.103";
        gateway = "192.168.100.1";
      };
      # Host firewall on (Dec 2026 audit): optiplex-fw filters who gets in, this filters
      # what is listening. Each service module opens its own port; docker-published game
      # ports are DNAT'd through FORWARD and are not affected.
      firewall.enable = true;
      # NAS (Unbound resolver) lives on this same server subnet post-migration;
      # reach it directly rather than via the firewall's legacy 192.168.1.76 alias.
      localDns.server = "192.168.100.76";
      # Same reason: the legacy 192.168.1.76 alias is not reachable from behind the fw.
      lanHosts.enable = true;
      lanHosts.nasAddress = "192.168.100.76";
    };

    services = {
      ssh.enable = true;
      # Security alerts (docs/security.md).
      securityMonitor = {
        enable = true;
        ntfyTopicFile = config.sops.secrets.security-ntfy-topic.path;
      };
      # Claude's time-limited root access (docs/security.md); gaming-pc on the main LAN, routed by optiplex-fw.
      claudeAccess = {
        enable = true;
        from = [ "192.168.1.101" ];
      };
      vscodeServer.enable = true;
      autoUpdate.enable = true;
    };

  };

  # The security-alert topic (from defaultSopsFile, secrets/mini-server.yaml).
  sops.secrets.security-ntfy-topic = { };
}
