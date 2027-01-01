# Private location sharing (lando's GrapheneOS ↔ em's iPhone)

lando and em can see each other's location with no company in the middle. Everything
goes to mini-server over WireGuard. Apple and Google only take the GPS fix on the phone.
Module: `modules/nixos/homelab/location-sharing.nix`
(`customConfig.homelab.locationSharing`, on in `hosts/mini-server/homelab.nix`).

```
lando (GOS): OwnTracks, MQTT mode ──WG──▶ Mosquitto :1883 (mini-server) ──▶ HA owntracks
                                  ◀── "reportLocation" command ────────────── HA script
em (iPhone): Home Assistant app ──WG──▶ HA :8123 (mobile_app) ──▶ person.em
HA automation: person.em moves → republished on owntracks/em/iphone → a friend on lando's map
```

## What it does, and what it can't do

- **lando → em, on demand.** lando's phone reports only on significant moves. When em taps
  **"Where's lando?"** on her HA dashboard, `script.locate_lando` sends OwnTracks'
  `reportLocation` command, and his phone answers within seconds. It also sends an ntfy push
  to lando: "em checked your location". The push holds no location, and he doesn't have to
  approve anything.
- **em → lando, periodic.** Her HA app reports on significant moves and zone changes. lando
  sees her as a friend in OwnTracks, or on the map at `homeassistant.lan`.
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
  - `lando` (`mosquitto-owntracks-owner`): reads `owntracks/#` and writes only `owntracks/lando/#`.
  - `homeassistant` (`mosquitto-homeassistant`): reads and writes `owntracks/#`.
- **HA** listens to `owntracks/#` (HA's parser needs the `#` right where the username goes). em's republished position
  therefore also becomes `device_tracker.em_iphone`. That entity is disabled, and it is not one of `person.em`'s trackers.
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
   signed in). The automation expects the entity id `person.em`.
4. On em's dashboard, add a button card: name "Where's lando?", tap action *perform action*
   `script.locate_lando`. Next to it, add a map card showing `person.lando`.

Done 2026-12-31. em's dashboard is `/em-home` (the button, a map of both of you, and the
lamps). Her user is `em`, in the *Users* group. All of it was done through HA's API with a
temporary token, so steps 1–4 only need repeating on a fresh HA.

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
