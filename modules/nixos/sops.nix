# ~/nixos-config/modules/nixos/sops.nix
{ config, lib, pkgs, inputs, private, ... }:

let
  host = config.networking.hostName;
  publicFile = ../../secrets + "/${host}.yaml";
  keyFile = "/var/lib/sops-nix/key.txt";
in
{
  imports = [ inputs.sops-nix.nixosModules.sops ];

  options.customConfig.sops.legacySshKey = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Also decrypt with the X25519 identity derived from the SSH host key. Only for a host
      whose sops files are not yet re-encrypted to its post-quantum key; drop it once they are.
    '';
  };

  config = {
    sops = {
      # Hosts whose secrets stay in this public repo (blaney-pc, atl-mini-pc) keep them in
      # ./secrets; everyone else's live in the private repo.
      defaultSopsFile =
        if builtins.pathExists publicFile then publicFile else private.secret host;
      defaultSopsFormat = "yaml";

      # Post-quantum (ML-KEM-768 + X25519) host identity, generated on first activation by
      # the generate-age-key snippet below. Its public key is in key.pub for .sops.yaml.
      age.keyFile = keyFile;
      age.generateKey = true;
      # Explicit [ ] when off: sops-nix otherwise defaults both to the SSH host keys.
      age.sshKeyPaths = if config.customConfig.sops.legacySshKey
        then [ "/etc/ssh/ssh_host_ed25519_key" ] else [ ];
      gnupg.sshKeyPaths = [ ];
    };

    # sops-nix's own generator makes a classic X25519 key. Replace its body (keeping the
    # name, which setupSecrets / setupSecretsForUsers already depend on) with `-pq`.
    # No `exit` here: a bare exit in an activation snippet aborts all of activation.
    system.activationScripts.generate-age-key = lib.mkForce (lib.stringAfter [ ] ''
      if [[ ! -f ${keyFile} ]]; then
        echo "generating post-quantum sops age key..."
        install -d -m 0755 ${dirOf keyFile}
        (umask 077 && ${pkgs.age}/bin/age-keygen -pq -o ${keyFile}.new 2>/dev/null) \
          && chmod 0400 ${keyFile}.new && mv ${keyFile}.new ${keyFile}
      fi
      chmod 0755 ${dirOf keyFile}   # key.txt itself is 0400 root; key.pub is meant to be read
      if [[ -f ${keyFile} && ! -s ${dirOf keyFile}/key.pub ]]; then
        ${pkgs.age}/bin/age-keygen -y ${keyFile} > ${dirOf keyFile}/key.pub \
          && chmod 0444 ${dirOf keyFile}/key.pub
      fi
    '');

    # Tools for managing sops secrets and age keys
    environment.systemPackages = with pkgs; [
      sops
      age
      ssh-to-age
    ];
  };
}
