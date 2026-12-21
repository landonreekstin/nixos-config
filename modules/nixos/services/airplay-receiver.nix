# ~/nixos-config/modules/nixos/services/airplay-receiver.nix
{ config, pkgs, lib, ... }:

let
  cfg = config.customConfig.services.airplayReceiver;

  # UxPlay picks random ports unless told otherwise, which can't be expressed as a
  # static firewall rule. `-p` pins it to the legacy fixed set (TCP 7000/7001/7100,
  # UDP 6000/6001/7011) that openFirewall below opens, so the wrapper and the
  # firewall stay in sync. Extra args are passed through for live tweaking of the
  # GStreamer sink (e.g. `airplay -vs glimagesink` if the default misbehaves).
  airplay = pkgs.writeShellScriptBin "airplay" ''
    exec ${pkgs.uxplay}/bin/uxplay -p -n ${lib.escapeShellArg cfg.name} "$@"
  '';
in
{
  options.customConfig.services.airplayReceiver = with lib; {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Enable the UxPlay AirPlay mirroring receiver, letting iOS devices mirror
        their screen to this host over the LAN. Provides the `airplay` command;
        the receiver is started on demand rather than as a daemon, since it needs
        to render into the logged-in graphical session.
      '';
    };

    name = mkOption {
      type = types.str;
      default = config.networking.hostName;
      description = "Name advertised to iOS in the Screen Mirroring list.";
    };

    openFirewall = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Open the fixed AirPlay ports used by the `airplay` wrapper's `-p` flag.
        mDNS (UDP 5353) is opened separately by services.avahi.openFirewall.
      '';
    };

    interfaces = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "enp8s0" ];
      description = ''
        Interfaces the AirPlay ports are opened on. Empty means all of them. Set it to
        the LAN interface so a VPN tunnel never reaches the receiver (security audit
        L2). Bonjour (avahi) stays on every interface: other things on the host, such
        as USB-gadget boards, resolve `.local` names through it.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ pkgs.uxplay airplay ];

    # iOS discovers AirPlay receivers over Bonjour; without a publishing mDNS
    # responder the host never appears in the Screen Mirroring list at all.
    services.avahi = {
      enable = true;
      openFirewall = true;
      publish = {
        enable = true;
        userServices = true;
      };
      nssmdns4 = true;
    };

    networking.firewall = lib.mkIf cfg.openFirewall (
      if cfg.interfaces == [ ] then {
        allowedTCPPorts = [ 7000 7001 7100 ];
        allowedUDPPorts = [ 6000 6001 7011 ];
      } else {
        interfaces = lib.genAttrs cfg.interfaces (_: {
          allowedTCPPorts = [ 7000 7001 7100 ];
          allowedUDPPorts = [ 6000 6001 7011 ];
        });
      }
    );
  };
}
