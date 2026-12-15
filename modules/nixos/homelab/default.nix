# ~/nixos-config/modules/nixos/homelab/default.nix
# This file serves as the import point for homelab modules.
{ ... }: # No specific args needed here usually, they are passed to the individual modules
{
  imports = [
    ./options.nix
    ./nas-client.nix
    ./samba.nix
    ./jellyfin.nix
    ./media-setup.nix
    ./transmission.nix
    ./arr.nix
    ./bazarr-provision.nix
    ./lidarr-provision.nix
    ./mullvad.nix
    ./jellyseerr.nix
    ./navidrome.nix
    ./ombi.nix
    ./slskd.nix
    ./soularr.nix
    ./flaresolverr.nix
    ./media-linker.nix
    ./nix-cache.nix
    ./flake-updater.nix
    ./local-acme-ca.nix
    ./vaultwarden.nix
    ./home-assistant.nix
    ./wyoming.nix
    ./gamarr.nix
    ./qbittorrent.nix
    ./game-servers.nix
    ./game-control.nix
    ./browser-puck.nix
    ./prin-rpg.nix
    ./r62d.nix
    ./forgejo.nix
    ./game-backup.nix
    ./astroneer-snapshots.nix
    ./private-backup.nix
    ./private-tx.nix
    ./dns.nix
    ./reverse-proxy-nas.nix
    ./reverse-proxy-mini.nix
    ./article2pod.nix
    ./landing-page.nix
    ./public-files.nix
  ];
}