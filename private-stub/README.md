# private-stub

Placeholder for the `private` flake input. The real input is lando's private repo
(`lando/nixos-private` on the homelab Forgejo), which holds the sops files of lando's hosts,
network addressing, and the private half of `docs/networking.md`. See
`modules/nixos/common/private.nix`.

Hosts evaluated against this stub build fine but are not deployable: their secrets do not
exist and the values above are placeholders. `rebuild` refuses to activate a host that
expects the private repo when its checkout is missing.
