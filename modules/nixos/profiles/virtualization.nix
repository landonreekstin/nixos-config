# ~/nixos-config/modules/nixos/profiles/virtualization.nix
#
# Local VMs with QEMU/KVM + libvirt, driven from virt-manager: mainly a Windows 11 guest.
# * UEFI: QEMU ships the OVMF firmware itself now (the old `qemu.ovmf` submodule is gone),
#   so virt-manager offers UEFI firmware with no extra setup. Pick the `*.secboot` one
#   for Windows 11.
# * TPM 2.0 (Windows 11 insists): swtpm, added in virt-manager as an emulated TPM, CRB, v2.0.
# * USB passthrough from the virt-manager window works via SPICE redirection.
# * Guest networking: libvirt's default NAT network on virbr0. It is trusted in the host
#   firewall, or the guest never gets a DHCP lease. Start it once with
#   `sudo virsh net-autostart default && sudo virsh net-start default`.
# Disk images live in /var/lib/libvirt/images, never in Nix.
{ config, pkgs, lib, ... }:
let
  cfg = config.customConfig.profiles.virtualization;
in
{
  options.customConfig.profiles.virtualization.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "QEMU/KVM + libvirt + virt-manager (UEFI and TPM for Windows 11 guests).";
  };

  config = lib.mkIf cfg.enable {
    virtualisation.libvirtd = {
      enable = true;
      qemu.swtpm.enable = true;
    };
    # libvirtd.nix always adds the cloud-hypervisor driver daemon, and cloud-hypervisor
    # 53.1 is marked insecure (GHSA-v7p5-939x-236r), which fails evaluation. QEMU is the
    # only driver used here, so drop virtchd rather than permit the insecure package.
    systemd.services.virtchd = {
      enable = false;
      path = lib.mkForce [ ];
    };
    virtualisation.spiceUSBRedirection.enable = true;
    programs.virt-manager.enable = true;

    users.users.${config.customConfig.user.name}.extraGroups = [ "libvirtd" ];

    networking.firewall.trustedInterfaces = [ "virbr0" ];
  };
}
