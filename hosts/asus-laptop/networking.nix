# ~/nixos-config/hosts/asus-laptop/networking.nix
{ config, pkgs, lib, private, ... }:

let
  gamingPcLan = "192.168.1.101";
in
{
  customConfig.services = {
    ssh.enable = true;
    vscodeServer.enable = true;
    # Homelab VPN: optiplex-fw peer 10.10.0.20, full access, with a preshared key
    # (/etc/wireguard/psk-asus-laptop on the fw). Two variants of the same peer: `wg0` dials
    # the WAN address (away), `wg0-home` dials the fw on the LAN, because the router doesn't
    # hairpin the WAN address (docs/networking.md, Hairpin NAT Limitation). Toggle with the
    # Waybar VPN widget, which picks the variant; or `systemctl start wg-quick-wg0[-home]`.
    wireguard.client = {
      enable = true;
      autoStart = false;
      address = "10.10.0.20/32";
      dns = [ "192.168.1.76" ];
      privateKeyFile = config.sops.secrets.wireguard-private-key.path;
      userToggle = true;
      # The home LAN (192.168.1.0/24) overlaps many other networks. /32s through the tunnel
      # make the home addresses win over a same-numbered local subnet while it is up.
      routesViaTunnel = [ "${gamingPcLan}/32" "192.168.1.76/32" ];
      # At home .76 is on-link, so without this the NAS is reached from the plain LAN
      # address, where the fw forwards no Samba. gaming-pc stays off it (broke LAN ssh).
      homeRoutesViaTunnel = [ "192.168.1.76/32" ];
      peer = {
        publicKey = "Z1ZtZiXE59cBZvmjkvcWr5nlEtmHVJJ16P0pb4QtFiY=";
        # ::/0 too, so IPv6 can't leak around the tunnel (it has no v6 address, so v6 just stops).
        allowedIPs = [ "0.0.0.0/0" "::/0" ];
        endpoint = private.values.wgEndpoint;
        homeEndpoint = "192.168.1.189:51822";
        persistentKeepalive = 25;
        presharedKeyFile = config.sops.secrets.wireguard-psk.path;
      };
    };
  };

  sops.secrets.wireguard-private-key = {};
  sops.secrets.wireguard-psk = {};

  networking.hosts.${gamingPcLan} = [ "gaming-pc" ];
  networking.hosts."192.168.1.76" = [ "optiplex-nas" ];
}
