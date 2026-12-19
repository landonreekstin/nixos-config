# ~/nixos-config/modules/nixos/services/default.nix
# This file serves as the import point for service modules.
{ ... }: # No specific args needed here usually, they are passed to the individual modules
{
  imports = [
    ./ssh.nix
    ./vscode-server.nix
    ./wireguard-server.nix
    ./wireguard-client.nix
    ./wireguard-nm-client.nix
    ./airplay-receiver.nix
    ./ios-device.nix
    ./remote-admin.nix
    ./net-watch.nix
    ./security-monitor.nix
    ./claude-access.nix
    ./forgejo-client.nix
  ];
}
