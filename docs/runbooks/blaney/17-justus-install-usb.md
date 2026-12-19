# Make a USB stick to put Linux back on Justus's PC

**What's wanted:** justus-pc (Justus's computer) used to run NixOS and doesn't any more.
Blaney is going to reinstall it. This task builds the offline installer image for justus-pc
on blaney-pc and writes it to a USB stick that Blaney plugs in. Once the stick is done, Blaney
boots her PC from it and follows the screen. No internet or commands are needed there.

**Read first:** `docs/installation.md`, section "Simplest: Offline installer USB for one host".
It covers what the image contains and what its on-screen installer does
(`installer/offline.nix`, `installer/install-host.sh`).

**This task changes no config.** It doesn't edit blaney-pc's files, so there's no `blaney/`
branch, no commit, no PR and no release note. Don't create any of them. Work from a clean
checkout of current `origin/main` (a throwaway `git worktree` is fine, then remove it at the
end) so the image matches what Lando merged. Leave the repo exactly as you found it.

**Walk-away (unattended) run:** do step 1 only. Copy the ISO to `~/justus-pc-installer.iso`
(owned by insideabush) and stop. Writing to a disk needs Blaney there to say which stick, so
never write to any disk unattended. The menu will show this task as not done, which is expected.

## Steps

1. **Build the image.** From the `origin/main` checkout:
   `NIXPKGS_ALLOW_UNFREE=1 nix build --impure .#installer-justus-pc -o /tmp/justus-installer`.
   - Expect a long build: the NVIDIA driver compiles, then the whole system is squashed into
     the ISO. Tens of minutes is normal, not a hang.
   - Check `df -h /nix` first. The build needs roughly 2–3× the ISO size free.
   - Note the ISO size: `ls -l /tmp/justus-installer/iso/*.iso`. The stick must be bigger.
2. **Find the stick safely.** This is the step where a mistake would erase blaney-pc's own
   drives, so don't guess:
   - Ask Blaney to **unplug** the USB stick if it's in, then run `lsblk -dnpo NAME,SIZE,MODEL,TRAN`.
   - Ask him to **plug it in** and wait a few seconds, then run the same command again.
   - The target is the **one new** device that appears. It must have `TRAN` = `usb`.
   - Refuse, and ask again, if there's no new device or more than one.
   - Refuse any device where `lsblk -no MOUNTPOINTS` shows anything under `/`, `/boot`, `/home`,
     `/nix` or `/mnt/private-local`, or which holds blaney-pc's `private-local` partition. That
     is his own encrypted stick (docs/simplex.md, docs/local-llm.md), not a blank one.
   - It must be bigger than the ISO. Ask for a 16 GB or larger stick if it isn't (the image is about 10 GB).
3. **Confirm with him in plain words,** for example: "The 32 GB SanDisk stick you just plugged in:
   everything on it will be erased. OK?" Only continue on a clear yes.
4. **Write it:**
   - `umount` any of its mounted partitions.
   - `dd if=/tmp/justus-installer/iso/<name>.iso of=/dev/sdX bs=4M conv=fsync oflag=direct status=progress`
   - Verify with `cmp -n $(stat -c %s <iso>) <iso> /dev/sdX`. It must print nothing.
   - `sync`, then `udisksctl power-off -b /dev/sdX`.
5. **Tell Blaney what to do on her PC.** Keep it to these short steps, in plain words:
   1. Plug the stick into Justus's PC and switch it on. Straight away, tap the boot-menu key
      (usually F12, F11 or F8; it shows briefly on the first screen) and pick the USB stick.
   2. If it won't start from the stick, go into the BIOS (usually Del or F2) and turn
      **Secure Boot** off, then try again.
   3. Follow the screen:
      - Pick the drive it suggests.
      - Type `ERASE`. This wipes her drive, and that is expected.
      - Choose her password, twice.
   4. It takes about 10–20 minutes. When it says "All done", pull out the stick and press Enter.
   5. She logs in as **justus** with the password he chose.
   6. If something goes wrong, or the screen says the hardware "looks a bit different", take a
      photo of the screen and send it to Lando.
6. Clean up: remove the throwaway worktree and the `/tmp/justus-installer` link. Keep the
   ISO only if Blaney wants a spare copy.

**Done when:** the stick is written, `cmp` shows it matches the ISO, it is powered off, and
Blaney has the steps above.

**Notes:**
- Don't edit, move or delete this runbook file. Lando removes it once Justus's PC is back.
- If the build fails, don't try to fix the config on blaney-pc. That would need a PR and a
  rebuild of a machine that isn't his. Report the error to Blaney in one sentence ("the
  image didn't build, I've saved the error for Lando") and save the log to
  `~/justus-installer-build-error.log`.
