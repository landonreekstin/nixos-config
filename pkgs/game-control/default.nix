# ~/nixos-config/pkgs/game-control/default.nix
# The game-control dashboard's source (app.py + templates/), from its own repo.
# modules/nixos/homelab/game-control.nix runs it with uvicorn from this path.
# To update: bump `rev` and `hash` — see docs/companion-repos.md#game-control.
{ fetchFromGitHub }:

fetchFromGitHub {
  owner = "landonreekstin";
  repo = "game-control";
  rev = "dedcf2f7189c7ef9cb6aba05062b99abaa616b70";
  hash = "sha256-QFhQkZptrnWF+Th4CxSGmsfjXtRv5UcqsBfJILgeoYs=";
}
