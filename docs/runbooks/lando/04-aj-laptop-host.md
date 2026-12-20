# Bring up aj-laptop (replaces stale PR #17)

**Run on:** gaming-pc, with AJ's Zephyrus G14 (GA401) on the desk. The install needs the
machine in hand.

**What's wanted:** a NixOS host for AJ's laptop: KDE only (unthemed), gaming profile, user
`aj`. PR #17 (`feat/aj-laptop`, June 2026) staged this, but it predates the per-domain host
layout (`hosts/<h>/default.nix` is an importer only; see CLAUDE.md "Host File Layout") and
the post-quantum sops move, so it is closed. Treat its branch as a reference for the
settings, not something to rebase:
`git show origin/feat/aj-laptop:hosts/aj-laptop/default.nix` (and `disko-config.nix`).

**Settings to carry over from #17:**
- `inputs.nixos-hardware.nixosModules.asus-zephyrus-ga401`, disko layout (1G EFI + ext4
  root on `/dev/nvme0n1`; check the disk name first).
- `user.name = "aj"`; KDE + SDDM; `apps.defaultSet = "kde"`; `themes.kde = "none"`.
- NVIDIA laptop PRIME (`amdgpuID = "PCI:4:0:0"`, `nvidiaID = "PCI:1:0:0"`; confirm with
  `lspci` on the machine), backlight, kbd backlight, battery; idle 15/20 min on AC, 10/15
  on battery. `asus-laptop` is the same hardware: copy its `hardware.nix` approach.
- `profiles.gaming.enable`, `services.ssh.enable`, librewolf + vesktop in HM packages.

**Do this:**

1. **Host files** in the current layout: `hosts/aj-laptop/{default,system,desktop,hardware,apps,home,networking,profiles}.nix`
   plus `disko-config.nix` and `hardware-configuration.nix`. Add it to `flake.nix`. Set
   `stateVersion` to the release it is installed with (not #17's 25.11).
2. **Not one of lando's hosts:** no `customConfig.private.checkout`, so it never needs
   `lando/nixos-private`. Its secrets live in this **public** repo, so they must be
   post-quantum only.
3. **Install** per [docs/installation.md](../../installation.md). The offline installer
   `.#installer-<host>` (blaney runbook 17 used it) works here too.
4. **Secrets after the first boot.** Activation generates `/var/lib/sops-nix/key.pub`. Add it
   to `.sops.yaml` as `&aj-laptop` with a rule for `secrets/aj-laptop\.yaml` listing
   `*aj-laptop` and lando's **PQ** admin key (`&lando` from `~/nixos-private/.sops.yaml`),
   never an X25519 key. AJ picks his password via a hidden-input helper (mkpasswd yescrypt
   → `sops set --value-stdin`, like `~/rotate-input.sh`); then set `user.sopsPassword = true`
   and rebuild.
5. **Docs:** README host table (it already lists aj-laptop as pending), CI picks the host up
   from `nixosConfigurations` by itself.
6. Verify on the machine: KDE logs in, the NVIDIA GPU is used for a game (Steam launches),
   suspend/resume, backlight keys. PR, then delete this runbook.

**Done when:** aj-laptop is installed from `main`, its `secrets/aj-laptop.yaml` is PQ-only,
and this runbook is deleted.
