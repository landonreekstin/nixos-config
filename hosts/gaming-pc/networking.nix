# ~/nixos-config/hosts/gaming-pc/networking.nix
{ config, pkgs, lib, ... }:

let
  vars = import ./vars.nix;
in
{
  customConfig = {

    networking = {
      wakeOnLan = {
        enable = true;
        interface = "enp8s0";
      };
      encryptedDns = {
        enable = true;
        # Quad9 (DoH, no logging). Mullvad's DNS IP is unreachable from this network
        # unless the Mullvad tunnel is up, so it can't be the everyday resolver.
        resolver = "quad9";
      };
      localDns.server = "192.168.1.76";
      # Verified live on this host 2026-09-14: .lan from /etc/hosts, ~lan-scoped resolver
      # on the enp8s0 link, public lookups at 29ms with the NAS down.
      lanHosts.enable = true;
      useResolved = true;
    };

    services = {
      ssh.enable = true;
      vscodeServer.enable = true;

      # AirPlay mirroring receiver (uxplay). Used to view an iPhone screen on the
      # desktop; pulls in a publishing avahi daemon so iOS can discover the host.
      airplayReceiver.enable = true;

      # USB iPhone access: usbmuxd + the `iphone` command, which is the Linux
      # stand-in for iTunes' "Device -> Apps -> File Sharing" pane (pick an app,
      # mount its Documents folder, browse it in Dolphin).
      iosDevice.enable = true;

      # Dedicated LAN WireGuard peer for private NAS access (post-migration).
      # Gated by the nasViaLanWg flag in vars.nix. When enabled, captures only
      # 192.168.100.76 traffic through the tunnel — the rest of the network stays
      # direct. Endpoint is the fw's LAN IP, so no internet trip is involved when
      # gaming-pc is on the home LAN.
      wireguard.client = lib.mkIf vars.nasViaLanWg {
        enable = true;
        interfaceName = "wg-nas";
        address = "10.10.0.11/32";
        privateKeyFile = config.sops.secrets.wg-nas-private-key.path;
        peer = {
          publicKey = "Z1ZtZiXE59cBZvmjkvcWr5nlEtmHVJJ16P0pb4QtFiY=";
          # 10.10.0.0/24: the VPN peers, whom optiplex-fw forwards to this host for The
          # Batman's online games (programs/batman.nix). They arrive with their own
          # addresses (pf can't NAT a packet that leaves wg0 the way it came in), so the
          # tunnel has to accept them and carry the replies back.
          allowedIPs = [ "192.168.100.76/32" "10.10.0.0/24" ];
          endpoint = "192.168.1.189:51822";
          persistentKeepalive = 25;
          # Post-quantum layer. Generated on this host, never committed; optiplex-fw
          # holds the same key for peer 10.10.0.11 (/etc/wireguard/psk-gaming-pc-wgnas).
          presharedKeyFile = "/var/lib/wireguard/wg-nas.psk";
        };
      };
    };

  };

  # Security alerts (docs/security.md): SSH logins, new listening ports, pending reboots.
  customConfig.services.securityMonitor = {
    enable = true;
    ntfyTopicFile = config.sops.secrets.security-ntfy-topic.path;
  };

  # sops secret for the wg-nas private key. Only declared when nasViaLanWg is on
  # so eval doesn't require the key to be present in gaming-pc.yaml pre-migration.
  sops.secrets = lib.mkMerge [
    { security-ntfy-topic.sopsFile = ../../secrets/gaming-pc.yaml; }
    (lib.mkIf vars.nasViaLanWg {
      wg-nas-private-key.sopsFile = ../../secrets/gaming-pc.yaml;
    })
  ];

  # Enable the Samba client-side name resolution daemon (nmbd).
  # This allows the PC to discover other Samba hosts (like optiplex-nas)
  # on the local network by their hostname.
  services.samba.nmbd.enable = true;
  # No 139/445/4445 here: gaming-pc is only a Samba *client* (no smbd runs), and
  # clients need no inbound SMB port. 137/138 stay for nmbd name browsing.
  networking.firewall.allowedUDPPorts = [ 137 138 ];
  # R62D: VPN players (Blaney and friends) join a game hosted here at http://192.168.1.76:6262.
  # optiplex-fw rdr's that from wg0 to this host's wg-nas address 10.10.0.11, the same path as
  # The Batman's 7845 (docs/networking.md "R62D (port 6262)"). VPN only: closed on the LAN.
  networking.firewall.interfaces."wg-nas".allowedTCPPorts = [ 6262 ];
  # Principia RPG's dev server (lando's checkout, `make dev-server` in ~/gamedev/prin-rpg): Blaney joins it at
  # 192.168.1.76:24566, which optiplex-fw rdr's from his two VPN peers to this host's wg-nas address 10.10.0.11
  # (docs/networking.md "Principia RPG dev server (port 24566)"). VPN only: lando plays it at 127.0.0.1.
  networking.firewall.interfaces."wg-nas".allowedUDPPorts = [ 24566 ];
  # .lan names come from customConfig.networking.lanHosts (modules/nixos/common/lan-hosts.nix),
  # which generates networking.extraHosts from the same record map Unbound is built from.

  # === Wired connection profile (declarative) ===
  # This replaces hand-run `nmcli` settings that lived only in
  # /etc/NetworkManager/system-connections. The uuid is deliberately the one that
  # already existed on disk so NetworkManager treats this as the same connection
  # rather than creating a duplicate profile.
  #
  # The DNS split is the point: `dns-search = "~lan"` is a *routing-only* domain, so
  # systemd-resolved sends ONLY *.lan to the NAS resolver on this link. Every other
  # name goes to resolved's global DNS/FallbackDNS, which means a dead NAS cannot
  # take out general name resolution the way it did before.
  networking.networkmanager.ensureProfiles.profiles."enp8s0-wired" = {
    connection = {
      id = "enp8s0-wired";
      uuid = "22d7f064-9060-45af-8dcb-4b4325148228";
      type = "ethernet";
      interface-name = "enp8s0";
      autoconnect = true;
      # Win over any leftover hand-made profile for this NIC. An old "firewall-dhcp"
      # profile kept activating instead of this one, which put the router's DNS on
      # the link and sent every lookup to the ISP in plaintext.
      autoconnect-priority = 100;
    };
    ipv4 = {
      method = "auto";
      ignore-auto-dns = true;
      dns = "${config.customConfig.networking.localDns.server};";
      dns-search = "~lan";
    };
    ipv6 = {
      method = "auto";
      addr-gen-mode = "stable-privacy";
      ignore-auto-dns = true;
    };
  };

  # Enable TCP MTU probing / blackhole detection.
  # WireGuard tunnel MTU (~1420) is smaller than standard Ethernet (1500). If a packet
  # is too large to traverse the tunnel, the intermediate router sends back ICMP
  # "fragmentation needed". With probing enabled, the kernel detects when these are
  # dropped (blackhole) and adaptively reduces MSS, preventing SSH/TCP stalls.
  boot.kernel.sysctl."net.ipv4.tcp_mtu_probing" = 1;

  # Routes through OpenBSD firewall for accessing server subnet and public IP hairpin NAT
  # Uses NetworkManager dispatcher to add routes when enp8s0 comes up
  networking.networkmanager.dispatcherScripts = [
    {
      source = pkgs.writeText "homelab-routes" ''
        #!/bin/sh
        if [ "$1" = "enp8s0" ] && [ "$2" = "up" ]; then
          # Route to server subnet (192.168.100.x) via OpenBSD firewall
          ${pkgs.iproute2}/bin/ip route add 192.168.100.0/24 via 192.168.1.189 dev enp8s0 || true
          # Route for Astroneer public IP hairpin NAT
          ${pkgs.iproute2}/bin/ip route add 68.184.198.204/32 via 192.168.1.189 dev enp8s0 || true
        fi
      '';
      type = "basic";
    }
  ];

  # Mullvad VPN: the daemon plus the GUI (pkgs.mullvad-vpn ships both; the default
  # pkgs.mullvad is CLI-only). Without the daemon the GUI just says "unable to contact
  # the Mullvad system service". It was removed in Feb 2026 for "connectivity errors",
  # so it is kept idle until you press Connect (auto-connect off, re-asserted every
  # daemon start) and keeps the LAN reachable while connected (NAS, Samba, .lan DNS,
  # games hosted on this machine).
  services.mullvad-vpn = {
    enable = true;
    package = pkgs.mullvad-vpn;
  };
  systemd.services.mullvad-daemon.postStart = ''
    while ! ${config.services.mullvad-vpn.package}/bin/mullvad status >/dev/null 2>&1; do sleep 1; done
    ${config.services.mullvad-vpn.package}/bin/mullvad auto-connect set off
    ${config.services.mullvad-vpn.package}/bin/mullvad lan set allow
  '';
}
