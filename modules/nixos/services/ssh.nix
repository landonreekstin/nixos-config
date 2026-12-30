# ~/nixos-config/modules/nixos/services/ssh.nix
{ config, pkgs, lib, inputs, ... }: # inputs might not be needed here anymore unless ssh itself uses a flake input

let
  sshCfg = config.customConfig.services.ssh;
  sshIsEnabled = sshCfg.enable;

  # `tm`: pick a tmux session to attach, start a new one, or skip tmux. Shown at every
  # interactive SSH login, and runnable by hand (inside tmux it switches session instead).
  # `tm <name>` attaches to <name>, creating it if needed: `ssh -t <host> tm claude2`.
  # With --login it exits 1 for "plain shell", so the login shell carries on.
  tmuxBin = "${config.programs.tmux.package}/bin/tmux";
  tm = pkgs.writeShellScriptBin "tm" ''
    login=0
    if [[ "''${1:-}" == --login ]]; then login=1; shift; fi

    go() {  # attach to session $1, creating it if it does not exist
      if [[ -n "''${TMUX:-}" ]]; then
        ${tmuxBin} has-session -t "=$1" 2>/dev/null || ${tmuxBin} new-session -d -s "$1"
        exec ${tmuxBin} switch-client -t "=$1"
      fi
      exec ${tmuxBin} new-session -A -s "$1"
    }
    plain() { echo; if (( login )); then exit 1; else exit 0; fi; }

    if [[ -n "''${1:-}" ]]; then go "$1"; fi

    trap plain INT
    mapfile -t names < <(${tmuxBin} list-sessions -F '#{session_name}' 2>/dev/null)

    echo "tmux sessions on $(hostname):"
    if (( ''${#names[@]} == 0 )); then echo "  (none)"; fi
    for i in "''${!names[@]}"; do
      s=''${names[$i]}
      info=$(${tmuxBin} display-message -p -t "=$s:" \
        '#{?session_attached,attached,detached}|#{session_windows}|#{pane_current_command}|#{pane_current_path}')
      IFS='|' read -r state wins cmd path <<<"$info"
      path=''${path/#$HOME/\~}
      printf '  %d) %-12s %-8s %s win  %-8s %s\n' "$((i + 1))" "$s" "$state" "$wins" "$cmd" "$path"
    done
    echo "  n) new session (or type a name)    s) plain shell, no tmux"

    read -rp "Choice [n]: " c || plain
    case "$c" in
      ""|n|N)
        k=1; while ${tmuxBin} has-session -t "=$k" 2>/dev/null; do k=$((k + 1)); done
        go "$k" ;;
      s|S) plain ;;
      *)
        if [[ "$c" =~ ^[0-9]+$ ]] && (( c >= 1 && c <= ''${#names[@]} )); then
          go "''${names[$((c - 1))]}"
        fi
        go "$c" ;;
    esac
  '';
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
        Ask at every interactive SSH login which persistent tmux session to use: an
        existing one, a new one (Enter), or a plain shell. Disconnecting only detaches,
        so a long `claude` task keeps running and can be picked again later; separate
        sessions let several terminals each run their own. Also installs `tm`, the same
        picker by hand. Skip the menu with `ssh -t <host> NO_TMUX=1 bash -i`.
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

      environment.systemPackages = [ tm ];

      # The picker only for a real interactive SSH login. Skipped for: `ssh host cmd`,
      # scp/rsync (non-interactive), VS Code Remote terminals, shells already inside
      # tmux, and NO_TMUX=1. `&& exit` so detaching (Ctrl-b d) ends the SSH connection;
      # "plain shell" (or Ctrl-C / Ctrl-D at the prompt) makes tm fail and the login go on.
      programs.bash.interactiveShellInit = ''
        if [[ $- == *i* && -n "$SSH_CONNECTION" && -z "$TMUX" && -z "''${NO_TMUX:-}" \
              && "$TERM" != dumb && "''${TERM_PROGRAM:-}" != vscode && -t 0 ]]; then
          ${tm}/bin/tm --login && exit
        fi
      '';
    })
  ]);
}
