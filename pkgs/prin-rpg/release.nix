# ~/nixos-config/pkgs/prin-rpg/release.nix
#
# The Principia RPG release everything runs: mini-server's online server (modules/nixos/homelab/prin-rpg.nix) and the
# `principia-rpg-live` launcher ("Principia RPG — Live Server") on gaming-pc and blaney-pc (modules/nixos/programs/prin-rpg.nix). The server lets in only its
# own version, so these move together. The game's `make release V=x.y.z` prints all three; then rebuild all three hosts.
{
  version = "0.1.0";
  rev = "e7dfed715ff84441faedd3d8d557325ec482bf2f"; # the tag v0.1.0 (for the record: the pack is what runs)
  pck = "sha256-fMztSMqfo6KC4sacNWZZMwpSiWmfU5/sZhdCijM1HuU="; # http://192.168.1.76/public/prin-rpg/prin-rpg-<version>.pck
}
