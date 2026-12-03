#!/usr/bin/env python3
"""Writes a demo .ics (events relative to now) plus a config pointing at it, for screenshots/dev."""
import datetime as dt, pathlib, json, sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/periphery-demo")
out.mkdir(parents=True, exist_ok=True)
now = dt.datetime.now().astimezone().replace(second=0, microsecond=0)
utc = dt.timezone.utc

def fmt(t): return t.astimezone(utc).strftime("%Y%m%dT%H%M%SZ")
def day(d): return d.strftime("%Y%m%d")

def ev(uid, title, start, minutes, desc="", extra=""):
    return f"""BEGIN:VEVENT
UID:{uid}
SUMMARY:{title}
DTSTART:{fmt(start)}
DTEND:{fmt(start + dt.timedelta(minutes=minutes))}
DESCRIPTION:{desc}
{extra}END:VEVENT
"""

base = now.replace(minute=0)
today = now.date()
events = [
    ev("live", "Design review: onboarding", now - dt.timedelta(minutes=20), 45,
       "Join with Google Meet: https://meet.google.com/abc-defg-hij"),
    ev("next", "Investor sync", base + dt.timedelta(hours=2, minutes=30), 30,
       "Zoom: https://acme.zoom.us/j/123456789?pwd=xyz"),
    ev("focus", "Focus block — infra migration", base + dt.timedelta(hours=4), 90),
    ev("1on1", "1:1 with Priya", base + dt.timedelta(hours=1, days=1), 30,
       "https://meet.google.com/xyz-abcd-efg"),
    ev("standup", "Eng standup", base.replace(hour=9, minute=30) + dt.timedelta(days=1), 15,
       "https://meet.google.com/std-upup-now", "RRULE:FREQ=DAILY;COUNT=5\n"),
    ev("lunch", "Lunch w/ Sam", base.replace(hour=12) + dt.timedelta(days=2), 60, "", "LOCATION:Tartine\n"),
]
allday = f"""BEGIN:VEVENT
UID:ooo
SUMMARY:Alex OOO
DTSTART;VALUE=DATE:{day(today + dt.timedelta(days=1))}
DTEND;VALUE=DATE:{day(today + dt.timedelta(days=3))}
END:VEVENT
"""
ics = "BEGIN:VCALENDAR\nVERSION:2.0\nX-WR-CALNAME:Demo\n" + "".join(events) + allday + "END:VCALENDAR\n"
(out / "demo.ics").write_text(ics.replace("\n", "\r\n"))
(out / "config.json").write_text(json.dumps({
    "calendars": [{"name": "Demo", "url": (out / "demo.ics").as_uri()}],
    "display": "Gigabyte M32U", "daysAhead": 3,
    "weather": {"latitude": 37.7749, "longitude": -122.4194, "name": "San Francisco"},
}, indent=2))
print(out / "config.json")
