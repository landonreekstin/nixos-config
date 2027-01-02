# Self-hosted apps for the phone (GrapheneOS)

Lando's Pixel 6 moved to GrapheneOS (GOS) on 2026-11-23 and is being de-Googled. This doc
is the plan for the homelab services that replace the remaining Google apps, and how each
one is reached from the phone. The phone-side to-do list lives on gaming-pc at
`/home/lando/phone-backup/pixel6-2026-11/APP-REINSTALL.md` (not in git).

Standing preference: privacy-first. Google stays for Gmail, YouTube, Maps, Messages (RCS),
Wallet passes, and **calendars shared with other people** (sharing is the one thing a
self-hosted CalDAV server does badly). Everything private moves here.

## What gets hosted, and where

**Host: `mini-server`** for all of it. It already has what these services need, and the NAS
does not:

- `customConfig.homelab.localCA` is on, so a new `.lan` vhost gets HTTPS from the local ACME
  CA just by being added to `reverse-proxy-mini.nix` (the NAS has no local CA).
- The `gameBackup` restic job already copies `/var/lib/*` state to the NAS **and** offsite to
  atl-mini-pc. A new service is backed up by adding its data dir to that path list.
- It isn't behind the NAS's Mullvad full tunnel, which has broken DNS and routes more than once.
- 386 GB free on its SSD, an N100 (Quick Sync for Immich video), 16 GB RAM.

| Phase | Service | Replaces | NixOS module | Phone client (F-Droid unless noted) |
|---|---|---|---|---|
| 1 | **Radicale** (CalDAV + CardDAV), `https://cal.lan`, `homelab/radicale.nix`. Calendar `lando/personal` also receives approved Signal plans ([signal-calendar.md](signal-calendar.md)) | Google Calendar (private calendars), Google Tasks, Google Contacts | `services.radicale` | **DAVx⁵** → Fossify Calendar, Tasks.org, the Contacts app (all already installed) |
| 1 | **Memos** | Google Keep | `services.memos` | A Memos client (check F-Droid/Accrescent first), else the Memos web app installed as a PWA from Vanadium |
| 1 | **linkding** | browser bookmarks across devices | `services.linkding` | Web app / PWA in Vanadium; share-to-linkding from the browser |
| 2 | **Immich** | Google Photos | `services.immich` | **Immich** app (F-Droid) |

The assistant on the phone (replacing Gemini) is [voice-assistant.md](voice-assistant.md).

Location sharing with em (OwnTracks on the phone, Home Assistant on her iPhone) is its own doc:
[location-sharing.md](location-sharing.md).

Not hosting:
- **Nextcloud / Seafile**: the private Samba share through Material Files or Amaze
  already covers files. Nextcloud would be the heaviest thing on the box for little gain.
  Revisit only if file *sync* (not just access) becomes a need.
- Vaultwarden already exists on mini-server; the phone uses KeePassDX + Bitwarden for now.

### Immich waits for phase 1, and needs a backup check

The [Homelab 2.0 doc](https://claude.ai/artifact/VUotJoy2pfwCdfZToTHtB8) said personal-data
services (Immich, Paperless, Nextcloud) wait for a real RAID NAS + offsite backup. The
offsite half now exists (atl-mini-pc restic, append-only), so Immich on mini-server gives three
copies: mini-server SSD, the NAS's btrfs RAID1, and atl-mini-pc. Before enabling it:

1. Check atl-mini-pc has room for the photo library. The phone's DCIM is ~10 GB; a Google
   Takeout of Photos may be much bigger.
2. Back up only the **originals** (`library/`, `upload/`) plus a `pg_dump` of Immich's
   database. Leave out the thumbnails and transcoded video, since Immich can rebuild them.
3. Update the Homelab 2.0 doc's decision when Immich goes in.

## How the phone reaches them

**Only over WireGuard.** None of these are port-forwarded. The phone's `at-home` (endpoint
`192.168.1.189`) and `remote` tunnels carry the homelab subnets *and* homelab DNS, which is
what makes `*.lan` resolve. With the tunnel off, apps fail to sync and retry later. That's
expected, not a bug. See [networking.md](networking.md) and the hairpin note there for why
there are two tunnels.

