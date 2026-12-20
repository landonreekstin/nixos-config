# NixOS Config Task List

Tasks are grouped by category. Reorder within a group to set priority.
Format: `- [ ] **Title** — description`

**Workflow:** Before committing any change, run `rebuild-test` locally to verify it activates cleanly. Only commit and push once it passes.

---

## System / Core

- [ ] **`vibe` — Blaney builds his own apps** *(merged ahead of the in-person test, deliberately — queued as [runbook 06](docs/runbooks/blaney/06-build-your-first-app.md))* — `customConfig.programs.vibeProjects` adds a `vibe` command on blaney-pc: a numbered menu that creates a project in `~/projects/<slug>` (local-only git repo, no remote, he commits to `main` himself) or re-opens an existing one, either resuming its last chat, browsing older chats, or starting a fresh one. Two shared devShells (`vibe-python`, `vibe-web`) mean a new project needs **zero PRs** before he can code; packaging a finished app still comes back as a `blaney/` PR. Fully exercised in `vm-blaney` over SSH with a `claude` stub — new-app flow, repo scaffolding, repo-local git identity, trust-key pre-accept, all three resume paths, every input guard — plus both devShells built and imported on gaming-pc. **Remaining:** his `update` + `rebuild`, then actually build one app end to end with real Claude auth, which is the one thing a VM cannot show. Merged to `main` rather than held on the branch so he never has to switch branches: `blaney-todo` reads runbooks from `origin/main`, so one `update` delivers both the command and the task. Note `vibe` **cannot be driven from inside a Claude session** (it ends in `exec sudo claude`, which does not nest), so the runbook deliberately hands him the word `vibe` to type — the one command it is correct to hand him. Two deliberate design notes in [docs/hosts/blaney-vibe-projects.md](docs/hosts/blaney-vibe-projects.md): the rules live in `~/projects/CLAUDE.md` (one dir *above* the projects) because `claude -c`/`-r` carry no prompt and a per-project copy would go stale; and `vibe-python`/`vibe-web` must stay enabled in `hosts/gaming-pc/profiles.nix` or the flake outputs vanish and his `.envrc` breaks.

