# ~/nixos-config/modules/nixos/homelab/phone-assistant.nix
#
# What the voice assistant can do on lando's phone (docs/voice-assistant.md): HA scripts that
# the model calls as tools, from the phone or the bedroom speaker.
#
#   phone_*            HA app commands (Android intents): alarm, timer, maps, apps, dialer,
#                      texts, flashlight, volume. The phone must be connected to HA.
#   reminder_*         HA's own "Reminders" list. An automation notifies the phone until Done.
#   calendar_*, web_search, contact lookup   through assistant-tools (phone-assistant/tools.py),
#                      a localhost service that holds the passwords, so HA doesn't.
#   sentences.yaml     alarm, timer and reminder phrases answered without any AI.
#
# A script must be exposed to Assist before the model sees it. That is HA storage, done once:
# docs/voice-assistant.md "Adding a tool".
#
# Every Assist user shares the exposed scripts, em included, so each one checks who is asking:
# only lando, or no user at all (the bedroom speaker). Private ones are also refused from the
# phone while it is locked, because the assistant opens over the lock screen.
{ config, lib, pkgs, private, ... }:

let
  homelab = config.customConfig.homelab;
  cfg = homelab.phoneAssistant;
  radicale = homelab.radicale;
  hermes = homelab.hermes;
  hermesOn = hermes.enable && hermes.home.enable;

  reminders = "todo.reminders";
  lockSensor = "binary_sensor.${cfg.device}_device_locked";

  python = pkgs.python3.withPackages (p: [ p.icalendar ]);

  # ---- Script building blocks ----

  finish = result: [
    { variables = { inherit result; }; }
    { stop = "done"; response_variable = "result"; }
  ];
  failIf = condition: error: {
    "if" = condition;
    "then" = finish { ok = false; inherit error; };
  };

  owner = "state_attr('person.${cfg.owner}', 'user_id')";
  guard = isPrivate: [
    (failIf "{{ context.user_id is not none and context.user_id != ${owner} }}"
      "Only ${cfg.owner} can use this.")
  ] ++ lib.optional isPrivate
    (failIf "{{ context.user_id is not none and not is_state('${lockSensor}', 'off') }}"
      "The phone is locked. Ask ${cfg.owner} to unlock it and try again.");

  command = message: data: {
    action = "notify.mobile_app_${cfg.device}";
    data = {
      inherit message;
      data = { ttl = 0; priority = "high"; } // data;
    };
  };
  activity = command "command_activity";

  # POST to assistant-tools; its answer lands in `response`.
  tool = path: body: {
    action = "rest_command.assistant_tools";
    data = { inherit path body; };
    response_variable = "response";
  };
  answer = finish "{{ response.content }}";

  mkScript = { private ? false, alias, description, fields ? { }, sequence }: {
    inherit alias description fields;
    mode = "parallel";
    sequence = guard private ++ sequence;
  };
  textField = description: example: {
    inherit description example;
    required = true;
    selector.text = { };
  };
  optional = field: field // { required = false; };
  # The options go in the description too: gpt-oss:20b often ignores the schema's enum.
  choice = description: options: {
    description = "${description} One of: ${lib.concatStringsSep ", " options}.";
    required = true;
    selector.select = { inherit options; };
  };

  clockText = t: "{{ ${t}.strftime('%-I:%M %p') }}";

  weekdays = [ "sunday" "monday" "tuesday" "wednesday" "thursday" "friday" "saturday" ];

  phoneActions = [
    "flashlight_on" "flashlight_off" "volume"
    "ringer_normal" "ringer_vibrate" "ringer_silent"
    "do_not_disturb_on" "do_not_disturb_off"
    "media_play" "media_pause" "media_next" "media_previous"
  ];

  # ---- Phrases answered without AI ----

  # A spoken time as a datetime, `at`. Without am/pm: an alarm or "morning" means am, a
  # reminder for tomorrow means daytime, and anything else is whichever comes first.
  spokenTime = isAlarm: ''
    {%- set day = day | default("") -%}
    {%- set h = hour | int -%}
    {%- set m = minute | default(0) | int -%}
    {%- set ap = ampm | default("") -%}
    {%- set base = now().replace(hour=0, minute=0, second=0, microsecond=0) -%}
    {%- if day[:8] == "tomorrow" %}{% set base = base + timedelta(days=1) %}{% endif -%}
    {%- if not ap and 1 <= h <= 12 -%}
      {%- if day == "tonight" %}{% set ap = "pm" if h != 12 else "am" -%}
      {%- elif day in ["tomorrow_am", "am"] or wake | default(false) %}{% set ap = "am" -%}
      {%- elif day == "tomorrow" %}{% set ap = "am" if ${if isAlarm then "h != 12" else "7 <= h <= 11"} else "pm" -%}
      {%- else -%}
        {%- set soon = base + timedelta(hours=h % 12, minutes=m) -%}
        {%- set ap = "am" if soon > now() or soon + timedelta(hours=12) <= now() else "pm" -%}
      {%- endif -%}
    {%- endif -%}
    {%- set h = h % 12 + 12 if ap == "pm" and h <= 12 else (0 if ap == "am" and h == 12 else h) -%}
    {%- set at = base + timedelta(hours=h, minutes=m) -%}
    {%- if at <= now() and day in ["", "am", "tonight"] %}{% set at = at + timedelta(days=1) %}{% endif -%}
    {{ at.strftime("%Y-%m-%d %H:%M") }}
  '';

  # Run a script and say what it reports.
  spoken = steps: {
    action = steps ++ [{ stop = ""; response_variable = "said"; }];
    speech.text = "{{ action_response.say if action_response.ok else action_response.error }}";
  };
