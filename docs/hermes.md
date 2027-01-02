# Hermes Agent: the always-on assistant

[Hermes Agent](https://hermes-agent.nousresearch.com) (Nous Research) runs on **mini-server**
as `customConfig.homelab.hermes` (`modules/nixos/homelab/hermes.nix`). You talk to it in
Signal's **Note to Self**. It reads Gmail and drafts replies, and it will handle the calendar
once that's set up. Its brain is the local LLM, never a cloud model.

## Where it runs, and why

| Piece | Host | Why there |
|---|---|---|
| Hermes gateway (`hermes-agent.service`) | mini-server | Always on. `/var/lib/*` is already restic-backed-up, and it is not behind the NAS's Mullvad tunnel |
| signal-cli (`signal-cli.service`) | mini-server | Needs to be online 24/7 or Signal messages queue up and the link goes stale |
| Main brain: Ollama + `gpt-oss:20b-64k` | gaming-pc | The only GPU. See [local-llm.md](local-llm.md) |

### The brain

Hermes calls `http://10.10.0.11:11434/v1`, which is gaming-pc's wg-nas address
(`hermes.primary`). **There is no fallback, on purpose:** when gaming-pc is off, Hermes can't
answer and replies with an error, so just ask again once it is back. That keeps everything
local. A cloud fallback was ruled out for privacy, and a CPU model on mini-server was tried and
dropped (see below).

- **Path:** mini-server → optiplex-fw → wg0 → gaming-pc. pf NATs these calls to the
  firewall's own wg address **10.10.0.1**. That keeps them inside wg-nas's existing allowed
  IPs, so gaming-pc's tunnel (and with it every other route from gaming-pc to mini-server) is
  unchanged. gaming-pc admits `10.10.0.1` to port 11434 on wg-nas only
  (`localLlm.remoteClients` in `hosts/gaming-pc/apps.nix`). It is not open on the LAN, and
  Ollama still has no internet.
- **pf on optiplex-fw** needs only the NAT. The server LAN may already pass in, and anything
  may pass out on wg0. Added 2026-12-20 (backup `/etc/pf.conf.bak-before-hermes`):
  ```
  match out on wg0 proto tcp from $mini_server to 10.10.0.11 port 11434 nat-to 10.10.0.1
  ```
  Use the literal `10.10.0.1`, not `(wg0)`. Verified: mini-server gets `/api/version`, while the
  NAS (same subnet, not NATed) and mini-server → Open WebUI (8080) time out.
- **When gaming-pc is off,** the firewall drops the packets silently, so the first answer waits
  out Hermes' connect timeout (up to 60 s) before the error comes back. While gaming-pc is gaming, a
  large model may also spill to RAM and get slow.
- **Hermes needs a 64k context.** It refuses any model served with less (the Signal reply
  is a misleading "conversation has grown too long", even after `/new`). gaming-pc's Ollama
  serves 32k by default, and its OpenAI endpoint ignores a per-request `num_ctx`. So the
  primary is a variant with 64k built in: `gpt-oss:20b-64k` (about 1.2 GB of it spills to RAM).
- **Why no CPU fallback** (tried 2026-12-20): `qwen3:4b` on mini-server's N100 generated about
  4 tok/s and thought out loud even with `think:false`, so a one-line reply took about 50 s.
  Hermes also applies its 64k floor to fallbacks, and 64k of KV cache doesn't fit in
  mini-server's free RAM next to Home Assistant and the game servers.

## Guardrails

Signal is a **linked device on lando's own account**, so signal-cli can see every chat. These
settings (all in `hermes.nix` and `hermes-env`) are what keep that safe:

| Risk | Guard |
|---|---|
| Someone messages lando and tries to give the agent orders (prompt injection) | `SIGNAL_ALLOWED_USERS` = lando's own number only. **The adapter defaults this to `*` (anyone)**, so it must be set. Groups are off (`SIGNAL_GROUP_ALLOWED_USERS` unset). Messages lando sends to other people are dropped; only Note to Self is promoted to a command |
| The agent messages someone as lando | `approvals.tools.send_message = "ask"`: it drafts, and asks in Note to Self, and nothing goes out until lando says yes. This holds even in YOLO mode |
| The agent sends email | Hard deny (`approvals.deny`) on himalaya's send/reply/forward and anything naming smtp.gmail.com. It saves drafts to Gmail; lando sends them from the phone |
| A shell command it shouldn't run | `approvals.mode = "manual"`: every flagged command waits for approval. **This still applies inside the sandbox:** Hermes skips its prompts only for an *isolated* container, and the `/workspace` bind makes ours count as one with host access (`approval/gate.py`) |
| It wanders the filesystem, or sends Signal messages behind the approval | **Terminal sandbox** (`hermes.sandbox`, `hermes-sandbox.nix`): commands run in a rootless podman container, see below |
| It changes the calendar | It can't. `hermes.calendar` gives it a local read-only copy, and Radicale only lets `hermes-calendar` read |
| It controls the house, or learns where em is | HA user `hermes` (not admin), and `HASS_ENTITY_ALLOWLIST` = the lamps, their plan scripts and the weather. `person.*` and `script.locate_*` are refused (tested 2027-01-01) |
| It reacts to messages | `reactions = false`. A reaction would show on other people's phones as lando's |
| Someone else opens the Webapp | LAN/WireGuard only, behind a password or session token, over HTTPS. nginx refuses `/api/host-terminal`, a shell as `hermes` outside the sandbox. See [Webapp, Desktop and phone](#webapp-desktop-and-phone) |

**What the guards don't cover:** inside the sandbox the agent can still read the mail app
password (himalaya needs it) and reach the internet, and the email deny-list blocks the
obvious commands, not a determined script. It is a guard against mistakes and casual
injection, not against a hostile model. Don't enable YOLO mode, and keep group chats off.

## Terminal sandbox (`hermes.sandbox`)

The terminal, file and code tools run in a **rootless podman container**
(`terminal.backend = "docker"`, with `HERMES_DOCKER_BINARY` set to podman). There is no Docker
socket, and podman runs as `hermes`, so container root is just `hermes` on the host. Measured
on mini-server 2026-12-21:

| From inside | Result |
|---|---|
| `/var/lib/hermes`, Hermes' `.env`, the signal-cli store, `/home` | not there |
| signal-cli `127.0.0.1:8686` (no password, could send as lando) | refused, as are `host.containers.internal` and the host's LAN address |
| internet (IMAP, web), gaming-pc Ollama | work |
| `/workspace` (= `/var/lib/hermes/workspace`) | read-write, persists |
| `/output` (= `.hermes/cache/documents`) | read-write: files to send lando in Signal |
| `/root/.config/himalaya`, `/calendars`, `/root/.config/khal` | read-only |
| `/root/.hermes/{images,attachments,cache/*}` | read-write. Hermes mounts its own media and cache folders itself (`agent.log`: "mounting cache dir"). They hold its working files, not secrets |

Verified through Signal 2026-12-21: "what's on my calendar this week?" ran `khal` in the
container and found the 23 Dec event. `id && ls /` answered `uid=0` and the image's own `/`,
with no `/home`.

The image is Nix-built (`dockerTools.streamLayeredImage`: bash, coreutils, curl, jq, git,
python3, himalaya, khal), with a tag taken from its hash. `ExecStartPre` loads it into
`hermes`' podman storage and removes older builds. Need another tool in it? Add it to
`hermes.sandbox.extraPackages`. Don't let the agent `apt install`.

The unit gave up two pieces of hardening for this, and podman's cgroup limits:
- `PrivateDevices` became a device allow-list with only `/dev/net/tun` added (pasta needs it).
- `ProtectKernelTunables` is off: its `/proc` overmounts make the kernel refuse the
  container's own `/proc`.
- podman runs with cgroups disabled, so its per-container limits don't apply. Instead
  `MemoryMax=4G` and `TasksMax=4096` on `hermes-agent.service` bound everything, container
  included. Why each one was needed is in the module header.

**If every command fails with `pasta … Failed to mount empty tmpfs for pivot_root`:** a
stale podman pause process from an earlier Hermes start. `systemctl restart hermes-agent`
clears it (`ExecStartPre` runs `podman system migrate`). The same goes for running podman
as `hermes` from a normal shell, including `sudo -u hermes hermes` with a terminal tool. It
joins the gateway's pause process, so use Signal for anything that runs commands.

## Calendar, read-only (`hermes.calendar`)

"What am I doing Saturday?" in Note to Self works. The pieces:
- **Sync:** `hermes-calendar-sync` (a timer, every 10 min) runs vdirsyncer with
  `read_only = true` as the Radicale account `hermes-calendar`. That account has only `r` on
  the listed calendars (`radicale.serviceReaders`). Measured: REPORT 207; PUT, DELETE,
  PROPFIND of `lando/` and other calendars all 403. It writes to `/var/lib/hermes/calendars`.
- **Reading:** the agent reads that copy with `khal` (calendars marked `readonly`). The
  `calendar` skill (`hermesHomeFiles`) tells it how.
- **Password:** Hermes never holds the Radicale password, only the sync unit does.
- **More calendars:** add their ids to `hermes.calendar.calendars`. Adding events stays
  with lando, or with signal-calendar's 👍 ([signal-calendar.md](signal-calendar.md)).

## Home (`hermes.home`)

`modules/nixos/homelab/hermes-home.nix`. HA does everything that must happen on time; Hermes
adds language and the calendar. HA's side is in [home-assistant.md](home-assistant.md#lamps).

| What | How | gaming-pc off |
|---|---|---|
| "lamps off", "movie at 8", "leave the lamps alone tonight", "wake me at 5:30 Monday" in chat | Nous' `homeassistant` plugin (`ha_*` tools) | no answer |
| Morning brief, 07:00: calendar, weather, unread mail, top TLDR stories (weekdays, arrives ~05:50; stays unread in Gmail) | cron `morning-brief` | `morning-brief-plain` sends calendar, weather and TLDR headlines unwritten |
| Wake lights for tomorrow, 21:15 | cron `wake-plan`: first event before 08:30 → 90 min earlier; a day off → off. Silent if nothing changes | usual times |
| Leaving-home nudge (rain ≥ 50% in 8 h, an event in 6 h) | HA → webhook `127.0.0.1:8644/webhooks/leaving-home` → script → Signal. **No model** | works |

- **Facts come from `hermes-home/home_context.py`**, run on the host before the model. So cron
  runs need no terminal: `platform_toolsets.cron` is `homeassistant` only. A cron job you ask
  Hermes for in chat gets the same limit.
- **The cron jobs are declared in Nix** (`jobs`). `hermes-home-jobs.service` creates or updates
  them by name. Try one now: `hermes cron run morning-brief` (as `hermes`, `HERMES_HOME` set).
- **The plugin is pinned and patched** (`hermes-home/plugin.patch`). Nix-built Hermes reports
  version 0.0.0, so the plugin's minimum version is checked at build time instead. The patch
  rejects misplaced fields (gpt-oss:20b put the color outside `data`, and the lamp came on
  wrong while it reported success) and appends our house notes to the tool description. Notes in
  a skill didn't work: the model rarely opened it. `tools.tool_search` is off for the same
  reason. Bump the pin together with the `hermes-agent` input.
- **No approval prompt** covers `ha_call_service`. The allowlist (`hermes.home.entities`) is the
  limit, so only add things that are harmless if a hostile mail got them switched.
- **Secrets:** `hermes-home-env` (`HASS_TOKEN` of HA user `hermes`, `SIGNAL_HOME_CHANNEL`,
  `HOME_WEBHOOK_SECRET`) and `hass-hermes-webhook` (the same webhook secret, for HA). The HA
  password of `hermes` was thrown away; only the token is used.

**Revoke it at any time:** phone → Signal → Settings → Linked devices → remove "Hermes
(mini-server)". Revoke the Gmail app password at myaccount.google.com → App passwords.

## From the voice assistant

"Ask Hermes to …" said to the [voice assistant](voice-assistant.md) arrives on the webhook route
`assistant` (`hermes-home.nix`), and the answer goes to Signal. A webhook run can't ask for
approval, so anything that needs one is refused there.

## Setup (once)

1. **Secrets.** In `~/nixos-private`, add key `hermes-env` to `secrets/mini-server.yaml`
   (`sops secrets/mini-server.yaml`). It's a multi-line dotenv value:
   ```
   SIGNAL_ACCOUNT=+1XXXXXXXXXX
   SIGNAL_ALLOWED_USERS=+1XXXXXXXXXX
   GMAIL_ADDRESS=you@gmail.com
   GMAIL_APP_PASSWORD=xxxxxxxxxxxxxxxx
   ```
   The Gmail app password needs 2-Step Verification on the account. **Without this key, sops
   fails mini-server's rebuild,** so add it before the branch is rebuilt there.
   Do not use `EMAIL_*` names. Those switch on Hermes' email *gateway*, which polls the whole
   inbox for commands.
2. **pf NAT rule** on optiplex-fw (above; done 2026-12-20). Check it from mini-server:
   `curl -s http://10.10.0.11:11434/api/version`.
3. **The 64k model on gaming-pc** (not in Nix, like every pulled model):
   `printf 'FROM gpt-oss:20b\nPARAMETER num_ctx 65536\n' > /tmp/Modelfile && ollama create gpt-oss:20b-64k -f /tmp/Modelfile`.
   Redo it after re-pulling `gpt-oss:20b`.
4. **Rebuild mini-server.**
5. **Link Signal:** `hermes-signal-link` on mini-server prints a QR code. Scan it from the
   phone (Settings → Linked devices → +). Then `systemctl restart hermes-agent`.
6. **Calendar:** private calendars live on Radicale (`https://cal.lan`). Hermes reads them
   (`hermes.calendar`, above) and never writes. Plans from Signal chats get there through
   **signal-calendar**, a separate tool-less service ([signal-calendar.md](signal-calendar.md))
   that shares this signal-cli daemon. Google Calendar (shared calendars only) would need the
   `google-workspace` skill and a Google Cloud OAuth client. Its Python deps are already
   included (`extraDependencyGroups = [ "google" ]`).

## Webapp, Desktop and phone (`hermes.webapp`)

Besides Signal, Hermes has its own UI: chats with streaming tool output, approvals, cron, skills
and files. The gateway serves it as the **Webapp** on `127.0.0.1:9120`, and nginx publishes it
as **https://hermes.lan** (local CA, LAN and WireGuard only, never port-forwarded). Hermes
Desktop and the phone are clients of that same listener. Every client shares one gateway,
so a chat started on the phone shows on the desktop, and approvals wait in both.

| Client | Where | Sign-in |
|---|---|---|
| Browser | anything that trusts the local CA, at `https://hermes.lan` | username + password |
| Hermes Desktop (Electron) | gaming-pc (`programs.hermesDesktop`) | session token |
| Vanadium home-screen app | the phone, tunnel on (Hermes Mobile rejects the local CA) | username + password |

### Sign-in

`webapp.public_url` is a non-loopback URL, so upstream's sign-in gate is always on. The
providers are upstream's `basic` (password) and `session-token`. No Nous account is
involved. The keys go in `hermes-env`. Generate them on mini-server:

```bash
hermes-webapp-keys          # asks for the password twice, prints 4 lines
cd ~/nixos-private && sops secrets/mini-server.yaml   # paste them into hermes-env
```

The lines are `HERMES_DASHBOARD_BASIC_AUTH_{USERNAME,PASSWORD_HASH,SECRET}` and
`HERMES_DASHBOARD_SESSION_TOKEN`. Only the scrypt hash is stored, never the password. The
secret keeps sign-ins across restarts; changing the password or secret signs everyone out.
**Without these keys the gate fails closed:** the Webapp stays off (`hermes webapp --status`
says why), and Signal is unaffected.

Basic sign-ins last 12 h. The session token doesn't expire, so treat it like a password. To
rotate it, generate new lines and redeploy.

### What a signed-in client can do

Upstream: anyone signed in **acts as lando**, with the same chats, memory and agent. The
agent's commands still run in the podman sandbox and still wait for approval. Upstream also
gives the Webapp a **host terminal** (`/api/host-terminal`): a real shell as `hermes`, outside
the sandbox and the approvals, which can read `hermes-env` and talk to signal-cli. nginx
answers it with **403** (`reverse-proxy-mini.nix`), so the terminal rail stays empty. Don't
remove that block.

### Hermes Desktop (gaming-pc)

`hermes-desktop` from the app menu. Connect it once, by hand (the connection list is the
app's own state, so it isn't in Nix): **Settings → Machines → Add connection → Remote
machine**, name `mini-server`, URL `https://hermes.lan`, authentication **Session token**,
paste `HERMES_DASHBOARD_SESSION_TOKEN`, **Test** should say "Reachable". The app also shows a
"Local" entry. This host runs no Hermes of its own, so ignore it.

If Desktop rejects the certificate even though Firefox accepts it, the cause is Electron:
it reads the NSS store (`~/.pki/nssdb`), not `/etc/ssl`. Add the local CA root there
(`certutil -d sql:$HOME/.pki/nssdb -A -t C,, -n homelab-ca -i <root.crt>`) and make that
declarative if it is needed.

### The phone: Webapp from Vanadium (Hermes Mobile doesn't work)

**Hermes Mobile cannot connect** to `hermes.lan`. Tried on 2026-12-31: "Dashboard discovery
failed: java.security.cert.CertPathValidatorException". The app trusts only public CAs, not
user-installed ones like our local CA. GrapheneOS can't add a system CA without root, and
nothing on the server side changes that. A packet capture showed the TLS handshake reach nginx
and the phone hang up after the certificate, so DNS, the VPN route and nginx are fine.

What the phone uses instead: with the `at-home`/`remote` tunnel on, open `https://hermes.lan` in
Vanadium, sign in with the username and password, then menu → **Add to Home screen**. It's the
same UI as the app, without push.

**To make the app work later:** mini-server needs a publicly trusted certificate. The way that
keeps Hermes LAN/VPN-only is a domain we own, a Let's Encrypt certificate by DNS-01 challenge
(nothing opened to the internet; only the hostname shows up in CT logs), and a NAS DNS record for
that name. Ruled out: Tailscale Serve (Android allows one VPN at a time, so it fights the
WireGuard tunnel) and Cloudflare Tunnel (puts Hermes on the public internet behind a password).

Push notifications would also need upstream's `hermes-mobile-app-connector` plugin and Nous'
push relay (previews end-to-end encrypted). They are not set up.

### Checks (on mini-server)

```bash
sudo -u hermes hermes webapp --status                 # Serving at http://127.0.0.1:9120
curl -s https://hermes.lan/api/status | jq '.auth_required, .auth_providers'
curl -s -o /dev/null -w '%{http_code}\n' https://hermes.lan/api/host-terminal   # 403
```

## Day to day

```bash
systemctl status hermes-agent signal-cli
journalctl -u hermes-agent -f
sudo -u hermes hermes            # CLI chat with the same config and memory
```

Config is managed by Nix: `hermes setup`, `hermes config set` and `hermes config edit` are
blocked on NixOS. Change `hermes.nix` and rebuild instead.

## Data and backup

Everything (memory, sessions, skills, the signal-cli store with message history) is in
`/var/lib/hermes`, which is in mini-server's restic job (NAS, and offsite once that is on).
**mini-server's disk is not encrypted** like gaming-pc's `private-local`. The signal-cli store
holds incoming Signal messages, so a stolen mini-server leaks them.
