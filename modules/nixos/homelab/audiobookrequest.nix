# ~/nixos-config/modules/nixos/homelab/audiobookrequest.nix
{ config, lib, pkgs, ... }:

let
  cfg = config.customConfig.homelab.audiobookrequest;
  mediaCfg = config.customConfig.homelab.mediaSetup;
  grabDir = "${mediaCfg.storagePath}/downloads/torrents/${cfg.downloadCategory}";

  # AudioBookRequest's Prowlarr backend grabs through Prowlarr's *own*
  # download client (ABR asks Prowlarr to grab, Prowlarr hands the torrent to
  # Transmission). Prowlarr has none by default, so this converges one, the
  # same read-then-POST way bookshelf-provision.nix does.
  provisionScript = pkgs.writeShellScript "audiobookrequest-provision" ''
    set -euo pipefail

    curl=${pkgs.curl}/bin/curl
    jq=${lib.getExe pkgs.jq}
    sed=${pkgs.gnused}/bin/sed

    PROWLARR="http://127.0.0.1:9696"
    DLNAME="${cfg.downloadClientName}"
    CATEGORY="${cfg.downloadCategory}"
    # Category alone files grabs under <download-dir>/<category>/ (= grabDir);
    # Prowlarr refuses a client with both a category and a directory.
    DIR="${grabDir}"

    log() { echo "[audiobookrequest-provision] $*" >&2; }

    for _ in $(seq 1 60); do
      if $curl -sf "$PROWLARR/ping" >/dev/null 2>&1; then break; fi
      sleep 2
    done
    KEY=$($sed -n 's:.*<ApiKey>\(.*\)</ApiKey>.*:\1:p' /var/lib/prowlarr/config.xml)
    if [ -z "$KEY" ]; then
      log "ERROR: could not read <ApiKey> from Prowlarr's config.xml"
      exit 1
    fi

    api() {
      local body code
      body=$($curl -s -w '\n%{http_code}' \
        -H "X-Api-Key: $KEY" -H "Content-Type: application/json" "$@") || return 1
      code=''${body##*$'\n'}
      body=''${body%$'\n'*}
      if [ "$code" -ge 400 ]; then
        log "ERROR: HTTP $code from Prowlarr; args: $*"
        log "ERROR: response: $body"
        return 1
      fi
      printf '%s' "$body"
    }

    if api "$PROWLARR/api/v1/downloadclient" \
         | $jq -e --arg n "$DLNAME" 'any(.[]; .name == $n)' >/dev/null; then
      log "Prowlarr download client $DLNAME already present."
    else
      log "Adding Prowlarr download client $DLNAME -> $DIR..."
      payload=$(api "$PROWLARR/api/v1/downloadclient/schema" | $jq \
        --arg n "$DLNAME" --arg cat "$CATEGORY" '
          (.[] | select(.implementation == "Transmission"))
          | .name = $n
          | .enable = true
          | .priority = 1
          | .categories = []
          | .fields = (.fields | map(
              if   .name == "host"      then .value = "127.0.0.1"
              elif .name == "port"      then .value = 9091
              elif .name == "useSsl"    then .value = false
              elif .name == "category"  then .value = $cat
              else . end))')
      api -X POST -d "$payload" "$PROWLARR/api/v1/downloadclient" >/dev/null
    fi

    log "Done."
  '';
in
{
  options.customConfig.homelab.audiobookrequest = with lib; {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Enable AudioBookRequest, the Jellyseerr-style request site for
        audiobooks: per-user accounts, an approval queue, and grabs sent
        through Prowlarr. Not in nixpkgs, so this runs the upstream container.
        Users and its Prowlarr/Audiobookshelf links live in its own DB - see
        docs/audiobooks.md.
      '';
    };

    image = mkOption {
      type = types.str;
      # Published on Docker Hub; ghcr only carries a moving "nightly" tag.
      # Bump the tag AND the digest together - see docs/audiobooks.md.
      default = "docker.io/markbeep/audiobookrequest:2.0.3@sha256:cbf2e62b75eb85892f7620e9fd642ca15f0ff1da7d207ba188949e1d0e74ea33";
      description = "AudioBookRequest container image, pinned by tag and digest.";
    };

    port = mkOption {
      type = types.port;
      # Next to Bookshelf (8787) and rreading-glasses (8788). Upstream's 8000
      # is too generic.
      default = 8790;
      description = "Port AudioBookRequest listens on. Fronted by nginx as requests-books.lan.";
    };

    downloadClientName = mkOption {
      type = types.str;
      default = "Transmission (audiobooks)";
      description = "Name of the Transmission client provisioned in Prowlarr. Also the key the provisioner converges on.";
    };

    downloadCategory = mkOption {
      type = types.str;
      default = "audiobooks";
      description = ''
        Transmission category and directory name for request grabs, filed under
        <download-dir>/<category>/. ABR does not move or rename downloads, so
        Audiobookshelf scans this directory as a second library folder.
      '';
    };
  };

  config = lib.mkIf cfg.enable {

    systemd.tmpfiles.rules = [
      "d /var/lib/audiobookrequest 0750 root root -"
      # Seeded torrents stay here; Audiobookshelf (in group media) reads it.
      "d ${grabDir} 2775 ${mediaCfg.user} media -"
    ];

    virtualisation.docker.enable = true;
    virtualisation.oci-containers.backend = "docker";
    virtualisation.oci-containers.containers.audiobookrequest = {
      image = cfg.image;
      autoStart = true;
      # Host networking like bookshelf.nix: Prowlarr and Audiobookshelf are
      # reachable on 127.0.0.1, and it needs no published ports.
      extraOptions = [ "--network=host" ];
      volumes = [ "/var/lib/audiobookrequest:/config" ];
      environment = {
        TZ = config.time.timeZone;
        ABR_APP__PORT = toString cfg.port;
        # Forms login: a session cookie, so the phone browser stays signed in.
        ABR_APP__FORCE_LOGIN_TYPE = "forms";
      };
    };

    systemd.services.audiobookrequest-provision = {
      description = "Provision Prowlarr's download client for AudioBookRequest";
      after = [ "network-online.target" "prowlarr.service" "transmission.service" ];
      wants = [ "network-online.target" ];
      requires = [ "prowlarr.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = provisionScript;
      };
    };

    networking.firewall.allowedTCPPorts = [ cfg.port ];
  };
}
