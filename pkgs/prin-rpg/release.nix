# ~/nixos-config/pkgs/prin-rpg/release.nix
#
# The Principia RPG release everything runs: mini-server's online server (modules/nixos/homelab/prin-rpg.nix) and the
# `principia-rpg-live` launcher ("Principia RPG — Live Server") on gaming-pc and blaney-pc (modules/nixos/programs/prin-rpg.nix). The server lets in only its
# own version, so these move together. The game's `make release V=x.y.z` prints all three; then rebuild all three hosts.
rec {
  version = "0.1.0";
  rev = "e7dfed715ff84441faedd3d8d557325ec482bf2f"; # the tag v0.1.0 (for the record: the pack is what runs)
  pck = "sha256-fMztSMqfo6KC4sacNWZZMwpSiWmfU5/sZhdCijM1HuU="; # the pack's hash, fetched from pckUrls below

  # Where the pack comes from: the NAS public drop, by two addresses, because no one address reaches it from
  # every host that builds this. Main-LAN and VPN hosts use the legacy 192.168.1.76 alias (blaney-pc can reach
  # nothing else). The firewall doesn't hairpin that alias, so on the server LAN (optiplex-nas's weekly
  # flake-updater and CI runner, mini-server's auto-update) it is refused at once and fetchurl falls through to
  # the NAS's public-only listener on 192.168.100.76:8081 (docs/runbooks/nas-public-share.md). Keep the alias
  # first: it fails fast where unreachable, while 192.168.100.76 would time out on a VPN peer.
  pckUrls = map (base: "${base}/public/prin-rpg/prin-rpg-${version}.pck") [
    "http://192.168.1.76"
    "http://192.168.100.76:8081"
  ];
}
