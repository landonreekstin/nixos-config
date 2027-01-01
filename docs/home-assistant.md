# Home Assistant (mini-server)

HA Core runs on mini-server (`modules/nixos/homelab/home-assistant.nix`,
`customConfig.homelab.homeAssistant`). It is reached at `homeassistant.lan` (nginx) or
`http://192.168.100.103:8123`. It stays on unstable's package, which is a version floor.
Read the comment in `hosts/mini-server/homelab.nix` before touching that.

What Nix owns and what HA owns:
- **Nix**: `configuration.yaml`, meaning `extraComponents`, YAML `script:`, `shell_command:`,
  and `"automation <label>"` blocks a module declares. Example: `homelab/location-sharing.nix`.
- **HA's own storage** (`/var/lib/hass/.storage`): integrations (config entries), users,
  people, dashboards, the entity registry, and UI automations (`automations.yaml`). These
  can't be set from YAML. Change them through the API below, never by editing
  `.storage` files.

## Claude's API access

`customConfig.homelab.homeAssistant.apiToken.enable` (on for mini-server) installs a
long-lived **admin** token and two commands that use it. Both are **root-only**, because
the token is readable only by root. It is sops `ha-claude-token` in the private repo's
`secrets/mini-server.yaml`, at `/run/secrets/ha-claude-token`.

- **`ha-api <METHOD> <path> [json]`**: REST, under `/api/`.
  ```bash
  ha-api GET states | jq -r '.[] | .entity_id'
  ha-api GET states/person.lando
  ha-api POST services/light/turn_on '{"entity_id":"light.standing_lamp"}'
  ha-api POST config/config_entries/flow '{"handler":"mqtt"}'      # start a config flow
  ha-api POST config/config_entries/flow/<flow_id> '{...form data...}'  # answer a step
  ```
  Config flows (adding an integration) are REST: start one, then answer each step's
  `data_schema` until the result is `create_entry`. An `expandable` section in the schema
  is sent as a nested object.
- **`ha-ws '<json>' ['<json>' …]`**: the websocket API, for what REST doesn't cover. It
  runs one session and prints one result line per message; the ids are filled in for you.
  ```bash
  ha-ws '{"type":"config/auth/list"}' '{"type":"person/list"}'
  ha-ws '{"type":"config/auth/create","name":"x","group_ids":["system-users"],"local_only":false}'
  ha-ws '{"type":"config/auth_provider/homeassistant/create","user_id":"…","username":"x","password":"…"}'
  ha-ws '{"type":"person/update","person_id":"em","name":"em","user_id":"…","device_trackers":["device_tracker.…"]}'
  ha-ws '{"type":"lovelace/dashboards/list"}'
  ha-ws '{"type":"lovelace/config/save","url_path":"em-home","config":{…}}'
  ha-ws '{"type":"config/entity_registry/update","entity_id":"…","disabled_by":"user"}'
  ```

From another host, run them through `ssh mini-ops` (needs `grant-claude`, see
[security.md](security.md)), e.g. `ssh mini-ops ha-api GET states`.

Rules for using it:
- Reading state and changing HA's own storage (integrations, people, dashboards) is fine
  when the task calls for it. **Ask lando before** creating or deleting a user, changing
  anyone's password, or deleting an integration.
- Don't paste location attributes (`latitude`/`longitude`) into chat or commits. Use
  `jq 'del(.attributes.latitude, .attributes.longitude)'` or look at state only.
- Passwords Claude generates for a person are shown to lando once, and never written to
  the repo.

**Revoking it:** in HA, open lando's profile → Security → Long-lived access tokens, and
delete `claude`. To replace it, create a new one, then put it in sops:
`sops set secrets/mini-server.yaml '["ha-claude-token"]' '"<token>"'`, commit to the
private repo, and `rebuild`. If the token is revoked, `ha-ws` says `auth failed` and
`ha-api` returns 401.

## Users

| User | Group | Notes |
|---|---|---|
| `lando` | admin | owner |
| `em` | users | her iPhone's HA app; dashboard `/em-home`; location sharing ([location-sharing.md](location-sharing.md)) |
