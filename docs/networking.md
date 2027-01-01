<!-- ~/nixos-config/docs/networking.md -->
> **Read this when**: touching the firewall, VPN peers, port forwards, DNS/`.lan`
> resolution, NAS addressing, or anything that has to cross the Main LAN ↔ server
> subnet boundary. Summary and key addresses live in `CLAUDE.md`.
>
> **This is the public copy.** The WAN IP, MAC addresses, router reservations and port
> forwards, the named peer table and the phone's private-tunnel details are only in the
> private repo's copy: `docs/networking.md` in `lando/nixos-private` on Forgejo, cloned at
> `~/nixos-private` on lando's hosts. Keep the two in step when editing.

# OpenBSD Firewall (optiplex-fw)

The only non-NixOS host in the homelab. Works perfectly and is not managed by NixOS — it just needs to be understood when NixOS service changes also require firewall/VPN changes (new port forward, new WireGuard peer, etc.).

**Config files**: tracked in the private `github.com:landonreekstin/openbsd-dotfiles` repo, cloned at `~/openbsd-dotfiles/` on optiplex-fw. The live files on the box are always the source of truth.

## Network Topology

```
Internet
    │
    ▼
Spectrum Router (SAX2V1S)
WAN: <wan-ip>  /  LAN: 192.168.1.1
    │
    ├── 192.168.1.x  (Main LAN)
    │   ├── gaming-pc       192.168.1.101  (DHCP reservation; `ssh gaming-pc` from any lando host)
    │   └── optiplex-fw     192.168.1.189
    │         └─ re0 alias  192.168.1.76  (legacy NAS IP; rdr'd to 192.168.100.76)
    │
    ▼
┌──────────────────────────────────────────┐
│  OpenBSD Firewall (optiplex-fw)          │
│  Hardware: Dell Optiplex 3040 MT         │
│  OS: OpenBSD 7.9                         │
│  ext_if re0: 192.168.1.189 (Main LAN)   │
│           +  192.168.1.76/32 alias       │
│  int_if em0: 192.168.100.1 (Server LAN) │
└──────────────────────────────────────────┘
    │
    ├── 192.168.100.x  (Server LAN)
    │   ├── optiplex-nas    192.168.100.76
    │   └── mini-server     192.168.100.103
```

