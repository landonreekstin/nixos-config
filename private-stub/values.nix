# ~/nixos-config/private-stub/values.nix
#
# Stand-in for lando's private config repo (lando/nixos-private on our Forgejo). The public
# flake's `private` input points here, so anyone cloning this repo (and CI) evaluates every
# host against these placeholders. lando's hosts swap in the real repo with
# `--override-input private git+file:///home/lando/nixos-private`, which `rebuild`, `update`
# and the auto-update unit add for them (modules/nixos/common/private.nix).
#
# Every attribute the real values.nix has must exist here too, with a harmless value.
{
  isStub = true;

  # Home WAN address (documentation range, RFC 5737).
  wanIp = "203.0.113.1";
  wgEndpoint = "203.0.113.1:51820";

  # optiplex-nas mediaLinker: [ { name = "…"; jellyseerrId = N; } ]
  mediaUsers = [ ];
}
