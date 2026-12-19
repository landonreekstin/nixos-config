# ~/nixos-config/modules/nixos/services/claude-access.nix
{ config, pkgs, lib, ... }:

# Time-limited root access for Claude's automation key (docs/security.md, "Claude's
# access"). The key lives only in /root/.ssh/claude-automation on gaming-pc. A server
# accepts it for the `claude-ops` user (passwordless sudo) only while lando has granted
# access with `grant-claude` (or `sudo claude-access grant 8h` on the host): the grant
# writes the key into /run/claude-access with an sshd-enforced expiry-time and a from=
# lock to gaming-pc's address. Revoking, the expiry, or a reboot ends it. The same
# scheme runs on optiplex-fw (openbsd-dotfiles scripts/claude-access.sh).
let
  cfg = config.customConfig.services.claudeAccess;
  user = "claude-ops";
  dir = "/run/claude-access";

  access = pkgs.writeShellApplication {
    name = "claude-access";
    runtimeInputs = [ pkgs.coreutils pkgs.gnused pkgs.procps pkgs.hostname ];
    text = ''
      # claude-access grant [8h|30m] | revoke | status
      file=${dir}/${user}
      now=$(date +%Y%m%d%H%M)
      case "''${1:-status}" in
        grant)
          [ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
          d=''${2:-8h}
          case "$d" in
            *h) secs=$(( ''${d%h} * 3600 )) ;;
            *m) secs=$(( ''${d%m} * 60 )) ;;
            *) echo "duration like 8h or 30m" >&2; exit 1 ;;
          esac
          if [ "$secs" -le 0 ] || [ "$secs" -gt 86400 ]; then echo "between 1m and 24h" >&2; exit 1; fi
          t=$(( $(date +%s) + secs ))
          install -d -o root -g root -m 755 ${dir}
          printf 'expiry-time="%s",from="%s",no-agent-forwarding,no-port-forwarding,no-X11-forwarding %s\n' \
            "$(date -d "@$t" +%Y%m%d%H%M)" ${lib.escapeShellArg (lib.concatStringsSep "," cfg.from)} \
            ${lib.escapeShellArg cfg.publicKey} > "$file.new"
          chmod 644 "$file.new"
          mv "$file.new" "$file"
          echo "$(hostname -s): claude access until $(date -d "@$t" '+%a %H:%M')"
          ;;
        revoke)
          [ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
          rm -f "$file"
          pkill -u ${user} 2>/dev/null || true
          echo "$(hostname -s): claude access revoked"
          ;;
        status)
          if [ -e "$file" ]; then
            expires=$(sed -n 's/^expiry-time="\([0-9]*\)".*/\1/p' "$file")
            if [ "$expires" -gt "$now" ]; then echo "$(hostname -s): granted until $expires"; else echo "$(hostname -s): expired ($expires)"; fi
          else
            echo "$(hostname -s): no access"
          fi
          ;;
        *) echo "usage: claude-access grant [8h|30m] | revoke | status" >&2; exit 1 ;;
      esac
    '';
  };

  # gaming-pc side: one command to grant or revoke on every server. Each host asks for
  # lando's password (sudo/doas), so a grant is always a deliberate act at the keyboard.
  clientCmd = verb: pkgs.writeShellApplication {
    name = "${verb}-claude";
    runtimeInputs = [ pkgs.openssh ];
    text = ''
      ${lib.optionalString (verb == "grant") ''
        d=''${1:-8h}
        echo "Granting Claude root access for $d on: ${lib.concatMapStringsSep ", " (t: t.name) cfg.client.targets}"
      ''}
      failed=""
      ${lib.concatMapStringsSep "\n" (t: ''
        echo "== ${t.name}"
        ssh -t ${t.ssh} ${t.elevate} claude-access ${verb} ${lib.optionalString (verb == "grant") ''"$d"''} || failed="$failed ${t.name}"
      '') cfg.client.targets}
      if [ -n "$failed" ]; then
        echo "!! ${verb} FAILED on:$failed" >&2
        exit 1
      fi
      echo "${verb} done on all hosts."
    '';
  };
in
{
  options.customConfig.services.claudeAccess = with lib; {
    enable = mkEnableOption "the claude-ops account, reachable only while access is granted";
    publicKey = mkOption {
      type = types.str;
      default = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIhj/2gBzeRCi9/eNa0OXRKxR5LFo5biGXnw/o2ixz3c claude-automation";
      description = "Public half of /root/.ssh/claude-automation on gaming-pc.";
    };
    from = mkOption {
      type = types.listOf types.str;
      example = [ "192.168.1.101" ];
      description = "Source addresses gaming-pc reaches this host from (sshd from= on the key).";
    };
    client = {
      enable = mkEnableOption "grant-claude / revoke-claude and the *-ops SSH host aliases (gaming-pc)";
      targets = mkOption {
        type = types.listOf (types.submodule {
          options = {
            name = mkOption { type = types.str; description = "Host alias; root's ssh config gets <name>-ops."; };
            address = mkOption { type = types.str; };
            ssh = mkOption { type = types.str; description = "How lando reaches it for the grant."; };
            elevate = mkOption { type = types.enum [ "sudo" "doas" ]; default = "sudo"; };
          };
        });
        default = [ ];
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      users.users.${user} = {
        isSystemUser = true;
        group = user;
        description = "Claude automation (time-limited, see claude-access)";
        home = "/var/lib/${user}";
        createHome = true;
        shell = pkgs.bashInteractive;
      };
      users.groups.${user} = { };

      security.sudo.extraRules = [{
        users = [ user ];
        commands = [{ command = "ALL"; options = [ "NOPASSWD" ]; }];
      }];

      services.openssh.authorizedKeysFiles = [ "${dir}/%u" ];
      services.openssh.settings.AllowUsers = [ user ];

      # Lets the SSH login alerts name the key even after access was revoked.
      environment.etc."claude-access.pub".text = cfg.publicKey + "\n";
      environment.systemPackages = [ access ];
    })

    (lib.mkIf cfg.client.enable {
      environment.systemPackages = [ (clientCmd "grant") (clientCmd "revoke") ];
      # Root only: the key is /root/.ssh/claude-automation (0600), so these aliases are
      # inert for anyone else.
      programs.ssh.extraConfig = lib.concatMapStringsSep "\n" (t: ''
        Host ${t.name}-ops
          HostName ${t.address}
          User ${user}
          IdentityFile /root/.ssh/claude-automation
          IdentitiesOnly yes
      '') cfg.client.targets;
    })
  ];
}
