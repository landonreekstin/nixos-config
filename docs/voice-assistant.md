# Voice assistant: local AI, with Google as backup

One assistant for the bedroom speaker and lando's phone. It runs on Home Assistant's Assist
(mini-server) and thinks with the local model on gaming-pc.

```
Phone (swipe) ──┐                    ┌ fixed phrases: no AI at all
                ├ Whisper → Assist ──┤
Bedroom speaker ┘                    └ "Assistant" chain: 1. Ollama on gaming-pc  2. Google AI
                                          └ tools = exposed HA scripts
                                              ├ HA app commands → phone
                                              └ assistant-tools (localhost) → Radicale, SearXNG, Hermes
```

| Part | Where |
|---|---|
| Fallback integration, `homeAssistant.voiceFallback.enable` | `modules/nixos/homelab/home-assistant.nix`, `pkgs/ha-entity-fallback` |
| Scripts, guards, reminders, SearXNG, `homelab.phoneAssistant` | `modules/nixos/homelab/phone-assistant.nix` |
| Helper service, phrases, prompt | `modules/nixos/homelab/phone-assistant/{tools.py,sentences.yaml,prompt.jinja}` |
| Agents, chain, pipelines, exposed scripts, "Reminders" list | HA's own storage ([setup](#setup-in-home-assistant-once)) |

## What goes where

- **No AI**: lamp commands, weather, and common alarm, timer and reminder phrases
  (`sentences.yaml`). They work with gaming-pc off and never reach Google.
