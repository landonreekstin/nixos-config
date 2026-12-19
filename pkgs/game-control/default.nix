# ~/nixos-config/pkgs/game-control/default.nix
# The game-control dashboard's source (app.py + templates/), from its own repo.
# modules/nixos/homelab/game-control.nix runs it with uvicorn from this path.
# To update: bump `rev` and `hash` — see docs/companion-repos.md#game-control.
{ fetchFromGitHub }:

fetchFromGitHub {
  owner = "landonreekstin";
  repo = "game-control";
  rev = "916654db23b1f826a2bbbedff0d6bab774017e31";
  hash = "sha256-tses9s3zwtGGtnquw0OB8z1mfJG9XddwEAIBWJE0LMg=";
}
