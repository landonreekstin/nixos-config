<!-- ~/nixos-config/docs/installation.md -->
> **Read this when**: deploying a brand-new host, building an installer USB, or
> re-installing an existing machine.

# Installation

There are three ways in, from simplest for the person at the keyboard to most flexible:

| Path | Needs | Use for |
|---|---|---|
| **Offline USB for one host** | a big enough USB stick, nothing else | re-installing a non-sops host where nobody technical is present (justus-pc) |
| **Remote deploy (nixos-anywhere)** | gaming-pc able to SSH to the target | any host, incl. sops/secrets hosts |
| **On-target online install** | network on the target | off-site sops-less installs without the big USB |

## Simplest: Offline installer USB for one host

`packages.x86_64-linux."installer-<host>"` exists for every host with a
`hosts/<host>/disko-config.nix`. It is our installer ISO with that host's **whole system
already inside it** (closure + disko script), and a guided installer that starts by itself
on the first screen. No network, no admin machine, no typing of commands:

```bash
NIXPKGS_ALLOW_UNFREE=1 nix build --impure .#installer-justus-pc
sudo dd if=$(readlink -f result)/iso/*.iso of=/dev/sdX bs=4M conv=fsync oflag=direct status=progress
```

Size: the justus-pc ISO is ~9.8 GB (KDE + gaming + NVIDIA), so use a **16 GB or larger** stick. Building it
compiles the NVIDIA module (unfree, not in the binary cache) and then squashes the closure
(zstd); expect tens of minutes.

On the target: boot the stick (boot-menu key: F12/F11/F8; **turn Secure Boot off** if it
won't boot; the ISO is unsigned). The installer (`installer/install-host.sh`):

1. lists the internal drives, defaulting to the one in the host's disko config (any other
   drive works too: it rewrites the disk path in the disko script, which is safe because
   everything below the disk is addressed by partlabel)
2. erases only after the user types `ERASE`
3. asks for the user's login password (set with `chpasswd`)
4. runs disko, then `nixos-install --system <baked toplevel>` with substituters off
5. saves the machine's real hardware config to `/var/lib/nixos-install/hardware-configuration.nix`
   on the new system and warns if it needs initrd drivers (or a CPU vendor) the committed one lacks;
   if so, copy that file into `hosts/<host>/` afterwards
6. tells them to pull the stick and press Enter to reboot

Limits:
- **sops hosts can't use it** (`sopsPassword = true` fails an assertion): their secrets
  are encrypted to a host key that only exists after the install. Use nixos-anywhere.
- The installed system is the commit the ISO was built from. Nothing is cloned; on lando's
  hosts run `post-install` afterwards as usual.
- `blaney-todo` can prepare the stick on blaney-pc: `docs/runbooks/blaney/17-justus-install-usb.md`.

## Remote deploy via nixos-anywhere (LAN or VPN)

**One-time USB creation** (reusable for all future installs; root SSH is key-only):
```bash
nix build .#nixosConfigurations.installer.config.system.build.isoImage
sudo dd if=$(readlink -f result)/iso/*.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

**Deploy workflow** (run from gaming-pc):
1. Boot target from the installer USB — SSH starts automatically with lando's key
2. Find the target IP (`nmap -sn 192.168.1.0/24` or check router DHCP)
3. From gaming-pc:
   ```bash
   ./scripts/deploy-host.sh <hostname> <target-ip>
   # For VPN/WireGuard: ./scripts/deploy-host.sh <hostname> <wg-ip> 22
   ```
4. The script:
   - generates the host's SSH host key and its **post-quantum sops age key**
     (`age-keygen -pq`, like `modules/nixos/sops.nix`) and ships both with the install,
     so secrets decrypt on the first boot;
   - adds the key to the right `.sops.yaml`: `~/nixos-private` when the host sets
     `customConfig.private.checkout`, this repo's otherwise (blaney-pc, atl-mini-pc).
     The anchor and a `secrets/<hostname>.yaml` rule are created if missing; a
     re-deploy replaces the old key. `--common` also adds it to `secrets/common.yaml`
     (opt-in: only hosts that use the shared secrets);
   - writes the password hashes, re-encrypts every secrets file to the new recipients
     (`sops updatekeys`), and stops **before the wipe** unless the new key decrypts
     each file it should;
   - private hosts: commits `~/nixos-private` locally, and installs with its
     committed tree in place of `private-stub` (nixos-anywhere has no `--override-input`);
   - runs nixos-anywhere (disko wipe, install, hardware config capture), then commits
     the hardware config here.
5. Nothing is pushed unless you answer `y` at the end or pass `--push`. If the install
   fails, the script prints the `git reset` that undoes the key commit. Preview the key
   changes with no target and no commits: `./scripts/deploy-host.sh --dry-run [--common] <hostname>`.
6. On lando's machines only: SSH in and run `post-install` to set up GitHub SSH access

## Fallback: On-target online install (no LAN access to gaming-pc)

The generic installer USB also provides a helper that clones the repo and runs the
on-target installer automatically (connect Wi-Fi with `nmtui` first if needed):
```bash
sudo nixos-install-local <hostname> <username>
```

Or manually (from a live NixOS ISO):
```bash
git clone https://github.com/landonreekstin/nixos-config.git /tmp/nixos-config
sudo /tmp/nixos-config/scripts/install-new-host.sh <hostname> <username>
```

## New host checklist

Before deploying, the host config must exist in git:
- `hosts/<hostname>/default.nix` — with `sopsPassword = true` in the user block
- `hosts/<hostname>/disko-config.nix` — disk layout
- `hosts/<hostname>/hardware-configuration.nix` — placeholder (`{}`) or generated
- nothing in `.sops.yaml`: `scripts/deploy-host.sh` adds the host's anchor and
  creation rule (to `~/nixos-private/.sops.yaml` for private hosts) and generates the
  hardware config.

After first boot, run `post-install` to complete setup and establish Git access.

