# ~/nixos-config/hosts/gaming-pc/profiles.nix
{ config, pkgs, lib, private, ... }:

{
  customConfig.profiles = {
    gaming.enable = true;
    # Quest 2 over USB via WiVRn (DCS World first). See docs/vr.md.
    vr.enable = true;
    # QEMU/KVM + virt-manager for a Windows 11 VM (UEFI + TPM). modules/nixos/profiles/virtualization.nix.
    virtualization.enable = true;
    development = {
      fpga-ice40.enable = true;
      kernel.enable = true;
      embedded-linux.enable = true;
      gbdk.enable = true;
      cpp-practice.enable = true;
      emulation.enable = true;
      # REA + Ghidra + the `re` launcher and ~/reverse-engineering workspace.
      reverse-engineering.enable = true;
      # Godot/LÖVE/pygame + the gamedev skills, the `gd` launcher and ~/gamedev.
      gamedev = {
        enable = true;
        # Shared with Blaney (`vibe`); he commits to main on both. prin-rpg is on our Forgejo
        # (docs/forgejo.md), sub-of-seas on GitHub.
        forgejo.tokenFile = config.sops.secrets.forgejo-token.path;
        sharedProjects.prin-rpg = {
          repo = "lando/prin-rpg"; forge = "forgejo"; blaneyCommitsToMain = true;
          title = "prin-rpg (the Principia campus game)";
        };
        sharedProjects.sub-of-seas = {
          repo = "landonreekstin/sub-of-seas"; blaneyCommitsToMain = true;
          title = "sub-of-seas (the co-op WWII submarine game)";
        };
      };
      # Not used on this host. flake.nix builds every devShell from THIS host's
      # evaluated config (referenceHostConfig), so a shell left disabled here does not
      # exist as a flake output at all — and blaney-pc's project .envrc files point at
      # `~/nixos-config#vibe-python`. These two modules declare the shell and nothing
      # else, so enabling them adds nothing to gaming-pc's system closure.
      vibe-python.enable = true;
      vibe-web.enable = true;
    };
  };

  # This host's Forgejo access token, for the `homelab` git credential helper
  # (gamedev.forgejo.tokenFile above, docs/forgejo.md).
  sops.secrets.forgejo-token = {
    sopsFile = private.secret "gaming-pc";
    owner = config.customConfig.user.name;
  };
}
