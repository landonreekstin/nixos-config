<!-- ~/nixos-config/docs/signal-calendar.md -->
> **Read this when**: working on Signal → calendar proposals (`signal-calendar` on
> mini-server), or on Radicale's service accounts.

# Signal → calendar (`signal-calendar`)

When a 1:1 Signal chat settles on a plan ("climbing Sat at 7?" / "yes!"), a message
appears in lando's **Note to Self**:

> 📅 Climbing with Sam: Sat 02 Jan, 19:00–21:00 @ Movement
> From Sam: "climb saturday 7pm at movement?"
> React 👍 to add it to your calendar, 👎 to skip.

👍 adds the event to his **Radicale** calendar (`https://cal.lan/lando/personal/`). 👎, or
no reaction within 48 h, means nothing happens. Google Calendar is never involved.

| Part | Where |
|---|---|
| Service source + tests | its own repo, `landonreekstin/signal-calendar` (packaged in `pkgs/signal-calendar`) |
| NixOS module | `modules/nixos/homelab/signal-calendar.nix` → `customConfig.homelab.signalCalendar` |
| Calendar server | `modules/nixos/homelab/radicale.nix` → `customConfig.homelab.radicale` |
| Secrets | private `mini-server.yaml`: `signal-calendar-env` (`SIGNAL_ACCOUNT` only), `signal-calendar-caldav-basic` (read by nginx only), `radicale-htpasswd`, `radicale-lando-password` |

## Why it isn't a Hermes skill

Messages from other people are untrusted text. Hermes ([hermes.md](hermes.md)) has a
terminal and Gmail, so routing strangers' messages through it is the prompt-injection path.
This service is the opposite of an agent:

- **The model has no tools.** It gets the chat as data and must answer with a JSON schema.
  Code drops anything that doesn't validate: the time must be in the next year, titles are
  capped at 80 characters, and URLs and control characters are stripped. Chats with no
  time words never reach the model.
- **Only two outputs exist, both fixed in code.** It can send a Signal message to lando's own
  Note to Self, never to anyone else. After a 👍 it can make one CalDAV `PUT` with
  `If-None-Match: *`, which never overwrites and never deletes.
- **A gate enforces it outside the code.** Radicale has no create-only permission: its `w`
  includes DELETE (measured). So the service holds **no Radicale password**. A
  localhost-only nginx listener (`127.0.0.1:5233`, `signalCalendar.gatePort`) holds it and
  forwards only a `PUT` with `If-None-Match: *` of `lando/personal/signal-cal-*.ics`.
  Measured: DELETE, GET, PROPFIND, a PUT without the header, other names, other calendars and
  `../` all get 403. Radicale's own port answers 401 without the credential. Behind the gate,
  Radicale's rights also limit the `signal-calendar` account to `lando/personal`
  (`radicale.serviceWriters`).
- **The systemd unit is a sandbox:** `DynamicUser`, no capabilities, read-only system, no
  `/home`, and `systemd-analyze security` exposure 1.0. `IPAddressAllow` is only localhost
  (signal-cli, the gate) and gaming-pc's Ollama. Measured from the same sandbox: Ollama 200,
  the internet times out.
- **It keeps little.** Chat text is held 48 h in `/var/lib/private/signal-calendar` and
  then deleted, and that directory is not backed up. Logs never contain message text.

Approval is a **reaction**, not a typed reply, because Hermes treats Note to Self *text* as
a command.

## How it reads Signal

It subscribes to the same `signal-cli` daemon as Hermes (`127.0.0.1:8686`, SSE
`/api/v1/events`) and sends with JSON-RPC `send` + `noteToSelf`. It reads only:

- incoming 1:1 text
- lando's own sent 1:1 text (sync messages), so his "yes" counts
- his reactions in Note to Self

Groups, stories, receipts and attachments are dropped.

A conversation is evaluated **10 min after its last message**. If gaming-pc (the LLM) is off,
the chat stays queued and is retried every 15 min. Each plan is proposed at most once
(dedupe: same chat, start within 2 h).

## Operating it

```bash
systemctl status signal-calendar          # on mini-server
journalctl -u signal-calendar -f          # proposals/approvals, never message text
systemctl stop signal-calendar            # pause it; nothing is lost but queued chats
```

Turning it off for good: `signalCalendar.enable = false` in `hosts/mini-server/homelab.nix`.

## First-time setup (after the first deploy)

1. **Create the calendar** that events go into, with the fixed id `personal`. Do it as lando:
   the service account cannot create collections. Already done on mini-server (2026-12-21);
   only needed again on a fresh Radicale.
   ```bash
   P=$(sops -d --extract '["radicale-lando-password"]' ~/nixos-private/secrets/mini-server.yaml)
   curl -u "lando:$P" -X MKCALENDAR https://cal.lan/lando/personal/ \
     -H 'Content-Type: application/xml' --data \
     '<C:mkcalendar xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:set><D:prop><D:displayname>Personal</D:displayname></D:prop></D:set></C:mkcalendar>'
   ```
2. **Phone:** DAVx⁵ → add account → `https://cal.lan/`, user `lando` and that password →
   sync the "Personal" calendar into Fossify Calendar ([self-hosted-apps.md](self-hosted-apps.md)).
3. **Test:** have a friend message a plan (or send one yourself in a 1:1). After about
   10 min, react 👍 to the proposal and check it shows in Fossify Calendar.
