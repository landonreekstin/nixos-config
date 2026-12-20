{ config, lib, pkgs, customConfig, ... }:

let
    sshEnable = customConfig.services.ssh.enable;
    isLandoPC = customConfig.user.name == "lando";
in
{
    config = lib.mkIf (sshEnable && isLandoPC) {
        services.ssh-agent.enable = true;

        programs.ssh = {

            enable = true;
            enableDefaultConfig = false;

            matchBlocks = {
            # Keepalive settings to prevent idle connections from being dropped by firewalls/NAT
            "*" = {
                serverAliveInterval = 60;
                serverAliveCountMax = 3;
            };
            "fw" = {
                hostname = "192.168.1.189";
                user = "lando";
            };

            "nas" = {
                # Behind optiplex-fw on the server subnet post-migration; .76 is now a
                # firewall alias (port 22 there hits the fw), so jump through fw to reach it.
                hostname = "192.168.100.76";
                user = "lando";
                proxyJump = "fw";
            };

            # Over the homelab VPN, only while Blaney has it switched on. Lands in the
            # separate `lando` admin account (nixos/services/remote-admin.nix), not his.
            # Agent forwarding is so git push works from the clone there.
            "blaney" = {
                hostname = "10.10.0.5";
                user = "lando";
                forwardAgent = true;
            };

            # Main LAN, direct: the server subnet reaches 192.168.1.0/24 through the fw
            # (and the NAS has an explicit route around Mullvad). .101 is a DHCP
            # reservation on the Spectrum router; gaming-pc itself still uses DHCP.
            "gaming-pc" = {
                hostname = "192.168.1.101";
                user = "lando";
            };

            # On her LAN, in person only.
            "atl-mini-pc" = {
                hostname = "192.168.1.206";
                user = "heather";
            };

            # atl-mini-pc, from anywhere: over the always-on homelab VPN (hosts/atl-mini-pc/networking.nix).
            "atl" = {
                hostname = "10.10.0.19";
                user = "heather";
            };

            "mini-server" = {
                hostname = "192.168.100.103";
                user = "lando";
                proxyJump = "fw";
            };

            "optiplex" = {
                hostname = "192.168.100.100";
                user = "lando";
                proxyJump = "fw";
            };
            };

        };
    };
}