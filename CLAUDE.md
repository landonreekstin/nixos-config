# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

This is a modular NixOS configuration flake that manages multiple hosts with shared modules. The configuration uses a custom options system (`customConfig`) to provide type-safe, declarative configuration across all hosts.

## Reference Docs

`CLAUDE.md` holds the rules and lookups needed for *everyday* work. Deeper material lives
in `docs/` — read the matching file when the task calls for it:

| Doc | Read it when |
|---|---|
| [docs/architecture.md](docs/architecture.md) | adding a host file, deciding where an option is *declared*, or refactoring/moving config (incl. the no-op proof recipes) |
| [docs/theming.md](docs/theming.md) | Plasma / SDDM / Hyprland themes, or any `modules/home-manager/themes/*` work |
| [docs/networking.md](docs/networking.md) | the OpenBSD firewall, WireGuard peers, port forwards, `.lan` DNS, NAS addressing, wake-on-LAN (public copy; the full one with peer names, MACs and the WAN IP is `~/nixos-private/docs/networking.md`) |
| [private-stub/README.md](private-stub/README.md) | a sops secret, the WAN IP or another private value: they live in the private repo `lando/nixos-private` (`~/nixos-private`), swapped in for the stub `private` input by `rebuild`/`update`. Never add a secret or home-identifying value to this public repo |
| [docs/flake-updates.md](docs/flake-updates.md) | starting a **gaming-pc-only feature** (branch from `update/*`), blocking / fixing / explaining a weekly `update/*` PR, beta-host tracking, or a **NixOS release upgrade** (25.11 → 26.05 and the next one) |
| [docs/test-vms-and-ci.md](docs/test-vms-and-ci.md) | using `vm-sandbox` / `vm-blaney`, **driving a VM headlessly to screenshot a GUI change over SSH**, or changing the CI workflow / NAS runner |
| [docs/remote-xfce-rdp.md](docs/remote-xfce-rdp.md) | XFCE-over-xrdp work, or a `rebuild` that didn't visibly change a live XFCE session |
| [docs/installation.md](docs/installation.md) | deploying a new host or re-installing an existing one |
| [docs/hosts/blaney-pc.md](docs/hosts/blaney-pc.md) | the session is on `blaney-pc` (user `insideabush`), or writing a `docs/runbooks/blaney/` task |
| [docs/hosts/blaney-vibe-projects.md](docs/hosts/blaney-vibe-projects.md) | the `vibe` command, a language toolchain for one of insideabush's own app projects, or packaging one of his finished apps |
| [docs/companion-repos.md](docs/companion-repos.md) | bumping the pin of a package sourced from another of our repos |
| [docs/browsers.md](docs/browsers.md) | Firefox / LibreWolf presets, `customConfig.homeManager.browser`, the bookmark-secrets path, or Bitwarden autofill (extensions, desktop-app link, the Super+Shift+P picker) |
| [docs/subtitles.md](docs/subtitles.md) | subtitles for Jellyfin, Bazarr config/providers, or the `bazarr-provision` unit |
| [docs/music.md](docs/music.md) | anything music: Lidarr, Navidrome, Ombi requests, slskd/Soulseek, or the `soularr` bridge |
| [docs/audiobooks.md](docs/audiobooks.md) | anything audiobooks: AudioBookRequest (requests, user accounts), Bookshelf (the Readarr fork), Audiobookshelf, the self-hosted rreading-glasses metadata proxy, or the yearly Hardcover token renewal |
| [docs/parallel-sessions.md](docs/parallel-sessions.md) | another session is working on this config at the same time, or a `rebuild` was REFUSED because another worktree owns the live system |
| [docs/vr.md](docs/vr.md) | the Quest 2 / WiVRn VR setup on gaming-pc, `vr-connect`, `dcs-vr-setup`, or a WiVRn version bump failing eval |
| [docs/reverse-engineering.md](docs/reverse-engineering.md) | REA / Ghidra, the `re` launcher or `~/reverse-engineering` workspace, or bumping the pinned `rea-agents` version |
| [docs/gamedev.md](docs/gamedev.md) | the `gd` launcher, `~/gamedev`, the gamedev skills plugin (bumping its pin), engine toolchains, or `play-on-desktop` |
| [docs/xbox360.md](docs/xbox360.md) | the "Xbox 360 Dashboard" session: its Quickshell shell, dashboard menus, app workspaces, controller daemon, Guide or pages |
| [docs/comfyui.md](docs/comfyui.md) | ComfyUI on gaming-pc: who can reach it, where models go (never in Nix/git), or bumping its container image |
| [docs/local-llm.md](docs/local-llm.md) | the offline local LLM on gaming-pc (Ollama, Open WebUI, opencode): `llm-pull`, what fits in VRAM, who can reach it |
| [docs/simplex.md](docs/simplex.md) | SimpleX Chat on gaming-pc / blaney-pc: its data on `private-local`, and why it won't open while that is locked |
| [docs/security.md](docs/security.md) | the security alerts on ntfy (SSH logins, new listening ports, reboot needed): what one means, `security-ack`, enabling `securityMonitor` on a host |
| [docs/forgejo.md](docs/forgejo.md) | our own git server on mini-server (Forgejo, `http://192.168.1.76:3000`): accounts, `tea`, branch protection, moving a repo off GitHub |
| [docs/signal-calendar.md](docs/signal-calendar.md) | Signal chats → Radicale calendar proposals (`signal-calendar` on mini-server), or Radicale's write-only service accounts |
| [docs/self-hosted-apps.md](docs/self-hosted-apps.md) | self-hosting the services that replace Google on lando's GrapheneOS phone (Radicale, Memos, linkding, Immich): which host, and how the phone reaches them |
| [docs/hermes.md](docs/hermes.md) | the Hermes Agent assistant on mini-server: its Signal link, Gmail drafts, guardrails, lamp control / morning brief / wake planning, which LLM it uses (gaming-pc Ollama, no fallback), or its Webapp at `hermes.lan` (browser, Hermes Desktop, the phone; why Hermes Mobile can't connect) |
| [docs/voice-assistant.md](docs/voice-assistant.md) | the voice assistant on the bedroom speaker and lando's phone: local AI with Google as backup, its tools (alarms, reminders, calendar, calls, search), prompt, or phone settings for it |
| [docs/home-assistant.md](docs/home-assistant.md) | any Home Assistant work on mini-server: **Claude's admin API access (`ha-api` / `ha-ws`, root-only)** for integrations, users, people and dashboards, how the lamp automations work, and what Nix owns vs HA's own storage |
| [docs/location-sharing.md](docs/location-sharing.md) | sharing location between lando's GrapheneOS phone and em's iPhone: OwnTracks + Mosquitto, the HA "Where's lando?" script and its ntfy alert, or phone settings for it |

## Choosing the Right Host to Work On

**At the start of a session, before diving in, check whether the task is better handled natively on a different host** — many features/fixes can only be rebuilt, tested, and verified on the machine that actually runs the affected component. If the current host isn't the ideal one, say so and recommend switching before doing the work, rather than making a change that can't be verified here.

Rough guide for the three commonly-used hosts:

- **gaming-pc** — primary desktop (KDE + Hyprland) and beta-tester host. Best for: desktop environments, Hyprland/Waybar/theme work, SDDM/display-manager, gaming profile, general development, and anything needing a display to verify.
- **optiplex-nas** — headless homelab NAS. Best for: Jellyfin, Samba, the *arr stack, mediaLinker, media/storage layout, and homelab service config.
- **mini-server** — headless server on the server LAN (behind optiplex-fw). Best for: Home Assistant, Wyoming voice satellite, the game-control dashboard, and game servers.

When a task clearly belongs to another host (e.g. a Jellyfin tweak while on gaming-pc), recommend the user start the session there so it can be verified in place. Cross-machine changes that genuinely can't be tested on the current host follow the branch → PR → verify-on-target workflow below.

## Development Commands

### Running as sudo (Claude Code)

When Claude Code is launched with `sudo`, it inherits `SSH_AUTH_SOCK` from the parent session, but the SSH key may not be loaded into the agent yet. Before any `git push` or SSH operation, check if the key is available:

```bash
ssh-add -l 2>/dev/null || ssh-add /home/lando/.ssh/id_ed25519
```

This is a no-op if the key is already loaded.

**Root on the servers** (optiplex-fw, optiplex-nas, mini-server): lando's own account needs
a password for `doas`/`sudo` there, which Claude cannot type. Claude uses the root-only aliases
`ssh fw-ops` / `nas-ops` / `mini-ops` (user `claude-ops`, passwordless root), which work
**only while lando has run `grant-claude [8h]`** on gaming-pc. If they answer
`Permission denied (publickey)`, ask lando to run `grant-claude`; never try to work around
it. See [docs/security.md](docs/security.md#claudes-access-to-the-servers).

**File ownership**: When running as sudo, `$USER` resolves to `root`, not `lando`. Always use the explicit path:

```bash
sudo chown -R lando:users /home/lando/nixos-config
```

Never use `sudo chown -R $USER:users ~/nixos-config` — both `$USER` and `~` expand to root when running as sudo, making it a no-op or targeting the wrong path.

**Git identity**: When making commits or pushes as sudo, git may not inherit the correct user config. Set identity explicitly if needed:

```bash
git -c user.name="lando" -c user.email="landonreekstin@gmail.com" commit ...
```

Or verify the git config is set correctly before committing:
```bash
git config user.name   # should be: lando
git config user.email  # should be: landonreekstin@gmail.com
```

### System Management
- `wt` - List/create/remove the parallel worktrees, and show which one owns the live system
- `rebuild` - Rebuild the host configuration from the worktree you are standing in
  (`--take` to activate from a worktree that doesn't currently own the system)
- `update` - Pull the latest config onto the branch the host tracks (`main`; the newest `update/*` on the beta host), moving it back if it is on another branch. Uncommitted changes: asks stash / commit to a branch / discard in a terminal, stashes otherwise (`update:<branch>`), and restores them when the branch did not change. `--no-prompt` for unattended runs
- `flake-update` - Update flake inputs (requires `updateCmdPermission` enabled)
- `upgrade` - Update flake inputs and rebuild system in one command
- `update-shutdown` - Pull the latest config, rebuild, then power off — the weekly auto-update on demand. (`rebuild-shutdown` is the one that rebuilds *without* pulling.)
- `post-install` - Complete initial setup after fresh NixOS installation
- `landon-todo` - lando's hosts only (`modules/nixos/common/lando-commands.nix`): numbered menu of the runbooks in `docs/runbooks/lando/`, opens Claude on the chosen one. The counterpart to `blaney-todo`. See [its README](docs/runbooks/lando/README.md).

#### blaney-pc-only commands (gated to the `insideabush` user)
Defined in their own module, `modules/nixos/common/blaney-commands.nix` (gated on `cfg.user.name == "insideabush"`). **New or changed blaney commands go there, never in `commands.nix`** (shared by every host) — see [His commands](docs/hosts/blaney-pc.md#his-commands):
- `smart-rebuild` / `claude-rebuild-failed` - Launch `claude` to get him back to a working `main` (saving any work in progress), or to fix a failed rebuild on the current branch and open a PR.
- `branch-switch` - Numbered-menu branch picker: fetches, lists all branches (main first), stashes current changes (tagged with their source branch), checks out the chosen branch, offers to restore a stash saved for that branch, then rebuilds. On rebuild failure it points the user at `smart-rebuild` / `claude-rebuild-failed`.
- `blaney-todo` - Numbered-menu task picker: fetches `origin/main`, lists the runbooks in `docs/runbooks/blaney/`, and launches `claude` on the chosen one with a blaney-pc preface prompt — either interactively, or as a walk-away run (`blaney-todo-unattended`: Claude works it alone in auto mode, opens a PR, then `update-shutdown`; also offered by the shutdown dialog). See [Runbooks as blaney-pc tasks](docs/hosts/blaney-pc.md#runbooks-as-blaney-pc-tasks).
- `vibe` - Numbered-menu front door for insideabush's **own** app projects (vibe-coded apps in `~/projects/<slug>`): start a new one, or re-open an existing one and either resume its last chat, browse older chats, or start a fresh one. Unlike the commands above this one is gated on `customConfig.programs.vibeProjects.enable` and defined in `modules/nixos/programs/vibe-projects.nix`. His project repos are local-only or on his own GitHub (never vendored here), he commits to their `main` directly, and each session first rebases his config onto `main`; this repo's rules are unchanged. See [docs/hosts/blaney-vibe-projects.md](docs/hosts/blaney-vibe-projects.md).
- `vibe` → **"Change or fix something on your computer"** - The blaney-pc config chat (formerly the `ccn` command; everything insideabush does with Claude starts at `vibe`): start a new chat (his request typed straight in), pick up the last one, or browse older ones. Every chat it opens gets the blaney-pc rules plus a "catch up with GitHub first" procedure via `--append-system-prompt` (`ccnRules` / `configChat` in `blaney-commands.nix`, handed to `vibe` via `programs.vibeProjects.configChat`). `ccn`/`ccnc`/`ccnr` there are deprecated shims that open `vibe`. See [Claude in the config](docs/hosts/blaney-pc.md#claude-in-the-config-vibe--change-or-fix-something-on-your-computer).
- `add-notes` / `work-notes` - A notes list (`~/notes-list.txt`): `add-notes` is a typing box that appends each line as `[ ] <note>`; `work-notes` (run in a second terminal, as root via sudo) has Claude work the oldest waiting note unattended (`claude -p`, auto mode), marking it `[~]`/`[x]`/`[!]`, then waits for more. All of a day's notes stack on one `blaney/notes-<date>` branch with one PR.
- `blaney-help` - Prints a curated one-line cheat-sheet of the commands insideabush uses. **This is the user-facing command index — keep it in sync when adding/removing blaney commands.**
- `sync` - **Deprecated alias for `update`**, blaney-pc only. Prints a notice pointing at the new name, then runs `update`. Everywhere else `sync` is coreutils' disk-flush again. Remove once the new name has stuck.

### Persistent SSH sessions (tmux)

On every SSH-enabled host, an interactive SSH login opens `tm`, a picker that lists the
host's tmux sessions: a number attaches one, Enter starts a new numbered session, a word
starts (or attaches) a session by that name, `s` gives a plain shell
(`customConfig.services.ssh.persistentSessions.enable`, default on, in
`modules/nixos/services/ssh.nix`). One session per terminal is how several `claude` runs
share a host. Disconnecting (`Ctrl-b d`) only detaches, so a run keeps going and can be
picked again. `tm` also works by hand (inside tmux it switches session), and
`ssh -t <host> tm <name>` goes straight to a session. `ssh host cmd`, scp/rsync and VS Code
Remote terminals are untouched; `ssh -t <host> NO_TMUX=1 bash -i` skips the menu.

### NixOS Rebuild Commands

**CRITICAL: Always use the `rebuild` command instead of manually running `nixos-rebuild`.** The `rebuild` command automatically detects the current host and uses the correct flake target. Manually specifying the wrong hostname (e.g., `--flake .#blaney-pc` on `gaming-pc`) will apply the wrong configuration, potentially removing the user account and causing system boot failures.

```bash
# CORRECT - Always use this:
rebuild

# DANGEROUS - Never manually specify hostname:
# sudo nixos-rebuild switch --flake ~/nixos-config#<hostname> --impure
```

For testing changes without switching, use `rebuild` with the test argument via nixos-rebuild directly, but let the system identify itself:
```bash
sudo nixos-rebuild test --flake /home/lando/nixos-config#$(hostname) --impure
```

Note: Use the absolute path `/home/lando/nixos-config` rather than `~/nixos-config` — when running as sudo, `~` expands to `/root`.

### Development Shells
Access development environments via:
```bash
nix develop .#kernel-dev      # Linux kernel development
nix develop .#fpga-dev        # FPGA development (ice40)
nix develop .#embedded-linux  # Embedded Linux cross-compilation
nix develop .#gbdk-dev        # Game Boy development
nix develop .#cpp-practice    # C++ practice
nix develop .#emulation       # ~/emulation FPGA-console workspace (SD cards, saves, openFPGA)
```

## Architecture

### Flake Structure
- `flake.nix` - Main entry point defining inputs, outputs, and host configurations
- `hosts/` - Host-specific configurations: a `default.nix` importer, `hardware-configuration.nix`, and one file per config domain (see [Host File Layout](#host-file-layout))
- `modules/nixos/` - System-level NixOS modules
- `modules/home-manager/` - User-level Home Manager modules


### Host File Layout

A host directory mirrors `modules/nixos/`: one file per domain, `default.nix` is an
**importer only**, and each top-level `customConfig` attribute is owned by exactly one
file per host. A host only creates the files it needs.

| File | Owns `customConfig.*` |
|---|---|
| `vars.nix` | *(not a module — a plain attrset of host flags `import`ed by the others)* |
| `system.nix` | `user`, `system`, `bootloader` (+ `boot.loader.*`, host-wide `sops.*`) |
| `desktop.nix` | `desktop` (+ `services.xserver`/`displayManager`/`xrdp`) |
| `hardware.nix` | `hardware` (+ `hardware.nvidia.open`, initrd modules, blacklists, `keyd`) |
| `apps.nix` | `apps`, `programs`, `packages` (+ `programs.*`, `services.flatpak`) |
| `home.nix` | `homeManager` (+ the `home-manager = lib.mkIf …` block) |
| `networking.nix` | `networking`, `services` (+ firewall/hosts/routes/wg-quick) |
| `homelab.nix` | `homelab` (+ homelab-adjacent units) |
| `profiles.nix` | `profiles` |

Keep the directory **flat** (host files use repo-relative paths), put feature-specific
`sops.secrets.<x>` next to the feature that consumes it, and remember a `let` binding
cannot span files — shared flags go in `vars.nix`.

**Before moving anything between these files, read
[docs/architecture.md](docs/architecture.md)** — it carries the full table with the raw
NixOS config each file also holds, the list-merging/ordering gotchas, and the drvPath
proof that a refactor is a no-op.

### Module Option Layout

There is no central options file. **An option block is declared by the module that owns
the feature it configures** — `homelab/jellyfin.nix` declares `customConfig.homelab.jellyfin`
*and* the `config` implementing it. Options that are cross-cutting, home-manager-only, or
split across several modules go in that domain's `options.nix` instead.

| Domain | Declared by |
|---|---|
| `homelab.*` | the matching `homelab/<service>.nix`; only `reverseProxy` in `homelab/options.nix` |
| `desktop.*` | `desktop/{kde,hyprland,xrdp,display-manager,custom-sddm-theme}.nix`; the rest in `desktop/options.nix` |
| `hardware.*` | `hardware/{nvidia,peripherals}.nix`; the rest in `hardware/options.nix` |
| `services.*` | `services/{ssh,vscode-server,wireguard-client,wireguard-server,airplay-receiver}.nix`; `autoUpdate` in `common/auto-update.nix` |
| `profiles.*` | `profiles/{gaming,vr}.nix` and each `development/*.nix` — no `options.nix` |
| `programs.*` | `programs/{partydeck,claude-code}.nix`; `flatpak` in `programs/options.nix` |
| `apps.*` | `apps/programs.nix` (registry + `mkAppRole`), `apps/xdg-defaults.nix` (MIME), `apps/kde-suite.nix` (KDE apps without Plasma) |
| `bootloader`, `networking`, `homeManager` (incl. `homeManager.browser`, `homeManager.hyprland.desktops`) | `common/{bootloader,networking,home-manager}.nix` |
| `user`, `system`, `packages` | `common/options.nix` |

Fallback for a namespace with no owning module: `customConfig.<X>` → `modules/nixos/<X>/`
if that directory exists, else `common/`. Add every new `options.nix` to its domain's
`default.nix` imports.

**Before moving a declaration, read [docs/architecture.md](docs/architecture.md)** — Nix
merges duplicate attrset literals silently (that is how options ended up declared twice
before), a module with `options` cannot use shorthand config, and the doc has the
`customConfig`-fixpoint check that proves the move changed nothing.

### Configuration System
All configuration is managed through the `customConfig` option set, declared per-module (see [Module Option Layout](#module-option-layout) and [docs/architecture.md](docs/architecture.md)). This provides:
- Type-safe configuration options with validation
- Centralized defaults and documentation
- Consistent interface across all hosts

### Key Configuration Sections
- `customConfig.user` - User account settings (name, email, shell, permissions)
- `customConfig.system` - System basics (hostname, timezone, state version)
- `customConfig.desktop` - Desktop environments (KDE, Hyprland, Cosmic)
- `customConfig.hardware` - Hardware-specific options (NVIDIA, peripherals)
- `customConfig.profiles` - Feature bundles (gaming, development)
- `customConfig.services` - System services (SSH, WireGuard, homelab)

### Host Examples
- `gaming-pc` - Primary development machine with kernel dev tools
- `optiplex` - Windows 7 themed KDE desktop
- `asus-laptop` - Laptop configuration with NVIDIA dual GPU
- `optiplex-nas` - Homelab server with Jellyfin and Samba
- `blaney-pc` - Experimental/learning environment (see Host-Specific Guidelines)

## Working with Themes

Plasma theme selection is `customConfig.homeManager.themes.kde`; custom SDDM styling
is `customConfig.desktop.displayManager.sddm.customTheme`.

**Hyprland desktops** (`customConfig.homeManager.hyprland.desktops.{enabled,default}`:
century-series, glade, future-aviation, xbox360) are whole Hyprland sessions, each with
its own login entry, living in `modules/home-manager/hyprland/desktops/<name>/` and
rendered onto the shared functional layer by `hyprland/desktops.nix` — see
[Hyprland desktops](docs/theming.md#hyprland-desktops). A desktop never writes
`wayland.windowManager.hyprland.{settings,extraConfig,plugins}`; it sets
`hyprDesktops.<name>.*` (an HM option declared by `hyprland/desktops.nix`), and only the
default desktop writes global app configs (waybar, rofi, kitty, GTK). Desktops also switch
live with `hypr-desktop switch <name>` or Super+Shift+D. `hyprland.conf` only `source`s
the live desktop, inside env-gated `# hyprlang if` blocks. **Never run `hyprctl reload
full-reset`**: it crashes Hyprland 0.55.4. To add one, see
[Adding a desktop](docs/theming.md#adding-a-desktop).

**Wayland components follow a strict functional-vs-theme split**: `*/functional.nix` is
always active and owns keybinds, monitor/input config, services and packages (with
`mkDefault`); `themes/*/` and `hyprland/desktops/*/` are conditional and own *only* visual
styling (with `mkForce`). Themes never duplicate functional settings.

Available themes, the full paradigm with examples, and the per-theme details are in
**[docs/theming.md](docs/theming.md)** — read it before touching any theme module.

## Development Profiles

Enable development environments via `customConfig.profiles.development`:
- `kernel.enable` - Linux kernel development with proper toolchain
- `embedded-linux.enable` - Cross-compilation for embedded targets
- `fpga-ice40.enable` - FPGA development tools
- `gbdk.enable` - Game Boy development kit

## Hardware Support

The configuration supports:
- NVIDIA graphics (desktop and laptop dual-GPU setups)
- ASUS laptop-specific tools (asusctl)
- RGB peripherals (OpenRGB, OpenRazer, CKB-next)
- Input remapping and device management

## File Management

### Module Header Format
All modules should follow this standard header format:
```nix
# ~/nixos-config/path/to/module.nix
{ config, pkgs, lib, ... }:
```

### Hardware Configurations
Hardware configs are auto-generated during installation and should not be manually edited. They're stored per-host in `hosts/<hostname>/hardware-configuration.nix`.

### Commit Message Style
Follow the established commit message convention:
```
type(scope): description
```

**Types**: `feat`, `fix`, `tweak`, `pkg`, `test`, `docs`
- `feat` - New features or functionality
- `fix` - Bug fixes
- `tweak` - Minor adjustments or configuration changes
- `pkg` - Package additions or changes
- `test` - Testing changes
- `docs` - Documentation updates

**Guidelines**:
- Use lowercase for the description
- No period at the end
- Keep descriptions concise
- Scope should be the relevant host or module name
- **Do not add Co-Authored-By or AI attribution lines**

**Examples**:
```
feat(gaming): added dolphin emulator
fix(peripherals): missing import
tweak(gaming-pc): enable ckb-next
docs(claude): add blaney-pc guidelines
```


## Automated Weekly Flake Updates

`optiplex-nas` runs a flake-updater every Monday at 03:00: it creates `update/YYYY-WNN`,
builds all hosts, and opens a PR. **gaming-pc** (`betaTesterHost = true`) auto-tracks the
latest `update/*` branch on `update`, soaking the update a week early; the following
Monday's run auto-merges the prior PR unless it carries the `update-blocked` label.
A daily `flake-updater-sync` merges `main` into the open update branch (conflict or eval
failure → it blocks the PR). An unmerged week is **carried forward** into the next week's
branch, which closes the old PR as superseded. Every block is pushed to lando's phone via ntfy,
and `update` on lando's hosts warns about blocked PRs.

For Claude, the two common requests:
- **"approve the update" / "let it merge"** — do nothing. The NAS auto-merges on the next
  Monday run. Manually running `gh pr merge` is wrong and bypasses the soak period.
- **"block the update"** — `gh pr edit <PR> --repo landonreekstin/nixos-config --add-label "update-blocked"`
  (find it with `gh pr list --label flake-update`).

Fixing an update branch, rolling back gaming-pc, and manual triggering are in
**[docs/flake-updates.md](docs/flake-updates.md)**.

## Test VMs, Installation, and Remote XFCE

Three topics that only matter when you are actively doing them:

- **Test VMs & CI** — `testvm sandbox` / `testvm blaney` build throwaway QEMU hosts for
  desktop/theme software-config work (they cannot validate GPU/driver behaviour). With no
  display (SSH, or a Claude session) run the VM headless and drive it over QMP with
  `scripts/vm-qmp.py` — screenshot → look → click — which is how a GUI change gets *shown*
  working rather than just asserted. CI has an `evaluate` job for all hosts plus a gated
  `build` job on the NAS runner. → **[docs/test-vms-and-ci.md](docs/test-vms-and-ci.md)**
- **Installation** — remote deploy via `scripts/deploy-host.sh` (nixos-anywhere), the
  on-target fallback, and the new-host checklist. → **[docs/installation.md](docs/installation.md)**
- **Remote XFCE via RDP (gaming-pc)** — SSH-tunnelled xrdp for desktop work from Windows,
  plus the XFCE daemon-cache traps (`win7-xfce-refresh`).
  → **[docs/remote-xfce-rdp.md](docs/remote-xfce-rdp.md)**

## Homelab Services

Available via `customConfig.homelab`:
- Jellyfin media server
- Samba file sharing
- *arr stack (Radarr, Sonarr, Prowlarr, Bazarr, Lidarr)
- Bazarr subtitle manager, provisioned declaratively — see [docs/subtitles.md](docs/subtitles.md)
- Music: Lidarr + Navidrome (listen) + Ombi (request) + slskd/soularr (Soulseek) — see
  [docs/music.md](docs/music.md). Note Jellyseerr cannot do music requests, which is why
  Ombi exists as a *second* request portal.
- Audiobooks: AudioBookRequest (request, `requests-books.lan`) + Bookshelf (maintained
  Readarr fork) + Audiobookshelf (listen, `books.lan`), with a
  self-hosted Hardcover metadata proxy — see [docs/audiobooks.md](docs/audiobooks.md).

## Networking, Firewall, and VPN

The homelab sits behind **optiplex-fw**, an OpenBSD 7.9 box that is the only non-NixOS
host here (config tracked in the private `openbsd-dotfiles` repo, live files are the
source of truth). Main LAN `192.168.1.0/24` → firewall `re0 192.168.1.189` → server LAN
`192.168.100.0/24` (`optiplex-nas` `.76`, `mini-server` `.103`). WireGuard listens on
UDP 51822, VPN subnet `10.10.0.0/24`.

Two things that bite constantly and are worth knowing up front:
- **The NAS's legacy `192.168.1.76`** is a `/32` alias on the firewall, `rdr-to`'d to
  `192.168.100.76`. SSH is *not* forwarded on it — reach the NAS with
  `ssh -J lando@192.168.1.189 lando@192.168.100.76`.
- **The NAS runs Mullvad as a full tunnel**, so any subnet missing from its main routing
  table disappears into the VPN. Explicit routes for `192.168.1.0/24` and `10.10.0.0/24`
  in `hosts/optiplex-nas/networking.nix` are what keep DNS/Jellyfin/Samba working for
  everything off the server subnet.

Everything else — the full topology, pf commands, port forwards, the peer table and
`add-vpn-client.sh`, `.lan` split-horizon DNS, VPN peer addressing rules, hairpin NAT,
and wake-on-LAN — is in **[docs/networking.md](docs/networking.md)**.

## Parallel Sessions

Several sessions work on this config at once. **Each one gets its own git worktree; the
machine can only have one of them activated at a time.**

At the start of any session that will edit config, run `wt`. It lists every worktree with
its branch, its uncommitted count, and a `*` on the one that owns the live system.

- **Never work in a tree holding another task's uncommitted files.** That is how HEAD moves
  under another session and how `git add -A` sweeps up a stranger's work. Run
  `wt new <branch>` and work in the new directory instead.
- **`rebuild` builds the worktree you are standing in**, and refuses if a different worktree
  owns the live system. That refusal is correct and must not be worked around with a raw
  `nixos-rebuild` — from a non-owning worktree, anything you "verify" is the *other*
  branch's code, which would make the verify-before-commit rule below a lie.
- **`rebuild --take`** moves ownership to your worktree. It is fine to take it; just say so,
  since it means another session's branch is no longer the one running.
- **Without ownership you can still do everything but activate.** Eval-check with
  `NIXPKGS_ALLOW_UNFREE=1 nix eval --impure .#nixosConfigurations.$(hostname).config.system.build.toplevel.drvPath`,
  or verify GUI behaviour in `testvm sandbox`. Take the machine only for the verify step.

`wt status` shows who owns it and whether that record is stale (something rebuilt outside
`rebuild`, e.g. the weekly auto-update). Full workflow:
**[docs/parallel-sessions.md](docs/parallel-sessions.md)**.

## PRIMARY RULES: Making and Committing Changes

**CRITICAL**: Follow this exact order — commit only comes AFTER verify:

0. **Check for other sessions** — `wt` (see [Parallel Sessions](#parallel-sessions)). If the
   working tree holds another task's uncommitted files, do NOT work in it: `wt new <branch>`
   and work there instead.
1. **Branch** — create a feature/fix branch, and put the work on the
   [task board](#task-workflow-task-board) as `in-progress` (claim the matching task, or add
   one). Every later status change goes on the board too — see
   [Keeping the board current](#keeping-the-board-current).
2. **Edit** configuration files
3. **`sudo chown -R lando:users <your worktree>`** ← always do this before rebuild
4. **`rebuild`** ← REQUIRED before committing
5. **Verify** the changes work correctly (open the app, check the setting, confirm the behavior)
6. **Commit** — only after steps 4 and 5 succeed
7. **Rebase on `main`** — `git fetch origin && git rebase origin/main`, then re-run the
   eval-check (and re-`rebuild` + re-verify if the rebase had conflicts or pulled in changes
   to the same files) before pushing (`--force-with-lease` if already pushed). Every PR is
   opened against current `main`, never a stale base.
8. **PR** — only after step 7; do not open a PR before the change is verified working on the current host

**Exception**: changes that can only be tested on a different host (different machine,
hardware, or display required) skip steps 4–5 locally. Instead: eval-check → commit →
rebase on `main` → re-eval → PR (note in-person testing needed) → merge after confirmed on target.

**Never commit to main before rebuilding and verifying**, even for "obviously correct"
changes. `rebuild` detects the current host — **never manually specify the hostname** — and
builds the worktree you are standing in. To activate without making it the boot default:

```bash
rebuild-test
```

### Branching strategy

- **Direct to main**: documentation (`docs`), minor tweaks (`tweak`), and simple additions
  like a package — after verification.
- **Feature/PR branches**: anything being developed on this machine (rebuild and verify on
  the branch, then PR), and anything only testable elsewhere (note in the PR that in-person
  testing on the target is needed).
- **gaming-pc-only features branch from the current `update/*` branch, not `main`**, and
  are merged back into it (and pushed), so they ride the weekly update PR into `main`.
  Branch from `main` only when the change is for other hosts. Rebuilding gaming-pc onto a
  `main`-based branch rolls back every flake input and restarts PipeWire, which silences
  every running app. See
  [Developing on the beta host](docs/flake-updates.md#developing-on-the-beta-host).
- **Never commit broken changes to main.** Merge only once rebuilt, tested, and verified.

### Merging PRs: `--admin` on lando's machines

The `protect-main-merges` ruleset makes a plain `gh pr merge` fail with "the base branch
policy prohibits the merge", even with green CI. The ruleset exists to keep **blaney-pc**
off `main`: that machine's `gh` is logged into insideabush's own GitHub account, which has
no admin bypass, so his sessions must go through a PR and the GitHub rules.

On lando's machines (`gh` logged into `landonreekstin`), when lando asks for a merge and
**CI on the PR is green**, merge with `gh pr merge <N> --merge --admin` without asking
again. This does not apply to:
- **blaney-pc / user `insideabush`**: never merge, never `--admin`; open the PR and stop.
- **weekly `update/*` flake PRs**: still left for the NAS to auto-merge (see
  [Automated Weekly Flake Updates](#automated-weekly-flake-updates)).
- PRs with failing or pending CI, or ones still waiting on an in-person test lando hasn't
  confirmed or waived.

**After a merge, clean up without being asked.** Once the PR is merged (or a gaming-pc
feature has been merged into its `update/*` branch and pushed), confirm the branch is in
its target (`git merge-base --is-ancestor origin/<branch> origin/<target>`), then remove
its worktree (`wt rm <name>`) and delete the branch locally (`git branch -D`) and on
GitHub (`git push origin --delete <branch>`). Exceptions: never delete `update/*` branches
(the NAS automation owns them) or `main`; never delete a branch whose PR was closed
unmerged without asking; and `wt rm` refuses the worktree that owns the live system, so
leave that one until another tree has been rebuilt and say so.

**Do not open a PR until the change has been tested on the machine currently being
developed on.** If Claude Code is running on `asus-laptop` and the change targets
`asus-laptop`, `rebuild` and verify *before* creating the PR — not after. PRs represent
verified, working changes, not speculative ones.

### File permissions

After edits, files may end up owned by root. Fix with the explicit path:

```bash
sudo chown -R lando:users /home/lando/nixos-config
```

Do NOT use `sudo chown -R $USER:users ~/nixos-config` — under sudo, `$USER` and `~` both
expand to `root`, making it a no-op or targeting the wrong path.

## Host-Specific Guidelines

### blaney-pc

When the session is running on `blaney-pc` (user `insideabush`), **read
[docs/hosts/blaney-pc.md](docs/hosts/blaney-pc.md) and follow it** — it overrides the
general workflow above. The rules in brief, none of which are optional:

- insideabush is non-technical: Claude makes every technical/architectural decision;
  he decides visual appearance and user-facing behaviour.
- Do everything yourself (`chown`, `rebuild`, commands) — never hand a command to him.
- **All branches use the `blaney/` prefix.** Never commit or push to `main` or to any
  non-`blaney/` branch, and never merge a `blaney/` branch anywhere — open a PR and let
  lando merge it.
- `docs/runbooks/blaney/*.md` is his task queue, surfaced by the `blaney-todo` command.
- **Any change he would notice on blaney-pc adds a note file to `hosts/blaney-pc/release-notes/`**
  (`YYYY-MM-DD-<slug>.nix`, a list of lines; from any host, in the same PR; never add to the
  frozen `release-notes.nix`). Plain English, very short, nothing technical. It pops up
  for him after the update; new runbooks are listed automatically.
  See [Release notes](docs/hosts/blaney-pc.md#release-notes).

## Task Workflow (task board)

lando's to-do list is a private **Claude artifact**, the *NixOS task board*
(slug `e1070dac-acf1-411c-881e-8b972f453649`, https://claude.ai/artifact/UnfggSJgNgiLokjsDx8J72).
It replaced both `TASKS.md` and lando's old Google Doc on 2026-12-21. **Only work on tasks
when explicitly asked** — do not autonomously pick up tasks between sessions.

Each task is a document `tasks/<id>` in the artifact's database; lando refers to tasks by
`<id>` (the board's "Copy ID" button). Read and write it with the `claude-artifacts` MCP
tools (`db_get`, `db_query`, `db_write`; every write to an existing document needs its
`ifVersion`):

| Field | Values |
|---|---|
| `status` | `open`, `in-progress`, `pr-open`, `needs-test`, `blocked`, `idea`, `review` (needs lando's call), `done`, `dropped` |
| `priority` | `now`, `next`, `later`, `someday` (the board's lanes) |
| `area` | `hyprland`, `kde-dm`, `xfce`, `gaming`, `homelab`, `ha`, `network`, `security`, `tooling`, `hardware`, `apps`, `blaney`, `arch`, `ai` |
| `hosts` | list of host names, or `all` |
| also | `title`, `notes`, `pr` (https URL), `links`, `resolution` (what finished or dropped it), `source`, `created`, `updated`, `doneAt` (`YYYY-MM-DD`) |

To find work for the machine you are on: `db_query` on `tasks` with
`hosts array-contains <hostname>` (and check `all`), then filter by `status`.
When lando mentions a new task in chat, add it (`source: "new"`, a short kebab-case id).

When asked to work on tasks, follow this workflow for each task:

1. **Branch** — create a feature branch (`feat/`, `fix/`, etc.) from `main`
2. **Implement** — make the changes
3. **Eval-check** — verify the config evaluates for all hosts (can't run `sudo nixos-rebuild` without a terminal):
   ```bash
   NIXPKGS_ALLOW_UNFREE=1 nix eval --impure .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath
   ```
   For changes to shared modules, check **all hosts**. Enumerate them from the flake
   rather than hardcoding a list — the list here used to name only the nine "real"
   hosts, so `vm-sandbox`, `vm-blaney` and `installer` were silently skipped and a PR
   that evaluated clean locally still failed CI:
   ```bash
   for host in $(NIXPKGS_ALLOW_UNFREE=1 nix eval --impure --raw \
       --expr 'builtins.concatStringsSep " " (builtins.attrNames (builtins.getFlake (toString ./.)).nixosConfigurations)'); do
     echo -n "$host: " && NIXPKGS_ALLOW_UNFREE=1 nix eval --impure ".#nixosConfigurations.${host}.config.system.build.toplevel.drvPath" 2>&1 | tail -1
   done
   ```
   CI (GitHub Actions) also runs this automatically on every PR, and it *does* cover
   every configuration — so a green local run against a stale list proves nothing.
4. **Commit, rebase on `main`, and push** the branch — `git fetch origin && git rebase origin/main`,
   re-run the eval-check, then push (`--force-with-lease` if it was already pushed)
5. **Open a PR** via `gh pr create`
6. **Update the board** as you go: `in-progress` when you start, `pr-open` with `pr` set
   once the PR exists, `needs-test` if it needs a reboot/display/hardware lando hasn't
   checked yet, and `done` with `resolution` and `doneAt` once merged and verified. Always
   bump `updated`.

Tasks that require physical machine testing (reboot, display, hardware) stay `needs-test`
until lando confirms they work; merge only then.

**Always update the board after completing a task**, even if it was verified outside the
formal task workflow (e.g. a fix done mid-conversation that matches a listed task). No
commit is needed: the board lives outside the repo, so private details (names, peers,
addresses) may go there but never into this public repo.

### Keeping the board current

The board is the one place that answers *what is in progress, what needs testing, and what
is next*. That only works if **every piece of work is on it**, not just the tasks lando
picked from it. So this applies to all work in a session on lando's hosts, whether he asked
for it or not (a bug found mid-session, a quick fix, a docs change that needs a follow-up):

- **Session start**: query the board for `in-progress`, `pr-open` and `needs-test` tasks on
  this host (`hosts array-contains <hostname>`, plus `all`). If the request matches one,
  continue that task rather than adding a duplicate. If another session's `in-progress`
  task touches the same files, say so (see [Parallel Sessions](#parallel-sessions)).
- **Starting work**: set the task `in-progress`, or add one (`source: "new"`, short
  kebab-case id, `priority: "now"`). In `notes`, record the **branch and worktree**, so a
  later session can find the work. Only a trivial change that is committed and finished at
  once (a typo, a one-line docs fix) may skip the board.
- **PR opened**: `pr-open`, with `pr` set.
- **Waiting on lando** (a reboot, a display, hardware, another host, an in-person check):
  `needs-test`, and say in `notes` exactly what to test and on which host.
- **Stuck**: `blocked` (outside cause) or `review` (needs lando's decision), with the reason
  in `notes`.
- **Merged and verified**: `done`, with `resolution` and `doneAt`.
- **Stopping mid-task** (the session ends, or lando switches topic): leave it
  `in-progress`, and write in `notes` what is done, what is left, and anything uncommitted.
- **Spotted but not done**: a follow-up, a bug outside the task's scope, an idea lando
  mentions: add it as `open` (or `idea`) with a `priority`, instead of only mentioning it
  in chat.

Bump `updated` on every write. If the board can't be reached (no `claude-artifacts` tools
in the session), say so at the end of the session and list the updates still to make.

**blaney-pc is the exception**: its sessions run on insideabush's account, which cannot
see the board. His task queue stays `docs/runbooks/blaney/`. When one of his PRs reaches
lando, lando's session puts it on the board.

## Companion Repositories

**Standing rule: an app that isn't Nix lives in its own repo and is only *packaged*
here.** Python, QML, C, Rust, JS, a game, a shell UI: if it is a program in its own right
rather than configuration, its source goes in its own GitHub repo and this repo carries
just `pkgs/<name>/default.nix` with a `fetchFromGitHub` pin (plus the module that
configures it). Never vendor a `src/` tree into `pkgs/`. Small glue scripts that exist
only to wire config together (`writeShellScript` one-offs) stay inline. This applies to
insideabush's `vibe` projects too: packaging one means pushing it to its own repo under
his GitHub first — see [docs/hosts/blaney-vibe-projects.md](docs/hosts/blaney-vibe-projects.md#packaging-a-finished-app).

Some packages here are pinned to other repos of ours (e.g. `hyprland-keys`, pinned via
`fetchFromGitHub` in `modules/home-manager/scripts/hyprland-keys.nix`). The rev/hash
bump procedure is in **[docs/companion-repos.md](docs/companion-repos.md)**.

## Notes

- **CRITICAL**: Always use the `rebuild` command, never manually specify `--flake .#<hostname>`. Each host has different users and hardware - applying the wrong host config can remove user accounts, break authentication, and cause boot failures.
- Always use the `--impure` flag with nixos-rebuild for this configuration
- The `customConfig` system requires understanding the options declared per-module (see [Module Option Layout](#module-option-layout) and [docs/architecture.md](docs/architecture.md))
- Host configurations should primarily set `customConfig` values rather than raw NixOS options
- Unstable packages can be selectively enabled via `customConfig.packages.unstable-override`
