# Audiobooks

The audiobook stack on **optiplex-nas**: a request site for family and friends, an *arr
that grabs books, and a player that serves them.

```
 AudioBookRequest (requests-books.lan, :8790) ── approved request ─► Prowlarr
                                                                      │ (its own client,
Prowlarr ─► Bookshelf ─► Transmission (category bookshelf)            ▼  "Transmission (audiobooks)")
               │  ▲              │                    downloads/torrents/audiobooks
               │  └ metadata ── rreading-glasses ─► api.hardcover.app        │
               ▼                 ▼                                           │
   /mnt/storage/media/audiobooks ◄─ import                                   │
               │                                                             │
               ▼                                                             ▼
   Audiobookshelf  (books.lan, :13378, iOS/Android apps)  ◄── both folders, one library
```

| Piece | Module | URL | Runs as |
|---|---|---|---|
| Bookshelf | `homelab/bookshelf.nix` | `bookshelf.lan` / `:8787` | OCI container, `bookshelf:media` |
| Provisioner | `homelab/bookshelf-provision.nix` | - | oneshot |
| rreading-glasses | `homelab/rreading-glasses.nix` | `127.0.0.1:8788` only | OCI container + native Postgres |
| Audiobookshelf | `homelab/audiobookshelf.nix` | `books.lan` / `:13378` | native `services.audiobookshelf` |
| AudioBookRequest | `homelab/audiobookrequest.nix` | `requests-books.lan` / `:8790` | OCI container + `audiobookrequest-provision` oneshot (Prowlarr download client) |

## Why Bookshelf and not Readarr