Which GOS profile:
- **Owner** is where all of these live: DAVx⁵, Tasks.org, Fossify Calendar, Immich and the
  bookmarks PWA. Owner's tunnel is `at-home`/`remote`.
- **The 2nd user** ("root") has no always-on tunnel. If it ever needs one of these, the user
  turns on its `private-home`/`private-remote` tunnel by hand.
- **Private Spaces** run Mullvad always-on with "block without VPN", so they can't reach the
  LAN at all. Keep homelab apps out of them.

### HTTPS and the local CA

mini-server's vhosts are HTTPS with certificates from our local CA
(`modules/nixos/homelab/local-acme-ca.nix`, `ca/`). GOS doesn't trust it by default:

1. Copy the CA's root certificate (public cert only, never the key) to the phone.
2. GOS: Settings → Security & privacy → More security settings → Encryption & credentials →
   Install a certificate → **CA certificate**. Install it in **Owner** only.
3. Per app:
   - **Vanadium** (and PWAs) trust user-installed CAs.
   - **DAVx⁵** trusts them too, and can also accept a single certificate in its own prompt.
   - **Immich** app: Settings → Advanced → allow self-signed certificates, if the
     user CA isn't picked up.
   - A Memos client may ignore user CAs (most Android apps targeting API 24+ do). Use the
     PWA if it won't connect.

Alternative if a client refuses: the vhost stays HTTP-only on the WireGuard path, which is
how `homeassistant.lan` is reached today. WireGuard already encrypts the hop. Prefer HTTPS.

### Battery and background sync

- **DAVx⁵**: Settings → Apps → DAVx⁵ → Battery → **Unrestricted**. Sync interval about 1 h.
- **Immich** background backup: Unrestricted battery. Back up only on Wi-Fi, and only while charging if
  battery matters. With the tunnel off, uploads just wait.
- GOS doesn't need Google Play for any of these. None of them use FCM push.

## Migration from Google, per service

| From | How |
|---|---|
| Google Calendar (private calendars only) | calendar.google.com → Settings → Import & export → Export (.ics per calendar) → import into a new Radicale calendar. Shared calendars stay on Google; DAVx⁵ shows both accounts in Fossify Calendar |
| Google Tasks | Tasks.org: create the lists on the DAVx⁵/Radicale account, then move tasks across lists in the app. Turn off Tasks.org's Google Tasks sync afterwards |
| Google Contacts | Contacts → Export .vcf → import into the Radicale address book through DAVx⁵ (CardDAV on). Then remove Google contact sync |
| Google Keep | Google Takeout (Keep) → import into Memos. Takeout gives JSON/HTML per note; check what Memos can import, or script it through the Memos API |
| Bookmarks | Export HTML from each browser → linkding import |
| Google Photos | Takeout (Photos), then upload with `immich-go` (it understands Takeout's sidecar JSON). The phone app then backs up new photos only |

## Done looks like

- Each service has a `customConfig.homelab.<name>` module in `modules/nixos/homelab/`, declaring
  its own options (CLAUDE.md "Module Option Layout"). It is enabled in
  `hosts/mini-server/homelab.nix`, with a vhost in `reverse-proxy-mini.nix`, a record in
  `common/lan-records.nix`, and its data dir in the `gameBackup` restic paths.
- A card on the landing page (`landing-page.nix`) and a bookmark (`bookmarks.nix`).
- Verified **from the phone over the tunnel**: one calendar event, task and contact round-trip;
  a memo created on the phone shows on the web; for Immich, one photo uploads in the background.
- A restic snapshot of mini-server contains the new data dirs (check with `restic ls`).
- The phone to-do doc's "Homelab later" items are ticked.
