# ~/nixos-config/modules/home-manager/hyprland/desktops/glade/waybar.nix
{ config, pkgs, lib, customConfig, ... }:

let
  on = lib.elem "hyprland" customConfig.desktop.environments
    && customConfig.homeManager.hyprland.desktops.default == "glade";
  c = import ./colors.nix;
in
{
  config = lib.mkIf on {
    programs.waybar.settings.mainBar = {
      # Behind every window, so a title bar dragged up here can still be grabbed and a
      # fullscreen game covers it. hyprland.nix keeps it in front of the glade's picture.
      layer = lib.mkForce "bottom";
      height = lib.mkForce 40;
      spacing = lib.mkForce 0;
      clock = {
        format = "{:%a %d %b  %I:%M %p}";
      };
    };

    # The night sky with a line of glowing moss along it, and chunky wooden-board
    # buttons (an ink outline, a hard 2px drop shadow) like the name boards in the glade.
    programs.waybar.style = ''
      * {
        font-family: "${c.font}", "JetBrainsMono Nerd Font", "Noto Color Emoji", sans-serif;
        font-size: 15px;
        min-height: 0;
        border: none;
        border-radius: 0;
      }

      window#waybar {
        background: alpha(${c.night}, 0.92);
        color: ${c.text};
        border-bottom: 2px solid alpha(${c.moss}, 0.55);
      }

      tooltip {
        background: ${c.ink};
        border: 2px solid ${c.pink};
        border-radius: 8px;
      }
      tooltip label { color: ${c.text}; }

      #custom-glade-home, #custom-glade-apps, #custom-glade-games, #custom-power,
      #taskbar button, #pulseaudio, #clock, #tray, #custom-vpn, #custom-branch {
        margin: 5px 4px 6px 4px;
        padding: 0 12px;
        color: ${c.text};
        background: ${c.board};
        border: 2px solid ${c.ink};
        border-radius: 8px;
        box-shadow: 0 2px 0 ${c.ink};
      }

      /* the three big buttons each glow in their own colour */
      #custom-glade-home { color: ${c.moss}; border-color: alpha(${c.moss}, 0.7); margin-left: 10px; }
      #custom-glade-apps { color: ${c.violet}; border-color: alpha(${c.violet}, 0.7); }
      #custom-glade-games { color: ${c.amber}; border-color: alpha(${c.amber}, 0.7); }
      #custom-power      { color: ${c.pink}; border-color: alpha(${c.pink}, 0.7); margin-right: 10px; }

      #custom-glade-home:hover, #custom-glade-apps:hover, #custom-glade-games:hover, #custom-power:hover,
      #taskbar button:hover, #pulseaudio:hover, #clock:hover {
        color: #ffffff;
        background: ${c.boardHi};
        border-color: ${c.pink};
      }

      #taskbar button.active { background: ${c.boardHi}; border-color: ${c.pink}; }
      #taskbar button.minimized { opacity: 0.6; }
      /* window buttons sit a little tighter, so a busy day does not push the clock off the edge */
      #taskbar button { margin-left: 2px; margin-right: 2px; padding: 0 8px; }

      #clock, #pulseaudio, #tray { color: ${c.amber}; }

      /* the VPN board glows green while connected and goes dim when it isn't */
      #custom-vpn.on  { color: ${c.moss}; border-color: alpha(${c.moss}, 0.7); text-shadow: 0 0 6px ${c.moss}; }
      #custom-vpn.off { color: alpha(${c.text}, 0.45); }
      /* the branch board: calm cyan, or glowing pink when there is more to it (point at it to see) */
      #custom-branch.calm   { color: ${c.cyan}; border-color: alpha(${c.cyan}, 0.5); }
      #custom-branch.nuance { color: ${c.pink}; border-color: ${c.pink}; text-shadow: 0 0 6px ${c.pink}; }
      #custom-vpn:hover { color: #ffffff; background: ${c.boardHi}; border-color: ${c.pink}; }
    '';
  };
}
