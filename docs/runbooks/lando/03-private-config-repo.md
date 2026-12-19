# Finish the post-quantum sops move: blaney-pc

**Run on:** gaming-pc, after blaney-pc has auto-updated past the PR that added the private
repo (2026-12-19). Needs `ssh blaney`, `fw-ops` (grant-claude) and lando's admin keys.

**Where things stand.** The private-repo split is done: lando's hosts' secrets, the WAN IP
and the full network doc live in `lando/nixos-private` on Forgejo (see
[private-stub/README.md](../../../private-stub/README.md) and
[docs/forgejo.md](../../forgejo.md#the-private-config-repo-landonixos-private)). gaming-pc,
optiplex-nas, mini-server and asus-laptop decrypt with post-quantum identities only, and
their exposed secrets were rotated on 2026-12-19. atl-mini-pc has no secrets yet; its
bootstrap in [docs/hosts/atl-mini-pc.md](../../hosts/atl-mini-pc.md) is already PQ-only.

**blaney-pc is the one left.** Its `secrets/blaney-pc*.yaml` stay in this **public** repo,
still encrypted to X25519 keys (its SSH host key and lando's old admin key), and
`hosts/blaney-pc/system.nix` sets `customConfig.sops.legacySshKey = true` to keep them
readable. Its WireGuard key, admin password hash and Forgejo token were in public history
and are not rotated yet. Its WireGuard endpoint already comes from the `wg-endpoint` secret.

**Check first: has the Blaney repo split landed?** (PRs #333/#335, plan in
`docs/runbooks/lando/02-split-blaney-repo.md` on those branches.) Decided 2026-12-19: his
new repo will be **private**, not public as that plan said. It changes where this work
happens, not what it is:
- **Not split yet:** do the steps below here, as written.
- **Split, or splitting now:** his `secrets/blaney-pc*.yaml` (and justus-pc's) move into
  *his* repo with its own `.sops.yaml`, post-quantum only: `&blaney-pc` (its
  `/var/lib/sops-nix/key.pub`), `&justus-pc` when it has one, and lando's PQ admin key
  (`&lando` in `~/nixos-private/.sops.yaml`; insideabush has no admin key of his own, so
  lando's is the recovery path). Being private doesn't make X25519 recipients OK: the
  files would still be harvestable from any leak or fork. He needs none of the stub /
  `--override-input` machinery: his repo *is* his private input, so his hosts point
  `sops.defaultSopsFile` at their own files. The PQ key generation comes with the
  library's `modules/nixos/sops.nix`, so nothing to add there. Then steps 3–5 below
  happen in his repo, and this repo's `.sops.yaml` and `secrets/` end up empty (delete
  both).
- **Library catch (#333):** since #380 every module gets a `private` argument
  (`private.secret`, `private.values`). `lib.mkSystem` must pass one, defaulting to the
  stub (`private-stub/`, `isStub = true`) for downstream repos like his, or his hosts stop
  evaluating. And `modules/nixos/sops.nix` sets `defaultSopsFile` at normal priority
  (this repo's `secrets/<host>.yaml`, else `private.secret`): make it `lib.mkDefault` so
  his hosts can point it at their own files. Rebasing #333 onto main is where this bites.

**Do this** (in whichever repo holds his secrets):

1. **Get its PQ key.** Any activation since the PR generates it:
   `ssh blaney cat /var/lib/sops-nix/key.pub` (must start `age1pq1`).
2. **Recipients.** In this repo's `.sops.yaml`, set `&blaney-pc` to that key and `&lando` to
   lando's PQ admin key (the same `&lando` as in `~/nixos-private/.sops.yaml`). Drop the
   TRANSITION comment. `sops updatekeys -y` every `secrets/blaney-pc*.yaml`, then check
   `grep -c 'recipient: age1[^p]' secrets/*.yaml` is 0 everywhere.
3. **Rotate, writing straight into sops (no plaintext in chat):**
   - **WireGuard:** `wg genkey` into `blaney-pc.yaml`'s key; on optiplex-fw replace peer
     10.10.0.5's public key (`sG7A…`) in the live `wg0` **and** `/etc/hostname.wg0`, and the
     copy in `~/openbsd-dotfiles`. Swap the fw side only once blaney-pc runs the new key,
     or his VPN drops until it does.
   - **Admin password hash** (`blaney-pc-admin.yaml`): lando picks it via a hidden-input
     helper (mkpasswd yescrypt → `sops set --value-stdin`), like `~/rotate-input.sh`.
   - **Forgejo token** (`blaney-pc-forgejo.yaml`): new one with
     `forgejo-admin user generate-access-token --username insideabush --scopes write:repository --raw`
     piped into sops, then delete token id 3 (`blaney-pc`) via the recipe in
     [docs/forgejo.md](../../forgejo.md#revoking-a-token).
4. Delete `sops.legacySshKey = true` from `hosts/blaney-pc/system.nix`. With that gone,
   no host uses `sshKeyPaths`.
5. PR to `main` (auto-update test on blaney-pc; never merge from his machine). After it
   lands and blaney-pc has updated: `ssh blaney` confirms `/run/secrets` is populated and
   `wg show` handshakes, then swap the fw peer (step 3).

**Done when:** `.sops.yaml` has no non-PQ recipients, blaney-pc decrypts with its PQ key
alone, its three secrets are rotated, and this runbook is deleted.

**Also open, not blocking:** asus-laptop's WireGuard client (`hosts/asus-laptop/networking.nix`)
was never a firewall peer and claims 10.10.0.3, the phone's address. Its key was rotated
anyway; giving it a real peer is separate work.