**optiplex-nas is behind the firewall** (moved off the Main LAN 2026-07-15). Its old
address `192.168.1.76` lives on as a `/32` alias on the firewall's `re0`, with pf
`rdr-to` rules forwarding the exposed services to `192.168.100.76` so LAN/VPN clients
that still know the NAS as `.76` keep working with no client changes. See
[NAS-behind-firewall specifics](#nas-behind-firewall-specifics) below.

## SSH Access

```bash
ssh lando@192.168.1.189   # direct
ssh fw                     # via ~/.ssh/config alias on gaming-pc
```

## Key PF Commands

```bash
doas pfctl -f /etc/pf.conf   # reload rules after editing
doas pfctl -sr                # show active rules
doas pfctl -ss                # show state table
doas pfctl -si                # statistics
```

## Adding a Port Forward

1. **Router**: add forward in mySpectrum app → 192.168.1.189
2. **optiplex-fw** `/etc/pf.conf`: add rdr-to rule, then `doas pfctl -f /etc/pf.conf`
3. Commit change to openbsd-dotfiles repo
4. Add the port to the port-forward table in the private copy of this doc

## Spectrum router settings (rebuild checklist)

The full list to re-enter after a factory reset (DHCP reservations with MACs, and every
port forward with its on/off state) is in the private copy of this doc. In short: the fw
gets a DHCP reservation for `192.168.1.189`, gaming-pc one for `192.168.1.101`, and every
forward points at `192.168.1.189` (pf then rdr's game ports to mini-server). Keep a
forward off while nothing listens behind it.

**The WAN IP survives a reset, but not right away.** After the 2026-11-07 reset the router
briefly reported a different public IP and returned to the usual one within hours. Don't
change any endpoint until the new IP has held for a day (`curl -4 ifconfig.me` from
gaming-pc), and test a forward from outside first: from the NAS, whose traffic leaves
through Mullvad, run `echo x > /dev/udp/<wan-ip>/51822` while
`doas tcpdump -n -i re0 udp port 51822` runs on the fw.

`192.168.1.76` is a second, static address on the fw's MAC and cannot be reserved. Keep
it out of the DHCP pool if the router allows, otherwise watch for an IP conflict.

Never forward 22: pf passes SSH to the fw from any source.

The Spectrum app only port-forwards to a device with a DHCP reservation, and only reserves
devices that got their address from it by DHCP. The fw is static, so to reserve it, run
`doas ifconfig re0 inet autoconf` (dhcpleased asks for the fw's current .189, so nothing
moves), reserve it in the app, then `doas ifconfig re0 inet -autoconf` **and** re-apply the
boot config with `doas sh /etc/netstart re0` from a detached shell, since dropping the lease
can drop .189. **Not `-inet autoconf`**: `-inet` deletes every IPv4 address on re0,
including the `.76` alias.

**If the WAN IP changes**, replace the old IP everywhere: `wanIp`/`wgEndpoint` in the
private repo's `values.nix` (client endpoints, gaming-pc's hairpin route), the
`wg-endpoint` secret in `secrets/blaney-pc.yaml` and `secrets/atl-mini-pc.yaml`, and in openbsd-dotfiles (the two hairpin rdr rules
in `pf.conf`, `add-vpn-client.sh`, `wireguard-clients/`), the `*-client.conf` copies on
the NAS's `/mnt/storage/`, and every peer's phone/PC config by hand.

## WireGuard VPN

- **Listen port**: 51822 (UDP) — forwarded directly by the Spectrum router to 192.168.1.189
- **VPN subnet**: 10.10.0.0/24 — server is 10.10.0.1
- **Server public key**: `Z1ZtZiXE59cBZvmjkvcWr5nlEtmHVJJ16P0pb4QtFiY=`
- **Server private key**: `/etc/wireguard/server_private.key` — NOT tracked in any repo
- **Interface config**: `/etc/hostname.wg0`

### Peers

| Name | VPN IP | Access | Notes |
|------|--------|--------|-------|
| Lando (gaming-pc) | 10.10.0.2 | Full | |
| Lando (Android) | 10.10.0.3 | Full, minus private | Everyday tunnel, full (0.0.0.0/0). pf blocks it from the NAS private share (4445) and ComfyUI (8188/8189); those go through 10.10.0.18. See [lando's phone: two tunnels](#landos-phone-two-tunnels). |
| *(friends)* | 10.10.0.4, .6–.8, .10, .12–.16 | Restricted | NAS only (192.168.1.76). Names per address are in the private copy. |
| Blaney | 10.10.0.5 | Restricted | NAS only. Re-keyed 2026-08-02 (`52c397b`); client is the declarative NM profile in `hosts/blaney-pc/networking.nix`, key in `secrets/blaney-pc.yaml`. Inbound exception: pf passes tcp/22 from 10.10.0.2/10.10.0.11 to it (lando's `ssh blaney`, see [hosts/blaney-pc.md](hosts/blaney-pc.md#lando-over-ssh)). Also tcp/6262 from the same two (lando joining an R62D game hosted on blaney-pc at `http://10.10.0.5:6262`); games everyone joins are hosted on gaming-pc, see [R62D](#r62d-port-6262). |
| Lando (gaming-pc wg-nas) | 10.10.0.11 | NAS Samba only | Dedicated LAN tunnel for encrypted SMB; allowed-ips 192.168.100.76/32. See `nasViaLanWg` in `hosts/gaming-pc/vars.nix`. |
| Blaney (mobile) | 10.10.0.17 | Restricted | NAS only. Same access as Blaney; none of blaney-pc's inbound SSH/R62D exceptions. |
| Lando (Android, private) | 10.10.0.18 | Private only | Private split tunnel. See [lando's phone: two tunnels](#landos-phone-two-tunnels). |
| atl-mini-pc | 10.10.0.19 | Restricted | Added 2026-11-19. Always-on split tunnel (AllowedIPs 10.10.0.2/32, 10.10.0.11/32) from `hosts/atl-mini-pc/networking.nix`. Inbound exception: pf passes tcp/22 from 10.10.0.2/10.10.0.11 to it, like blaney-pc. See [hosts/atl-mini-pc.md](hosts/atl-mini-pc.md). |
| Lando (asus-laptop) | 10.10.0.20 | Full | Added 2026-12-19. Full tunnel (`0.0.0.0/0, ::/0`) with a preshared key (`/etc/wireguard/psk-asus-laptop`); in `<git_peers>`. Off by default, for use away from home (`hosts/asus-laptop/networking.nix`). |

Restricted peers can reach (all via the legacy 192.168.1.76 alias, rdr'd to the NAS at 192.168.100.76, except The Batman and R62D, which go to gaming-pc): the public file drop (port 80, which pf rdrs to the NAS's **public-only listener on 8081**, never nginx :80, see [nas-public-share.md](runbooks/nas-public-share.md) step 4), The Batman netplay (7845, see below) and R62D (6262, see below) on gaming-pc, Jellyfin (8096), Jellyseerr (5055), article2pod/reader (8100) on the NAS, and game-control dashboard (8080) + Vaultwarden (8222) + browser-puck (8787, see below) on mini-server. Blaney's two peers (.5, .17) can also reach Forgejo (3000) on mini-server, see [Forgejo](#forgejo-port-3000). One restricted peer can also reach Audiobookshelf (13378), AudioBookRequest (8790) and Home Assistant (8123), see [Per-peer exceptions](#per-peer-exceptions-audiobooks-and-home-assistant). Transmission is no longer exposed to restricted peers. All other traffic blocked via `<restricted_peers>` PF table.

## NAS-behind-firewall specifics

optiplex-nas is on the server subnet at **192.168.100.76**. Its NixOS static IP is set
in `hosts/optiplex-nas/networking.nix` (`192.168.100.76` / gw `192.168.100.1`).

**Legacy `192.168.1.76` alias + rdr** (in `/etc/pf.conf` on optiplex-fw): the firewall
holds `192.168.1.76/32` as an alias on `re0` and redirects to the NAS:
- **From the Main LAN (`re0`)**: TCP `80` (nginx reverse proxy — serves all the
  `*.lan` domains by Host header), `8096` (Jellyfin), `5055` (Jellyseerr), `5000`
  (nix binary cache), and `53` (DNS, tcp+udp) → `192.168.100.76`.
- **From WireGuard (`wg0`)**: full peers get the same `53` (DNS) and `80` (reverse
  proxy → `*.lan`) as the LAN, plus `445`/`139` (Samba), `9091` (Transmission), and the
  service ports; `8100` (article2pod) is redirected for all peers. Restricted peers are
  then filtered by the `<restricted_peers>` allow-list (they use `1.1.1.1` for DNS and
  reach services by direct IP, so they don't need 53/80).
- **SSH to the NAS is NOT forwarded on `.76`** — port 22 to `192.168.1.76` hits the
  firewall itself. Reach the NAS via jump host: `ssh -J lando@192.168.1.189 lando@192.168.100.76`
  (or over the wg-nas tunnel from gaming-pc).

**VPN peer addressing (which NAS address a client should use)** — the legacy `.76`
redirect only helps a peer if that peer's WireGuard **`AllowedIPs`** actually routes
`192.168.1.76` into the tunnel:
- **Restricted peers** (friends, Blaney, …) are generated with `AllowedIPs = 192.168.1.76/32`
  (see `add-vpn-client.sh`), so they route only `.76` and reach NAS services via the
  legacy alias + rdr. Correct address for them: **`192.168.1.76`**.
- **Full peers** whose tunnel routes the **server subnet** (`192.168.100.0/24`) but *not*
  the old Main LAN (`192.168.1.0/24`) — e.g. Lando's phone — must use the NAS's real
  address **`192.168.100.76`** (the `.76` alias won't route for them). To make the legacy
  `.76` work for such a peer instead, add `192.168.1.0/24` to that peer's client-side
  `AllowedIPs`. gaming-pc sidesteps this entirely via the dedicated `wg-nas` tunnel.

**DNS**: the NAS runs Unbound (`homelab.dns.enable`) as the LAN resolver — a split-horizon
setup that serves the `.lan` zone locally and forwards everything else to Cloudflare/Quad9
over DoT. The `.76`→NAS port-53 rdr routes queries aimed at the legacy IP to it.

**The Spectrum router does NOT hand out `192.168.1.76` as the DHCP DNS server** — it points
DHCP clients at itself (`192.168.1.1`), which knows nothing about `.lan`. NixOS hosts resolve
`.lan` only because their resolver is hardcoded to `192.168.1.76` in config (`localDns.server`
/ `networking.nameservers`); `mini-server` (server subnet) points directly at `192.168.100.76`.
Plain DHCP devices (phones, guests, IoT) therefore **cannot resolve `.lan` out of the box**.
The fix used is **per-device static DNS = `192.168.1.76` with NO public secondary** (a public
DNS2 like `8.8.8.8` poisons `.lan`, since clients race the two resolvers and accept the public
NXDOMAIN). A LAN-wide fix (router DHCP → `.76`) was rejected: it makes the NAS a single point
of failure for all internet DNS and routes every device's lookups through the NAS's Mullvad
full-tunnel exit.

**Mullvad return-route gotcha** (`hosts/optiplex-nas/networking.nix`): the NAS runs Mullvad
as a full-tunnel VPN, whose policy routing sends any subnet **not in the main routing
table** into the tunnel. Replies to Main-LAN clients (`192.168.1.0/24`) and WireGuard
peers (`10.10.0.0/24`) would vanish into Mullvad, so explicit main-table routes send
that return traffic back through the firewall:
```nix
networking.interfaces.enp0s31f6.ipv4.routes = [
  { address = "192.168.1.0"; prefixLength = 24; via = "192.168.100.1"; }
  { address = "10.10.0.0";   prefixLength = 24; via = "192.168.100.1"; }
];
```
Without these, DNS/Jellyfin/Samba/nix-cache all break for anything not on the server
subnet — the SYN arrives at the NAS but the reply disappears into the VPN.

**gaming-pc Samba over wg-nas**: gaming-pc mounts the NAS Samba share (`/mnt/nas`) over a
dedicated LAN WireGuard tunnel (`wg-nas`, peer `10.10.0.11`, allowed-ips
`192.168.100.76/32`) so SMB is never in cleartext on the LAN. Gated by `nasViaLanWg` in
`hosts/gaming-pc/vars.nix` (tunnel in `hosts/gaming-pc/networking.nix`); the private key is in `secrets/gaming-pc.yaml` as
`wg-nas-private-key`. The `rebuild` cache-push (`modules/nixos/common/commands.nix`)
pushes to the NAS at `192.168.100.76` (reachable via this tunnel / directly from the
server subnet).

**The private share has its own password.** The NAS's encrypted `/mnt/private` drive is
served by a second smbd (`samba-private`, port 4445) with a **separate passdb**
(`/var/lib/samba-private/passdb.tdb`, `modules/nixos/homelab/samba.nix`), so the
`smb-credentials` login every client host decrypts for `/mnt/nas` is rejected there. The
password lives only on the NAS, hashed, never in sops or this repo. Set or change it on
the NAS with:
```bash
sudo smbpasswd -c /etc/smb-private.conf -a lando
```
The private smbd also has its own lock/state/cache dirs under `/var/lib/samba-private`,
and there is no winbindd. Before 2026-11-26 the two smbds shared the idmap cache, which
mapped uid 1000 to the *private* server's SID on the storage share, so lando never counted
as owner there and only group/other bits applied. If an owner-only folder on either share
says "access denied", check `sudo net cache list | grep UID2SID/1000` against
`sudo net getlocalsid`.
Until it is set, nothing can mount the share. On gaming-pc the only way in is
`private-share` (also what `comfy-start` runs), which asks for that password at a prompt
every time and hands it to mount.cifs on stdin, never as an argument or a file.

**The TX drop folder.** `/mnt/storage/TX` (`TX` in the storage share) is a one-way
drop box into the private share: anything put there is moved into `/mnt/private/upload`
seconds after the upload finishes. So lando can drop media from the everyday tunnel
(10.10.0.3) and only see it again from the private one (10.10.0.18). The move is a
sandboxed systemd unit on the NAS (`private-tx.path` / `.service`,
`modules/nixos/homelab/private-tx.nix`) with no network namespace, no port and no
credential. Its behaviour:
- **Fails closed.** Nothing moves unless both `/mnt/storage` and `/mnt/private` are real
  mountpoints. If the LUKS drive is down, files wait in TX.
- **Moves only finished items.** An item moves once no process (smbd) has any file in it
  open and nothing in it changed for 10 s. It goes through `/mnt/private/.tx-staging`
  and lands with an atomic rename. If the name is already taken it becomes `<name> (TX <time>)`.
- **Logs only counts.** The journal is on the unencrypted root disk, so no file names go
  into it.
- TX is `lando:media 0700`, so Jellyfin, gamarr and the *arr stack can't see into it. Both
  directories were created by hand on the mounted filesystems:
  `install -d -m 0700 -o lando -g media /mnt/storage/TX` and
  `install -d -m 0700 -o root -g root /mnt/private/.tx-staging`.

Residual risks:
- `/mnt/storage` is **unencrypted** btrfs. A dropped file is deleted after the move, but
  its blocks stay on the HDD until they are overwritten, and `shred` doesn't work on
  btrfs. Anyone who has the physical drive could recover recent drops.
- Anything that can mount the storage share as lando can read an item during its seconds
  in TX, and can push files into `upload`. Today that is gaming-pc, asus-laptop and
  mini-server, which all hold `smb-credentials`.

### Adding a New Peer

Run `~/openbsd-dotfiles/scripts/add-vpn-client.sh <name> [--jellyfin]` from optiplex-fw. The script:
- Auto-detects next available VPN IP
- Generates keypair, adds to live wg0 and hostname.wg0, updates pf.conf restricted_peers table
- Optionally creates a Jellyfin user
- Generates a QR code (if `qrencode` installed) and saves client config to `~/openbsd-dotfiles/wireguard-clients/`

After running: commit the updated configs in openbsd-dotfiles, then add the new row to the Peers table above.

**Then copy the client config to the NAS storage share** as `<name>-client.conf`: on the NAS
that is `/mnt/storage/` (clients mount it at `/mnt/nas/storage`), where every peer's config
already lives. Not the private share. The fw-side copy in
`~/openbsd-dotfiles/wireguard-clients/` stays as the original.

### WireGuard Management Commands

```bash
ssh fw
doas wg show              # status and peer handshake times
doas wg show wg0 dump     # detailed peer info
```

### The Batman netplay (port 7845)

Online co-op for The Batman (`modules/nixos/programs/batman.nix`) is hosted on gaming-pc. Any
VPN peer joins it at **`192.168.1.76:7845`** (TCP + UDP), because that is the one address
restricted peers route. `/etc/pf.conf` has one rule for it, placed before the
`<restricted_peers>` block:

```
pass in quick on wg0 proto { tcp udp } from 10.10.0.0/24 to $nas_legacy_ip port $batman_port rdr-to 10.10.0.11
```

It forwards to gaming-pc's **wg-nas** address, which is fixed; its LAN address comes from DHCP.
The players arrive at gaming-pc with their own VPN addresses. **gaming-pc's wg-nas peer
therefore routes `10.10.0.0/24`.** Otherwise WireGuard drops the packets: their source isn't in
the peer's allowed IPs. The replies go back through the tunnel, and pf turns them back into
`192.168.1.76`. The module opens 7845 on `wg-nas` only (`programs.batman.hostInterfaces`).

**NAT doesn't work here.** The first version NATed the players to `10.10.0.1` with
`match out on wg0 … nat-to (wg0)`. The packet leaves on wg0, the interface it came in on, under
the state the inbound rdr created. The outbound rules never see it, so the nat-to never
applied. That rule was removed on 2026-10-18. The file from before any of this is
`/etc/pf.conf.bak-before-batman`.

### ComfyUI (port 8188)

ComfyUI runs on gaming-pc. It is reached at **`http://10.10.0.11:8188`** (gaming-pc's wg-nas address) over the same no-NAT path as The Batman, and gaming-pc's firewall accepts 8188 on `wg-nas` from 10.10.0.2 and 10.10.0.18 (the phone's private tunnel) only. No `.76` forward, so restricted peers never reach it; pf also blocks the phone's everyday 10.10.0.3 from it (see below). See [comfyui.md](comfyui.md).

### lando's phone: two tunnels

lando's Android has two WireGuard tunnels, so everyday use never touches the private data:

| Tunnel | VPN IP | Client `AllowedIPs` | Reaches |
|---|---|---|---|
| everyday | 10.10.0.3 | `0.0.0.0/0` | everything **except** the private share and ComfyUI |
| private | 10.10.0.18 | `192.168.100.76/32, 10.10.0.11/32` | **only** `smb://192.168.100.76:4445/private` and `http://10.10.0.11:8188` (8189 for `comfy-maintenance`) |

Both tunnels use a post-quantum preshared key, and each has an away and a home-LAN variant
(see [Hairpin NAT Limitation](#hairpin-nat-limitation)). Android runs one tunnel at a
time: switch to *private* for the share or ComfyUI. gaming-pc itself (10.10.0.2/.11) is
untouched and still reaches everything. ComfyUI is enforced twice (pf, plus gaming-pc's
`allowedSources`); the private share once (pf). The client config locations, the
re-import recipe and the pf rules are in the private copy of this doc.

### Principia RPG (port 24565)

lando's game's online server (`modules/nixos/homelab/prin-rpg.nix`; the game's `docs/online.md`) runs on mini-server.
Players join at **`192.168.1.76:24565`** (UDP, ENet). `/etc/pf.conf` needs one rule for WireGuard players, placed before
the `<restricted_peers>` block:

```
pass in quick on wg0 proto udp from 10.10.0.0/24 to $nas_legacy_ip port 24565 rdr-to 192.168.100.103
```

and, for Main-LAN players on the same address (lando from gaming-pc):

```
pass in quick on re0 proto udp to $nas_legacy_ip port 24565 rdr-to 192.168.100.103
```

No NAT: the server sees each player's own 10.10.0.x, and an account can be tied to it (the game's `make add-player NAME=<name>
IP=10.10.0.x`). The players' Windows build is on the public file drop (`http://192.168.1.76/public/prin-rpg/`), which
restricted peers already reach. gaming-pc and blaney-pc have the same release as a launcher, `principia-rpg-live` ("Principia RPG — Live Server")
(`modules/nixos/programs/prin-rpg.nix`; the pin, shared with the server, is `pkgs/prin-rpg/release.nix`).

### browser-puck (port 8787)

The browser air-hockey game (`modules/nixos/homelab/browser-puck.nix`) runs on mini-server.
Every player opens **`http://192.168.1.76:8787`**, because that is the one address restricted
peers route and they use public DNS (a `.lan` name behind nginx would never reach them). The
page opens its WebSocket on the same origin, so this one port carries everything. Like The
Batman, `/etc/pf.conf` needs one rule for WireGuard players, placed before the
`<restricted_peers>` block:

```
pass in quick on wg0 proto tcp from 10.10.0.0/24 to $nas_legacy_ip port 8787 rdr-to 192.168.100.103
```

and, for Main-LAN players on the same address:

```
pass in quick on re0 proto tcp to $nas_legacy_ip port 8787 rdr-to 192.168.100.103
```

Unlike The Batman, no tunnel trick is needed: mini-server already routes replies to
`10.10.0.0/24` and `192.168.1.0/24` through optiplex-fw, as it does for game-control.

### Principia RPG dev server (port 24566)

lando's and Blaney's own builds of the game, online together from their checkouts (the game's `docs/online.md` →
The dev server). It runs on **gaming-pc** from lando's checkout (`make dev-server`, UDP 24566), only while he starts it.
Blaney joins at **`192.168.1.76:24566`**; optiplex-fw sends it on to gaming-pc's `wg-nas` address, the R62D way, and
only from Blaney's two peers. In `/etc/pf.conf` (openbsd-dotfiles `588f3bb`), beside the 24565 rule, before the
`<restricted_peers>` block:

```
prin_dev_port = "24566"
pass in quick on wg0 proto udp from { 10.10.0.5, 10.10.0.17 } to $nas_legacy_ip port $prin_dev_port rdr-to 10.10.0.11 keep state
```

No pass-out rule: the replies leave under the state the rdr made coming in (as for The Batman and R62D).

gaming-pc opens UDP 24566 on `wg-nas` only (`hosts/gaming-pc/networking.nix`). No NAT: the server sees Blaney's own
10.10.0.5, which his dev account is tied to. lando plays at 127.0.0.1:24566.

### R62D (port 6262)

insideabush's 5v5 browser game. **VPN games are hosted on gaming-pc.** Start one there with
`r62d`. Every VPN peer (Blaney, his friends, restricted peers included) then opens
**`http://192.168.1.76:6262`**, the one address restricted peers route; the page's WebSocket
is on the same origin. It takes the same path as The Batman: optiplex-fw sends it on to
gaming-pc's `wg-nas` address. The rule sits before the `<restricted_peers>` block:

```
pass in quick on wg0 proto tcp from 10.10.0.0/24 to $nas_legacy_ip port $r62d_port rdr-to 10.10.0.11 keep state
pass in quick on wg0 proto tcp from 10.10.0.0/24 to 10.10.0.11      port $r62d_port keep state   # same game by its direct VPN address
```

gaming-pc opens 6262 on `wg-nas` only (`hosts/gaming-pc/networking.nix`), never on the LAN.
Its `wg-nas` tunnel accepts `10.10.0.0/24`, so players keep their own addresses and the replies
go back through the VPN. Nothing comes in from the internet: the Spectrum router forwards
nothing to 6262, and there is no `($ext_if)` rdr. JOIN's automatic search (UDP 6264) doesn't
cross the VPN, so players type the address.

The always-on server on mini-server (`modules/nixos/homelab/r62d.nix`) is **off**: lando
declined to host it there continuously (PR #313). The Main LAN rule
`pass in on $ext_if proto tcp from $lan_net to $nas_legacy_ip port $r62d_port rdr-to $mini_server`
is left dormant. On the home LAN, people reach the host PC directly. If mini-server hosts
again, move the wg0 rdr back to `$mini_server`.

**Hosting from blaney-pc instead** (Lando joins at `http://10.10.0.5:6262`; only his two
gaming-pc peers may). The `homelab-vpn` profile has autoconnect off, so if nothing reaches
10.10.0.5, first check it is switched on. On blaney-pc there is no HOST to pick: PLAY/HOST/JOIN
belong to the separate desktop build (`desktop/app.js`). Started from his folder with `play.sh`,
the server listens on `0.0.0.0:6262` by default, and OPEN TO LAN only shows the address.

**pf trap for any VPN-peer → restricted-peer rule.** The SYN goes in *and* out on `wg0`, and
the SYN-ACK comes back **in** on `wg0`. A `pass in ... keep state` rule alone doesn't match that
reply, so it falls to `block in quick on wg0 from <restricted_peers>` and is dropped without a
log. Until 2026-11-21 this silently broke both `ssh blaney` and joining his games. The fix is a
matching `pass out quick on wg0 ... keep state` rule (same from/to/ports) right under the pass-in
rule; the reply matches the out-state. Rules where a restricted peer *opens* the connection
toward gaming-pc (The Batman, R62D at `.76`) don't need it, because the reply comes from
10.10.0.11, which isn't restricted. The atl-mini-pc SSH rule (10.10.0.19, also restricted) has
the same shape and probably the same problem.

### Per-peer exceptions: audiobooks and Home Assistant

One restricted peer (named in the private copy) gets three extra ports on `192.168.1.76`, all
`quick` rules above the `<restricted_peers>` block and matched on its source address only:

| Port | Goes to | What | Doc |
|------|---------|------|-----|
| 13378 | NAS | Audiobookshelf (listen: web player or phone app) | [audiobooks.md](audiobooks.md) |
| 8790 | NAS | AudioBookRequest (request books) | [audiobooks.md](audiobooks.md) |
| 8123 | mini-server | Home Assistant: the peer's iPhone HA app reports its user's location and shows the "Where's lando?" dashboard (added 2026-12-31) | [location-sharing.md](location-sharing.md) (PR #403) |

All three have their own logins. Bookshelf (the book grabber, :8787) stays admin-only; that
port on the legacy IP is browser-puck anyway. No NAT: the services see the peer's own 10.10.0.x, and
mini-server's firewall already accepts 8123 from anywhere.

```
abs_port = "13378"
abr_port = "8790"
ha_port  = "8123"
pass in quick on wg0 proto tcp from <peer> to $nas_legacy_ip port { $abs_port, $abr_port } rdr-to $nas_host    keep state
pass in quick on wg0 proto tcp from <peer> to $nas_legacy_ip port $ha_port                   rdr-to $mini_server keep state
```

To give another peer one of these, add a rule of the same shape with its address (and commit
`/etc/pf.conf` to `openbsd-dotfiles`).

### Forgejo (port 3000)

Our git server (`modules/nixos/homelab/forgejo.nix`, see [forgejo.md](forgejo.md)) runs on
mini-server. Everyone uses **`http://192.168.1.76:3000`**. Unlike browser-puck/R62D, the
VPN rule is limited to the `<git_peers>` table (lando's 10.10.0.2/.3/.11/.20, Blaney's
10.10.0.5/.17); every other restricted peer falls through to the `<restricted_peers>` block.

```
forgejo_port = "3000"
table <git_peers> { 10.10.0.2, 10.10.0.3, 10.10.0.5, 10.10.0.11, 10.10.0.17, 10.10.0.20 }
pass in       on $ext_if proto tcp from $lan_net    to $nas_legacy_ip port $forgejo_port rdr-to $mini_server keep state
pass in quick on wg0     proto tcp from <git_peers> to $nas_legacy_ip port $forgejo_port rdr-to $mini_server keep state
```

To let another peer contribute: `doas pfctl -t git_peers -T add 10.10.0.N`, then add the
address to the table line in `pf.conf` (and to `openbsd-dotfiles`).

### Hairpin NAT Limitation

The Spectrum router does not support hairpin NAT. Gaming-pc works around this with a static route: `<wan-ip>/32 via 192.168.1.189` (the IP comes from the private repo's `values.nix`) (configured in `hosts/gaming-pc/networking.nix` via `networking.networkmanager.dispatcherScripts`). OpenBSD has matching rdr-to rules for this traffic.

## Wake-on-LAN

```bash
ssh fw
wake-gaming    # wakes gaming-pc (broadcast on 192.168.1.255)
wake-optiplex  # wakes optiplex (broadcast on 192.168.100.255)
```

Aliases are in `~/.kshrc` on optiplex-fw. Requires `customConfig.networking.wakeOnLan` enabled in each NixOS host config.

