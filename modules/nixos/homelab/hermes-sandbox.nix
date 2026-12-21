# ~/nixos-config/modules/nixos/homelab/hermes-sandbox.nix
#
# Hermes' terminal (and the file and code tools that run on it) in a rootless podman
# container, instead of as the `hermes` user on mini-server itself. See docs/hermes.md,
# "Terminal sandbox".
#
# What it changes:
#   - Commands see a Nix-built image and /workspace, plus read-only mounts of the himalaya
#     and calendar folders. Not the host's /var/lib/hermes, the Hermes state with its .env,
#     the signal-cli store, or anything else.
#   - Commands can't reach the host's localhost. That matters because signal-cli's HTTP API
#     on 127.0.0.1:8686 has no password: from the host, a command could send Signal messages
#     as lando without the send_message approval. Measured from the container: 127.0.0.1,
#     host.containers.internal and the host's LAN address all refuse. The internet works,
#     for IMAP and the web, and so does gaming-pc's Ollama.
#
# What it keeps: every approval. Hermes skips its dangerous-command prompts for an *isolated*
# container, but not for one with a host folder bind-mounted (approval/gate.py,
# _should_skip_container_guards). docker_mount_cwd_to_workspace is that mount, so `approvals`
# in hermes.nix (manual mode, the send_message ask, the himalaya send deny-list) apply
# unchanged.
#
# Rootless podman under the hermes-agent unit's hardening needed three trade-offs, each
# measured on mini-server 2026-12-21:
#   PrivateDevices off (pasta needs /dev/net/tun). DevicePolicy=closed + one DeviceAllow
#     keeps the device allow-list.
#   ProtectKernelTunables off. Its partial /proc overmounts make the kernel refuse the
#     container's fresh /proc. It only blocked /proc/sys writes that unprivileged `hermes`
#     can't make anyway.
#   cgroups disabled in podman (ProtectControlGroups stays). Container processes stay in
#     hermes-agent.service's cgroup, so the unit's MemoryMax/TasksMax bound them instead.
# No subuid range: a single UID mapping (container root = host `hermes`). The image is all
# root-owned, so nothing needs a second UID, and newuidmap (setuid) can't run under
# NoNewPrivileges anyway.
{ config, lib, pkgs, ... }:

let
  hermes = config.customConfig.homelab.hermes;
  cfg = hermes.sandbox;
  stateDir = "/var/lib/hermes";

  image = pkgs.dockerTools.streamLayeredImage {
    name = "hermes-sandbox";
    contents = with pkgs; [
      dockerTools.binSh
      dockerTools.caCertificates
      dockerTools.usrBinEnv
      bashInteractive
      coreutils
      findutils
      gnugrep
      gnused
      gawk
      diffutils
      which
      less
      file
      gnutar
      gzip
      unzip
      curl
      jq
      git
      python3
      tzdata
    ] ++ cfg.extraPackages;
    fakeRootCommands = ''
      mkdir -p tmp var/tmp root workspace
      chmod 1777 tmp var/tmp
    '';
    config = {
      Env = [
        "HOME=/root"
        "PATH=/bin:/usr/bin"
        "TZ=${config.time.timeZone}"
        "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
        "LANG=C.UTF-8"
      ];
      WorkingDir = "/workspace";
    };
  };
  imageRef = "localhost/hermes-sandbox:${image.imageTag}";
  outputDir = "${stateDir}/.hermes/cache/documents";

  podman = config.virtualisation.podman.package;

  # Rootless podman settings for the hermes user only (the unit points CONTAINERS_CONF_OVERRIDE here).
  containersConf = pkgs.writeText "hermes-containers.conf" ''
    [containers]
    cgroups = "disabled"
    [engine]
    cgroup_manager = "cgroupfs"
    events_logger = "file"
  '';

  # Runs in ExecStartPre, inside the unit's own sandbox, so podman's pause process gets the
  # same namespaces as the gateway's later runs.
  loadImage = pkgs.writeShellScript "hermes-sandbox-load" ''
    set -eu
    # Stop any pause process left from an earlier start. Containers join its namespaces,
    # and a stale one holds the old instance's PrivateTmp, so every run then dies in pasta
    # ("Failed to mount empty tmpfs for pivot_root").
    ${podman}/bin/podman system migrate || true
    if ! ${podman}/bin/podman image exists ${imageRef}; then
      echo "loading ${imageRef}"
      ${image} | ${podman}/bin/podman load
    fi
    # Drop older builds of the image, and their stopped containers, so storage doesn't grow.
    ${podman}/bin/podman images --format '{{.Repository}}:{{.Tag}}' \
      | { grep '^localhost/hermes-sandbox:' || true; } | { grep -vxF '${imageRef}' || true; } \
      | while read -r old; do
          ${podman}/bin/podman rm -f $(${podman}/bin/podman ps -aq --filter ancestor="$old") 2>/dev/null || true
          ${podman}/bin/podman rmi -f "$old" || true
        done
  '';
in
{
  options.customConfig.homelab.hermes.sandbox = with lib; {
    enable = mkEnableOption "Hermes' terminal in a rootless podman container (docs/hermes.md)";

    extraPackages = mkOption {
      type = types.listOf types.package;
      default = [ ];
      description = "More packages in the sandbox image (the email and calendar modules add theirs).";
    };

    mounts = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "/var/lib/hermes/calendars:/calendars:ro" ];
      description = "Extra `host:container[:ro]` binds. Keep them read-only unless the agent must write.";
    };

    memoryMax = mkOption {
      type = types.str;
      default = "4G";
      description = "MemoryMax of hermes-agent.service, which also holds the container's processes.";
    };
  };

  config = lib.mkIf (hermes.enable && cfg.enable) {
    virtualisation.containers.enable = true;
    virtualisation.podman.enable = true;

    services.hermes-agent = {
      environment = {
        HERMES_DOCKER_BINARY = "${podman}/bin/podman";
        CONTAINERS_CONF_OVERRIDE = "${containersConf}";
      };
      settings.terminal = {
        backend = "docker";
        docker_image = imageRef;
        # The workspace bind: commands keep a persistent /workspace, and approvals stay on.
        docker_mount_cwd_to_workspace = true;
        # /output is where the sandbox leaves files for lando. Signal attachments are sent
        # by the gateway on the host, so a path only the container sees can't be delivered.
        docker_volumes = [ "${outputDir}:/output" ] ++ cfg.mounts;
      };
    };

    systemd.tmpfiles.rules = [ "d ${outputDir} 0750 hermes hermes - -" ];

    systemd.services.hermes-agent = {
      path = [ podman ];
      # Also in the unit, not only in Hermes' .env (where services.hermes-agent.environment
      # goes): ExecStartPre's podman must use cgroupfs too. With the default systemd manager
      # it moves the pause process into the user session, where it outlives restarts.
      environment.CONTAINERS_CONF_OVERRIDE = "${containersConf}";
      serviceConfig = {
        ExecStartPre = [ "${loadImage}" ];
        PrivateDevices = lib.mkForce false;
        DevicePolicy = "closed";
        DeviceAllow = [ "/dev/net/tun rw" ];
        ProtectKernelTunables = lib.mkForce false;
        MemoryMax = cfg.memoryMax;
        TasksMax = 4096;
      };
    };
  };
}
