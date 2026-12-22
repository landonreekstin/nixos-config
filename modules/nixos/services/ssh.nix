# ~/nixos-config/modules/nixos/services/ssh.nix
{ config, pkgs, lib, inputs, ... }: # inputs might not be needed here anymore unless ssh itself uses a flake input

let
  sshCfg = config.customConfig.services.ssh;
  sshIsEnabled = sshCfg.enable;
in
{
  options.customConfig.services.ssh = with lib; {
    enable = mkOption { 
      type = types.bool; 
      default = false; 
      description = "Enable OpenSSH server."; 
    };
    # port = mkOption { type = types.port; default = 22; };

    persistentSessions.enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Drop every interactive SSH login into a persistent tmux session named `ssh`
        (attach if it exists, else create). Disconnecting only detaches, so a long
        `claude` task keeps running and the next SSH login lands back on it.
        Bypass for one login with `ssh -t <host> NO_TMUX=1 bash -i`.
      '';
    };
  };

  # This module no longer imports vscode-server.
  # It only defines its own config block.
  config = lib.mkIf sshIsEnabled (lib.mkMerge [
    {
      services.openssh = {
        enable = true; # Enable the actual SSH service
        # Only the labelled keys in common/users-groups.nix. A key hand-added to
        # ~/.ssh/authorized_keys would otherwise outlive every rebuild unseen.
        authorizedKeysInHomedir = false;
        settings = {
          PasswordAuthentication = false;
          # PasswordAuthentication does not cover this method, and with PAM it IS a
          # password prompt: until this was set, every ssh.enable host still accepted
          # the user's password (security audit 2026-12). remote-admin.nix already had it.
          KbdInteractiveAuthentication = false;
          PermitRootLogin = "no";
          # Only the host's own user ever logs in over SSH (lando, or heather on atl-mini-pc).
          AllowUsers = [ config.customConfig.user.name ];
          MaxAuthTries = 3;
          # Nothing forwards an agent *into* these hosts (only `ssh blaney`, which lands on
          # remote-admin.nix's sshd). TCP forwarding stays: ssh -L for xrdp and VS Code
          # Remote both need it.
          AllowAgentForwarding = false;
          # Post-quantum hybrid key exchange only (Dec 2026 audit). OpenSSH already prefers
          # mlkem768x25519; this removes the classical fallback. sntrup761 is kept for
          # clients that predate ML-KEM (OpenSSH 8.5-9.8, e.g. Windows' built-in ssh).
          KexAlgorithms = [ "mlkem768x25519-sha256" "sntrup761x25519-sha512" "sntrup761x25519-sha512@openssh.com" ];
          # Keepalive settings to prevent idle connections from being dropped by firewalls/NAT
          ClientAliveInterval = 60;
          ClientAliveCountMax = 3;
        };
      };
    }

    # Persistent sessions. logind's KillUserProcesses is false (NixOS default), so a
    # tmux server outlives the SSH login that started it — nothing else is needed.
    (lib.mkIf sshCfg.persistentSessions.enable {
      programs.tmux = {
        enable = true;
        # The 500ms default makes Esc sluggish in TUIs like Claude Code.
        escapeTime = 10;
        historyLimit = 50000;
        terminal = "tmux-256color";
        extraConfig = ''
          set -g mouse on
          set -g allow-passthrough on
          set -ga terminal-features ",*:RGB"
          set -g status-left "[#H:#S] "
          set -g status-left-length 40
          # Phone SSH clients (ConnectBot) send no wheel events, and their swipe scrolls
          # only their own scrollback, which stays empty while tmux sits on the
          # alternate screen. Draw on the normal screen instead, so scrolled-off lines
          # land in the client's scrollback; desktop terminals still scroll via `mouse on`.
          set -ga terminal-overrides ",*:smcup@:rmcup@"
          # PgUp opens copy-mode (scrolling one page up) at a shell prompt; full-screen
          # apps (vim, less) on the alternate screen still get PgUp themselves.
          bind -n PPage if -F "#{alternate_on}" "send-keys PPage" "copy-mode -eu"
        '';
      };

      # Auto-attach only for a real interactive SSH login. Skipped for: `ssh host cmd`,
      # scp/rsync (non-interactive), VS Code Remote terminals, shells already inside
      # tmux, and NO_TMUX=1. `exec` so detaching (Ctrl-b d) ends the SSH connection.
      programs.bash.interactiveShellInit = ''
        if [[ $- == *i* && -n "$SSH_CONNECTION" && -z "$TMUX" && -z "''${NO_TMUX:-}" \
              && "$TERM" != dumb && "''${TERM_PROGRAM:-}" != vscode && -t 0 ]]; then
          exec ${config.programs.tmux.package}/bin/tmux new-session -A -s ssh
        fi
      '';
    })
  ]);
}
