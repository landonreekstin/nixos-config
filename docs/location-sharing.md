# Private location sharing (lando's GrapheneOS ↔ em's iPhone)

lando and em can see each other's location with no company in the middle. Everything
goes to mini-server over WireGuard. Apple and Google only take the GPS fix on the phone.
Module: `modules/nixos/homelab/location-sharing.nix`
(`customConfig.homelab.locationSharing`, on in `hosts/mini-server/homelab.nix`).

```
lando (GOS): OwnTracks, MQTT mode ──WG──▶ Mosquitto :1883 (mini-server) ──▶ HA owntracks
                                  ◀── "reportLocation" command ────────────── HA script
em (iPhone): Home Assistant app ──WG──▶ HA :8123 (mobile_app) ──▶ person.em
```

## What it does, and what it can't do

- **lando → em, on demand.** lando's phone reports only on significant moves. When em taps
  **"Where's lando?"** on her HA dashboard, `script.locate_lando` fires an event, and an automation sends OwnTracks'
  `reportLocation` command, and his phone answers within seconds. It also sends an ntfy push
  to lando: "em checked your location". The push holds no location, and he doesn't have to
  approve anything.
- **em sees how it went.** A status card under the button reads "Asking lando's phone…", then
  "Found lando" once his phone has actually replied, or "lando's phone didn't answer" after
  45 s, with how old the map position is. The script waits for the OwnTracks reply (`t: r`)
  and records the outcome in `input_text.locate_lando_status` (`idle` / `asking` / `ok` / `late` /
  `no_answer`). The card is a Markdown card on `/em-home` (HA storage, not Nix).
- **Phone offline (VPN off, no signal):** the ntfy alert still arrives. It goes first, over
  the internet from mini-server to ntfy.sh, with no dependence on the phone's tunnel. The
  request is published with MQTT **QoS 1**, and OwnTracks keeps a persistent session, so
  Mosquitto holds it and delivers it when the phone reconnects. The map then catches up by
  itself, and an automation switches em's card from "didn't answer" to "Found lando: his
  phone was offline and answered when it came back" (status `late`).
- **Automations ask too, silently.** `script.lando_home_check` sends the same command when a lamp
  automation needs to know if lando is home. No ntfy alert, and em's card doesn't change.
- **em → lando, periodic.** Her HA app reports on significant moves and zone changes. Her
  location stays in HA only: lando sees it on HA's map (the app, or `homeassistant.lan`), not in
  OwnTracks.
- **Her location can't be requested on demand.** iOS only lets a server wake an app through
  Apple's push service (APNs). HA would reach APNs through its push relay, which is a third
  party. So her side stays periodic.
- **Battery:** low on both phones. OwnTracks in *Significant* mode uses coarse location plus
  one idle MQTT connection. The iOS HA app uses significant-change and region monitoring,
  iOS's cheapest modes. Don't use OwnTracks *Move* mode all the time: that is the mode that
  drains the battery.
- **History:** HA's recorder keeps position history on mini-server, like any other state.
  Nothing leaves the homelab except the ntfy alert text.

## Server side

- **Mosquitto** listens on 1883. The host firewall admits only lando's phone peer
  (`owner.allowFrom`, default `10.10.0.3`); HA connects over loopback. It has two accounts,
  both with passwords in sops (`secrets/mini-server.yaml` in nixos-private):
  - `lando` (`mosquitto-owntracks-owner`): reads and writes only `owntracks/lando/#`.
  - `homeassistant` (`mosquitto-homeassistant`): reads and writes `owntracks/#`.
- **HA** listens to `owntracks/#` (its parser needs the `#` exactly where the username goes).
- **ntfy topic** `location-ntfy-topic` (sops, readable by hass only). It is separate from the
  security-alert topic.
- **em's access:** her restricted peer (see the private networking doc) is `rdr-to`'d from
  `192.168.1.76:8123` to mini-server's HA on optiplex-fw. That is a per-peer pf exception, like
  the audiobooks ones.

### One-time HA UI steps

Config flows can't be set from YAML:

1. Settings → Devices & services → Add **MQTT**: broker `127.0.0.1`, port `1883`, user
   `homeassistant`, password from `sops -d --extract '["mosquitto-homeassistant"]'
   secrets/mini-server.yaml`.
2. Add **OwnTracks**. HA shows a webhook URL: ignore it, we use MQTT.
3. Settings → People: create em as a **user** (not admin), and persons `lando` (tracker
   `device_tracker.lando_phone` from OwnTracks) and `em` (her iPhone, once her app is
   signed in).
4. On em's dashboard, add a button card: name "Where's lando?", tap action *perform action*
   `script.locate_lando`. Next to it, add a map card showing `person.lando`.

Done 2026-12-31. em's dashboard is `/em-home` (the button, a map of both of you, and the
lamps). Her user is `em`, in the *Users* group. All of it was done through HA's API with a
token, so steps 1–4 only need repeating on a fresh HA. Claude can redo them with `ha-api` /
`ha-ws` (docs/home-assistant.md).

## Phone setup

**lando, OwnTracks (F-Droid), Owner profile:**
- Preferences → Connection: mode **MQTT**, host `192.168.100.103`, port `1883`, TLS **off**
  (WireGuard already encrypts the hop), username `lando`, password from `sops -d --extract
  '["mosquitto-owntracks-owner"]' secrets/mini-server.yaml`, device ID `phone`, tracker ID `L`.
- Preferences → Advanced: **Remote commands on**. Monitoring mode: **Significant**.
- Android → Apps → OwnTracks → Battery: **Unrestricted**. Location: **Allow all the time**, precise.
- Subscribe to the `location-ntfy-topic` value in the ntfy app, so the "checked" alerts arrive.

**em, iPhone:**
- WireGuard app, with her existing peer: **On-Demand** on for Wi-Fi and cellular, so the
  tunnel is always there when the HA app wants to report.
- Home Assistant app: server `http://192.168.1.76:8123`, and sign in with her HA user.
- Location: **Always**, with Precise on. Background App Refresh: on.
- Notifications are optional. If she allows them, they go through HA's push relay. Location
  reporting doesn't need them.

## Troubleshooting

- `journalctl -u mosquitto -f`: look for lando's client connecting when OwnTracks starts.
- `mosquitto_sub -h 127.0.0.1 -u homeassistant -P <pw> -t 'owntracks/#' -v` shows every
  position and command going by.
- The script works, but no fresh fix arrives: check that OwnTracks' remote commands are on,
  its battery setting is still Unrestricted, and the phone's tunnel is up.
- em never updates: check her tunnel is up and the app's location permission is still
  *Always*. iOS drops it to *While Using* after warning her once.
