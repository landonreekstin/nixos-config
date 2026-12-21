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
| A shell command it shouldn't run | `approvals.mode = "manual"`: every flagged command waits for approval |
| It wanders the filesystem | Runs as user `hermes`, `ProtectSystem=strict`, `/home` and `/root` inaccessible. It can write only `/var/lib/hermes` |
| It reacts to messages | `reactions = false`. A reaction would show on other people's phones as lando's |

**What the guards don't cover:** the agent's shell runs as `hermes`, which can read its own
secrets (the Gmail app password) and reach the internet. The email deny-list blocks the
obvious commands, not a determined script. It is a guard against mistakes and casual
injection, not against a hostile model. Don't enable YOLO mode, and keep group chats off.

**Revoke it at any time:** phone → Signal → Settings → Linked devices → remove "Hermes
(mini-server)". Revoke the Gmail app password at myaccount.google.com → App passwords.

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
6. **Calendar (later):** the `google-workspace` skill's Python deps are included
   (`extraDependencyGroups = [ "google" ]`). Its OAuth setup needs a Google Cloud OAuth client,
   then `hermes skills install google-workspace` and its `setup.py` (the skill walks you through it).
   Private calendars live on Radicale (`https://cal.lan`) instead. Plans from Signal chats
   reach it through **signal-calendar**, a separate tool-less service, not Hermes
   ([signal-calendar.md](signal-calendar.md)). It shares this signal-cli daemon.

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
