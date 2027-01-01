# ~/nixos-config/hosts/asus-laptop/hardware.nix
{ config, pkgs, lib, ... }:

{
  customConfig.hardware = {
    unstable = false; # Older hardware — use stable 6.12 LTS kernel + stable NVIDIA
    nvidia = {
      enable = true;
      laptop = {
        enable = true;
        amdgpuID = "PCI:4:0:0";
        nvidiaID = "PCI:1:0:0";
      };
    };
    display.backlight.enable = true;
    kbdBacklight.enable = true;
    battery.enable = true;
    wifi.waybar.enable = true;  # Roaming host — WiFi picker in the Hyprland bar
    bluetooth.waybar.enable = true;  # BT status in the Hyprland bar (click: blueman, right-click: power)
  };

  # RTX 3060 Mobile (Ampere): open kernel modules, as on gaming-pc (NVIDIA's
  # recommended path for Turing+). They are what kernelSuspendNotifier needs: the
  # driver then suspends from the kernel instead of nvidia-suspend.service, whose
  # nvidia-sleep.sh adds its own `chvt 63` VT switch to every suspend. (The kernel
  # still VT-switches on suspend regardless; see keyd-resume-restart below.)
  hardware.nvidia.open = lib.mkForce true;
  hardware.nvidia.powerManagement.kernelSuspendNotifier = true;

  # Restart keyd shortly after every resume. Suspend VT-switches away from Hyprland,
  # which drops and re-adds every input device on return; the first key after that
  # makes Hyprland (0.55.4) switch to keyd's keyboard and drops that key's
  # modifiers, so the first password typed into the lid-close lock lost its
  # first Shift and was always rejected. A freshly created keyd virtual keyboard
  # becomes the current one, so the first keypress is read correctly again.
  # Keys pressed during the ~2s window after opening the lid can be lost.
  systemd.services.keyd-resume-restart = let
    sleepTargets = [ "suspend.target" "hibernate.target" "hybrid-sleep.target" "suspend-then-hibernate.target" ];
  in {
    description = "Recreate keyd's virtual keyboard after resume (Hyprland first-key fix)";
    after = sleepTargets;
    wantedBy = sleepTargets;
    serviceConfig.Type = "oneshot";
    script = ''
      sleep 2
      systemctl restart keyd.service
    '';
  };

  services.keyd = {
    enable = true;
    keyboards = {
      # This name comes from your keyd monitor output
      "Asus Keyboard" = {
        ids = [ "*" ]; # Match any ID for this named device

        # 'settings' is the correct option that builds the .conf file.
        # This block will generate a config file with a [main] section.
        settings = {
          main = {
            # This line creates the entry 'f4 = minus' inside the [main] section.
            f9 = "minus";
          };
        };
      };
    };
  };
}
