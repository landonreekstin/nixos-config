# ~/nixos-config/modules/nixos/homelab/service-hardening.nix
# Not a module: a systemd serviceConfig fragment, imported by the homelab modules whose
# services had no sandboxing (security audit M7, Dec 2026).
#
# It is the set nixpkgs gives Sonarr/Radarr (exposure 1-2), which these .NET and Python
# web apps run fine under, plus two additions:
#   - ProtectSystem=full: /usr, /boot and /etc read-only.
#   - /mnt/private inaccessible: no media service has any business in the private share.
# Every value is mkDefault so an upstream module that sets the same key keeps its own.
#
# Usage: systemd.services.<name>.serviceConfig = import ./service-hardening.nix { inherit lib; };
# Deliberately absent: MemoryDenyWriteExecute (breaks .NET's JIT) and ProtectSystem=strict
# (each app writes to paths it learns from its own UI: library roots, download folders).
{ lib }:
lib.mapAttrs (_: lib.mkDefault) {
  ProtectSystem = "full";
  ProtectHome = true;
  InaccessiblePaths = [ "-/mnt/private" ];
  PrivateTmp = true;
  PrivateDevices = true;
  PrivateUsers = true;
  ProtectHostname = true;
  ProtectClock = true;
  ProtectKernelTunables = true;
  ProtectKernelModules = true;
  ProtectKernelLogs = true;
  ProtectControlGroups = true;
  ProtectProc = "invisible";
  NoNewPrivileges = true;
  RestrictSUIDSGID = true;
  RestrictRealtime = true;
  RestrictNamespaces = true;
  LockPersonality = true;
  RemoveIPC = true;
  CapabilityBoundingSet = "";
  RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" ];
  SystemCallArchitectures = "native";
  SystemCallFilter = [ "@system-service" "~@privileged" "~@debug" "~@mount" "@chown" ];
}
