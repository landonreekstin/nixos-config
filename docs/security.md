
optiplex-fw sends the same kind of alerts to the same topic from root cron: SSH logins, **pf
ruleset changed** (`doas security-watch ack` accepts it) and **OpenBSD patches waiting**. See
`scripts/security-watch.sh` and the "Security Alerts" section of the private `openbsd-dotfiles` README.
# Security monitoring

`customConfig.services.securityMonitor` (`modules/nixos/services/security-monitor.nix`)
pushes short alerts to a secret ntfy.sh topic. It is separate from the flake-updater topic,
so security alerts can have their own sound in the ntfy app. Alerts carry only the hostname
and what changed. The topic name is the only secret: it lives in the host's sops file as
`security-ntfy-topic` (gaming-pc), or, on hosts whose sops file can only be edited with
lando's personal age key (optiplex-nas, mini-server), in a root-only
`/var/lib/security-monitor/ntfy-topic` placed by hand until the private-repo split.

| Alert | When | Priority |
|---|---|---|
| **SSH login: \<user\>** | Every accepted SSH login. It names the key by its label in `users-groups.nix`. Repeats of the same user + key + source within `sshLoginAlerts.quietMinutes` (default 60) are not re-sent, so a `nix copy` burst is one alert. | default; high for a key with no label; urgent for root |
| **New listening port** | Hourly: a TCP port, or a UDP port below 32768, starts listening on a non-loopback address and isn't in the baseline. Each new port alerts once. | high |
| **Reboot needed** | Daily: the running kernel is older than the installed one. Repeats weekly until a reboot. | default |

## Handling alerts

- **A login you didn't make:** treat it as real. Check `journalctl -u sshd` on that host, then
  remove the key from `modules/nixos/common/users-groups.nix`.
- **A new port you expected** (a new service, a game lobby): run `sudo security-ack` on that
  host. It prints what changed and makes the current listeners the new baseline. For ports
  that come and go on their own, add them to `listenerDrift.ignorePorts` instead.
- **Reboot needed:** reboot when convenient. Until then, kernel fixes and some service
  changes (for example a D-Bus implementation switch) are not live.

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

State lives in `/var/lib/security-monitor/` (root only).
