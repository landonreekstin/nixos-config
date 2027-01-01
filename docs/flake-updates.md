<!-- ~/nixos-config/docs/flake-updates.md -->
> **Read this when**: an `update/*` branch or weekly-update PR needs blocking, fixing,
> or explaining, when the beta-host (gaming-pc) tracking behaviour is in question, or when
> starting a gaming-pc-only feature (it branches from `update/*`, not `main`).

# Automated Weekly Flake Updates (CI/CD Pipeline)

Flake updates are automated via a systemd service on `optiplex-nas` that runs every Monday at 03:00.

## How it works

1. NAS creates branch `update/YYYY-WNN`, runs `nix flake update`, builds all 9 hosts, opens a GitHub PR
2. **gaming-pc** (`betaTesterHost = true`) automatically tracks the latest `update/*` branch on the next `update` — it receives the update one week before everyone else
3. **Every day at 15:00** (`flake-updater-sync`) the NAS merges `main` into each open
   update branch, eval-checks every host, and pushes. Conflicts and eval failures are caught
   the day they appear, not on Monday, and gaming-pc never runs a week behind `main`.
4. On the **following Monday's run** (about 6 days later, since the check runs before the new PR is opened), the NAS syncs once more, then auto-merges the prior week's PR if no `update-blocked` label is present. Auto-merge uses `--admin` so it bypasses the `protect-main-merges` ruleset.
5. All other hosts pick up the update on their next `update` after the merge

## When an update can't merge: carry-forward

If a PR is still open when the next week's branch is cut, because it was blocked or
conflicted, the new branch is **cut from that unmerged update branch** (with `main` merged
in), not from `main`. Its fixes and any beta-host features riding on it stay on gaming-pc
and arrive with the next merge. The old PR is closed as "Superseded by #N" and its branch
deleted.

Before this existed, 2026-W46 conflicted with `main`, sat blocked for a week, and W47 was
cut from `main`. Every W46-only commit silently dropped off gaming-pc.

If the old branch itself conflicts with `main`, the week falls back to `main`. The new PR
gets a "⚠ Not carried forward" section listing the commits to port by hand, an alert is
sent, and the old PR stays open.

## Alerts

Anything that needs a human is pushed to a secret **ntfy.sh** topic (sops key `ntfy-topic` in
`secrets/optiplex-nas.yaml`; read it with `sudo cat /run/secrets/ntfy-topic` on the NAS) and
subscribe to it in the ntfy phone app:
- the updater adding `update-blocked`: build failure, merge conflict, or eval failure after a
  sync. These alert only when the label is newly added, and the reason goes in a PR comment.
- a failed auto-merge
- a week that could not be carried forward
- a crash of `flake-updater` or `flake-updater-sync` (`OnFailure=`)

A PR @mention would not work: the updater uses lando's own token, and GitHub never notifies
you about your own comments. As a second net, **`update` on lando's hosts prints a warning box
listing every open `update-blocked` PR**.

## Testing the updater

Run it as `lando` with `DRY_RUN=1`: every push, `gh` write and alert is only logged, and
builds become evals. `WEEK=` pretends it is another week. For example, to rehearse next
Monday, including carry-forward:
```bash
S=$(systemctl cat flake-updater | sed -n 's/^ExecStart=\(\S*\) run/\1/p')
sudo -u lando env DRY_RUN=1 WEEK=2026-W48 NIXPKGS_ALLOW_UNFREE=1 HOME=/home/lando PATH="$PATH" "$S" run
```
`sudo systemctl start flake-updater-sync` runs a real sync at any time.

## Blocking a bad update

If a flake update causes a runtime issue (e.g., broken NVIDIA driver, broken audio) that passes eval but breaks the live system:

1. Go to the open `chore(flake): weekly update YYYY-WNN` PR on GitHub
2. Add the **`update-blocked`** label
3. The NAS will NOT auto-merge while this label is present
4. To roll back gaming-pc immediately: `git checkout main && rebuild`
5. When you have a fix, push it to the `update/*` branch, remove the label — the next Monday run will auto-merge

## Manual trigger

To manually run the updater on optiplex-nas:
```bash
sudo systemctl start flake-updater
journalctl -u flake-updater -f
```

