# ~/nixos-config/modules/nixos/common/private.nix
#
# lando's private config repo (lando/nixos-private on the homelab Forgejo) is the flake's
# `private` input. In this public repo that input is ./private-stub, so a fresh clone and CI
# evaluate every host against placeholders. A host that needs the real thing names its
# checkout here; `rebuild`, `rebuild-test`, `upgrade`, `update` and the auto-update unit then
# pass `--override-input private git+file://<checkout>` (and refuse to activate without it).
#
# Modules read it through the `private` module argument (built in flake.nix):
#   private.values.<x>        non-secret values (WAN address, user lists)
#   private.secret "<name>"   a sops file in the private repo
#   private.isStub            true when evaluating against the stub
{ config, lib, private, ... }:

let
  cfg = config.customConfig.private;
in
{
  options.customConfig.private = {
    checkout = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/home/lando/nixos-private";
      description = ''
        Local clone of the private config repo. Set on every host whose secrets or values
        live there. null = the host only ever uses the public stub (blaney-pc, atl-mini-pc).
      '';
    };

    forgejoToken = lib.mkOption {
      type = lib.types.bool;
      default = cfg.checkout != null;
      defaultText = lib.literalExpression "checkout != null";
      description = ''
        Read the `forgejo-token` secret from this host's sops file for the `homelab` git
        credential helper, which `update` and the auto-update use to pull the checkout.
        Create it with read:repository scope (docs/forgejo.md).
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (private.isStub && cfg.checkout != null) {
      # The stub has no sops files. Skip the build-time check that each secret exists in
      # its file, so stub builds still evaluate; such a build is never activated.
      sops.validateSopsFiles = false;
    })
    (lib.mkIf cfg.forgejoToken {
      sops.secrets.forgejo-token.owner = config.customConfig.user.name;
      customConfig.services.forgejoClient.tokenFile =
        lib.mkDefault config.sops.secrets.forgejo-token.path;
    })
  ];
}