Readarr was retired upstream in mid-2025, and the metadata server it depends on went
with it, so stock Readarr can no longer add books. (nixpkgs still carries
`services.readarr`, frozen at 0.4.18.) [Bookshelf](https://github.com/pennydreadful/bookshelf)
is the maintained fork. Its `hardcover-*` images use metadata from
[Hardcover](https://hardcover.app), served through
[rreading-glasses](https://github.com/blampe/rreading-glasses). Bookshelf still
identifies as Readarr: its API is Readarr's `/api/v1`, and Prowlarr links to it as a
**Readarr** app.

Hardcover images are **not** compatible with an old Readarr database. Fresh installs
only.

## Why a self-hosted metadata proxy

The image ships pointed at the shared `https://hardcover.bookinfo.pro`. In October 2026
that instance was rate-limited badly enough that every search hung until the 100 s
timeout. Other self-hosters reported the same thing. `rreading-glasses.nix` runs a
private copy against our own Hardcover API token, and the provisioner points
Bookshelf's metadata source (`/api/v1/config/development`, which the UI never links
to) at `http://127.0.0.1:8788`.

Its database is just a metadata cache that grows as it is queried. It lives in the
NAS's native Postgres with loopback trust auth, so there is no DB password.

### The Hardcover token

`sops secrets/optiplex-nas.yaml`, key `hardcover-auth`. The value is the **whole
header**, including `Bearer `:

```yaml
hardcover-auth: Bearer eyJhbGciOi...
```

Get it from hardcover.app → avatar → Settings → **Hardcover API**. **Hardcover
expires API tokens every January 1.** When searches start failing in the new year,
regenerate the token, update the secret, `rebuild`, then
`systemctl restart docker-rreading-glasses`.

## What is declarative and what isn't

**Declarative**, converged by `bookshelf-provision` on every boot and rebuild:
- the root folder `/mnt/storage/media/audiobooks`, defaulting to the **Spoken**
  (audiobook) quality profile
- the Transmission download client, category `bookshelf`. The field is called
  `musicCategory` because Readarr was forked from Lidarr.
- the metadata source

Deleting any of these in the UI is not durable; the next run puts them back.

**Set by hand, once, in the UIs** (kept in each app's own DB):
- **Prowlarr → Settings → Apps → + → Readarr.** Prowlarr server
  `http://localhost:9696`, Readarr server `http://localhost:8787`, and the API key
  from Bookshelf → Settings → General. Indexers then sync over automatically.
- **Audiobookshelf first run** (`books.lan`): create the root user, then add a
  library of type *Audiobooks* with **two** folders: `/mnt/storage/media/audiobooks`
  (Bookshelf's imports) and `/mnt/storage/downloads/torrents/audiobooks`
  (AudioBookRequest's grabs, which nothing moves). Phone apps log in to
  `http://books.lan` (or `http://192.168.1.76:13378` over VPN).
- **AudioBookRequest first run** (`requests-books.lan`): create the root admin
  (forms login is forced by `ABR_APP__FORCE_LOGIN_TYPE`). Then:
  - *Settings → Prowlarr / Chaptarr*: backend **Prowlarr**, `http://127.0.0.1:9696`,
    and the API key from Prowlarr → Settings → General. Set the search
    **categories to `3030` (Audio/Audiobook) only**. The default `3000, 3030, 8000`
    takes in all of Audio and Other, so a request for *Sunrise on the Reaping*
    downloaded the film's soundtrack album (3040), and *Role Model* grabbed an
    indie album of that name (3000). ABR stores this in its DB
    (`config.prowlarr_categories`).
  - *Settings → Download*: turn on **Auto Download**. It applies only to *Trusted*
    and *Admin* users; requests from plain users wait in the wishlist for approval.
  - *Settings → Audiobookshelf*: `http://127.0.0.1:13378`, an API token from an ABS
    admin, the Audiobooks library, and "mark existing books as downloaded".

**Declarative, by `audiobookrequest-provision`:** Prowlarr's download client
`Transmission (audiobooks)` (category and directory `audiobooks`). Without it,
Prowlarr has nowhere to send a grab: the *arrs use their own clients, never
Prowlarr's.

## Users

Accounts live in each app's own DB, not in Nix. For a family member (e.g. em):
- **AudioBookRequest**: *Settings → Users*, group **Untrusted** (her requests wait
  for approval) or **Trusted** (they download at once).
- **Audiobookshelf**: *Settings → Users*, type **User**, access to the Audiobooks
  library, with **Download** allowed. **Delete** lets her remove books, but the
  library is shared: it deletes the files for everyone. A book that is still
  seeding from `downloads/torrents/audiobooks` then shows as errored in
  Transmission; remove that torrent.

### Indexers

The public indexers in Prowlarr carry almost no audiobooks: only The Pirate Bay
has an audiobook category (3030) at all, and it mislabels some (the real *Sunrise on
the Reaping* was filed as an ebook, 7020). With categories limited to 3030, a book
with no proper audiobook upload simply stays unfulfilled, which is better than a
wrong grab. To pick a mislabeled source by hand, use the request's sources view in
ABR, or grab it in Prowlarr; it goes to the same `audiobooks` client.

For a real source, add **MyAnonamouse** (private: apply for an account). It goes in
Prowlarr with the `mam_id` session cookie. The NAS's traffic leaves through Mullvad,
whose exit IP changes, so create the MAM session **ASN-locked** (or keep its
dynamic-seedbox IP updated), and keep seeding for ratio.

Over WireGuard, restricted peers use `http://192.168.1.76:13378` (Audiobookshelf,
also the phone app's server address) and `http://192.168.1.76:8790` (requests).
Both ports have to be in the firewall's `.76` rdr **and** the `<restricted_peers>`
allow-list on optiplex-fw: see [networking.md](networking.md).

## Containers, users and paths

- All three containers are host-networked, like article2pod's kokoro.
- Bookshelf mounts `/mnt/storage/downloads` and the library at their **host paths**,
  so Transmission's reported paths resolve unchanged. No remote path mapping is
  needed, and imports can hardlink.
- Bookshelf is a linuxserver image and takes numeric `PUID`/`PGID`. Neither the
  `bookshelf` user nor the `media` group has a pinned id, so
  `docker-bookshelf.preStart` writes them to `/run/bookshelf/env`. `UMASK=002` keeps
  imports group-writable, for the same reason as the `UMask` overrides in `arr.nix`.

## Bumping the images

All are pinned by digest.

- **Bookshelf**: list tags with
  ```bash
  tok=$(curl -s "https://ghcr.io/token?scope=repository:pennydreadful/bookshelf:pull" | jq -r .token)
  curl -s -H "Authorization: Bearer $tok" https://ghcr.io/v2/pennydreadful/bookshelf/tags/list?n=1000 | jq -r '.tags[]' | grep hardcover | sort -V | tail
  ```
  Then `docker pull` the tag, read the digest with
  `docker inspect --format='{{index .RepoDigests 0}}'`, and set `tag@digest` in
  `bookshelf.nix`.
- **rreading-glasses**: upstream publishes only the moving `hardcover` tag. Pull it,
  then copy the digest into `rreading-glasses.nix`.
- **AudioBookRequest**: released on Docker Hub as `markbeep/audiobookrequest:<version>`
  (ghcr only has `nightly`). Find the newest at
  https://github.com/markbeep/AudioBookRequest/releases, `docker pull` it, and set
  `tag@digest` in `audiobookrequest.nix`.
