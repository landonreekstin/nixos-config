# Split private config into a self-hosted repo, with post-quantum sops

**Run on:** gaming-pc (needs SSH to mini-server and sudo on each host for the key step).

**What's wanted:** this repo stays **public** (it matters for lando's resume), but the parts
that are better private move to a second repo hosted on our Forgejo on mini-server (the
same way prin-rpg is hosted, see [docs/forgejo.md](../../forgejo.md)). The public flake
imports it as an input. In the same session the secrets move to post-quantum encryption
and get rotated, so the work is done once. Decided 2026-12-16 during the security audit.

**Do this:**

1. **Inventory.** List what should leave the public repo: network topology and addressing
   detail (public IP, firewall rules, port forwards, the VPN peer table with people's
   names), host-specific values that identify people or places, and `secrets/*.yaml`.
   Show lando the list and agree it before moving anything.
2. **Private repo.** Create it on Forgejo, add it as a flake input
   (`git+http://192.168.1.76:3000/...` or the `.lan` name, with a token for CI and the NAS
   flake-updater). Decide how blaney-pc and CI evaluate without it: a stub input or
   `lib.mkIf (private != null)`, so the public repo still evaluates for anyone cloning it.
   That matters for the resume.
3. **Post-quantum sops.** Tested working 2026-12-16: sops 3.13 + age 1.3
   (`age-keygen -pq` gives `age1pq1…` recipients), and sops-nix already vendors
   `filippo.io/age v1.3.1`. Per host: generate a PQ identity as root at
   `/var/lib/sops-nix/key.txt` (mode 0400), switch `modules/nixos/sops.nix` from
   `age.sshKeyPaths` to `age.keyFile`, and put the `age1pq1…` recipients in `.sops.yaml`
   (lando's admin key too). Remove the old X25519/SSH recipients; while any remain, the files
   are no more quantum-safe than before. Back up each host identity somewhere offline
   (the NAS private share).
4. **Rotate.** The old ciphertext stays in public git history, so re-encrypting doesn't
   protect those values. Rotate: WireGuard private keys (gaming-pc wg-nas, blaney-pc,
   atl-mini-pc, plus the matching peers on optiplex-fw), tokens (Forgejo, game-control,
   browser dashboard), the SMB password, the Vaultwarden admin token and user password hashes.
5. Rebuild and verify each host (sops-install-secrets succeeds, services that read secrets
   come up), then remove the moved files from the public repo. Do **not** rewrite public
   history unless lando asks; rotation is what actually protects the old values.

**Done when:** the public repo evaluates cleanly without the private input, every host
decrypts with a PQ identity, `.sops.yaml` has no non-PQ age recipients, the listed secrets
are rotated, and this runbook is deleted.

**Not part of this:** the rest of the Dec 2026 security audit (firewall, server hardening,
monitoring), which runs in its own sessions.