## Reading a FAIL / TIMEOUT

Per-host logs are `/tmp/flake-updater-build-<host>.log` on optiplex-nas (a retried host
also leaves `…<host>.attempt1.log`). Before assuming the update is broken, grep the log
for `unable to download` / `substituter 'https://cache.nixos.org' is disabled`. Those
are network blips through the Mullvad tunnel, not bad packages. In 2026-W42/W43 they
became 3h TIMEOUTs: one stalled NAR disabled the cache for the whole invocation and the
global `fallback = true` compiled qtbase/firefox locally. The updater now builds with
`fallback=false` and more download attempts, so a blip becomes a fast FAIL that the retry
absorbs. To confirm a host really builds, build it on the NAS by hand. It should finish
in minutes from cache:
```bash
NIXPKGS_ALLOW_UNFREE=1 nix build --impure --no-link --option fallback false \
  "git+file:///home/lando/nixos-config?ref=update/YYYY-WNN#nixosConfigurations.<host>.config.system.build.toplevel"
```

## Beta host behavior

On gaming-pc, running `update` when an `update/*` branch exists on remote will automatically switch to it. When no update branch exists (post-merge), `update` falls back to main. This is transparent — no user action needed.

## Developing on the beta host

gaming-pc spends almost all its time on an `update/*` branch, so **a feature that only
affects gaming-pc starts from the update branch and goes back into it**:

```bash
git fetch origin
BR=$(git branch -r --list 'origin/update/*' | sort -V | tail -1 | tr -d ' ')   # e.g. origin/update/2026-W45
wt new feat/<name> --from "$BR"
cd ~/nixos-config-worktrees/<name>
# edit → chown → rebuild --take → verify → commit
```

Once it is verified, merge it into the update branch **and push**, then hand the live
system back to the main checkout:

```bash
cd /home/lando/nixos-config               # the checkout on update/YYYY-WNN
git pull --rebase origin update/YYYY-WNN
git merge --no-edit feat/<name>
git push origin update/YYYY-WNN
rebuild --take
```

The feature then reaches `main` with the weekly PR on the next Monday auto-merge, after
a week of soaking with that update. No separate feature PR is needed.

**Branch from `main` only when the change is for other hosts** (or for every host),
following the normal PR workflow in CLAUDE.md. To test such a change live on gaming-pc,
apply its diff onto the update branch rather than rebuilding onto the `main`-based branch.

Why the update branch:
- **Rebuilding onto a `main`-based branch rolls back every flake input.** That cost
  1.3 GB of downloads when it was measured, and every user service that changed gets
  restarted, PipeWire included. On 2026-11-07 that left Firefox, Discord, Signal and a
  running game disconnected from audio until each was restarted, and switching back
  restarted everything again.
- **Pushing is not optional.** When next week's branch appears, `update` runs
  `git checkout -B update/<next> origin/update/<next>`, a fresh branch cut from `main`.
  A commit that exists only in the local update branch then silently drops off the
  running system and never reaches `main`.
- **A blocked update holds the feature too.** If the week's PR gets the
  `update-blocked` label, the features merged into it wait with it. To ship one on its
  own, cherry-pick it onto a `main`-based branch and open a normal PR.

## Desktop hosts: the shutdown guard

`customConfig.services.autoUpdate` assumes the host is *on* when its timer fires. On a
headless server that is a given; on a desktop it is not, and `persistent = false` (the
right setting there — it stops a surprise rebuild+poweroff on the next boot) means a
missed window is simply lost until the following week. blaney-pc makes this worse with
`shutdownAfterRebuild = true`: the machine is *supposed* to end up off, so "it was off"
looks normal and nobody notices the update never ran.

