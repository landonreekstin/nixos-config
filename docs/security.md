# Security monitoring

`customConfig.services.securityMonitor` (`modules/nixos/services/security-monitor.nix`)
pushes short alerts to a secret ntfy.sh topic. It is separate from the flake-updater topic,
so security alerts can have their own sound in the ntfy app. Alerts carry only the hostname
and what changed. The topic name is the only secret: it lives in the host's sops file as
`security-ntfy-topic`.

| Alert | When | Priority |
|---|---|---|
| **SSH login: \<user\>** | Every accepted SSH login. It names the key by its label in `users-groups.nix`. Repeats of the same user + key + source within `sshLoginAlerts.quietMinutes` (default 60) are not re-sent, so a `nix copy` burst is one alert. | default; high for a key with no label; urgent for root |
| **New listening port** | Hourly: a TCP port, or a UDP port below 32768, starts listening on a non-loopback address and isn't in the baseline. Each new port alerts once. | high |
| **Reboot needed** | Daily: the running kernel is older than the installed one. Repeats weekly until a reboot. | default |
| **Weekly security report** | Sunday ~10:00: CVEs in the running system that are **new since last week** (vulnix), plus the Lynis hardening index and any new Lynis warnings. The first run only sets the baseline. | low; default with new CVEs; high with a new CVE scored 9+ |
| **File changed outside a rebuild** / **Sensitive file changed** | Every 5 min (`fileDrift`): content fingerprints of `/etc/passwd`, `group`, `shadow`, `sudoers`, `sshd_config` and `/etc/ssh/authorized_keys.d/*` alert only if they change while no activation ran (rebuilds rewrite them; each activation bumps `/var/lib/security-monitor/last-activation`, so re-activating the same system counts too). SSH host keys, any `~/.ssh/authorized_keys` (root included), sops age keys and `fileDrift.extraFixedPaths` (the NAS: `/root/secrets/*`) alert on **any** change, appearance or removal. Each change alerts once. It names the file, not who changed it. | high; urgent for the never-change files |
| **VPN not connected** / **Mullvad lockdown is OFF** / **Torrent traffic outside the VPN** | Every 5 min, on hosts with `homelab.mullvad` (the NAS): Mullvad not `Connected` for two checks in a row; lockdown mode off; a torrent client (`leakAlerts.processes`) with a connection to a public address from anything but the tunnel. Each alerts once, and sends **Resolved: …** when it clears. Set by `homelab.mullvad.leakAlerts` in `modules/nixos/homelab/mullvad.nix`. | high; urgent for lockdown off or a leak |

## Handling alerts

- **A login you didn't make:** treat it as real. Check `journalctl -u sshd` on that host, then
  remove the key from `modules/nixos/common/users-groups.nix`.
- **A new port you expected** (a new service, a game lobby): run `sudo security-ack` on that
  host. It prints what changed and makes the current listeners the new baseline. For ports
  that come and go on their own, add them to `listenerDrift.ignorePorts` instead.
- **Reboot needed:** reboot when convenient. Until then, kernel fixes and some service
  changes (for example a D-Bus implementation switch) are not live.
- **File changed outside a rebuild:** if you just ran `passwd`, added a user by hand or edited
  sudoers, nothing to do. Otherwise someone changed accounts or SSH access on that host without
  going through the config: look at it now (`last`, `journalctl -u sshd`, the file itself).
- **Sensitive file changed:** treat as an incident unless you know why (a reinstall regenerates
  host keys; adding your own key by hand to `~/.ssh/authorized_keys` also triggers it). The state
  is in `/var/lib/security-monitor/files/`.
- **Weekly report with new CVEs:** usually the fix is already on its way in the next weekly
  flake update. vulnix matches by package name and version, so check the CVE really applies
  (`/var/lib/security-monitor/weekly/vulnix.json` has every match with its score) before
  acting. A new CVE scored 9+ in something network-facing is worth a look the same day.
