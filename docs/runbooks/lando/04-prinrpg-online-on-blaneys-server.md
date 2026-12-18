# Proposal from Blaney: run the PrinRPG online server on his own server

*Left by insideabush's Claude session on blaney-pc (2026-12-18). This needs a **decision from lando**:
show it to him, get his answer and his security ideas, and record them (see "When he has answered").*

## What Blaney is asking

Blaney now rents his own internet server (a small Ubuntu VPS; his session has the details). It already hosts his website and R62D in the browser, both behind a key that he sends to
people himself (two keys: lando's key shows every game; his friends' key shows PrinRPG as a locked "coming
soon" tab, so its name isn't spoiled).

He would like **PrinRPG's online server** (`scripts/rendered/game_server.gd`, today on mini-server at
192.168.1.76:24565, reachable only over the homelab VPN) to also run on his server, so that friends can play
online from anywhere without the VPN:

- The game's dedicated server runs on his VPS (headless Linux export), on its own port.
- Release builds point at it (`online.gd`: the `server=` in each player's `prin-rpg.cfg`, written by
  `tools/server_admin.py add`, and `DOWNLOAD`, today the NAS public folder over the VPN).
- The Windows download goes on his website behind the key, like R62D's.

He did **not** propose playing PrinRPG in the browser: it uses `ENetMultiplayerPeer` (browsers can't do ENet,
so the networking would need rewriting to WebSocket/WebRTC) and it's a large 3D game.

It's lando's game and repo, so nothing happens without his OK.

## Security measures Blaney's session proposes

Already on the server: SSH by key only (passwords off), fail2ban, ufw firewall (only 22, 80, 443, and 8443
for R62D), HTTPS by Caddy, unattended security updates.

For PrinRPG on top of that:
1. **Accounts only.** Only release builds with a `prin-rpg.cfg` account + token (made with
   `tools/server_admin.py add`) can play, as today. `debug_ok` stays false. lando decides who gets accounts.
2. **One port.** ufw opens just the game's port (24565/udp). The dev server (24566) stays on lando's
   gaming-pc and is not moved.
3. **Sandboxed service.** Runs as its own `prin-rpg` user under systemd: `NoNewPrivileges`, `ProtectSystem=strict`,
   `ProtectHome`, `PrivateTmp`, writes only to `/var/lib/prin-rpg`, `MemoryMax` (the VPS has 2 GB and also runs
   R62D), `Restart=always`.
4. **A safety read-through first.** Before it opens, the server code gets the same check R62D got
   (2026-12-18): message size limits, a cap on
   connections per address, the report upload limits (`SHOT_MAX`, `TEXT_MAX`) held, nothing that lets a player
   shut the server down. Fixes would go to lando as changes to review, never pushed to his repo by Blaney.
5. **Nothing points home.** The VPS has no VPN or other link into the homelab; release builds stop naming
   192.168.1.76 / the NAS.
6. **Downloads behind the key.** The Windows zip is served only to people with the website key (lando's key
   until he wants friends to have it).
7. **Backups.** The accounts and saves (`/var/lib/prin-rpg`) are copied off the server regularly.
8. **Updates only on lando's releases.** The server build is replaced only when lando cuts a release.

## Questions for lando

1. **Is he OK with this?** (Yes / not yet / no.)
2. **Any more security measures he would propose?** Or any of the above he'd change?
3. If yes: does the mini-server copy keep running too, or does Blaney's server replace it? And who makes the
   release-build changes (`online.gd`, the cfg's `server=`): lando, or Blaney's session through a change lando
   reviews?

## When he has answered

- Reply on the PR that added this file (or tell Blaney), with his answers.
- If it's a yes, write `docs/runbooks/blaney/<NN>-prinrpg-online-server.md` for Blaney's session with what lando
  allowed and his extra security measures, via a normal PR.
- Then delete this file (that is what takes it off the `landon-todo` menu).
