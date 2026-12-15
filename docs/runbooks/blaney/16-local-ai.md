# Your own private AI that runs on your PC

**What's wanted:** Blaney gets the offline LLM setup lando has on gaming-pc:
- Ollama with the same models
- Open WebUI (a ChatGPT-style chat in the browser)
- opencode (terminal coding agent) with the same sandbox
- an encrypted private partition holding every prompt and reply, only unlocked with a passphrase of his own

On blaney-pc that private partition is **a USB flash drive he plugs in**, not a slice of an
internal disk. All of this is built and verified on gaming-pc, so most of the work is turning it
on with blaney-pc's hardware values.

**Read first:**
- `docs/local-llm.md`, the whole thing (privacy model, `llm-pull`, sandbox, "Unlock first: `private-local`")
- `modules/nixos/programs/local-llm.nix` (`customConfig.programs.localLlm`, especially `private.*`)
- `modules/nixos/hardware/private-local.nix` (`customConfig.hardware.privateLocal`)
- the gaming-pc settings to copy: `hosts/gaming-pc/apps.nix` (`localLlm = { … }`) and `hosts/gaming-pc/hardware.nix` (`privateLocal.enable`)

Everything this needs is already on `main`:
- `private-local`
- `localLlm.private.*`
- the `nixpkgs-ollama` input, which supplies the newer Ollama that `qwen4` needs

## Part 1: config, models, checks (Claude, can run unattended)

1. **Branch** `blaney/local-ai` from `main`.
2. **Hardware facts.** Check them; don't assume:
   - GPU: `nvidia-smi --query-gpu=name,memory.total,compute_cap --format=csv`. Runbook 14 says it is an
     RTX 3060, which is compute 8.6, so `cudaArches = [ "sm_86" ]`. The module defaults to gaming-pc's
     `sm_89`, and a wrong arch builds a binary that falls back to the CPU.
   - Check VRAM (12 GB or 8 GB on a 3060), RAM (`free -g`) and disk space (`df -h /`).
3. **Config:**
   - `hosts/blaney-pc/apps.nix`: add `customConfig.programs.localLlm`, modelled on gaming-pc's, but:
     - `cudaArches` set from step 2.
     - `private.dir = "/mnt/private-local/llm"`.
     - **No** `interfaces` / `allowedSources` / `corsAddresses`. blaney-pc reaches no VPN peers that
       should use it, so Open WebUI stays localhost-only.
     - `modelsDir`: leave the default (`/var/lib/ollama/models`, internal disk) if `/` has room for the
       models (see the model step below). Weights aren't private, so they never go on the encrypted USB
       stick, and loading tens of GB from a flash drive would be painfully slow. If `/` is too small,
       pick another internal disk, or say so in the PR. Don't fill his root disk.
     - `opencode.models`: same as gaming-pc, minus anything you skip in the model step.
   - `hosts/blaney-pc/hardware.nix` already has `privateLocal.enable = true;` (SimpleX Chat
     turned it on, see `docs/simplex.md`). The default device
     `/dev/disk/by-partlabel/private-local` is what Part 2 creates. Leave it as it is.
4. **Ask Blaney: app-menu entries, or just the terminal commands?** Lando wants this to be his
   choice. Put it to him plainly, along these lines: "Do you want buttons in your app menu to unlock
   and lock your private AI, or are you happy typing `private-local` in a terminal?"
   - **Menu entries:** add them blaney-pc only (`hosts/blaney-pc/home.nix` or `blaney-commands.nix`,
     never a shared module).
     - An "unlock" entry opens a terminal running `private-local`, then, once unlocked, opens
       http://localhost:8080 in his browser.
     - A matching "lock" entry runs `private-local -u`.
     - He picks their names and icons.
   - **Just commands:** add no entries.
   - Either way, add `private-local`, `private-local -u`, `llm-status` and `opencode` to
     `blaney-help`.
   - **Unattended, don't decide for him:** skip the entries, and put the question first in Part 3.
     Adding them then is a small follow-up commit plus rebuild on the same branch.
5. **Release note:** one file in `hosts/blaney-pc/release-notes/` (see its README), matching his
   answer to step 4. For example: "You have your own private AI now. Plug in your USB stick and click
   Private AI in your app menu.", or "…and type private-local in a terminal."
6. **chown, `rebuild`.** `ollama-cuda` isn't in the binary cache. The first rebuild compiles it for
   `cudaArches`, which can take an hour or more. That's expected, not a hang.
7. **Models** (`llm-pull`, see docs/local-llm.md). These don't need the USB stick:
   - `llm-pull gpt-oss:20b gemma4:26b nomic-embed-text`
   - `qwen4:35b-a3b` (36 GB) only if RAM + VRAM leaves room: roughly RAM ≥ 48 GB. Otherwise skip it, drop
     it from `opencode.models`, and say why in the PR.
   - On 12 GB of VRAM, gpt-oss and gemma4 spill partly into RAM. They are slower, but that's fine. If the
     card is the 8 GB 3060, also pull `gemma4:12b`, which fits fully, and mention it.
   - Check the total download against `df` **before** pulling.
8. **Checks** (all doable without him):
   - `systemctl is-active ollama` is active.
   - `ollama list` shows the models.
   - A plain `ollama pull` against the normal (jailed) server **fails**, while `llm-pull` works. That
     proves the IP filter (docs/local-llm.md, "Offline").
   - With the stick not set up yet, `private-local -s` says "Locked." and `open-webui` is inactive.
   - `runuser -u insideabush -- bash -lc 'cd /tmp && opencode --version'` prints the "locked … run private-local first" refusal.
   - Claude runs as root and opencode refuses root, so always test it as him.

