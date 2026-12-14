# ~/nixos-config/hosts/gaming-pc/storage.nix
{ config, pkgs, lib, ... }:

# Games NVMe (nvme0n1 — kernel numbering moves between boots, so never match by name),
# repurposed from a retired Gentoo install:
#   p1  1G    unused (was Gentoo's ESP)
#   p2  8G    swap  -> nixos-swap
#   p3  1T    ext4  -> /mnt/games (Linux Steam library, LLM weights, ...)
#   p4  630G  ntfs  -> /mnt/games-windows (Windows' "Games" drive: its Steam library
#                      and a pagefile; shared with Windows, which mounts it too)
#   p5  200G  LUKS  -> private-local: NEVER mounted here, only by the `private-local`
#                      command (modules/nixos/hardware/private-local.nix)
# Windows itself is on the 1TB NVMe and is not touched by this config.
#
# Partitioning is manual on this host (no disko), so the partitions are matched by
# label/UUID rather than device name.
{
  fileSystems."/mnt/games" = {
    device = "/dev/disk/by-label/nixos-games";
    fsType = "ext4";
    # nofail + a short timeout so a disk fault degrades to "no games library"
    # instead of blocking boot, same reasoning as hosts/optiplex-nas/storage.nix.
    options = [ "defaults" "nofail" "x-systemd.device-timeout=5s" ];
  };

  # Windows' games drive, read-write through the in-kernel ntfs3 driver. By UUID: the
  # NTFS label is just "Games". If Windows leaves the volume dirty (a crash, Fast
  # Startup/hibernation, a pending chkdsk) ntfs3 refuses it and boot carries on without
  # it: boot Windows, let it shut down cleanly, and it mounts again on the next boot.
  #
  # Ownership is by group, not uid=: ntfs3 takes only a numeric uid, and lando's is
  # auto-allocated (1002 here; see the uid note in modules/nixos/homelab/nas-client.nix).
  # Group `users` with rw (umask 0002) is enough. No tmpfiles rule, as for /mnt/games.
  fileSystems."/mnt/games-windows" = {
    device = "/dev/disk/by-uuid/729F5F9C760662D0";
    fsType = "ntfs3";
    options = [
      "nofail" "x-systemd.device-timeout=5s"
      "gid=100" "umask=0002"
      "windows_names"   # refuse names Windows can't open (e.g. trailing dots, "aux")
      "prealloc"
    ];
  };

  # hardware-configuration.nix declares `swapDevices = [ ]`; list options
  # concatenate rather than conflict, so this merges cleanly with it.
  swapDevices = [
    { device = "/dev/disk/by-label/nixos-swap"; }
  ];

  # Ownership of /mnt/games (lando:users, so Steam can write to the library root)
  # is stored on the ext4 filesystem itself and is deliberately NOT re-asserted by
  # a systemd.tmpfiles rule. A tmpfiles rule would race the mount during a rebuild
  # activation and, worse, would create a user-writable /mnt/games on / whenever the
  # nofail mount is absent -- letting Steam quietly install games onto the root disk.
  # Leaving it unmanaged means a missing mount fails loudly instead.
}