- [ ] **blaney-pc homelab VPN is down — restore the declarative NM client** *(PR [#161](https://github.com/landonreekstin/nixos-config/pull/161) merged 2026-10-04; blaney-pc's age key confirmed matching — **remaining: his `update` + `rebuild`, then toggle the tunnel and confirm the drop answers**)* — Blaney has had **no VPN since 2026-08-02** and it surfaced when his `blaney-todo` session hit the MW2/IW4x runbook, which needs the NAS file drop. The firewall peer for `10.10.0.5` was re-keyed that day (openbsd-dotfiles `52c397b`) for a sops-managed NetworkManager client that only ever existed on PR #80 and never reached `main`, so the key he was actually using was deleted and nothing replaced it — `wg show wg0` has no endpoint and no handshake for the peer at all, while every other peer handshakes fine. PR #161 rebases that work onto current `main` (new `customConfig.services.wireguard.nmClient`, blaney-pc age key, `secrets/blaney-pc.yaml`), dropping PR #80's `dns = 192.168.1.76` because pf does not rdr port 53 for restricted peers and it would have killed his DNS whenever the VPN was on. **Do not merge before checking** `sudo cat /etc/ssh/ssh_host_ed25519_key.pub | ssh-to-age` on blaney-pc equals `age10zcfv4…`: that host key was made by hand (`ssh.enable = false`, so NixOS never generates it), and if the machine was reinstalled since August the secret must be re-encrypted on asus-laptop/gaming-pc or his `rebuild` fails. `blaneyWgVpn = false` is the one-line rollback. Port 80 to `.76` is already open to restricted peers, so the MW2 task is unblocked the moment the tunnel comes up.
- [ ] **Let a LAN machine join Blaney's R62D game** *(from Blaney's note `docs/for-lando-lan-hosting.md` in `cblaney00/r62d`, 2026-11-03; not tested end to end, the VPN was off when it was written, so the VPN side was read from the config only)* — Blaney hosts R62D on blaney-pc over the homelab VPN and Lando wants to join from a machine on his LAN. Nothing in the game is in the way: blaney-pc opens port 6262 (`r62d = { enable = true; openFirewall = true; }` in `hosts/blaney-pc/apps.nix`) and the game listens on every network when hosting. The catch is that blaney-pc's VPN address is 10.10.0.5 and its WireGuard client only accepts traffic from `192.168.1.76/32;10.10.0.2/32;10.10.0.11/32;` (`allowedIPs` in `hosts/blaney-pc/networking.nix`), so any other LAN machine is dropped even if the homelab forwards it. **To do, both on Lando's side:** (1) on the homelab firewall, pass TCP 6262 from the LAN to 10.10.0.5; (2) either masquerade that traffic so it arrives from an address on that list, or add the LAN machine (or the LAN range) to `allowedIPs` on blaney-pc. **To check:** with Blaney's VPN on and R62D open on HOST, open `http://10.10.0.5:6262` from the LAN machine. Note that Lando's unmerged `tweak/blaney-r62d-comment` says optiplex-fw already passes tcp/6262 from the two gaming-pc peers (10.10.0.2, 10.10.0.11) to 10.10.0.5, so this task only concerns other LAN machines.
- [x] **Public file drop on optiplex-nas, for remote VPN users** *(done on optiplex-nas — PR [#147](https://github.com/landonreekstin/nixos-config/pull/147))* — `customConfig.homelab.publicFiles` serves `/mnt/storage/public` read-only over nginx at `http://files.lan/public/` and `http://192.168.1.76/public/`. No firewall change was needed, as predicted. The `serverAliases` trap was real and worth the runbook entry: pre-change, `curl -H 'Host: 192.168.1.76' http://127.0.0.1/` on the NAS returned **Bazarr** — `bazarr.lan` sorts first and was therefore nginx's default vhost. Verified in place: 200 on both Host values, autoindex lists the drop, PUT/POST 403, `Range` 206 (resume works), `../` out of the drop 404. Scope was HTTP only; the runbook's optional Samba instance was skipped as it adds nothing for remote peers. Both follow-ups are now done, so `docs/runbooks/blaney/01-install-mw2-iw4x.md` is unblocked: `mw2.tar` (16.5 GB — gaming-pc's installed, IW4x-synced tree) has been in the drop since 2026-09-23 and serves with `Range` support, and both that runbook and the "Reaching the media" section of `mw2-iw4x-source.md` now describe the HTTP path instead of a USB drive.
- [x] **Gamarr — an *arr for PC games and retro ROMs on optiplex-nas** *(done on optiplex-nas — PR [#144](https://github.com/landonreekstin/nixos-config/pull/144))* — Request + automated download for the one media category that had no automation. `pkgs/gamarr` builds [Gamarr](https://github.com/JeremiahM37/gamarr) v1.3.0 natively (`buildGoModule`) rather than as upstream's root-running container; `customConfig.homelab.gamarr` reuses the existing Prowlarr and Transmission, and library lands hardlinked in `/mnt/storage/games/{roms/<platform>,vault}`. Playback is deliberately out of scope — ROMs go to FPGA hardware via SD card, so **RomM was evaluated and skipped**: it is a library manager with no acquisition, and its browser-play draw is unused here. **qBittorrent joins the NAS purely as Gamarr's client** — Gamarr's `TransmissionClient` implements `AddTorrent` but nothing ever calls `GetTorrents`, so a Transmission grab is started and then never detected, imported or organised (still true on upstream `main`). Transmission keeps the media stack untouched. Three upstream bugs are patched in `pkgs/gamarr/*.patch`: `SearchVimm` never skipped a platform Vimm does not carry (so a PC search returned console ROMs); category **4050 is PC/Games** but upstream maps it to Switch for Nyaa's benefit, and since that set post-filters results, every genuine PC release was discarded; and `organizeGame` called `maybeExtractArchives` in its ROM branch but not its PC branch. Two traps cost the most time and are documented at their site: Prowlarr runs `DynamicUser=yes` so `/var/lib/prowlarr` is a symlink into `/var/lib/private` (0700 root) and the API key needs a `+`-prefixed `ExecStartPre` to read; and `ReadWritePaths` must list `storagePath` **once**, because systemd makes each entry its own bind mount and the kernel refuses hardlinks across bind mounts — `RestrictSUIDSGID` is likewise absent, since imports replicate the source mode and everything under `storagePath` is 2775, making the call `mkdirat(..., 02775)`. Media source notes in [docs/runbooks/mw2-iw4x-source.md](docs/runbooks/mw2-iw4x-source.md).
- [ ] **`dbus-broker` reload times out on every `nixos-rebuild switch`, making successful rebuilds look failed** — Since 26.05, any rebuild that touches dbus config hangs for 90 s and then returns **exit status 4** with `Reload failed for D-Bus System Message Bus`, even though the switch itself fully succeeded and the broker stays `active` throughout. Reproducible on demand with no config change at all: a bare `systemctl reload dbus-broker` takes exactly 90 s and fails. **Cause:** dbus-broker 37 ships its own unit with `Type=notify-reload`, so systemd sends SIGHUP and waits for an `sd_notify` `RELOADING=1` → `READY=1` handshake that never arrives; it gives up at `TimeoutStartSec=90s`. dbus-broker is **37 on both 25.11 and 26.05**, so this is not a dbus-broker bump — the variable that changed is systemd, 258.7 → 260.4. Matches [systemd#37515](https://github.com/systemd/systemd/issues/37515). Not yet fixed here **deliberately**: the fixes all mean overriding the unit of a critical service (forcing `Type`, adding an `ExecReload` that does the pre-37 `busctl ... ReloadConfig`, or switching `services.dbus.implementation`), and optiplex-nas is headless with physical-access-only recovery. Cosmetic but genuinely misleading — worth knowing a rebuild reporting exit 4 with only this in the log is a success.
- [ ] **Finish the 26.05 rollout** *(PR #145 merged 2026-09-23 — remaining hosts need a deliberate rebuild + reboot)* — `main` is on nixos-26.05 and `autoUpdate` is back on everywhere (PR #143 reverted). **Done:** gaming-pc and mini-server both rebuilt and rebooted clean on real hardware; vm-blaney boots clean from a fresh disk with both of blaney's desktop sessions rendering. **Remaining:** (1) **optiplex-nas has not been rebooted on 26.05** — its timer will only `switch` it, so the running kernel does not change until it restarts; do that boot deliberately rather than discovering it during an unplanned power event, since recovery is physical-access-only and it hosts the CI runner, binary cache and flake-updater. Re-check the `/mnt/private` LUKS unlock and the runner afterwards. (2) mini-server is checked out on `feat/nixos-26.05`; move it back to `main` (`git checkout main && git pull`) or its auto-update will break when that branch is deleted — then the branch can go. (3) optiplex, justus-pc, atl-mini-pc, asus-laptop, asus-m15 are built but never run on 26.05. (4) blaney-pc last, in person. Procedure in [docs/flake-updates.md](docs/flake-updates.md#release-upgrades-2511--2605-and-the-next-one).

- [x] **Weekly flake-updater has stopped producing PRs** *(root-caused; fixed by the 26.05 upgrade, PR #145)* — Root cause was not the updater: **nixos-25.11 went EOL** (last upstream commit 2026-06-30), so Hydra stopped rebuilding it, packages fell out of the cache, and `nix flake update` kept advancing the non-pinned inputs past what a frozen stable could build. The runs were firing and opening PRs; W35/W36/W37/W39 were then closed rather than merged because hosts FAILed or hit the 180-min build cap. PR #142 patched the three specific breakages, PR #145 upgrades to 26.05 and removes them. The original note follows. — The last merged update was W34 (17 Aug); there are no open `flake-update` PRs and no remote `update/*` branches (`update/2026-W35/36/37` exist only as local branches on gaming-pc). Consequence: `main`'s `nixpkgs-unstable` pin is a month stale, and because `update` on a `betaTesterHost` falls back to `main` when no `origin/update/*` branch exists, gaming-pc silently rolled *backwards* on every `unstable-override` package on 2026-09-14. That surfaced as signal-desktop refusing to open its database (fixed by the version floor in PR #139, but Signal was only the loudest symptom — everything else is equally stale). Check on the NAS: is the updater timer still firing (`systemctl list-timers`, unit logs), is it failing mid-run (see `/tmp/flake-updater-build-<host>.log`), or is it opening PRs that something then closes and deletes the branch for? Verify in place on optiplex-nas, since that is where the updater actually runs.

- [ ] **Replace nix-serve with harmonia on optiplex-nas** *(not started; noted 2026-12-19)* — The NAS binary cache (`services.nix-serve` on port 5000, `modules/nixos/homelab/nix-cache.nix`) jams under a big rebuild. During asus-laptop's private-config bootstrap every fetch from it timed out, and the only way through was `--option substituters https://cache.nixos.org`. nix-serve is a single-threaded Perl server; [harmonia](https://github.com/nix-community/harmonia) (`services.harmonia` in nixpkgs) is the usual multi-threaded replacement. Reuse the same signing key (`/root/secrets/cache-private-key.pem`) and keep port 5000, so no client's substituter or trusted public key changes. Update the port comment in `homelab/ombi.nix`. Verify on optiplex-nas: `curl http://192.168.100.76:5000/nix-cache-info`, then two clients pulling from it at once.

- [ ] **Update notification: update & rebuild action button** — Extend `modules/home-manager/services/update-notification.nix` to include a dunst action button labeled "Update & Rebuild" that runs `update && rebuild` in a terminal (or background with follow-up notification). Add a second notification on completion indicating success or failure. KDE: use `kdialog` or a `.desktop` action instead of dunstify. Gate behind the existing `cfg.enable` option.

- [ ] **Branch maintenance workflow** — Define cleanup guidelines and optionally a GitHub Actions workflow for recurring branch hygiene. Guidelines for Claude to follow when asked to do a branch audit: (1) list all remote branches with last-commit date, (2) for each stale branch (no commits in >30 days), check if its diff is already present in main via `git log --cherry-pick --left-right`, (3) categorize as: *merged/obsolete* (all commits present in main — safe to delete), *superseded* (changes exist but reimplemented differently — needs human confirm), *in-progress* (diverged, unique work — keep), (4) present a summary and wait for explicit approval before deleting anything. GitHub Actions stretch goal: a scheduled workflow (monthly) that opens a GitHub Issue listing stale branches with their categorization, so the audit is triggered automatically and the conversation happens in the issue.

- [x] **rebuild: -j flag + rebuild-test command** — Add `--max-jobs auto` to the rebuild script for parallel builds. Add a `rebuild-test` command alias that runs `nixos-rebuild test` (activates config without creating a boot entry, reverts on reboot).

- [x] **Gamemode polkit fix** — Two polkit auth windows appear when launching games. Cause: gamemode is trying to set the CPU governor but the polkit rule granting the `gamemode` group permission is missing. Add the polkit rule to the gaming profile so it happens silently.

- [x] **Plymouth boot splash** — Add Plymouth boot animation for hosts using systemd-boot. Scope: add a `customConfig.bootloader.plymouth` option with theme selection. Start with a clean minimal theme.

- [x] **Display manager "none": autostart first DE in list** — When `displayManager.type = "none"`, the current logic hardcodes Hyprland. Change it to launch whatever DE is first in `customConfig.desktop.environments` instead.

- [ ] **SDDM: suppress screensaver while media is playing** — The SDDM astronaut screensaver activates on idle even when video is playing. Add idle inhibit logic so the screensaver does not trigger while a media player has an active inhibitor (mpv, vlc, etc.). Implement via swayidle inhibit rules or a systemd-inhibit wrapper depending on DE.

- [x] **GitHub update notification**

- [x] **nh clean: home-manager generation GC** — Current `nix.gc` (weekly, `--delete-older-than 7d`) handles the system store but does NOT collect old home-manager profile generations, which accumulate as GC roots and can grow large over time. Add `nh` package and configure `nh clean all` (or equivalent `home-manager expire-generations`) on the same weekly schedule to clean old HM generations. Low priority but prevents slow disk growth on active machines.

- [x] **Remove electron_39 → electron_40 alias** — Done (PR #104). `electron_39` is 39.8.10 on both the main and W33 unstable revs, so the broken 39.8.2 patch is long gone. Note the old test in this entry was wrong: it named `asus-laptop`, which is one of the hosts the alias does *not* affect. The alias touched optiplex, blaney-pc, asus-m15, atl-mini-pc, vm-sandbox and vm-blaney (via bitwarden-desktop / heroic-unwrapped); all six were built to verify.

- [x] **Nix SOPS secrets management** — Core infrastructure added: sops-nix flake input, `modules/nixos/sops.nix` imported by all hosts (age identity derived from SSH host key at runtime), `sops`, `age`, `ssh-to-age` in system packages, `.sops.yaml` key config, `secrets/` directory. See sops section below for migration tasks.

- [x] **Encrypted DNS** — Add `customConfig.networking.encryptedDns.enable` backed by `services.dnscrypt-proxy2`. Include option for resolver selection (Cloudflare, Quad9, etc.).

- [x] **Test-VM hosts + build-based CI** — Added `vm-sandbox` (kitchen-sink ricing) and `vm-blaney` (blaney-pc software mirror) throwaway QEMU hosts sharing `hosts/vm-common.nix`, launched via the `testvm <sandbox|blaney>` command (12 vCPU / 16G; `-vga virtio` software display — the virgl `virtio-vga-gl`/`gl=on` path black-screens on gaming-pc's NVIDIA-proprietary + X11 host, so it was dropped; see `hosts/vm-common.nix`). Upgraded CI: `evaluate` covers the VMs; a `build` job on the optiplex-nas self-hosted runner realizes just the fragile source-built derivations (aerothemeplasma's C++ pkgs + openrazer module) so those breaks fail CI without OOMing the NAS on incidental full-toplevel builds. VMs can't validate GPU/driver behaviour (llvmpipe). Merged in PR #87; runner online with `Restart=always` self-heal.

- [x] **Host `landon` and `Venator class XvX` as Bedrock servers** *(done on mini-server — PR [#140](https://github.com/landonreekstin/nixos-config/pull/140))* — Two Minecraft worlds recovered from a 2013 iPod / iPhone 5c, served as independently start/stoppable BDS instances with their own game-control dashboard tiles. Needed `TRANSPORT=raknet` (BDS 1.26 defaults to `transport=nethernet`, which serves connections over WebRTC signaling and makes direct IP:port joins impossible) plus a declarative allowlist. Runbook: `docs/runbooks/minecraft-bedrock-servers.md`. Also resolves a pre-existing inconsistency: `minecraft-bedrock` is defined both by the repo OCI container and by an unmanaged `docker-compose.yml` on the host, with mismatched `/data` mounts and a colliding container name.

- [x] **Recover `landon` / `venator` terrain — `Generator 0` legacy limited worlds are fenced off by BDS** *(done; verified in game)* — **No terrain was ever lost.** Block-level comparison of the BDS-opened copies against the sources showed *zero* difference (landon 4,401,773 non-air blocks and 256 chunk columns; venator 525,188 and 458 — identical before and after). The real cause: landon is `Generator 0`, a *legacy limited world*. BDS 1.26 relocates the spawn of such a world (`SpawnX/Z` 128/128 → 580/4), computes the playable boundary around that new spawn, and then rejects every coordinate in the real 0–255 build area as "outside of the world" — while refusing `setworldspawn` with "cannot be set in legacy worlds". The chunks sit on disk, unreachable. **Fix: patch one int in `level.dat`, `Generator 0 → 1` (infinite), before BDS opens the world.** BDS then preserves the spawn at 128/64/128 and generates no stray chunks. Two red herrings that cost a full session: `SpawnY=32767` is Bedrock's *auto-pick-the-surface* sentinel, and `limitedWorldWidth/Depth=16` is counted in **chunks** (16×16 = 256 blocks, correct) — both appear in the pristine, never-BDS-opened iPhone XR copy of venator, so neither is evidence of damage. Venator needed nothing: `Generator 2`, spawn never touched.

---

## Hardware / Peripherals

- [x] **Touchpad natural scroll (Hyprland + declarative KDE)** — Set `natural_scroll = true` in `hyprland/functional.nix` (currently hardcoded to `false`). Add a `customConfig` boolean option (e.g. `customConfig.hardware.touchpad.naturalScroll`, default `true`) so it's configurable per-host. Also declare KDE touchpad scroll direction via plasma-manager in `kde/functional.nix` — it's currently set only via GUI and not in nix. Scope: any host with a touchpad (primarily asus-laptop; conditionally apply if touchpad present).

- [ ] **Laptop battery saving mode** — Add battery optimization for laptop hosts. For ASUS laptops: surface `asusctl` power profile switching (Quiet/Balanced/Performance) as a Waybar module or Hyprland keybind and a KDE widget/shortcut. For non-ASUS laptops: enable `services.tlp` (note: conflicts with power-profiles-daemon — guard with `mkIf !config.services.power-profiles-daemon.enable`). Add a `customConfig.hardware.laptop.batteryOptimization` option. Consider: screen brightness-on-battery, WiFi powersave, NVMe ASPM. Gate all of this behind `customConfig.hardware.isLaptop`.

- [ ] **Asus-m15: AirPods Max support (librepods)** — Add librepods as a flake input (it has a Nix flake). Enable as a systemd service on asus-m15 only, gated behind a `customConfig` option. Provides ANC control, battery status, and ear detection.

- [ ] **Asus-m15: Touchpad gestures in KDE** — Configure 3-finger swipe for virtual desktop switching and 4-finger swipe for app overview using KDE Plasma 6 native gesture support (no extra package needed). Configure declaratively via plasma-manager.

- [ ] **Asus-laptop: keyboard brightness lower key not working** — Likely a hardware issue with the keyboard itself (F7 and F2 produce no keysym even in terminal, while F8 works). Defer until tested with an external keyboard to confirm whether it's a keybind or hardware problem.

- [x] **Global monitor configuration (customConfig.hardware.monitors)** — Add a `customConfig.hardware.monitors` option (list of monitor specs: name, resolution, refresh, position, orientation, scale). Default: single 1920x1080 horizontal monitor. All modules that need monitor info (Hyprland, SDDM, KDE) read from this one place instead of duplicating. Medium-large scope.

---

## Desktop — General (All DEs)

- [x] **Default browser via customConfig** — Add `customConfig.programs.defaultBrowser` option. Feed it into `xdg.mimeApps.defaultApplications` for `text/html`, `x-scheme-handler/http`, `x-scheme-handler/https`, etc.

- [x] **Declarative autostart apps** — Add `customConfig.desktop.autostart` as a list of `{command, desktops}` entries. Translate to `exec-once` for Hyprland and `~/.config/autostart/*.desktop` for KDE. Consolidates the current hardcoded `exec-once` lines in hyprland/functional.nix.

- [x] **Declarative idle/lock/sleep timeouts** — Add `customConfig.desktop.idle.lockTimeout` and `customConfig.desktop.idle.sleepTimeout` (in seconds). For Hyprland: feed into swayidle config. For KDE: feed into plasma-manager DPMS settings.

- [x] **Declarative monitor config (position + orientation) for XFCE** — Hyprland already
  consumes `customConfig.desktop.monitors`; this taught the **XFCE** session to apply the same
  layout (scope: XFCE only — KDE/Hyprland already fine). New `modules/home-manager/xfce/
  monitors.nix` resolves each monitor to its current X11 connector by **EDID** at login and
  applies position + orientation via xrandr (scale dropped; overlap from a fractionally-scaled
  primary corrected). Added optional `monitors.*.edid` (EDID substring) used only by XFCE,
  because X11 (NVIDIA) and Wayland report different connector names for the same port — so
  `identifier` (connector) drives Hyprland while `edid` drives XFCE. Also: portrait monitors get
  a vertical wallpaper, and the Win7 taskbar is cloned to every monitor (tray/volume on primary
  only). Verified on gaming-pc (XFCE live + Hyprland via hyprctl). *(committed on
  feat/xfce-windows7; desc: matching was tried but is unreliable in this Hyprland build, hence
  the connector-name + edid split.)* blaney-pc: still needs his real connector names + edids when
  his XFCE rollout is tested on-target.

- [x] **XFCE: Start-menu "Restart" needed two clicks** — Root cause found via DBus capture: the
  stock `xfce4-session-logout` confirmation dialog grabs the seat (`gdk_seat_grab`) while a
  fadeout window fade-animates over the screen on X11, so the first pointer click lands on the
  fade and is lost (keyboard/Escape still worked) — only the second click hit the button. The
  fadeout is hardcoded under `ENABLE_X11` in `xfsm-logout-dialog.c` with **no xfconf toggle**.
  Fix: the Win7 Start "Shut Down" button now opens a small GTK flyout
  (`win7-power-menu`, in `windows7-xfce/panel.nix`) whose buttons run direct
  `xfce4-session-logout --reboot/--halt/--suspend/--logout` (and `xflock4`) actions, bypassing
  the fading dialog entirely → first click always registers. Verified on gaming-pc (Lock +
  Restart both fire on the first click). Inherits the Win7 GTK theme; `confirm-session-command`
  disabled so the flyout is the sole chooser.
  **Follow-up (2026-07-30) — that flyout still failed on gaming-pc; refixed, NEEDS REAL-MACHINE
  VERIFICATION:** the buttons spawned `xfce4-session-logout --reboot/--halt/...` then quit, and
  that client silently failed to deliver to the session manager in gaming-pc's local `ly`
  session (logind never saw the request — journal silent; the manager itself was healthy,
  `CanRestart=true`, no inhibitors). Only Lock worked because `xflock4` is self-contained (no
  manager round-trip). The "Verified on gaming-pc" above was mistaken — a reboot is hard to
  confirm as first-vs-second click. Refix: the flyout now calls the `org.xfce.Session.Manager`
  D-Bus methods **directly** (`Restart`/`Shutdown`/`Suspend`/`Logout(show_dialog=false)`) on its
  own session-bus connection — deterministic, still skips the fading dialog.
  **Verified single-click in a VM (`testvm`); still needs confirming on real gaming-pc** — can't
  safely reboot it over SSH, and gaming-pc showed the separate whisker-rc bug (below) that can
  stop the Start menu from invoking the flyout at all on a clean boot.
  **✅ REAL-MACHINE VERIFIED (2026-07-31, commit b64d07a):** all five actions fire on the FIRST
  click on the physical multi-monitor gaming-pc session (Restart/Shut Down/Sleep/Log Off/Lock).
  Two multi-monitor-only bugs surfaced and were fixed: (1) actions were wired to GTK `"clicked"`
  (press+release), and a proactive raise (`_reraise_ids`, the "keep Start open underneath"
  feature) firing between press and release cancelled the button's implicit grab so `"clicked"`
  never fired — fixed by committing on `button-press-event` and freezing the reraises there
  (llvmpipe in the VM was slow enough to never land a raise mid-click, which is why the VM
  "worked"); (2) the dropped-first-request quirk (below) hit Restart/Shut Down/Suspend too, not
  just Log Off — all four now go through a guarded retry.*
- [x] **XFCE: whisker-menu rc files vanish after login (Start menu loses its config)** — On
  gaming-pc's clean boot, `~/.config/xfce4/panel/whiskermenu-{1,201,301}.rc` (the rc's of the
  *running* whisker plugins) went missing after login, while `whiskermenu-101.rc` (a plugin not
  instantiated) survived. Root cause: whiskermenu **rewrites its own rc** at runtime
  (favorites / recently-used), and it was installed as a read-only `xdg.configFile` symlink into
  the store — so the active plugins' writes clobbered the symlink and the file vanished, leaving
  those Start menus with no `command-logout` → they fell back to the stock `xfce4-session-logout`
  fading dialog (the original two-click bug), and the win7 power flyout was never invoked (the
  inactive plugin 101 never wrote, so its symlink survived). Fix: seed each whisker rc as a
  **writable copy** via `home.activation` (`seedWin7WhiskerRc`, only when absent so `xfceOverride`
  ON re-asserts after the wipe and OFF preserves runtime favorites) instead of a symlink.
  File-level verified on gaming-pc (all four now writable real files with the correct flyout
  `command-logout`). **Still needs a live-session check** (fresh login → Start opens the themed
  flyout and the rc's persist after use) — do in `vm-sandbox` or a gaming-pc re-login; this is
  also what unblocks the power-flyout real-machine verification above.
  *(⏳ REAL-MACHINE TEST PENDING on gaming-pc — VM/file-level verified only. Fix committed on
  `feat/xfce-windows7`.)*
- [x] **XFCE: Start menu stays open under the power flyout (Win7 fidelity)** — In real Win7 / the
  KDE aerotheme, clicking the Start power button opens the shut-down flyout *while the Start menu
  stays open*; in XFCE whiskermenu closed the instant its power button was pressed
  (`window.cpp` hides unconditionally on any command button). Fix (`windows7-xfce/panel.nix`):
  each panel's `command-logout` now passes its whiskermenu instance id to `win7-power-menu`,
  which sets that instance's `stay-on-focus-out` live via xfconf, reopens the exact Start menu
  with `xfce4-popup-whiskermenu -i N` (so multi-monitor only reopens the clicked panel), and
  layers the flyout on top. Focus race under xrdp/llvmpipe solved by a pointer-inside heuristic
  in `on_focus_out` (Start covered us late → reclaim; pointer elsewhere → close both) plus a few
  proactive re-raises, all frozen once an action/dismiss commits. On close it reverts
  `stay-on-focus-out`. **Verified live on gaming-pc (xrdp + physical XFCE): flyout stays on top,
  click-desktop closes both, Escape closes the flyout.** Committed on `feat/xfce-windows7`.
- [x] **XFCE: per-monitor display toggle keybinds (Hyprland parity)** — The XFCE session had no
  runtime way to turn a display off/on; the Displays GUI resets the vertical monitor's position.
  Ported Hyprland's toggle UX: `Ctrl+Super+1..4` → `xfce-toggle-monitor <name>` (generated in
  `windows7-xfce/keybindings.nix`, auto-added to the Super+/ cheatsheet). New command lives in the
  DE-gated `modules/home-manager/xfce/monitors.nix`: it flips the monitor's name in a runtime state
  file (`~/.local/state/xfce-monitors/disabled`) and re-runs the existing login resolver, which
  re-applies the full declarative layout so every OTHER monitor keeps its exact position (the thing
  the GUI botches). The resolver now reads that state file at login too, so the last on/off choice
  **persists across sessions**. Persist-only — no schema change, Hyprland untouched (separate state
  file). **Verified live on gaming-pc (4-monitor physical session): toggles work, positions
  preserved, persists across logout.** Committed on `feat/xfce-windows7`. Follow-up fix
  (`89c5cd2`): with a genuinely-powered-on TV, `xfsettingsd`'s display helper reacted to the
  RandR event from `xrandr --off` and, a few seconds later, re-enabled the still-connected
  output at 0x0 (overlapping the LG). Fixed by having the resolver disable that auto-management
  (`displays` xfconf `/Notify` + `/AutoEnableProfiles` → 0) on every apply so our declarative
  xrandr is the sole authority. Verified live.
- [x] **XFCE: first Log Off per session needs two presses (pre-existing xfce4-session quirk)** —
  Not caused by the power flyout. In a fresh XFCE session the FIRST logout request is silently
  dropped by `xfce4-session` (the client returns rc=0, but no teardown happens); the second
  request works. Proven environmental: reproducible from a plain `xfce4-session-logout --logout
  --fast` in a terminal with NO panel/flyout involved (needed running twice), and identical
  through the manager's `Logout` D-Bus method, a detached CLI spawn, and a synchronous CLI spawn
  — all rc=0, all dropped first-try. `.xsession-errors` shows `xfce4-session ICE connection …
  rejected` warnings that may be related.
  **Resolved via workaround (2026-07-31, commit b64d07a):** the win7 power flyout now routes ALL
  session-manager actions through a guarded retry (`mgr_retry`): issue the request, re-issue once
  ~0.6s later. Real-machine testing corrected the old note above — **Shut Down / Restart were
  ALSO affected** (it's the first session-manager request per session that drops, not logout
  specifically); Suspend is guarded on wall-clock (`time.time()`) so a real suspend doesn't
  re-fire the retry on resume. All five flyout actions now fire first-click on gaming-pc. The
  underlying xfce4-session/ICE root cause is worked around, not fixed — reopen if it needs a
  proper session-manager/ICE fix, but the flyout UX is correct.
- [x] **XFCE: active panels' whiskermenu rc destroyed at runtime (flyout durability)** — The
  active panels' `whiskermenu-<id>.rc` get deleted during the session, dropping the `command-logout`
  that drives the Win7 power flyout so a later login (no rebuild between) fell back to the stock
  two-click `xfce4-session-logout` dialog. Fix (447ae6d): the login panel-bind script (`panel.nix`
  `bindPy`) now carries each panel's whiskermenu id + canonical store rc in `panelBindJson`, and
  after the panel restart restores any rc missing `command-logout` from the store copy, then reloads
  once so whiskermenu re-reads it — so the flyout is re-established on **every** login. Verified live
  on gaming-pc: flyout works + themed on a fresh re-login on both active panels.
  **Root cause corrected via an inotify capture:** the deletion is **xfce4-panel's own
  session-lifecycle pruning of whiskermenu rc files**, NOT the bind script's `xfce4-panel -r` —
  removing the `-r` did NOT stop the deletion (rc's still pruned at the logout/login transition),
  so "drop the `-r`" is a dead end. Related commit: b64d07a.
  **Simplified to a pre-seed (2026-08-06, verified live over RDP — supersedes the reactive repair):**
  `bindPy.main()` now unconditionally seeds each panel's canonical store rc (`seed_whisker_rcs`)
  *before* a **single** `xfce4-panel -r`, dropping the detect + second `-r`. The crucial insight from
  the inotify capture: the flyout depends on the **running whiskermenu plugin holding `command-logout`
  in memory**, NOT on the on-disk `~/.config/…/whiskermenu-<id>.rc` persisting. The plugin acquires it
  by *reading* the rc when the panel (re)starts; xfce4-panel then prunes the on-disk copy a few seconds
  later, which is harmless because the source of truth is the `/nix/store` rc re-applied every login.
  So seeding right before the single restart loads `command-logout` into the plugin each login with one
  restart instead of two. Proven with the actual failure scenario: a re-login that *started* with
  `whiskermenu-1.rc` absent (pruned by the prior session) — the seed `CREATE`d it, the single `-r`
  loaded it, DELETE pruned it ~2s later, and the Win7 flyout still worked. (My first inotify pass
  misread this as a failure by checking on-disk persistence rather than the flyout itself; the reactive
  version deletes the file identically, so the on-disk copy was never the criterion.)
- [x] **XFCE: Win7 GTK theme/icons/cursor clobbered by century-series (xfsettingsd sync)** — On
  multi-DE hosts the Hyprland theme (century-series) sets the *global* home-manager `gtk.*` options
  (Adwaita-dark / Papirus-Dark / Adwaita → `gtk-3.0/settings.ini`); `xfsettingsd` reads that once at
  XFCE session start and syncs it into the `xsettings` channel, overwriting the seeded Win7 GTK
  theme/icons/cursor (Sound/Font survive — not in the synced set). Decision (lando): keep century's
  global (Hyprland priority), fix XFCE per-session. Fix (9f1d590, `xfconf.nix`): an XFCE autostart
  re-asserts `/Net/ThemeName`, `/Net/IconThemeName`, `/Gtk/CursorThemeName` across the first ~8s of
  login; writes only the `xsettings` channel (not gsettings), so the global/Hyprland look is
  untouched. Verified live on gaming-pc (fresh login → Win7 GTK + icons + cursor, held).
- [ ] **XFCE-over-xrdp: black regions on login until the area is redrawn** — On a fresh RDP login the
  desktop paints for ~a second then goes partially/fully black; moving the mouse over a region repaints
  it, and a disconnect+reconnect forces a full redraw and clears it entirely. Observed 2026-08-06 on
  gaming-pc's `feat/xfce-windows7` session over xrdp. **Cosmetic and xrdp-specific** — the session is
  fully alive (xfce4-session/panel/xfdesktop/xfwm4 all running, no crash), and the physical console
  doesn't show it. Cause is xorgxrdp damage-tracking not flushing invalidated framebuffer regions to
  the client, triggered by the login repaint storm (the `xfce4-panel -r` from the panel-bind autostart
  + the heavy app-autostart burst — Discord/Spotify/Heroic). NOT caused by the whiskermenu pre-seed
  change (a panel restart happens every login regardless; the prior reactive version restarted twice).
  Directions to try: disable/adjust xfwm4 compositing under xrdp; xorgxrdp/xrdp damage or
  `use_damage`/backing-store options; force a full-screen invalidate shortly after session start
  (e.g. an autostart `xrefresh` once the panel + autostarts settle). Low priority — reconnect clears it.
- [ ] **Plasma X11: KWin/logout power-menu "Restart" needs two clicks** — Same first-click symptom
  in the Plasma **X11** session (separate mechanism from the XFCE fix above). Investigate the KDE
  logout/shutdown path — `ksmserver` / `org.kde.LogoutPrompt` / `org.kde.Shutdown` DBus + journal
  on first-vs-second click (likely the same class of first-invocation fade/grab race in the
  fullscreen logout greeter). Reproduce in a Plasma X11 session on gaming-pc.

- [ ] **distrobox for non-NixOS programs** — Add `customConfig.programs.distrobox.enable`. Enables running Arch/Ubuntu containers for software that resists NixOS packaging. Small scope.

- [ ] **Windows VM (QEMU/KVM)** — Enable `libvirtd` + `virt-manager` via a `customConfig.profiles.virtualization.enable` option. Includes UEFI (OVMF) support for Windows 11.

- [ ] **Winboat (Windows translation layer)** — Winboat is a newer Windows app translation layer for Linux. Needs research: check nixpkgs availability, or package it. Add to gaming profile or as a standalone option once viability is confirmed.

- [ ] **WSL2 dev shells guide** — Not a NixOS config change. Create `scripts/wsl2-setup.md` documenting: install Nix on WSL2 Ubuntu, run dev shells with `nix develop`, set up `usbipd-win` on Windows + `usbip` in WSL2 for USB passthrough (needed for embedded-linux and fpga-dev shells).

---

## XFCE (X11) + Windows 7 Theme

> New X11 desktop added as a coexisting login-session choice (rock-solid on NVIDIA;
> xfwm4/xfce4-panel make it a well-shaped Win7 canvas). Base env + a separate `windows7`
> theme, following the KDE/Hyprland functional-vs-theme paradigm. Iterated in `vm-sandbox`.
> Branch: `feat/xfce-windows7`. Full plan: staged M1–M5. Sandbox-only until M4 passes.
> Settled: vendor B00merang `Windows-7` (GTK+xfwm4) + reuse aero icons/cursors/sounds;
> fully declarative — every rebuild re-asserts the Nix-declared theme via `wipeXfconfForWin7`
> (the old `homeManager.themes.xfceOverride` toggle was removed; see the override task below).

- [ ] **M1 — base XFCE session boots** — `"xfce"` in `desktop.environments` enum;
  `modules/nixos/desktop/xfce.nix` (xserver + desktopManager.xfce + gtk portal + plugins);
  register in `desktop/default.nix`; `none`-path portal branch in `display-manager.nix`;
  sandbox wiring (`environments += "xfce"`, `defaultSession = mkForce "xfce"`). *(eval clean
  all 11 hosts; `xfce.desktop` xsession registers — needs in-person `testvm sandbox --clean`
  to confirm autologin lands in a working XFCE desktop)*
- [ ] **M2 — declarative xfconf plumbing** — `homeManager.themes.xfce` enum + `xfceOverride`
  option; `modules/home-manager/xfce/{default,functional}.nix` (reused `mkDesktopEntry`
  autostart + `mkDefault` xfconf seed); register in `home-manager/default.nix`. Go/no-go
  gate for the xfconf seed approach.
- [x] **M3 — Win7 visuals (xfwm4 + GTK + icons + cursor)** — `modules/nixos/themes/windows7-xfce/`
  (GTKAero GTK/xfwm4+icons derivation + aero-drop cursor derivation + XFCE-gated overlay,
  Segoe UI fonts installed without changing the system default);
  `modules/home-manager/themes/windows7-xfce/{default,theme,assets,xfconf}.nix`; register in
  `themes/default.nix`. **Switched B00merang→GTKAero** (B00merang's GTK3 CSS is pre-3.20 and
  renders stock on GTK 3.24; GTKAero is modern + bundles the Win7 Aero icon theme, so icons
  are done here, not deferred). Also fixed Ly to allow X11 sessions (`x_cmd` was hardcoded
  `/bin/false`). Verified natively on gaming-pc (widgets, icons, titlebars, font, cursor).
- [x] **M4 — panel/Start-menu + sounds + tray** — DONE. `panel.nix`: bottom taskbar
  (whiskermenu Start orb from SevenStart sprite cropped+trimmed 54x54→38x38, grouped window
  buttons, systray, xfce4-pulseaudio-plugin volume control, two-line clock, show-desktop);
  `keybindings.nix`: Super-tap → Start via xcape→Ctrl+Esc; `wallpaper.nix`: per-monitor via
  xrandr+xfconf login script; `sounds.nix` + `windows7-xfce-sounds` derivation: 'Windows 7'
  libcanberra theme (ORelio Faithful wavs, pinned; personal-use), login jingle self-unmutes
  by PID. Verified natively on gaming-pc. Notes: use full logout/login to test (not
  `xfce4-panel -r`, which deletes plugin rc); `xfceOverride` wipe covers `xfce-perchannel-xml/`
  AND `panel/`; on gaming-pc the default sink must be a proper FL/FR sink (jamesdsp_sink) —
  raw `pro-output-N` are unpositioned AUX and stereo players can't route to them; WirePlumber
  had `mute=yes` saved for the `paplay` app name (why the jingle was silent for so long).
- [ ] **M5 — fidelity + reproducibility pass** — refine `windows7-xfce/*` + `colors.nix`;
  reproducibility confirmed (theme re-asserts on every rebuild — went fully declarative,
  `xfceOverride` removed; see the override task below); side-by-side vs KDE aerotheme still TODO.
  Then revert sandbox `defaultSession` and consider real-host rollout.

### M6 — taskbar/tray polish + declarative options (post-M4 requests)

- [x] **Sounds: follow the last-set sink + volume** — Confirmed working. The login jingle plays
  via `paplay` (→ the last-set **default sink**) and sets the *stream-input* volume to `100%`,
  which is 100% **of the sink's current level** (sink-input volume is relative), so it plays at
  the user's last-set volume on the last-set sink. The only remaining "force" is the unmute
  (`set-sink-input-mute 0`), which just works around WirePlumber restoring `mute=yes` on the
  `paplay` app name — not a volume/sink override. Event sounds already follow the default sink.
- [x] **Tray: volume icon size + placement** — Shrunk panel `icon-size` 36→configurable 28
  (`xfcePanel.iconSize`); volume moved to the LEFT of the systray (which holds the network
  applet). Verified on gaming-pc.
- [x] **Declarative XFCE taskbar options (per-host, like KDE)** — Added
  `customConfig.homeManager.themes.xfcePanel.{pinnedApps,trayApplets,iconSize}`; `panel.nix`
  generates icon-only launcher plugins + their `.desktop` files + tray-applet autostarts from
  the options (open windows still show with labels in the tasklist). gaming-pc uses the rich
  blaney-mirroring set; Librewolf uses the Win7 Aero `internet-web-browser` (IE) icon.
- [x] **System tray applets (network/bluetooth/power/clipboard)** — `trayApplets` enum +
  autostarts (nm-applet, blueman, xfce4-power-manager, xfce4-clipman). Note: nm-applet only
  lists WiFi where a radio exists (gaming-pc is wired-only, so no WiFi menu there — works on
  hosts with a wireless card). Notifications are handled by xfce4-notifyd (already installed).
- [x] **Match blaney-pc's KDE pins on its XFCE** — Enabled `"xfce"` + `themes.xfce = "windows7"`
  on blaney-pc and set `xfcePanel.pinnedApps`/`trayApplets` mirroring its KDE set (kitty, Settings,
  Thunar, Chromium, Lutris, Heroic, Steam, Discord, Spotify, System Monitor, galculator,
  Polychromatic, input-remapper, OpenRGB, xpad-notes; tray network/bluetooth/power/clipboard).
  Eval-clean all hosts. XFCE wallpaper (F-15 aviation `xfceWallpaper`) verified rendering in
  `vm-blaney` (the SW mirror). *(PR open — real-hardware on-target test on blaney still pending:
  pick "Xfce Session" at Ly, confirm taskbar/icons + file-open defaults. NOTE the gaming-pc caveat
  below applies to blaney too — enabling XFCE there will likely break its KDE **Wayland**; blaney's
  KDE is X11-safe.)*

### M7 — XFCE session polish (startup/screensaver/lock/app theming)

- [x] **Spotify won't launch (taskbar + search)** — Real root cause: `NIXOS_OZONE_WL=1` is set
  globally (hyprland.nix) and leaks into the X11 XFCE session; Spotify's wrapper does
  `if NIXOS_OZONE_WL==1: unset DISPLAY`, so it can't reach X11. Fix: `xfce.nix` resets it via
  `services.xserver.displayManager.sessionCommands = "export NIXOS_OZONE_WL=0"` (X11-session
  scoped) — fixes both the taskbar launcher and Start-menu search, and any other Electron app.
  Taskbar Spotify launcher also carries `env NIXOS_OZONE_WL=0` as belt-and-suspenders. Verify
  on gaming-pc.

- [x] **Startup apps (declarative)** — Confirmed working: the shared
  `customConfig.desktop.autostart` (command/desktops) is consumed by
  `modules/home-manager/xfce/functional.nix` (filters `desktops` for `"xfce"`) and lands XFCE
  autostart entries end-to-end (verified on gaming-pc). The tray applets + wallpaper/sound
  scripts use the same autostart mechanism.
- [x] **XFCE "Segoe UI" silently falls back to Noto Sans** — `fc-match "Segoe UI"` → Noto Sans:
  `vista-fonts` (installed by `modules/nixos/themes/windows7-xfce/default.nix`) ships only
  Calibri/Cambria/Consolas/etc., NOT Segoe UI, so the whole Win7 look (GTK `Gtk/FontName = "Segoe
  UI 9"`, the xscreensaver dialog) rendered in Noto Sans. **Fixed (abe7a5e):** vendored the real
  Segoe UI family via a pinned `fetchFromGitHub` (`mrbvrz/segoe-ui-linux`, unfree — same posture as
  corefonts/vista-fonts) into a `segoe-ui` derivation added to `fonts.packages` in
  `windows7-xfce/default.nix`; the TTF's internal family name is literally "Segoe UI" so `fc-match`
  resolves it exactly (no fontconfig alias needed). Verified on gaming-pc: `fc-match "Segoe UI"` →
  `segoeui.ttf` (was Noto Sans), and the change is visible live in the XFCE session. **Follow-up
  still open:** the KDE `aerothemeplasma` theme had the identical gap — see the withdrawn
  follow-up below.
- [x] **KDE aerothemeplasma "Segoe UI" fallback** — *Withdrawn.* The theme is mothballed: no
  host selects `themes.kde = "windows7-alt"` any more (blaney-pc and gaming-pc dropped KDE
  entirely, optiplex and vm-sandbox moved to stock Breeze), so nothing renders those font
  declarations. If it is ever re-enabled, port the `segoe-ui` derivation from
  `windows7-xfce/default.nix` into `aerothemeplasma`'s `fonts.packages` at the same time.
- [x] **XFCE keyboard shortcuts (Hyprland/Win11 parity)** — Done: whole-file
  `xfce4-keyboard-shortcuts.xml` seeded from a single `binds` data structure in
  `keybindings.nix` (mirrors Hyprland app-launch binds via `hyprland.applications`; Win11
  fallbacks: Super+Arrows Aero snap, Super+L lock, Ctrl+Shift+Esc task manager, Super+D show
  desktop, Super+F files). Super+/ opens a themed yad cheatsheet generated from the same data.
  Alt+F4 close required routing Super+Q through `wmctrl` (xfwm4 allows one key per action).
  Verified on gaming-pc. Original notes below:
  only maps the Super-tap → Start menu (xcape). Bring a fuller shortcut set over, modeled on
  `hyprland/functional.nix`'s binds and/or Windows 11 defaults: launch terminal/browser/files,
  window move/resize/close/(un)maximize, workspace switch + move-window-to-workspace, screenshot,
  lock. xfwm4 window actions live in `xfce4-keyboard-shortcuts.xml` under `<xfwm4>`; app-launch
  binds under `/commands/custom/*`. Seed via idempotent `xfconf --create` (like the Start-key
  script) or a whole-file `xfce4-keyboard-shortcuts.xml`. **Get the exact keymap from the user**
  (Win11 Super+E / Super+arrows vs the Hyprland `mainMod` set) — user leans "like my Hyprland".
- [x] **Window snapping + grouping (KDE/Win11-like)** — Done: drag-to-snap + numpad quadrant
  tiling. `tile_on_move` is already xfwm4's default, so the real blocker was `wrap_windows=true`
  (default) siphoning the edge-drag into a workspace-move; set `wrap_windows=false` in the theme's
  `xfwm4.xml`. Drag → edge=half, corner=quadrant, top=maximize. Keyboard quadrants added to
  `keybindings.nix` as `Super+Num 7/9/1/3` (numpad diagonals → screen corners), with NumLock
  forced on via a `numlockx` autostart so the numpad emits `KP_7/9/1/3` (xfwm4 binds one
  accelerator per action, so only one NumLock state is bindable). Verified over xrdp on gaming-pc:
  drag-snap + numpad quadrants both work. **Snap *groups* dropped as agreed** — xfwm4 has no
  KWin/Win11 snap-group memory (linked pair / grouped restore / taskbar pairing) and no clean
  external tool; out of scope.
- [x] **Verify + finalize `win7-xfce-refresh`** — `refresh.nix` applies a `rebuild` to the live
  XFCE session without logout/reboot (drops xfconfd's stale cache, `xfsettingsd --replace`, SIGHUP
  xfwm4, re-run login panel bind, `xfdesktop --reload`). **Runtime-verified live over RDP on
  gaming-pc (2026-08-06):** panel returns visible, xsettings/keybinds/wallpaper reload, and the
  Win7 power flyout survives. The fix was the panel step: the original bespoke kill+relaunch skipped
  the whiskermenu-rc seed, so a mid-session refresh would bring the panel back without
  `command-logout` and regress the Start power button to the two-click dialog. Replaced it with the
  proven login path — `panel.nix`'s `bindScript` is now a named `win7-bind-panels` command (exposed
  via `home.packages`) that seeds the rc's then does a single `xfce4-panel -r`; `refresh.nix` step 4
  just calls it. "Unverified" caveats removed from `refresh.nix` + CLAUDE.md. Committed on
  `feat/xfce-windows7`.
- [x] **Win7 terminal icon for kitty (gaming-pc + blaney-pc)** — kitty ships `Icon=kitty`, which
  isn't in the "Windows 7 Aero" icon set, so it shows kitty's own logo in the Start menu / taskbar
  / titlebar. Alias `kitty` → the Aero terminal icon in the icon-alias step of
  `modules/nixos/themes/windows7-xfce/windows7-xfce-gtk.nix` (same mechanism as the
  org.xfce.*/galculator aliases), mapping to `utilities-terminal` — or vendor a dedicated Win7
  cmd/terminal PNG if a closer match is wanted. One change covers every win7-xfce host, since
  gaming-pc and blaney-pc both pin kitty with `icon = "kitty"`.
- [x] **Screensaver: match the Ly ASCII-gif** — Done via **xscreensaver** (not xfce4-screensaver,
  whose saver engine returns NULL for every theme on NixOS — garcon theme discovery is broken, even
  its own built-ins never render). `windows7-xfce/screensaver.nix` ships a stdlib-Python `.dur`
  player that replays the host's exact Ly animation (resolved from `displayManager.ly.animationFile`,
  same fallback as `ly-century-series-theme.nix`), embedded via `xterm -into $XSCREENSAVER_WINDOW`
  and sized per-monitor. xfce4-screensaver is disabled (autostart override) and DPMS handed to
  xscreensaver. **Requires setuid `xscreensaver-auth` wrapper + PAM service** (in `desktop/xfce.nix`,
  gated on the windows7 theme) or unlock fails with "Password initialization failed". Verified on
  gaming-pc: animation renders on both monitors, locks + unlocks.
- [x] **Screen lock + display-off timeouts** — Consumes `customConfig.desktop.idle`
  (`screensaverTimeout`/`lockTimeout`/`sleepTimeout`) in XFCE. Now owned by **xscreensaver**
  (`screensaver.nix`): saver at `screensaverTimeout`, lock at `lockTimeout`, DPMS off at
  `sleepTimeout`. xfce4-power-manager DPMS is disabled in `idle.nix` (xscreensaver clobbers
  `xset` DPMS on activate, so they must not both manage it). gaming-pc: 15/20/30 min.
- [x] **Thunar toolbar overlap bug** — Cause: the GTKAero theme's bundled `thunar.css` is tuned
  for pre-4.20 Thunar (hardcoded `entry { height:16px !important }`, negative toolbar margins,
  magic offsets); Thunar 4.20's redesigned toolbar made those overlap the command row. Fix:
  `windows7-xfce-gtk.nix` drops the `@import "thunar.css"` (Thunar now uses the normal
  Win7-themed widgets) + appends a sane toolbar-entry height. Verified on gaming-pc. (Follow-up
  if wanted: re-add just the Win7 breadcrumb/path-bar styling adapted for 4.20.)
- [x] **App-theming audit (is everything Win7?)** — Made XFCE standalone (self-sufficient without
  KDE) + closed icon gaps. `xfce.nix` now installs the categories XFCE's default suite omits:
  `xarchiver` (+`thunar-archive-plugin` for right-click extract), `xreader` (PDF), `galculator`,
  `mpv`, `xpad` (sticky notes) — all GTK3 so they inherit the Win7 theme. `windows7-xfce-gtk.nix`
  aliases app-specific `org.xfce.*`/`xarchiver`/`galculator`/`mpv` Icon= names to the Aero
  standard icons the theme ships (Start menu / taskbar / titlebar now Aero, not stock). Verified
  on gaming-pc (apps open themed; mime scoping below). *(icon-in-Start-menu visual spot-check
  still worth a glance)*
- [x] **XFCE default-app associations** — Opening a file in an XFCE session launches the themed
  apps (Thunar/Mousepad/Ristretto/Parole/Xreader/xarchiver) via `windows7-xfce/mimeapps.nix` →
  `~/.config/xfce-mimeapps.list` (read only when `XDG_CURRENT_DESKTOP=XFCE`, so KDE/Hyprland
  associations are untouched; unlisted types fall through to the host default set). Verified on
  gaming-pc: XFCE→themed apps, KDE→Okular/Gwenview/Dolphin/Kate (zero leakage).

- [x] **XFCE gaming: compositor stutter — auto-disable xfwm4 compositing for fullscreen games**
  ✅ REAL-MACHINE VERIFIED (2026-08-04, commit `86b2ba6`, War Thunder smooth after fresh login).
  On gaming-pc's XFCE (X11) Win7 session, games showed a high fps counter but choppy/stuttery
  motion. Root cause: xfwm4 compositing is on (Aero glass) with `vblank_mode=auto` while the
  multi-monitor X screen is mixed-refresh (LG 180Hz + Samsung portrait 60Hz) — the compositor
  paces composited (non-unredirected) games to a vblank, so 180fps presents on an uneven ~60Hz
  cadence. Confirmed live by manual isolation (`xfconf-query -c xfwm4 -p /general/use_compositing
  -s false` → smooth; also absent in Hyprland). NOT a driver/refresh regression and NOT fixable by
  rebasing main. **Final fix** (`modules/home-manager/themes/windows7-xfce/gaming-compositor.nix`):
  a reactive `xprop -spy` watcher (autostart in the XFCE session) drops `use_compositing` while a
  FULLSCREEN window is the active window and restores Aero glass otherwise — launcher-agnostic
  (Steam/Lutris/Heroic/native), zero per-game setup, ~free at rest. Applies to all win7-xfce hosts
  (gaming-pc, blaney-pc, vm-blaney) in their XFCE session only.
  **Superseded approach:** an earlier gamemode start/end hook (`gamemodeXfwmCompositor` in
  gaming.nix) was removed — `gamemoderun %command%` couldn't be triggered reliably from inside
  Steam's pressure-vessel sandbox (broke War Thunder's launch). gaming.nix keeps
  `programs.gamemode.enable/enableRenice` for the CPU-governor benefit only.
  Known limitation: borderless/override-redirect games that don't set `_NET_WM_STATE_FULLSCREEN`
  won't be detected. Robustness follow-up (not blocking): if `xprop -spy` dies mid-game the watcher
  exits with compositing left off — consider a respawn loop / EXIT-trap restore / systemd user
  service with `Restart=on-failure`.
- [ ] **KNOWN ISSUE — enabling XFCE breaks KDE *Wayland* on NVIDIA hosts** — Adding `"xfce"` to
  `environments` forces `services.xserver.enable` system-wide, which breaks the KDE Plasma
  **Wayland** session on gaming-pc's NVIDIA-open + unused-AMD-iGPU box (kwin_wayland: `Atomic
  modeset test failed! Permission denied` / `Failed to find a working output layer configuration`
  → white cursor then black). **Hyprland (Wayland) and Plasma X11 both work.** Confirmed by
  branch-vs-`main` rebuild (main = no XFCE = Wayland works). **Decision (2026-07-27): keep XFCE,
  use the Plasma (X11) session for KDE on gaming-pc.** Likely real root cause is the NVIDIA
  **open** kernel module (gaming-pc is the only host on `open = true`; blaney + all others use
  proprietary — so blaney probably won't hit this). Optional future lever to reclaim KDE Wayland:
  flip gaming-pc to `hardware.nvidia.open = false` (proprietary), rebuild+reboot, verify KDE
  Wayland works + Plymouth splash still renders + Hyprland fine — one-line, reversible,
  gaming-pc-only. See memory `xfce-breaks-kde-wayland-gaming-pc`.

- [x] **Test xfceOverride re-assertion → went fully declarative (option removed)** — Verified ON
  end-to-end on gaming-pc: unpinned System Settings from the taskbar, rebuild's
  `wipeXfconfForWin7` (entryBefore linkGeneration) wiped `~/.config/xfce4/{xfconf/xfce-perchannel-xml,panel}`
  and reseeded the declared theme → the pin was restored in all 4 panels (verified on disk +
  visually), no `.hm-backup` litter. The OFF side did **not** match its intended semantics: the
  user-facing channels (`xfce4-panel` + launchers, `xfce4-power-manager`) are `xdg.configFile`
  symlinks HM relinks on *every* activation regardless of the toggle, so OFF re-asserted them
  too (only the seed-if-absent whiskermenu favorites persisted). Decision (lando): the intended
  "enforce look, persist user GUI settings" split is feasible but a moderate refactor with
  seed-once drift; instead **go fully declarative** — removed `homeManager.themes.xfceOverride`
  entirely and made `wipeXfconfForWin7` unconditional so every rebuild re-asserts the Nix-declared
  theme (pins/tray/wallpaper/monitors/power via `customConfig`). Byte-identical system derivation
  on gaming-pc (was already `xfceOverride=true`), so behavior is unchanged from the verified ON.
  Committed on `feat/xfce-windows7`.

- [x] **Theme the xscreensaver unlock dialog like Windows 7** — Aero light-blue/white palette
  applied. **Key gotcha:** xscreensaver 6's unlock dialog is raw Xlib and reads its theme ONLY
  from the `XScreenSaver` **app-defaults** file — NOT `~/.xscreensaver`, NOT xrdb/RESOURCE_MANAGER
  (per jwz's FAQ). Worse, it uses the FIRST occurrence of each resource and ignores anything after
  the file's trailing "xrdb-prevention kludge" comment, so **appending doesn't work** — the built-in
  `default` dialogTheme values must be rewritten **in place**. Implemented by `overrideAttrs`-ing
  `pkgs.xscreensaver` in `modules/nixos/themes/windows7-xfce/default.nix` (a `sed -i` over the
  `*default.Dialog.*` + `*Dialog.*Font` lines → aero-blue heading/labels, white password field,
  subtle bevel, aero thermometer). The overlay-patched package is used by both the HM daemon
  (`screensaver.nix`) and the setuid `xscreensaver-auth` wrapper (`nixos/desktop/xfce.nix`).
  Verified via `xscreensaver-auth --splash` screenshot: background sampled `#e9f0fa` ≈ configured
  `#eaf1fb` (splash shares the `*default.Dialog.*` resources with the unlock dialog). Limits: the
  big xscreensaver flame **logo is compiled-in** (can't be swapped for a Win7 orb — only its
  background is themed), and "Segoe UI" falls back to Noto Sans (see font-gap task below).

---

## SDDM

- [ ] **SDDM: per-orientation theme layout for vertical monitors** — The sddm-astronaut theme is shared across all monitors but vertical/portrait monitors need layout adjustments. Goals: different wallpaper/background per monitor orientation, repositioned clock and login prompt (centered vertically for portrait), potentially larger font for the narrow portrait width. Requires either forking/patching the sddm-astronaut theme QML or finding a theme that supports per-screen layout overrides. Scope: research SDDM multi-screen QML theming, then implement as a `customConfig.desktop.displayManager.sddm.portraitLayout` option.

---

## KDE Themes

- [ ] **Retire aerothemeplasma; drop KDE from gaming-pc and blaney-pc** *(PR open — needs in-person test on blaney-pc and optiplex)* — AeroThemePlasma is mothballed: modules kept in-tree, selected by no host, so its gated overlay never applies, the three gitgud sources are never fetched, and its ~9 C++ derivations are neither built nor present on `pkgs` (CI's aero target list removed — it would now be an *evaluation* error). Its rev is versioned against the Plasma release and upstream split the KWin half into separate repos at `Plasma/6.6`, which made it a build-breaking cost on every release upgrade for a look the XFCE theme delivers without compiling anything. gaming-pc and blaney-pc now run `environments = [ "hyprland" "xfce" ]`; optiplex and vm-sandbox moved to `themes.kde = "default"` (stock Breeze) and keep KDE; vm-blaney mirrors blaney-pc. Two couplings had to be broken first, both silent: `apps.defaultSet = "kde"` pointed every image/PDF/archive/audio/terminal MIME default at gwenview/okular/ark/elisa/konsole, which arrived *only* as a side effect of `services.desktopManager.plasma6.enable` — now installed by `customConfig.apps.kdeSuite` (`modules/nixos/apps/kde-suite.nix`), on by default for `defaultSet = "kde"` **or** `"kde"` in `desktop.environments` so no host regresses; and `partydeckCondition` required `"kde"`, which would have deleted partydeck/gamescope-kbm/gamescope from gaming-pc silently. The KDE term is gone from that condition, but partydeck is now explicitly **off** on both hosts: it is not built against KWin, yet its `enable_kwin_script` default makes a launch abort without one, and nobody was using it — see the Hyprland section for what re-enabling needs. `gamescope` itself is unaffected (it comes from `iw4x.nix` and Steam). Verified on gaming-pc.

- [x] **aerothemeplasma: upstream as standalone flake** — *Withdrawn.* The theme is mothballed rather than maintained: no host selects `themes.kde = "windows7-alt"`, the gated overlay in `plasma-system.nix` is never applied, and CI no longer builds its derivations. Upstreaming a package we do not use is not worth the coordination. The reason it was dropped is the same reason it would be hard to publish: its rev is versioned against the Plasma release, and since `Plasma/6.6` upstream split the KWin half into separate repositories. See `docs/theming.md`.

---

## KDE

- [x] **KDE bigsur: auto light/dark with time of day** — Use KDE Plasma 6's built-in automatic dark/light switching (sunset/sunrise). Configure via plasma-manager. First verify whether the bigsur nixpkgs theme includes both light and dark variants.

- [ ] **KDE captive portal auto-open** — Public wifi landing pages don't automatically open in KDE. Enable NetworkManager's connectivity check (`networking.networkmanager.connectionConfig`) and/or ensure `plasma-nm` captive portal detection is active so the browser launches automatically when a captive portal is detected.

---

## Hyprland

- [ ] **partydeck split-screen tiling on Hyprland** — partydeck was turned off on gaming-pc and blaney-pc when KDE was dropped (see the KDE Themes entry); re-enable it once the tiling works without KWin. It is not a build-time dependency on Plasma: `customConfig.programs.partydeck.enable = true` builds and runs fine today. The blocker is that upstream's `enable_kwin_script` defaults to **true** (`src/app/config.rs`) and `src/launch.rs` calls `kwin_dbus_start_script(...)` with `?`, so with no `org.kde.KWin` on the bus the launch **aborts** instead of degrading. Unticking it launches the instances but tiles nothing — you place every window by hand. (`--kwin`, the other escape hatch in `src/main.rs`, shells out to a nested `kwin_wayland`, which a non-Plasma host does not have.)

  The port is small and needs no upstream patch. `res/splitscreen_kwin.js` is ~50 lines: collect windows whose `resourceClass` is `gamescope` or `gamescope-kbm`, count them per output, then set each one's geometry from fixed fraction tables for 1–4 players (`x`/`y`/`width`/`height` arrays at the top of the file). The Hyprland equivalent is `hyprctl -j clients` → filter `.class == "gamescope"` → `hyprctl dispatch togglefloating`, then `movewindowpixel` / `resizewindowpixel` against each `address:0x…`, with the same fraction tables and `hyprctl -j monitors` for the per-output split. Ship it as a script in `modules/home-manager/hyprland/` (or a `windowrulev2` set if per-instance matching turns out to be enough) and untick `enable_kwin_script` in partydeck's own config so its launch path stops calling D-Bus.

  Worth checking first whether upstream has since grown a non-KDE backend — that would make this a config change rather than a script. Note `gamescope-kbm` is a source-built fork that has broken on nixpkgs bumps before (vendored wlroots, `-Werror`), so re-enabling partydeck also puts that back in the build path.

- [x] **Hyprland lid close lock bug** — *(PR [#25](https://github.com/landonreekstin/nixos-config/pull/25))* Replaced swaylock+swayidle with hyprlock+hypridle. Root cause of lock crash: hyprlock's `screenshot` background path crashed when launched via `before_sleep_cmd` because the compositor was already tearing down outputs. Fixed by switching to a static wallpaper. Also set `no_fade_in = true` so input is immediately ready on manual lock.

- [x] **Refactor exec shortcuts to customConfig variables** — Superseded and completed by `customConfig.apps.programs.<role>`, which declares each user application once as a linked `package` + `command` (+ `exe`/`args`). Keybindings, the waybar launcher, the weather widget and the TUI `.desktop` wrappers all derive from it, and the Hyprland module no longer installs user applications — setting a role's `package = null` drops the install, the closure reference and the keybind together.

- [x] **All keybind functionality** — Audit and fill out missing keybindings in hyprland/functional.nix: window focus/move/resize (vim keys), workspace management, screenshot (grim+slurp), clipboard (cliphist), screen lock (swaylock), brightness, volume.

- [x] **Power/logout menu (wlogout)** — Add `wlogout` with a keybind (e.g. `super+escape`). Style it to match the active Hyprland theme.

- [ ] **Neovim full managed config** — Create a Home Manager neovim module. Goals: LSP (nixd, lua_ls, pyright, clangd), Treesitter, telescope, which-key, oil.nvim (file manager), lualine, lazy.nvim plugin manager. Full lua config managed declaratively. Enable via `customConfig.programs.neovim.enable`.

- [x] **Keyboard shortcut cheatsheet (Super+/)** — Bind `super+/` to open a wofi popup listing all current Hyprland keybindings. True "show while holding mod" behavior is complex; a popup is the practical v1.

- [ ] **Enable/disable monitors keybind** — Bind a key to `hyprctl dispatch dpms toggle` for toggling monitor power. Useful for multi-monitor setups.

- [ ] **Games in true fullscreen (windowrules)** — Add Hyprland `windowrule` entries to force fullscreen for Steam game windows. Prevents Wayland compositor overhead during gameplay.

- [ ] **Workspace arrange preset** — Shell script using `hyprctl` to open a defined set of apps into specific workspaces (e.g. workspace 1: terminal + browser, workspace 2: editor, workspace 3: music). Invocable by keybind or autostart.


---

## Waybar

- [x] **Century Series: battery percentage gradient** — The existing Waybar battery module changes text/icon at low/AC states. Extend it to show a continuous color gradient as percentage changes: green (100%) → yellow (~50%) → orange (~25%) → red (~10%). Implement via a custom script or `format-icons` array that covers enough steps to appear smooth. Apply to any host with a battery (gated on `customConfig.hardware.isLaptop` or battery presence detection).

- [ ] **Dynamic audio icons by output device** — Replace the static pulseaudio module with a custom script that detects the current PipeWire sink (headphones vs. speakers vs. USB DAC) and shows a matching icon.

- [x] **Gammastep toggle module** — Add a Waybar custom module that toggles gammastep on/off (or cycles through off → warm → very warm presets). Click to toggle, scroll to adjust temperature.

- [x] **Waybar screen + keyboard brightness modules** — Add Waybar modules showing current screen brightness (via `brightnessctl`) and keyboard backlight brightness (via `asusctl`), each with appropriate icons. Clicking or scrolling should adjust the value. Scope to hosts with Hyprland (gaming-pc, asus-laptop).

- [x] **Waybar network: replace LINK with networkmanager_dmenu** — The current network module click action only shows the active adapter. Replace with `networkmanager_dmenu` so clicking opens a rofi-based wifi/wired picker for connecting to and managing networks. Theme the dmenu instance to match the Century Series aesthetic (phosphor green on black, monospace, MFD borders). *(First landed, then reverted by `d815714` which dropped the whole `network` module in favour of the nm-applet tray icon. Re-done on `feat/waybar-wifi-picker` as an opt-in `hardware.wifi.waybar.enable` widget scoped to `wl*`, so it no longer duplicates ethernet state on wired hosts.)*

---

## Browsers

- [x] **Librewolf profile preset** — Delivered as `customConfig.homeManager.librewolf`, not as the `preset = "privacy"` enum on `customConfig.programs.firefox` described here. Superseded by the browser preset work below.

- [x] **Declarative Firefox as a Librewolf alternative** — `customConfig.homeManager.browser.{firefox,librewolf}` with two independent layers (`privacy`, `personal`) sharing one preset set in `modules/home-manager/programs/browser/`. Ports LibreWolf's `mozilla.cfg` and `policies.json` onto plain Firefox while keeping saved logins, Widevine and cookies-across-restarts. *(PR open — needs in-person verification.)*

- [x] **Prove Firefox is a full Librewolf replacement on gaming-pc** — all seven checks in `docs/browsers.md` passed on 2026-09-15 (chrome theme, Widevine/Prime playback, `.lan`, saved logins surviving a restart, DDG No-AI + `@np`/`@no`/`@hm`/`@gh`, the sops-backed bookmarks, and both launchers). Super+B moved to Firefox; Librewolf stays installed as an unmanaged fallback.

- [ ] **Migrate saved logins to the Firefox profile** — 6 logins live only in `~/.librewolf/rbb3lgdy.default` (jellyfin/jellyseerr/radarr/sonarr `.lan`, Google, Southwest). Copy `logins.json` + `key4.db` with both browsers closed, or re-enter via Bitwarden. Not declarable.

- [ ] **Let insideabush pick his own bookmarks** — `hosts/blaney-pc/home.nix` ships a placeholder starter set (`personal.bookmarks.extra`, `sharedTree = false`). Bookmarks are user-facing behaviour, which per `docs/hosts/blaney-pc.md` is his call, not Claude's. Write a `docs/runbooks/blaney/` task that asks him what he wants on the toolbar, then fold the answer in.

- [ ] **Decide whether Firefox takes over on blaney-pc** — it is installed alongside Flatpak Chromium there, which still owns Super+B, the KDE/XFCE default and the panel pin. Switch only after it has been seen working on that machine.

- [ ] **Move optiplex and asus-m15 off Librewolf** — the two hosts commit `2003524` had to firefight with `unstable-override`. Both can take `customConfig.homeManager.browser.firefox` once the gaming-pc soak proves it out. Needs in-person verification on each.

- [ ] **Roll search + containers out to the Librewolf hosts** — optiplex and vm-sandbox set `personal.search.enable = false` and `personal.containers.enable = false` because `search.force`/`containersForce` rewrite an existing hand-made profile. They also pin `privacy.sanitizeOnShutdown = true` to preserve today's behaviour. Revisit each in person.

---

## Century Series Theme (Hyprland)

> **Note:** Substantial work already exists in the `dev-century-series-theme` branch. Review and merge/rebase that branch before starting any of these tasks rather than starting from scratch.

- [ ] **Theme rofi to look like MFD** — Style rofi-wayland with CSS to match the Century Series aesthetic: phosphor green on instrument-panel black, monospace font, MFD-style borders. Replace wofi after the rofi migration above.

- [x] **Century Series rofi: matched text invisible when selected** — When an item is selected in rofi, the highlighted matching characters are the same color as the selection box background, making them invisible. Fix the rofi CSS theme so matched/highlighted characters use a contrasting color (e.g. bright amber or white) within the selected row.

- [x] **Theme swaylock** — Configure swaylock to match Century Series: dark background, amber/green text, MFD-style layout.

- [x] **Theme apps (btop, yazi)** — Apply Century Series color scheme to btop (custom theme file) and yazi (theme.toml). Phosphor green on black.

- [x] **Bash prompt color/style via customConfig** — Add `customConfig.homeManager.themes.bashPrompt` (color, style). Century Series default: amber PS1 with hostname and git branch. Override-able per host.

- [x] **QT and GTK themes** — GTK set to Adwaita-dark with Papirus-Dark icons. QT theming intentionally omitted: hosts with both KDE and Hyprland use KDE's Plasma theme for QT apps, and Hyprland-focused apps (kitty, wofi, waybar, yazi) are GTK or terminal-based.

- [ ] **Audio output selection widget** — A rofi menu listing available PipeWire sinks, selecting one switches the default output. Invocable from Waybar or keybind.

- [x] **Engine power switch (wlogout styled)** — Style wlogout to look like aviation engine controls: shutdown = engine cut, restart = engine restart, logout = eject. Custom icons and CSS matching Century Series.

- [ ] **Additional wallpapers** — Curate a set of aviation/cockpit wallpapers for Century Series. Add to `customConfig.homeManager.themes.wallpaper` options or a wallpaper rotation list.

---

## Secrets Management (sops-nix)

> Core infrastructure is on `main`. Tasks here are sequenced — the age key collection task (first) unblocks most of the rest.

### Prerequisites

- [x] **Collect age keys for primary hosts** — Run `cat /etc/ssh/ssh_host_ed25519_key.pub | ssh-to-age` and replace placeholders in `.sops.yaml`. Done: gaming-pc, optiplex, optiplex-nas. Remaining hosts (blaney-pc, justus-pc, asus-m15, atl-mini-pc) are off-network and working fine without sops — collect if/when needed.

### Declarative User Passwords (High Value)

- [ ] **User passwords via sops** — Use `customConfig.user.sopsPasswordEnable = true` and create encrypted `secrets/<host>.yaml` with `user-password-hash` key. Infrastructure complete: shared option wires `hashedPasswordFile` and sets `mutableUsers = false`. *(Done: gaming-pc, optiplex, optiplex-nas. Off-network hosts deferred.)*

### Service Secrets

- [x] **media-linker API keys → sops (optiplex-nas)** — The media-linker service reads `JELLYSEERR_API_KEY`, `RADARR_API_KEY`, and `SONARR_API_KEY` from `/root/secrets/media-linker.env`. Migrate to a sops secret file: encrypt the env file as `secrets/optiplex-nas.yaml`, expose it via `sops.secrets.media-linker-env` with `owner = "root"`, and update `customConfig.homelab.mediaLinker.envFile` (currently set in common-options.nix) to point to `config.sops.secrets.media-linker-env.path`. Removes the manual file creation step from optiplex-nas setup.

- [ ] **atl-mini-pc WireGuard server private key → sops** — The WireGuard server config on atl-mini-pc references `/etc/nixos/secrets/wireguard/server-privatekey` (currently disabled). Before enabling, migrate to sops: add a `wireguard-server-private-key` secret to `secrets/atl-mini-pc.yaml`, update `customConfig.services.wireguard.server.privateKeyFile` to use `config.sops.secrets.wireguard-server-private-key.path`. Mirror the pattern already used for the asus-laptop client key.

### Install Script Integration

- [ ] **install-new-host.sh: sops bootstrapping** — When a new host is installed, its SSH host key is generated but its age key isn't yet in `.sops.yaml`. Add a post-install step (or a separate `scripts/add-host-key.sh`) that: (1) reads the new host's SSH ed25519 public key, (2) converts it to age via `ssh-to-age`, (3) adds it to `.sops.yaml` under the right host anchor and creation rules, (4) re-encrypts any `secrets/common.yaml` to include the new host. This must run on the admin machine (gaming-pc) since it needs the age admin key.

### Not Suitable for sops (Reference)

- **optiplex-nas LUKS key** — The LUKS key at `/root/secrets/private_luks.key` is needed at initrd time, before sops-nix activates. Keep using `boot.initrd.secrets` as-is. If reproducible initrd secrets are ever needed, evaluate `systemd-cryptenroll` with a TPM2 or FIDO2 key instead.
- **WireGuard peer public keys / endpoint IPs** — Public keys are not secret by design. The endpoint IP is not a credential, but it is home-identifying, so since 2026-12-19 it lives in the private repo (`values.nix`) and in blaney-pc/atl-mini-pc sops files, not in this public tree.