**If running unattended, stop here.** Open a **draft** PR covering Part 1, and list Parts 2–3 as
waiting for Blaney. Wiping a drive and choosing a passphrase both need him there.

## Part 2: his USB stick becomes the private drive (Blaney in person)

1. **Find the stick:** ask him to plug it in, then use `lsblk -o NAME,SIZE,MODEL,TRAN,MOUNTPOINTS` (TRAN = `usb`).
   - **Everything on it will be erased.** Tell him that plainly, show him its name and size, and get a
     clear yes. Also check it isn't one of his game or system drives.
   - Unmount it if his desktop auto-mounted it.
2. **Partition it** (Claude, as root): a GPT label and one partition covering the whole stick, with
   partlabel `private-local` and type 8309. For example:
   `sgdisk --zap-all /dev/sdX && sgdisk -n 1:0:0 -t 1:8309 -c 1:private-local /dev/sdX`
   (`nix shell nixpkgs#gptfdisk` if it's missing). Then check `ls -l /dev/disk/by-partlabel/private-local`.
3. **The passphrase never goes through Claude.** He types it himself. This is the one place the
   "never hand him a command" rule bends, because it's a secret. Have him open a **separate terminal**
   (not the Claude chat) and run these two commands there, one at a time:
   ```
   sudo cryptsetup luksFormat --type luks2 --label private-local /dev/disk/by-partlabel/private-local
   sudo cryptsetup open /dev/disk/by-partlabel/private-local private-local
   ```
   - Walk him through it:
     - first his sudo password
     - then `YES` in capitals
     - then his new passphrase twice
     - then the passphrase once more for the second command
   - He tells you when both are done. Check with `ls /dev/mapper/private-local` before going on.
   - It should **not** be his sudo password, and he must remember it. **If he forgets it, everything on
     the stick is gone for good.** Say that plainly.
   - If `cryptsetup` isn't on PATH yet, the rebuild in Part 1 didn't land. Use the full store path from
     `nix build --print-out-paths nixpkgs#cryptsetup` (the `-bin` output).
4. **Filesystem** (Claude):
   - `mkfs.ext4 -L private-local-fs /dev/mapper/private-local`
   - mount it on `/mnt/private-local`, then `chown insideabush:users` it and `chmod 0750` it
   - unmount, then `cryptsetup close private-local`
5. **Tell him the one rule for a USB stick:** lock it (his lock menu entry if he chose one, or `private-local -u`) **before
   pulling it out**. Pulling it while unlocked can corrupt his chats.

## Part 3: first use (Blaney in person, Claude checks)

0. If step 4's question is still open (unattended run), ask him now. If he wants the menu entries,
   add them, rebuild, and update the release note before going on.
1. He unlocks it, using his menu entry or by running `private-local` in a separate terminal, and
   enters his passphrase.
   - Check: `private-local -s` says unlocked.
   - Check: `systemctl is-active open-webui` is active. It needs about a minute to start listening, so
     poll `curl -s localhost:8080/health`.
   - Check: `/mnt/private-local/llm/open-webui/data/webui.db` exists.
2. In the browser at http://localhost:8080 **he creates his account**. The first account becomes the
   admin. He picks a model and sends a message. It must answer, which proves the GPU build works.
   `ollama ps` while it answers should show it on the GPU (`100% GPU` or a CPU/GPU split).
3. **Lock/unlock cycle:**
   - Lock: Open WebUI stops, `/dev/mapper/private-local` is gone, `/mnt/private-local` no longer exists.
   - Unlock again: his chat is still there.
   - Also check that opencode works for him while it's unlocked: `runuser -u insideabush -- …`, in a
     project folder, sandboxed, offline.
4. **SimpleX Chat uses the same stick** (`docs/simplex.md`). While it is unlocked, he opens
   SimpleX from his app menu. It must open, and `/mnt/private-local/simplex/data` must fill
   with its `simplex_v1_*` files once he creates his profile. Then lock: `private-local -u`
   refuses while SimpleX is open (it names it), so he quits SimpleX first. With the stick locked,
   opening SimpleX from the menu must offer to unlock it rather than open. With the stick
   unplugged it must say to plug it in.
5. Mark the PR ready, and note what was verified on the real hardware.

**Done when:**
- With the stick locked, nothing AI-related holds his chats, and opencode refuses to start.
- With it unlocked, he can chat at http://localhost:8080 on his GPU, and his chats survive a lock/unlock.
- Everything he typed lives only under `/mnt/private-local/llm` on the encrypted stick.
- SimpleX opens only while the stick is unlocked, and its chats live under `/mnt/private-local/simplex`.

**Notes, so Claude doesn't get these wrong:**
- **Don't touch the shared modules for blaney-only choices.** If something in `local-llm.nix` /
  `private-local.nix` truly doesn't work on blaney-pc, fix it there generically and explain in the PR,
  because gaming-pc runs the same code.
- If Open WebUI fails with `status=200/CHDIR`, the partition root or `llm/` lost its `o+x`. The
  `open-webui-state-dir` unit sets that on every unlock, so check that unit ran.
- `private-local` with no stick plugged in prints "isn't there". That's the expected message, not a bug.
- No homelab or VPN steps are needed for any of this.