- **Local model**: everything else, while gaming-pc is on.
- **Google**: everything else, when Ollama refuses or doesn't answer in 8 seconds. Google then
  sees the request and whatever the tools return (calendar entries, a contact's number). The
  chain skips Ollama for the next 5 minutes, so only the first question is slow. It switches
  only if the first agent has said and done nothing, so no action runs twice. The free Google
  plan allows 15 requests a minute, and one question can take two or three.

## What it can do

| Script | Notes |
|---|---|
| `phone_alarm` | Android's alarm intent has no date, so at most 24 h ahead, or repeating weekdays |
| `phone_timer` | rings in the Clock app. The bedroom speaker keeps its own timers |
| `reminder_add`, `_list`, `_cancel` | HA list "Reminders". Notifies every 10 min, for a day, until Done or "In 1 hour", because HA drops messages while the phone is offline |
| `calendar_read`, `calendar_add` | Radicale. Can't change or delete events |
| `phone_navigate`, `phone_open_app`, `phone_control` | apps come from `phoneAssistant.apps` |
| `phone_call`, `phone_text` | fill in the dialer or the message. lando presses call or send |
| `web_search` | SearXNG on localhost |
| `ask_hermes` | "ask Hermes to …", a fixed phrase only. The model has no such tool, so text on a web page can't talk it into using Hermes |

It can't see the screen or camera, hold a live conversation, or open by holding the power button
([GrapheneOS #7035](https://github.com/GrapheneOS/os-issue-tracker/issues/7035)).

The 20B model is good with tools and weak on facts. It can misread search results, so check
anything important.

## Speech recognition

Whisper on mini-server's CPU, `base.en` with **hints**: a short text with words to listen for
(`wyoming.whisper.hints`), plus favorite and recent contacts, which Whisper asks `assistant-tools`
for before each phrase (`whisper.namesUrl`). Names stay out of this repo.

Measured here on 2027-01-02: 72 synthesized phrases, half with noise, counted only if every word
was right. Real speech will differ.

| Engine | Right | Time |
|---|---|---|
| `small-int8`, no hints (before) | 44 | 9.1 s |
| `small-int8` + hints | 59 | 9.3 s |
| **`base.en` int8 + hints** | 61 (56 with the live hints) | 2.7 s |
| Parakeet 0.6b v3 (sherpa), with or without hints | 45 to 48 | 1.3 to 1.7 s |

`large-v3-turbo` without hints still got names wrong and took 40 s on this CPU. On gaming-pc's GPU,
with hints, it would be the next step up (Entity Fallback can chain speech engines too).

## Which contact

"Text Emily" tries the exact name, then names containing it, then names that sound like it
("Revis" finds Rivas). If several people match: the one with the label **Favorites**, then the one
last picked through the assistant, else it asks.

- Android's star doesn't sync over CardDAV. Use a label called `Favorites` in the Contacts app.
- HA can't see the phone's call or text history. "Recent" is `/var/lib/assistant-tools`.
- Cards with the same name and a number in common count as one person.

## Who may use it

Exposed scripts are shared by every HA user who can use Assist, so each script checks:

- **Only lando**, or a request with no user (the bedroom speaker). Other HA users are refused.
- **Calendar, contacts, the reminder list and Hermes** are also refused from the phone unless its
  lock sensor says unlocked. A missing sensor counts as locked. Alarms and timers work locked.
- `ha-api` acts as lando's HA user, so a tool or phrase tested through it acts on the real phone,
  lamps and lists. Clean up after testing.
- Anyone in the bedroom can ask the speaker for the calendar. That is accepted.

`assistant-tools` holds the Radicale password (`assistant-tools-radicale` in the private repo), so
HA never has it. Its account `home-assistant` reads `personal` and `contacts`. It adds events
through [signal-calendar](signal-calendar.md)'s create-only gate, as `assistant-*.ics`.

## Setup in Home Assistant (once)

With `ha-api` / `ha-ws` ([home-assistant.md](home-assistant.md#claudes-api-access)) or in the UI:

1. **Local to-do** list named `Reminders`. Don't expose it to Assist.
2. **Ollama** entry `http://10.10.0.11:11434`, with a conversation agent: model
   `gpt-oss:20b-64k`, control HA on, `num_ctx` 65536, `keep_alive` 300, think off, prompt =
   `prompt.jinja`.
   - `num_ctx` must match Hermes', or Ollama reloads the model when they take turns.
   - **HA's default `keep_alive` of -1 holds gaming-pc's VRAM forever.**
   - Thinking made it 2 to 5 times slower and no more accurate.
3. The same prompt on the Google AI agent.
4. **Entity Fallback** → conversation, named `Assistant`: Ollama, then Google, then HA's own
   agent. Timeout 8 s, cooldown 300 s. The last one is there so that, when both AIs fail, the
   speaker says one short sentence instead of reading Google's error JSON aloud.
5. Both pipelines use that chain as their conversation agent.
6. An area `Phone` with the Pixel in it. The timer phrases only match there.
7. Expose the scripts in the table, except `ask_hermes`.

`prompt.jinja` is a copy: after editing it, paste it into both agents again.

## Setup on the phone (once)

1. HA app → Settings → Companion app → Assist for Android → set as default assistant, and allow
   the microphone. Swipe in from a bottom corner to open it.
2. Android settings for the HA app: allow "Display over other apps", Do Not Disturb access,
   notification access (music control) and Camera (flashlight). Battery: Unrestricted.
3. HA app → Companion app → tap the server under "Servers & devices" → Persistent connection:
   "Always". Back on the Companion app page, allow Background access. Under Manage sensors, turn on **Device locked** and
   **Media session**.
4. Calls and texts by name: in DAVx⁵ → Radicale account → CardDAV, turn on `Contacts` and sync. Then
   export the contacts from the Contacts app to a `.vcf` and import that file into the DAVx⁵ address
   book. Contacts saved in any other account (phone only, Google) never reach the assistant.

WireGuard must be on. Without mini-server the assistant does nothing.

## Adding a tool

Add a script in `phone-assistant.nix` with `mkScript` (it adds the guards; `private = true` for
personal data). The description is what the model reads. List allowed values with `choice`, and
return the valid ones in the error, because the model often ignores the schema. After the
rebuild, expose the script to Assist.

## When something is off

| Symptom | Look at |
|---|---|
| Which agent answered | HA log: `entity_fallback` warns when it skips an agent |
| It misheard | `journalctl -u wyoming-faster-whisper-home` shows each transcript. A word it keeps missing goes in `whisper.hints` |
| A tool misbehaved | the script's trace in HA shows the exact arguments |
| "The phone is locked" when it isn't | the Device locked sensor is off in the HA app |
| Nothing happens on the phone | WireGuard, or the Persistent connection setting. HA reports an error if the app isn't connected |
| Opening the assistant does nothing after a GrapheneOS update | set the default assistant to None, then back to Home Assistant |
| Search finds nothing | `journalctl -u searx`. Most engines block this address; `phoneAssistant.searchEngines` lists the ones that answered on 2027-01-01 |
| Calendar, contacts or Hermes fail | `journalctl -u assistant-tools` |