- **VPN not connected:** with lockdown on nothing leaks, but the NAS (and the house's DNS
  through it) has no internet. `mullvad status` on the NAS; for `Blocked`, run
  `mullvad relay update && mullvad reconnect` (the `mullvad-watchdog` unit already tried
  this up to 5 times). Never `mullvad disconnect` to "reset" it while torrents run.
- **Lockdown off or torrent traffic outside the VPN:** stop the torrent clients first
  (`sudo systemctl stop transmission qbittorrent`), then `mullvad lockdown-mode set on` and
  find out what turned it off before starting them again.

## Enabling on a host

```nix
customConfig.services.securityMonitor = {
  enable = true;
  ntfyTopicFile = config.sops.secrets.security-ntfy-topic.path;
};
sops.secrets.security-ntfy-topic.sopsFile = ../../secrets/<host>.yaml;
```

Or, without sops: `ntfyTopicFile = "/var/lib/security-monitor/ntfy-topic";` and once on the
host: `sudo install -D -m 600 /dev/stdin /var/lib/security-monitor/ntfy-topic <<< <topic>`.

Add the topic to the host's secrets with
`sops set secrets/<host>.yaml '["security-ntfy-topic"]' '"<topic>"'`, using the same topic
as the other hosts, then subscribe to it once in the ntfy app. Automation keys that log in
constantly can be silenced with `sshLoginAlerts.quietKeys = [ "<label>" ];`.

State lives in `/var/lib/security-monitor/` (root only), including the weekly report's ~450 MB
NVD cache. Run the report by hand with `sudo systemctl start security-weekly-report`.

To exercise the Mullvad alerts without touching the live VPN, run the check by hand with
fake inputs: `TEST_STATUS`, `TEST_LOCKDOWN`, `TEST_TUN`, and `TEST_SS` (a file of
`ss -Htunp` lines). For example, twice in a row for the not-connected alert:
`sudo TEST_STATUS=Blocked $(systemctl show -p ExecStart --value mullvad-leak-check | grep -o '/nix/store/[^ ;]*')`,
then a plain `sudo systemctl start mullvad-leak-check` to clear it (a **Resolved** push).

## optiplex-fw

optiplex-fw sends the same kind of alerts to the same topic from root cron: SSH logins, **pf
ruleset changed** (`doas security-watch ack` accepts it) and **OpenBSD patches waiting**. See
`scripts/security-watch.sh` and the "Security Alerts" section of the private `openbsd-dotfiles` README.

## Claude's access to the servers

Claude (running as root on gaming-pc) reaches optiplex-fw, optiplex-nas and mini-server
as `claude-ops`, a separate account with passwordless root, using a key that only root
on gaming-pc can read (`/root/.ssh/claude-automation`). lando's own account needs a
password for root everywhere (`permit persist` on the firewall, normal sudo on NixOS),
so a stolen lando key or malware in lando's session is not root on any server.

The key is accepted **only while lando has granted access**:

- `grant-claude [8h]` on gaming-pc grants on every server (max 24h; asks lando's
  password once per host). `revoke-claude` ends it early and kills claude-ops sessions.
  `claude-access status` on any host shows the state.
- A grant writes the key to `/run/claude-access/claude-ops` (`/var/run/...` on the
  firewall) with an `expiry-time` that **sshd itself enforces** and a `from=` lock to
  gaming-pc's address (`10.10.0.11` for the NAS, `192.168.1.101` elsewhere). A reboot
  also revokes it.
- Every claude-ops login still triggers the SSH login alert, labelled `claude-automation`.

Claude uses the root-only aliases `fw-ops`, `nas-ops` and `mini-ops`
(`ssh nas-ops sudo …`). NixOS side: `customConfig.services.claudeAccess`
(`modules/nixos/services/claude-access.nix`); firewall side: `scripts/claude-access.sh`
in `openbsd-dotfiles`, a `Match User claude-ops` block in `sshd_config`, and
`permit nopass claude-ops` in `doas.conf`.
