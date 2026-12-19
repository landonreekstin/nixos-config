# ~/nixos-config/hosts/asus-laptop/networking.nix
{ config, pkgs, lib, private, ... }:

let
  gamingPcLan = "192.168.1.101";
in
{
  customConfig.services = {
    ssh.enable = true;
    vscodeServer.enable = true;
    # Homelab VPN for use away from home: optiplex-fw peer 10.10.0.20, full access, with a
    # preshared key (/etc/wireguard/psk-asus-laptop on the fw). Start it by hand with
    # `sudo systemctl start wg-quick-wg0`. It can't connect from the home LAN: the router
    # doesn't hairpin the WAN address (docs/networking.md, Hairpin NAT Limitation).
    wireguard.client = {
      enable = true;
      autoStart = false;
      address = "10.10.0.20/32";
      dns = [ "192.168.1.76" ];
      privateKeyFile = config.sops.secrets.wireguard-private-key.path;
      peer = {
        publicKey = "Z1ZtZiXE59cBZvmjkvcWr5nlEtmHVJJ16P0pb4QtFiY=";
        # ::/0 too, so IPv6 can't leak around the tunnel (it has no v6 address, so v6 just stops).
        allowedIPs = [ "0.0.0.0/0" "::/0" ];
        endpoint = private.values.wgEndpoint;
        persistentKeepalive = 25;
        presharedKeyFile = config.sops.secrets.wireguard-psk.path;
      };
    };
  };

  sops.secrets.wireguard-private-key = {};
  sops.secrets.wireguard-psk = {};

  # The home LAN (192.168.1.0/24) overlaps many other networks. /32 routes through the
  # tunnel make the home addresses win over a same-numbered local subnet while it is up.
  networking.wg-quick.interfaces.wg0.postUp = [
    "ip route add ${gamingPcLan}/32 dev wg0"
    "ip route add 192.168.1.76/32 dev wg0"
  ];
  networking.wg-quick.interfaces.wg0.preDown = [
    "ip route del ${gamingPcLan}/32 dev wg0 || true"
    "ip route del 192.168.1.76/32 dev wg0 || true"
  ];

  networking.hosts.${gamingPcLan} = [ "gaming-pc" ];
  networking.hosts."192.168.1.76" = [ "optiplex-nas" ];
}
