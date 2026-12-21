# ~/nixos-config/modules/nixos/homelab/hermes-calendar.nix
#
# Read-only calendar for Hermes: "what am I doing Saturday?" in Note to Self.
#
#   hermes-calendar-sync   vdirsyncer, every 10 min, copies lando's Radicale calendars into
#                          /var/lib/hermes/calendars. Its storage is `read_only = true`, and
#                          its Radicale account `hermes-calendar` has only `r` rights on the
#                          listed calendars (radicale.serviceReaders). So two layers refuse a
#                          write, one of them server-side.
#   khal                   reads that local copy. Hermes runs `khal list …` in its terminal,
#                          and the calendars are marked readonly for khal too.
#
# Hermes never holds the Radicale password: only the sync unit reads it. Adding events stays
# with lando, or with signal-calendar's 👍 flow (docs/signal-calendar.md).
{ config, lib, pkgs, private, ... }:

let
  hermes = config.customConfig.homelab.hermes;
  cfg = hermes.calendar;
  radicale = config.customConfig.homelab.radicale;
  stateDir = "/var/lib/hermes";
  calDir = "${stateDir}/calendars";
  sandboxed = hermes.sandbox.enable;
  # Where the agent's commands see the calendars and khal's config.
  agentCalDir = if sandboxed then "/calendars" else calDir;
  agentKhalDir = if sandboxed then "/root/.config/khal" else "${stateDir}/.config/khal";

  vdirsyncerConfig = pkgs.writeText "hermes-vdirsyncer.conf" (''
    [general]
    status_path = "${stateDir}/.local/share/vdirsyncer/status/"
  '' + lib.concatMapStrings (c: ''

    [pair ${c}]
    a = "${c}_radicale"
    b = "${c}_local"
    collections = null
    conflict_resolution = "a wins"

    [storage ${c}_radicale]
    type = "caldav"
    url = "http://127.0.0.1:${toString radicale.port}/${radicale.owner}/${c}/"
    username = "hermes-calendar"
    password.fetch = ["command", "cat", "${config.sops.secrets.hermes-calendar-password.path}"]
    read_only = true

    [storage ${c}_local]
    type = "filesystem"
    path = "${calDir}/${c}/"
    fileext = ".ics"
  '') cfg.calendars);

  khalConfig = pkgs.writeText "hermes-khal.conf" (''
    [calendars]
  '' + lib.concatMapStrings (c: ''
    [[${c}]]
    path = ${agentCalDir}/${c}/
    type = calendar
    readonly = True
  '') cfg.calendars + ''

    # No [default] default_calendar: khal refuses a readonly one, and nothing here writes.

    [locale]
    local_timezone = ${config.time.timeZone}
    default_timezone = ${config.time.timeZone}
    timeformat = %H:%M
    dateformat = %a %Y-%m-%d
    longdateformat = %a %Y-%m-%d
    datetimeformat = %a %Y-%m-%d %H:%M
    longdatetimeformat = %a %Y-%m-%d %H:%M
  '');

  skill = ''
    ---
    name: calendar
    description: "Read lando's calendar (Radicale, read-only) with khal: what's on, when he's free."
    version: 1.0.0
    platforms: [linux]
    metadata:
      hermes:
        tags: [Calendar, Schedule, Productivity]
    prerequisites:
      commands: [khal]
    ---

    # Calendar (read-only)

    lando's calendars (${lib.concatStringsSep ", " cfg.calendars}) are synced from his
    Radicale server every 10 minutes. Read them with `khal`. All dates and times are local
    (${config.time.timeZone}).

    ## Commands

    - `khal list today 7d`: the next 7 days
    - `khal list tomorrow`, `khal list saturday`, `khal list 2027-01-05 2027-01-12`
    - `khal search <text>`: find events by title, location or description
    - `khal list today 30d --format "{start-date} {start-time} {title} {location}"`: compact output
    - `khal printcalendars`: which calendars there are

    If khal says the calendar was modified, run the command again: the sync wrote new files.

    ## Rules

    - **Read-only.** You cannot add, change or delete events, and every way to try is blocked.
      If lando wants an event added, say so and let him add it himself. For plans from
      Signal chats he can use the 📅 proposals in Note to Self: react 👍.
    - The calendar shows what lando has planned. Don't share it with anyone else, and don't
      quote it in messages to other people without asking him first.
    - An empty result for a day means nothing is planned. It doesn't mean the sync failed,
      unless `khal printcalendars` itself errors.
  '';
in
{
  options.customConfig.homelab.hermes.calendar = with lib; {
    enable = mkEnableOption "read-only access for Hermes to lando's Radicale calendars (khal)";

    calendars = mkOption {
      type = types.nonEmptyListOf types.str;
      default = [ "personal" ];
      description = ''
        Radicale collection ids under the owner (https://cal.lan/<owner>/<id>/) that Hermes
        may read.
      '';
    };
  };

  config = lib.mkIf (hermes.enable && cfg.enable) {
    assertions = [{
      assertion = radicale.enable;
      message = "hermes.calendar reads from Radicale (homelab.radicale.enable).";
    }];

    customConfig.homelab.radicale.serviceReaders.hermes-calendar = cfg.calendars;

    sops.secrets.hermes-calendar-password = {
      sopsFile = private.secret "mini-server";
      owner = "hermes";
      group = "hermes";
      mode = "0400";
      restartUnits = [ "hermes-calendar-sync.service" ];
    };

    systemd.tmpfiles.rules = [
      "d ${calDir} 0750 hermes hermes - -"
      "d ${stateDir}/.local/share/vdirsyncer 0700 hermes hermes - -"
      "d ${stateDir}/.config/khal 0750 hermes hermes - -"
    ] ++ map (c: "d ${calDir}/${c} 0750 hermes hermes - -") cfg.calendars;

    systemd.services.hermes-calendar-sync = {
      description = "Copy lando's Radicale calendars for Hermes (read-only)";
      after = [ "radicale.service" ];
      wants = [ "radicale.service" ];
      environment.VDIRSYNCER_CONFIG = "${vdirsyncerConfig}";
      script = ''
        ${pkgs.vdirsyncer}/bin/vdirsyncer discover
        ${pkgs.vdirsyncer}/bin/vdirsyncer sync
      '';
      serviceConfig = {
        Type = "oneshot";
        User = "hermes";
        Group = "hermes";
        UMask = "0027";
        ProtectSystem = "strict";
        ProtectHome = true;
        ReadWritePaths = [ calDir "${stateDir}/.local/share/vdirsyncer" ];
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" ];
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ];
      };
    };

    systemd.timers.hermes-calendar-sync = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "10min";
      };
    };

    customConfig.homelab.hermes.sandbox = {
      extraPackages = [ pkgs.khal ];
      mounts = [
        "${calDir}:${agentCalDir}:ro"
        "${stateDir}/.config/khal:${agentKhalDir}:ro"
      ];
    };

    # khal's config is copied in at every start, not symlinked: the sandbox mounts this
    # folder and can't see /nix/store. (A tmpfiles C+ rule didn't replace an existing copy.)
    systemd.services.hermes-agent.serviceConfig.ExecStartPre = [
      "${pkgs.coreutils}/bin/install -m 0640 ${khalConfig} ${stateDir}/.config/khal/config"
    ];

    services.hermes-agent = {
      extraPackages = [ pkgs.khal ];
      hermesHomeFiles."skills/productivity/calendar/SKILL.md" = skill;
    };
  };
}
