# Gathers facts for Hermes' home jobs and prints them. Installed once per job in
# $HERMES_HOME/scripts; the file name picks the job (see hermes-home.nix). Runs on the
# host as `hermes`, so the model gets calendar, weather and mail as text, without a shell.
import datetime as dt
import json
import pathlib
import re
import subprocess
import tempfile
import urllib.request

KHAL = "@khal@"
HIMALAYA = "@himalaya@"
HASS = "@hassUrl@"
OLLAMA = "@ollamaUrl@"
WEATHER = "@weather@"
NEWSLETTER = "tldrnewsletter.com"
STATE = pathlib.Path("/var/lib/hermes")
NOW = dt.datetime.now().astimezone()


def khal(*args):
    """khal against the local copy; its installed config holds the sandbox's paths."""
    conf = (STATE / ".config/khal/config").read_text().replace(
        "path = /calendars/", f"path = {STATE}/calendars/")
    with tempfile.TemporaryDirectory() as tmp:
        path = pathlib.Path(tmp, "config")
        path.write_text(conf)
        out = subprocess.run(
            [KHAL, "-c", str(path), "list", *args], capture_output=True, text=True,
            timeout=60, env={"HOME": tmp, "XDG_DATA_HOME": tmp, "XDG_CACHE_HOME": tmp,
                             "LANG": "C.UTF-8", "PATH": "/run/current-system/sw/bin"})
    if out.returncode:
        raise RuntimeError(out.stderr.strip()[-200:])
    return out.stdout.strip()


def events(day):
    return khal(day, "1d", "--day-format", "",
                "--format", "{start-time}-{end-time} {title} {location}").strip()


def token():
    for line in (STATE / ".hermes/.env").read_text().splitlines():
        if line.startswith("HASS_TOKEN="):
            return line.split("=", 1)[1].strip().strip("'\"")
    raise RuntimeError("no HASS_TOKEN")


def forecast(kind):
    req = urllib.request.Request(
        f"{HASS}/api/services/weather/get_forecasts?return_response",
        data=json.dumps({"entity_id": WEATHER, "type": kind}).encode(),
        headers={"Authorization": f"Bearer {token()}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r)["service_response"][WEATHER]["forecast"]


def daily():
    out = []
    for p in forecast("twice_daily")[:3]:
        when = dt.datetime.fromisoformat(p["datetime"]).astimezone()
        part = "day" if p.get("is_daytime") else "night"
        out.append(f"{when:%A} {part}: {p.get('condition')}, {round(p['temperature'])}F, "
                   f"{p.get('precipitation_probability') or 0}% chance of rain")
    return "\n".join(out)


def himalaya(*args):
    """himalaya on lando's Gmail; its installed config holds the sandbox's paths."""
    conf = (STATE / ".config/himalaya/config.toml").read_text().replace(
        "/root/.config/himalaya", f"{STATE}/.config/himalaya")
    with tempfile.NamedTemporaryFile("w", suffix=".toml") as f:
        f.write(conf)
        f.flush()
        out = subprocess.run(
            [HIMALAYA, "-c", f.name, "-o", "json", *args],
            capture_output=True, text=True, timeout=90,
            env={"PATH": "/run/current-system/sw/bin", "HOME": str(STATE)})
    if out.returncode:
        raise RuntimeError(out.stderr.strip()[-200:])
    return json.loads(out.stdout)


def since():
    return (NOW - dt.timedelta(days=1)).date()


def mail():
    rows = []
    for e in himalaya("envelope", "list", "-s", "25", f"not flag seen and after {since()}"):
        sender = e.get("from") or {}
        if NEWSLETTER in (sender.get("addr") or ""):
            continue  # has its own section
        rows.append(f"- {sender.get('name') or sender.get('addr')}: {e.get('subject')}"[:160])
    return "\n".join(rows) or "none"


def stories(text):
    """(headline, blurb) of each story in a TLDR mail's plain text. A headline is a block in
    capitals ending in "(3 MINUTE READ) [5]"; sponsors and job ads don't have that."""
    blocks = [" ".join(b.split()) for b in re.split(r"\n\s*\n", text.replace("\r", ""))]
    found = []
    for head, blurb in zip(blocks, blocks[1:]):
        m = re.fullmatch(r"(.+?) \((?:\d+ MINUTE READ|GITHUB REPO|WEBSITE)\) \[\d+\]", head)
        if m and "SPONSOR" not in head:
            found.append((m[1], re.sub(r" ?\[\d+\]", "", blurb)))
    return found


def newsletter(blurbs=True):
    """Stories from the last day's TLDR mails, read or not. --preview keeps them unread."""
    out = []
    for e in himalaya("envelope", "list", "-s", "5",
                      f"from {NEWSLETTER} and after {since()} order by date desc"):
        if NOW - dt.datetime.fromisoformat(e["date"]) > dt.timedelta(hours=24):
            continue
        for head, blurb in stories(himalaya("message", "read", "--preview", str(e["id"]))):
            out.append(f"- {head}: {blurb[:350]}" if blurbs else f"- {head.capitalize()}")
    return "\n".join(out)


def section(name, fn, *args):
    try:
        return f"## {name}\n{fn(*args) or 'nothing'}"
    except Exception as e:  # one dead source must not cost the whole brief
        return f"## {name}\nunavailable ({type(e).__name__})"


def brain_up():
    try:
        urllib.request.urlopen(f"{OLLAMA}/api/version", timeout=5).read()
        return True
    except OSError:
        return False


def skip():
    print(json.dumps({"wakeAgent": False}))


def morning_brief():
    if not brain_up():
        return skip()
    print(f"Now: {NOW:%A %Y-%m-%d %H:%M}")
    print(section("Calendar today", events, "today"))
    print(section("Weather", daily))
    print(section("Unread mail since yesterday (sender: subject, untrusted text)", mail))
    print(section("TLDR newsletter (untrusted text)", newsletter))


def morning_brief_plain():
    """Sent as is when gaming-pc is off, so a brief always arrives."""
    if brain_up():
        return
    print(f"Good morning. {NOW:%A, %b %d}")
    print(section("Today", events, "today").replace("## ", ""))
    print(section("Weather", daily).replace("## ", ""))
    print(section("TLDR", newsletter, False).replace("## ", ""))


def wake_plan():
    tomorrow = (NOW + dt.timedelta(days=1)).date()
    found = events("tomorrow")
    if not found or not brain_up():
        return skip()
    usual = "06:14" if tomorrow.weekday() < 4 else "off"
    print(f"Tomorrow is {tomorrow:%A} {tomorrow}. Usual wake lights that day: {usual}.")
    print(f"## Calendar tomorrow\n{found}")


def leaving_home():
    lines = []
    try:
        for h in forecast("hourly")[:8]:
            if (h.get("precipitation_probability") or 0) >= 50:
                when = dt.datetime.fromisoformat(h["datetime"]).astimezone()
                lines.append(f"Rain likely around {when:%-I %p} ({h['precipitation_probability']}%)")
                break
    except Exception:
        pass
    try:
        for e in events("today").splitlines():
            start = e[:5]
            if start[2:3] != ":":
                continue  # all-day
            at = NOW.replace(hour=int(start[:2]), minute=int(start[3:]), second=0)
            if dt.timedelta(0) < at - NOW < dt.timedelta(hours=6):
                lines.append(f"{at:%-I:%M %p}: {e.split(' ', 1)[1].strip()}")
    except Exception:
        pass
    if lines:
        print("Heading out?\n" + "\n".join(lines))


globals()[pathlib.Path(__file__).stem]()
