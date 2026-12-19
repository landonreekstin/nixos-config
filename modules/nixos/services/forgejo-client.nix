# ~/nixos-config/modules/nixos/services/forgejo-client.nix
#
# The `homelab` git credential helper for our Forgejo (docs/forgejo.md). A clone with
# `credential.helper = homelab` gets this host's Forgejo user and the token from `tokenFile`
# (a sops secret the user can read). Used by gamedev's shared projects and by the private
# config repo (modules/nixos/common/private.nix).
{ config, lib, pkgs, ... }:

let
  cfg = config.customConfig.services.forgejoClient;
in
{
  options.customConfig.services.forgejoClient = with lib; {
    url = mkOption {
      type = types.str;
      default = "http://192.168.1.76:3000";
      description = "Our Forgejo (modules/nixos/homelab/forgejo.nix), no trailing slash.";
    };
    user = mkOption {
      type = types.str;
      default = config.customConfig.user.name;
      defaultText = literalExpression "config.customConfig.user.name";
      description = "This host's Forgejo username.";
    };
    tokenFile = mkOption {
      type = types.nullOr types.path;
      default = null;
      description = ''
        File holding this host's Forgejo access token, readable by the user (a sops secret).
        Installs the `homelab` git credential helper that hands it to git.
      '';
    };
  };

  # Only answers git's `get`. A stable name on PATH, so clones never hold a store path that
  # a rebuild moves.
  config = lib.mkIf (cfg.tokenFile != null) {
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "git-credential-homelab" ''
        [ "''${1:-}" = get ] || exit 0
        [ -r ${lib.escapeShellArg (toString cfg.tokenFile)} ] || exit 0
        printf 'username=%s\npassword=%s\n' ${lib.escapeShellArg cfg.user} \
          "$(cat ${lib.escapeShellArg (toString cfg.tokenFile)})"
      '')
    ];
  };
}