in
{
  options.customConfig.homelab.phoneAssistant = with lib; {
    enable = mkEnableOption "voice assistant tools for the owner's phone (docs/voice-assistant.md)";

    owner = mkOption {
      type = types.str;
      default = "lando";
      description = "HA person whose phone this is. Other HA users are refused.";
    };

    device = mkOption {
      type = types.str;
      default = "pixel_6";
      description = "The phone's name in HA entity ids (notify.mobile_app_<device>).";
    };

    calendar = mkOption {
      type = types.str;
      default = "personal";
      description = "Radicale calendar that is read and added to. Must be signal-calendar's, which owns the create-only gate.";
    };

    contacts = mkOption {
      type = types.str;
      default = "contacts";
      description = "Radicale address book used for calls and texts by name.";
    };

    apps = mkOption {
      type = types.attrsOf types.str;
      default = {
        "camera" = "app.grapheneos.camera";
        "browser" = "app.vanadium.browser";
        "clock" = "com.android.deskclock";
        "settings" = "com.android.settings";
        "maps" = "com.google.android.apps.maps";
        "messages" = "com.google.android.apps.messaging";
        "gmail" = "com.google.android.gm";
        "youtube" = "com.google.android.youtube";
        "signal" = "org.thoughtcrime.securesms";
        "calendar" = "org.fossify.calendar";
        "tasks" = "org.tasks";
        "jellyfin" = "org.jellyfin.mobile";
        "home assistant" = "io.homeassistant.companion.android";
      };
      description = "Apps the assistant may open: spoken name → Android package.";
    };

    port = mkOption {
      type = types.port;
      default = 8765;
      description = "Localhost port of assistant-tools.";
    };

    searchPort = mkOption {
      type = types.port;
      default = 8889;
      description = "Localhost port of SearXNG.";
    };

    searchEngines = mkOption {
      type = types.listOf types.str;
      default = [ "bing" "bing news" "wikipedia" ];
      description = ''
        SearXNG engines to ask. On 2027-01-01 Google, DuckDuckGo, Brave, Startpage and Qwant
        all answered this address with a captcha or a block.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = homelab.homeAssistant.enable && radicale.enable;
        message = "phoneAssistant needs homelab.homeAssistant and homelab.radicale.";
      }
      {
        assertion = homelab.signalCalendar.enable && homelab.signalCalendar.calendar == cfg.calendar;
        message = "phoneAssistant adds events through signal-calendar's create-only gate, so it needs signalCalendar on the same calendar.";
      }
    ];

    # ---- assistant-tools ----

    customConfig.homelab.radicale.serviceReaders.home-assistant = [ cfg.calendar cfg.contacts ];

    # Speech recognition listens for favorite and recent contacts.
    customConfig.homelab.wyoming.whisper.namesUrl =
      lib.mkIf homelab.wyoming.enable "http://127.0.0.1:${toString cfg.port}/hints";

    sops.secrets.assistant-tools-radicale = {
      sopsFile = private.secret "mini-server";
      restartUnits = [ "assistant-tools.service" ];
    };

    systemd.services.assistant-tools = {
      description = "Calendar, contacts, web search and Hermes for the voice assistant";
      wantedBy = [ "multi-user.target" ];
      after = [ "radicale.service" "nginx.service" "searx.service" ];
      environment = {
        PORT = toString cfg.port;
        TIMEZONE = config.time.timeZone;
        CALENDAR_URL = "http://127.0.0.1:${toString radicale.port}/${radicale.owner}/${cfg.calendar}/";
        CONTACTS_URL = "http://127.0.0.1:${toString radicale.port}/${radicale.owner}/${cfg.contacts}/";
        GATE_URL = "http://127.0.0.1:${toString homelab.signalCalendar.gatePort}/${radicale.owner}/${cfg.calendar}/";
        SEARCH_ENGINES = lib.concatStringsSep "," cfg.searchEngines;
        SEARCH_URL = "http://127.0.0.1:${toString cfg.searchPort}/search";
      } // lib.optionalAttrs hermesOn {
        HERMES_URL = "http://127.0.0.1:8644/webhooks/assistant";
      };
      serviceConfig = {
        ExecStart = "${python}/bin/python3 -I ${./phone-assistant/tools.py}";
        LoadCredential = [ "radicale:${config.sops.secrets.assistant-tools-radicale.path}" ]
          ++ lib.optional hermesOn "hermes-webhook:${config.sops.secrets.hass-hermes-webhook.path}";
        Restart = "always";
        RestartSec = 10;

        # Sandbox: no identity, no files, localhost only.
        DynamicUser = true;
        StateDirectory = "assistant-tools"; # who was called or texted last
        UMask = "0077";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        PrivateUsers = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        ProtectClock = true;
        ProtectHostname = true;
        ProtectProc = "invisible";
        ProcSubset = "pid";
        NoNewPrivileges = true;
        CapabilityBoundingSet = "";
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" "~@privileged" "~@resources" ];
        RestrictAddressFamilies = [ "AF_INET" ];
        IPAddressDeny = "any";
        IPAddressAllow = [ "localhost" ];
      };
    };

    # ---- SearXNG: forwards searches to normal engines, without an account or a profile ----

    services.searx = {
      enable = true;
      settings = {
        use_default_settings.engines.keep_only = cfg.searchEngines;
        engines = map (name: { inherit name; disabled = false; inactive = false; }) cfg.searchEngines;
        general.instance_name = "assistant search";
        server = {
          bind_address = "127.0.0.1";
          port = cfg.searchPort;
          # Signs preference cookies and image-proxy links. Nothing here uses either, and
          # only localhost can connect, so it needn't be a secret.
          secret_key = builtins.hashString "sha256" "assistant-search-localhost-only";
          limiter = false;
          image_proxy = false;
        };
        search.formats = [ "html" "json" ];
      };
    };

    # ---- Home Assistant ----

    environment.etc."home-assistant/custom_sentences/en/phone.yaml".source =
      ./phone-assistant/sentences.yaml;
    systemd.services.home-assistant.preStart = lib.mkAfter ''
      mkdir -p /var/lib/hass/custom_sentences/en
      ln -sf /etc/home-assistant/custom_sentences/en/phone.yaml /var/lib/hass/custom_sentences/en/phone.yaml
    '';

    services.home-assistant.extraComponents = [ "local_todo" "rest_command" ];
    services.home-assistant.config = {
      rest_command.assistant_tools = {
        url = "http://127.0.0.1:${toString cfg.port}{{ path }}";
        method = "post";
        content_type = "application/json";
        payload = "{{ body | to_json }}";
        timeout = 20;
      };

      script = {
        phone_alarm = mkScript {
          alias = "Phone alarm";
          description = ''
            Set an alarm in the phone's clock app. Use this for "wake me up at" and "set an
            alarm". It only reaches 24 hours ahead. For a later date use reminder_add, unless
            it repeats on weekdays.
          '';
          fields = {
            time = textField "Time of day, 24-hour HH:MM." "06:30";
            date = optional (textField "The date it should ring, YYYY-MM-DD, if a day was named." "2027-01-04");
            label = optional (textField "Short name for the alarm." "Gym");
            repeat_days = optional {
              description = "Only for a repeating alarm: the weekdays it rings on.";
              selector.select = { multiple = true; options = weekdays; };
            };
          };
          sequence = [
            (failIf "{{ not time | default('') | string is match('^([01]?\\d|2[0-3]):[0-5]\\d(:\\d\\d)?$') }}"
              "The time must look like 06:30.")
            {
              variables = {
                at = "{% set t = today_at(time) %}{{ (t if t > now() else t + timedelta(days=1)).isoformat() }}";
                # As numbers, java.util.Calendar's: Sunday = 1. Accepts "Mon", "Monday", "mondays".
                days = ''
                  {%- set given = repeat_days | default([], true) -%}
                  {%- set given = given.split(",") if given is string else given -%}
                  {%- set ns = namespace(l=[]) -%}
                  {%- for d in ${builtins.toJSON weekdays} if d[:3] in given | map("trim") | map("lower") | map("truncate", 3, true, "", 0) | list -%}
                    {%- set ns.l = ns.l + [${builtins.toJSON weekdays}.index(d) + 1] -%}
                  {%- endfor -%}
                  {{ ns.l }}
                '';
                wanted = "{{ date | default('', true) | string }}";
              };
            }
            (failIf "{{ repeat_days | default([], true) | count > 0 and days | count == 0 }}"
              "repeat_days must be weekday names.")
            (failIf "{{ days | count == 0 and wanted != '' and wanted[:10] != at[:10] }}"
              "A phone alarm only reaches 24 hours ahead, and that date is further away or already past. Nothing was set. Use reminder_add for it instead.")
            (activity {
              intent_package_name = "com.android.deskclock";
              intent_action = "android.intent.action.SET_ALARM";
              intent_extras = lib.concatStrings [
                "android.intent.extra.alarm.HOUR:{{ as_datetime(at).hour }}:int"
                ",android.intent.extra.alarm.MINUTES:{{ as_datetime(at).minute }}:int"
                ",android.intent.extra.alarm.SKIP_UI:true:boolean"
                "{% if label | default('', true) %},android.intent.extra.alarm.MESSAGE:{{ label | string | urlencode }}:String.urlencoded{% endif %}"
                "{% if days %},android.intent.extra.alarm.DAYS:{{ days | join(';') }}:ArrayList<Integer>{% endif %}"
              ];
            })
          ] ++ finish {
            ok = true;
            say = "Alarm set for ${clockText "as_datetime(at)"}"
              + "{% if days %} every {% for d in days %}{{ ${builtins.toJSON weekdays}[d - 1] | capitalize }}{{ '' if loop.last else ', ' }}{% endfor %}{% elif as_datetime(at).date() == now().date() %} today{% else %} tomorrow{% endif %}.";
          };
        };

        phone_timer = mkScript {
          alias = "Phone timer";
          description = ''
            Start a countdown timer that rings on the phone. Use this for every timer asked for
            on the phone. Only in the bedroom, use HassStartTimer instead.
          '';
          fields = {
            seconds = {
              description = "Length in seconds. 5 minutes is 300.";
              example = 300;
              required = true;
              selector.number = { min = 1; max = 86400; mode = "box"; };
            };
            label = optional (textField "What the timer is for." "Pasta");
          };
          sequence = [
            (failIf "{{ not 1 <= seconds | default(0) | int(0) <= 86400 }}"
              "A timer can be 1 second to 24 hours long.")
            (activity {
              intent_package_name = "com.android.deskclock";
              intent_action = "android.intent.action.SET_TIMER";
              intent_extras = "android.intent.extra.alarm.LENGTH:{{ seconds | int }}:int"
                + ",android.intent.extra.alarm.SKIP_UI:true:boolean"
                + "{% if label | default('', true) %},android.intent.extra.alarm.MESSAGE:{{ label | string | urlencode }}:String.urlencoded{% endif %}";
            })
          ] ++ finish {
            ok = true;
            say = "{% set s = seconds | int %}{% set parts = namespace(l=[]) %}{% for n, u in [(s // 3600, 'hour'), (s % 3600 // 60, 'minute'), (s % 60, 'second')] if n %}{% set parts.l = parts.l + [n ~ ' ' ~ u ~ ('s' if n != 1 else '')] %}{% endfor %}Timer set for {{ parts.l | join(' ') }}.";
          };
        };

        reminder_add = mkScript {
          alias = "Add reminder";
          description = ''
            Remind lando of something at a date and time, with a notification on the phone. Use
            this for "remind me to". Give either `when` or `in_minutes`.
          '';
          fields = {
            text = textField "What to do, without \"remind me to\"." "Call mom";
            when = optional (textField "Local date and time, YYYY-MM-DD HH:MM. Without a time in the request, use 09:00." "2027-01-03 12:00");
            in_minutes = optional {
              description = "Minutes from now, for \"in 20 minutes\".";
              example = 20;
              selector.number = { min = 1; max = 525600; mode = "box"; };
            };
          };
          sequence = [
            {
              variables.due = ''
                {%- if in_minutes | default(0, true) | int(0) > 0 -%}
                  {{ (now() + timedelta(minutes=in_minutes | int)).isoformat() }}
                {%- else -%}
                  {%- set t = as_datetime(when | default("", true) | string, none) -%}
                  {{ (t if t.tzinfo else t | as_local).isoformat() if t is not none else "bad" }}
                {%- endif -%}
              '';
            }
            (failIf "{{ due == 'bad' or not text | default('', true) | string | trim }}"
              "It needs a text, and a time like 2027-01-03 12:00.")
            (failIf "{{ as_datetime(due) <= now() - timedelta(minutes=1) }}"
              "That time has already passed. Nothing was set.")
            {
              action = "todo.add_item";
              target.entity_id = reminders;
              data = { item = "{{ text | string | trim }}"; due_datetime = "{{ due }}"; };
            }
          ] ++ finish {
            ok = true;
            say = "{% set d = as_datetime(due) | as_local %}{% set away = (d.date() - now().date()).days %}I'll remind you {{ 'today' if away == 0 else 'tomorrow' if away == 1 else d.strftime('on %A, %B %-d') }} at {{ d.strftime('%-I:%M %p') }}: {{ text | string | trim }}.";
          };
        };

        reminder_list = mkScript {
          private = true;
          alias = "List reminders";
          description = "List lando's open reminders and when they are due.";
          sequence = [
            {
              action = "todo.get_items";
              target.entity_id = reminders;
              data.status = "needs_action";
              response_variable = "found";
            }
          ] ++ finish {
            ok = true;
            reminders = "{% set ns = namespace(l=[]) %}{% for i in found['${reminders}']['items'] | sort(attribute='due') %}{% set ns.l = ns.l + [{'text': i.summary, 'due': (as_datetime(i.due) | as_local).strftime('%a %Y-%m-%d %H:%M')}] %}{% endfor %}{{ ns.l }}";
          };
        };

        reminder_cancel = mkScript {
          alias = "Cancel reminder";
          description = "Cancel one open reminder. Give words from its text.";
          fields.text = textField "Words from the reminder's text." "call mom";
          sequence = [
            {
              action = "todo.get_items";
              target.entity_id = reminders;
              data.status = "needs_action";
              response_variable = "found";
            }
            {
              variables.hits = "{% set ns = namespace(l=[]) %}{% for i in found['${reminders}']['items'] if text | string | trim | lower in i.summary | lower %}{% set ns.l = ns.l + [{'uid': i.uid, 'text': i.summary}] %}{% endfor %}{{ ns.l }}";
            }
            (failIf "{{ hits | count == 0 }}" "No open reminder has those words.")
            (failIf "{{ hits | count > 1 }}" "More than one reminder matches: {{ hits | map(attribute='text') | join('; ') }}. Ask which one.")
            {
              action = "todo.remove_item";
              target.entity_id = reminders;
              data.item = "{{ hits[0].uid }}";
            }
          ] ++ finish { ok = true; say = "Cancelled: {{ hits[0].text }}."; };
        };

        calendar_read = mkScript {
          private = true;
          alias = "Read calendar";
          description = ''
            Look up lando's calendar events between two dates, both included. Use it for "what's
            on my calendar", "am I free", "when is my".
          '';
          fields = {
            start_date = textField "First day, YYYY-MM-DD." "2027-01-04";
            end_date = optional (textField "Last day, YYYY-MM-DD. Leave out for a single day." "2027-01-10");
          };
          sequence = [
            (tool "/calendar/read" {
              start = "{{ start_date | default('') | string }}";
              end = "{{ end_date | default(start_date, true) | string }}";
            })
          ] ++ answer;
        };

        calendar_add = mkScript {
          alias = "Add calendar event";
          description = ''
            Add an event to lando's calendar. It can't change or delete events. For "remind me
            to" use reminder_add instead.
          '';
          fields = {
            title = textField "Short event title." "Dentist";
            start = textField "Local start, YYYY-MM-DD HH:MM. Only YYYY-MM-DD for an all-day event." "2027-01-05 14:00";
            minutes = optional {
              description = "Length in minutes. 60 if not said.";
              selector.number = { min = 5; max = 20160; mode = "box"; };
            };
            location = optional (textField "Where it is." "Main Street 5");
          };
          sequence = [
            (tool "/calendar/add" {
              title = "{{ title | default('') | string }}";
              start = "{{ start | default('') | string }}";
              minutes = "{{ minutes | default(60, true) }}";
              location = "{{ location | default('', true) | string }}";
            })
            { "if" = "{{ not response.content.ok }}"; "then" = answer; }
          ] ++ finish {
            ok = true;
            say = "{% set e = response.content.added %}Added {{ e.title }}, {{ as_datetime(e.start[4:]).strftime('%A, %B %-d') }}{{ ', all day' if e.all_day | default(false) else as_datetime(e.start[4:]).strftime(' at %-I:%M %p') }}.";
          };
        };

        phone_navigate = mkScript {
          alias = "Navigate";
          description = "Start navigation to a place in Google Maps on the phone.";
          fields = {
            destination = textField "Address or name of the place." "Forest Park";
            mode = optional (choice "How to travel. Driving if not said." [ "driving" "walking" "bicycling" ]);
          };
          sequence = [
            (activity {
              intent_package_name = "com.google.android.apps.maps";
              intent_action = "android.intent.action.VIEW";
              intent_uri = "google.navigation:q={{ destination | string | urlencode }}&mode={{ (mode | default('driving', true) | lower)[0] }}";
            })
          ] ++ finish { ok = true; say = "Opening navigation to {{ destination }}.{{ '' if is_state('${lockSensor}', 'off') else ' Unlock the phone to see it.' }}"; };
        };

        phone_open_app = mkScript {
          alias = "Open app";
          description = "Open an app on the phone.";
          fields.app = choice "The app." (lib.attrNames cfg.apps);
          sequence = [
            { variables.package = "{{ ${builtins.toJSON cfg.apps}.get(app | default('') | lower, '') }}"; }
            (failIf "{{ not package }}" "I can't open that app. I can open: ${lib.concatStringsSep ", " (lib.attrNames cfg.apps)}.")
            (command "command_launch_app" { package_name = "{{ package }}"; })
          ] ++ finish { ok = true; say = "Opening {{ app }}."; };
        };

        phone_control = mkScript {
          alias = "Phone control";
          description = ''
            Change a setting on the phone: flashlight, media volume, ringer, do not disturb, or
            the music that is playing on it.
          '';
          fields = {
            action = choice "What to do." phoneActions;
            volume_percent = optional {
              description = "Only for volume: 0 to 100.";
              selector.number = { min = 0; max = 100; unit_of_measurement = "%"; };
            };
          };
          sequence = [
            # `action` is also a word in HA's own script syntax; keep a plain name from here on.
            { variables.what = "{{ action | default('') | string | lower | trim | replace(' ', '_') }}"; }
            {
              choose = [
                {
                  conditions = "{{ what in ['flashlight_on', 'flashlight_off'] }}";
                  sequence = [ (command "command_flashlight" { command = "turn_{{ what[11:] }}"; }) ];
                }
                {
                  conditions = "{{ what == 'volume' and volume_percent is defined }}";
                  # Pixels have 25 media volume steps.
                  sequence = [ (command "command_volume_level" {
                    media_stream = "music_stream";
                    command = "{{ (volume_percent | float * 0.25) | round | int }}";
                  }) ];
                }
                {
                  conditions = "{{ what in ['ringer_normal', 'ringer_vibrate', 'ringer_silent'] }}";
                  sequence = [ (command "command_ringer_mode" { command = "{{ what[7:] }}"; }) ];
                }
                {
                  conditions = "{{ what in ['do_not_disturb_on', 'do_not_disturb_off'] }}";
                  sequence = [ (command "command_dnd" { command = "{{ 'priority_only' if what == 'do_not_disturb_on' else 'off' }}"; }) ];
                }
                {
                  conditions = "{{ what in ['media_play', 'media_pause', 'media_next', 'media_previous'] }}";
                  sequence = [
                    {
                      # The app lists its media sessions as playback_state_<package> attributes.
                      variables.player = "{% set ns = namespace(p='') %}{% for k, v in (states.sensor.${cfg.device}_media_session.attributes | default({})).items() if k[:15] == 'playback_state_' and (not ns.p or v | string | lower == 'playing') %}{% set ns.p = k[15:] %}{% endfor %}{{ ns.p }}";
                    }
                    (failIf "{{ not player }}" "Nothing is playing on the phone.")
                    (command "command_media" { media_command = "{{ what[6:] }}"; media_package_name = "{{ player }}"; })
                  ];
                }
              ];
              default = finish { ok = false; error = "Unknown action. Call again with exactly one of: ${lib.concatStringsSep ", " phoneActions}. volume also needs volume_percent."; };
            }
          ] ++ finish { ok = true; say = "Done."; };
        };

        phone_call = mkScript {
          private = true;
          alias = "Call someone";
          description = "Open the phone's dialer with a contact's number filled in. Lando presses call himself.";
          fields.name = textField "The name just as he said it. A first name is enough: the tool picks his favorite or latest contact, so don't ask which one first." "Mom";
          sequence = [
            (tool "/contacts" { name = "{{ name | default('') | string }}"; })
            { "if" = "{{ not response.content.ok }}"; "then" = answer; }
            (activity {
              intent_action = "android.intent.action.DIAL";
              intent_uri = "tel:{{ response.content.number | urlencode }}";
            })
          ] ++ finish { ok = true; say = "{{ response.content.name }} is in the dialer. Press call."; };
        };

        phone_text = mkScript {
          private = true;
          alias = "Text someone";
          description = "Open a text message to a contact with the words filled in. It is not sent: lando presses send himself.";
          fields = {
            name = textField "The name just as he said it. A first name is enough: the tool picks his favorite or latest contact, so don't ask which one first." "Mom";
            message = textField "The message, written as lando would." "Running ten minutes late";
          };
          sequence = [
            (tool "/contacts" { name = "{{ name | default('') | string }}"; })
            { "if" = "{{ not response.content.ok }}"; "then" = answer; }
            (activity {
              intent_action = "android.intent.action.SENDTO";
              intent_uri = "smsto:{{ response.content.number | urlencode }}";
              intent_extras = "sms_body:{{ message | default('') | string | urlencode }}:String.urlencoded";
            })
          ] ++ finish { ok = true; say = "The text to {{ response.content.name }} is ready. Press send."; };
        };

        web_search = mkScript {
          alias = "Web search";
          description = ''
            Search the web. Use this for anything recent or that you aren't sure about: news,
            scores, prices, opening hours, people, releases. Answer from the results.
          '';
          fields.query = textField "Search terms. Include the year or date for recent things." "Rose Bowl 2027 winner";
          sequence = [ (tool "/search" { query = "{{ query | default('') | string }}"; }) ] ++ answer;
        };

        # Not exposed to the model on purpose, see sentences.yaml.
        ask_hermes = mkScript {
          private = true;
          alias = "Ask Hermes";
          description = "Pass a request to Hermes, which answers in Signal.";
          fields.text = textField "The request." "Summarize my unread mail";
          sequence = [
            (tool "/hermes" { text = "{{ text | default('') | string }}"; })
            { "if" = "{{ not response.content.ok }}"; "then" = answer; }
          ] ++ finish { ok = true; say = "Hermes is on it. The answer comes in Signal."; };
        };
      };

      intent_script = {
        PhoneAlarm = spoken [
          { variables.at = spokenTime true; }
          {
            action = "script.phone_alarm";
            data = { time = "{{ at[11:] }}"; date = "{{ at[:10] }}"; };
            response_variable = "said";
          }
        ];
        PhoneTimer = spoken [{
          action = "script.phone_timer";
          data.seconds = "{{ amount | int * unit | int }}";
          response_variable = "said";
        }];
        PhoneReminder = spoken [
          {
            variables.at = ''
              {%- if amount is defined -%}
                {{ (now() + timedelta(seconds=amount | int * unit | int)).strftime("%Y-%m-%d %H:%M:%S") }}
              {%- else -%}
                ${spokenTime false}
              {%- endif -%}
            '';
          }
          {
            action = "script.reminder_add";
            data = { text = "{{ text[:1] | upper ~ text[1:] }}"; when = "{{ at }}"; };
            response_variable = "said";
          }
        ];
        AskHermes = spoken [{
          action = "script.ask_hermes";
          data.text = "{{ text }}";
          response_variable = "said";
        }];
      };

      "automation phone_assistant" = [
        {
          # HA drops messages while the phone is offline, so repeat every 10 minutes (for a
          # day) until Done or Snooze is pressed. The tag makes each repeat replace the last.
          id = "phone_reminder_due";
          alias = "Reminders: notify the phone";
          mode = "queued";
          triggers = [{ trigger = "time_pattern"; minutes = "*"; }];
          conditions = [ "{{ states('${reminders}') | int(0) > 0 }}" ];
          actions = [
            {
              action = "todo.get_items";
              target.entity_id = reminders;
              data.status = "needs_action";
              response_variable = "found";
            }
            {
              repeat = {
                for_each = "{% set ns = namespace(l=[]) %}{% for i in found['${reminders}']['items'] if i.due is defined and i.due %}{% set late = ((now() - (as_datetime(i.due) | as_local).replace(second=0, microsecond=0)).total_seconds() // 60) | int %}{% if 0 <= late < 1440 and late % 10 == 0 %}{% set ns.l = ns.l + [{'uid': i.uid, 'text': i.summary}] %}{% endif %}{% endfor %}{{ ns.l }}";
                sequence = [{
                  action = "notify.mobile_app_${cfg.device}";
                  continue_on_error = true;
                  data = {
                    title = "Reminder";
                    message = "{{ repeat.item.text }}";
                    data = {
                      tag = "reminder-{{ repeat.item.uid }}";
                      channel = "Reminders";
                      importance = "high";
                      priority = "high";
                      ttl = 0;
                      persistent = true;
                      sticky = true;
                      visibility = "private";
                      actions = [
                        { action = "REMINDER_DONE_{{ repeat.item.uid }}"; title = "Done"; }
                        { action = "REMINDER_SNOOZE_{{ repeat.item.uid }}"; title = "In 1 hour"; }
                      ];
                    };
                  };
                }];
              };
            }
          ];
        }
        {
          id = "phone_reminder_action";
          alias = "Reminders: Done and Snooze";
          mode = "queued";
          triggers = [{ trigger = "event"; event_type = "mobile_app_notification_action"; }];
          conditions = [
            "{{ trigger.event.data.action | default('') is match('REMINDER_(DONE|SNOOZE)_') }}"
            "{{ trigger.event.context.user_id == ${owner} }}"
          ];
          actions = [
            { variables.uid = "{{ trigger.event.data.action.split('_', 2)[2] }}"; }
            {
              "if" = "{{ 'REMINDER_DONE_' in trigger.event.data.action }}";
              "then" = [{
                action = "todo.update_item";
                target.entity_id = reminders;
                data = { item = "{{ uid }}"; status = "completed"; };
              }];
              "else" = [{
                action = "todo.update_item";
                target.entity_id = reminders;
                data = { item = "{{ uid }}"; due_datetime = "{{ (now() + timedelta(hours=1)).isoformat() }}"; };
              }];
            }
            (command "clear_notification" { tag = "reminder-{{ uid }}"; })
          ];
        }
      ];
    };
  };
}
