# Self-host the phone's apps, phase 1 (Radicale, Memos, linkding) on mini-server

**Run on: mini-server.** If this session isn't on mini-server, stop and say so.

Read [docs/self-hosted-apps.md](../../self-hosted-apps.md) first. It holds the choices
(which services, why mini-server, how the GrapheneOS phone reaches them) and what "done" means.

Scope is **phase 1 only**: Radicale, Memos, linkding. Immich is phase 2, a separate session
after the atl-mini-pc space check in that doc.

Steps:
1. `wt`, then `wt new feat/self-hosted-phone-apps`.
2. One module per service in `modules/nixos/homelab/` (follow `vaultwarden.nix`'s shape),
   imported from `homelab/default.nix`. Each one also gets:
   - a vhost in `reverse-proxy-mini.nix`
   - a record in `common/lan-records.nix`
   - its data dir in the `gameBackup` restic paths
   - a landing-page card
   - a bookmark
3. Put secrets (linkding superuser, Radicale htpasswd) in sops, never the Nix store. Ask before
   reading or creating any secret.
4. Eval-check all hosts, chown, `rebuild` on mini-server.
5. Verify from the server (curl each vhost over HTTPS), then have lando verify **from the phone
   over the `at-home`/`remote` tunnel**. Use the "How the phone reaches them" section of the
   doc for the CA install and per-app settings.
6. Check that a restic snapshot includes the new dirs.
7. Commit, rebase on `main`, then PR. Merge once lando confirms the phone side works.
8. Walk lando through the Google → self-hosted migration table in the doc. Do it one service
   at a time, with the phone still keeping Google until each new one is proven.
9. Delete this runbook file in the PR. If phase 2 is still to do, add a
   `03-self-host-immich.md` runbook.