`customConfig.homeManager.services.shutdownGuard.enable` closes that gap. It installs a
`shutdown-guard` command that, whenever `origin/main` has commits the checkout doesn't
(after a bounded fetch), shows a GTK dialog offering **Shut down anyway** / **Update now,
then shut down** / **Cancel** — so a desktop picks up new commits at any shutdown, not only
when the weekly timer happens to catch it on. With nothing new it exits silently. Every
shutdown path the user can reach runs it first; see
[hosts/blaney-pc.md](hosts/blaney-pc.md#the-shutdown-guard).

The "update now" button runs **`update-shutdown`**, which is also a plain CLI command on
every host: git pull → rebuild → power off, i.e. the weekly run on demand. (Do not confuse
it with `rebuild-shutdown`, which rebuilds the flake already on disk and never fetches.)

## Pinned inputs and version floors

`nix flake update` moves every input except the ones pinned to an exact rev, so those are
the inputs that quietly go stale. The rest of this section is about them.
Today there is one, and it is a **floor**, not a pin: the module uses whichever is newer,
the floor's package or the channel's.

| Input | Used by | Guards against |
|---|---|---|
| `nixpkgs-signal` | `modules/nixos/unstable-overlay.nix` | signal-desktop going *below* a version that already migrated `~/.config/Signal` to a newer schema (older builds then refuse to open it). Hit on gaming-pc 2026-09-14, when a vanished `update/*` branch dropped it back to `main`. |

A floor only does anything while it is **newer than at least one branch a host might fall
back to**. A floor older than every channel can never win, so it protects nothing.
`nixpkgs-signal` sat at 8.25.0 from September to December while every channel shipped
8.36+. The rule for Signal is to move the floor forward to the newest version any host
has run (the current `update/*` branch's), and never back.

**When to check:** at every release upgrade, whenever a week's update touches one of
these packages, and otherwise about once a month. Print each floor against both channels:

```bash
L=$(git show origin/main:flake.lock)   # or origin/update/YYYY-WNN
rev() { echo "$L" | jq -r --arg k "$1" '.nodes as $n | $n[$n.root.inputs[$k]].locked.rev'; }
for inp in nixpkgs nixpkgs-unstable nixpkgs-signal; do
  printf '%-18s ' "$inp"
  nix eval --impure --raw --expr "let p = import (builtins.fetchTarball
    \"https://github.com/NixOS/nixpkgs/archive/$(rev $inp).tar.gz\") { config.allowUnfree = true; };
    in \"signal=\${p.signal-desktop.version}\""; echo
done
```

Then, for each floor:
- **Floor at or below both channels, and no host is ahead of them:** remove it, unless it
  still guards against a rollback. Signal's always does, so bump it instead.
- **Floor behind what a host has already run:** bump it to the rev that host ran.
- **Floor ahead of both channels:** it is doing its job. Keep it.

Removed floors, kept here so they are easy to bring back:
- `nixpkgs-ollama` (`modules/nixos/programs/local-llm.nix`), removed 2026-12-28. It held
  Ollama at 0.40.21+ for Qwen4 until `nixpkgs-unstable` caught up (0.40.26). If a new
  model needs a newer Ollama than unstable has ("unknown architecture"), restore it from
  git history.

The other kind of pin is per host: `customConfig.packages.unstable-override` in
`hosts/*/apps.nix` moves a package to unstable, usually because stable was too old or
broken. Most of those entries are unnecessary after a release upgrade, so prune them then.

## For Claude: how to handle common requests

**"Approve the update" / "let it merge"** — do nothing. The NAS auto-merges on the following Monday's run automatically. There is no action needed; manually merging via `gh pr merge` is wrong and bypasses the soak period.

**"Block the update" / "don't merge this"**
```bash
# Find the open update PR
gh pr list --repo landonreekstin/nixos-config --label flake-update
# Add the block label (use the PR number from above)
gh pr edit <PR_NUMBER> --repo landonreekstin/nixos-config --add-label "update-blocked"
```

**"Fix the update" / "push a fix to the update branch"**
```bash
# Find the current update branch
git branch -r --list 'origin/update/*' | sort -V | tail -1
# On gaming-pc, the branch is already checked out; on other machines, check it out:
git checkout -B update/YYYY-WNN origin/update/YYYY-WNN
# Make the fix, rebuild/verify, then:
git push origin update/YYYY-WNN
# After confirming the fix works, remove the block label if present:
gh pr edit <PR_NUMBER> --repo landonreekstin/nixos-config --remove-label "update-blocked"
```

**"Roll back gaming-pc"** — gaming-pc is the only host that auto-tracks the update branch:
```bash
git checkout main && rebuild
```

---


## Release upgrades (25.11 → 26.05 and the next one)

A release upgrade is **not** a weekly update and must not be run as one. The weekly
pipeline moves inputs *within* a release; this moves the release itself, which changes the
boot path. Everything above about `update/*` branches and auto-merge works against you here.

Do it on **gaming-pc** (the beta host, and the only one where a display can be checked).

**1. Pause the unattended hosts first, in a separate PR that lands on the current release.**
`blaney-pc`, `optiplex-nas` and `mini-server` all pull `main` and `nixos-rebuild switch` on
a timer. Set `customConfig.services.autoUpdate.enable = false` on all three, merge it, and
confirm each host has picked it up **before** the upgrade PR merges. blaney-pc is the sharp
edge — `shutdownAfterRebuild = true` means its *next power-on* would be its first boot on
the new release, unattended, at a non-technical user's house. optiplex-nas has no WoL and
no IPMI. Revert this PR only after every host has been rebooted onto the new release.

**2. Name the branch `feat/nixos-XX.YY`, never `update/*`.** gaming-pc auto-tracks any
`update/*` branch and the NAS auto-merges the previous one on the following Monday. A
`feat/` prefix keeps both automations out of it.

**3. Bump two lines and relock.** `nixpkgs` and `home-manager` (`release-XX.YY`) move
together. Every other input either `follows` nixpkgs or floats, except the pinned floors:
run the check in [Pinned inputs and version floors](#pinned-inputs-and-version-floors),
and prune each host's `unstable-override` list while you are at it.

**4. Gate on builds, not evals.** `nix eval` type-checks; it does not compile. The 26.05
upgrade's two worst findings — a `buildEnv` collision that made `optiplex` unbuildable, and
`gamescope-kbm` failing on a new libinput enum — were both invisible to eval, and the
optiplex one had been broken on `main` for some time because **CI only evaluates hosts; its
`build` job covers only the openrazer derivation, not full toplevels**. Build every
configuration:
```bash
for host in $(NIXPKGS_ALLOW_UNFREE=1 nix eval --impure --raw \
    --expr 'builtins.concatStringsSep " " (builtins.attrNames (builtins.getFlake (toString ./.)).nixosConfigurations)'); do
  printf "%-16s " "$host"
  NIXPKGS_ALLOW_UNFREE=1 nix build --impure ".#nixosConfigurations.$host.config.system.build.toplevel" \
    --no-link >/dev/null 2>&1 && echo OK || echo FAIL
done
```

**5. The aerothemeplasma pin no longer applies — unless someone re-enables it.** The theme
is mothballed: no host selects `homeManager.themes.kde = "windows7-alt"`, so its gated
overlay never applies and nothing of it is fetched or built. That removes what used to be
the single most reliable source of a broken release upgrade, because its rev is versioned
against *Plasma*, not against itself, and upstream has since split the KWin half into
separate repos. If a host ever re-selects it, that rule is back — see the comment block at
the top of `modules/nixos/themes/aerothemeplasma/aerothemeplasma.nix`, which records which
rev pairs with which Plasma and why the decoration and smodglow must stay on the same rev.

**6. stateVersion never moves.** It records the install, not the channel. The same goes for
Home Manager defaults that key off it — pin the legacy behaviour explicitly rather than
letting a new default rewrite `$HOME` on every host.

**7. A `switch` proves nothing about the boot path.** 26.05 made systemd stage-1 initrd the
default and swapped `dbus` for `dbus-broker`; after switching, `dbus-broker.service` is
still running the old `dbus-daemon` process and NVIDIA userspace is mismatched against the
loaded module. **Reboot gaming-pc** and only then check `nvidia-smi`, the Plasma and
Hyprland sessions, and a game. Soak for several days before merging.

**8. Roll out most-recoverable first**, each a deliberate rebuild *and* reboot: mini-server
(reachable via optiplex-fw) → optiplex-nas (physical access only; re-check the `/mnt/private`
LUKS unlock and the CI runner afterwards) → the desktops → blaney-pc last, in person.

Rollback is the previous generation in the systemd-boot menu.
