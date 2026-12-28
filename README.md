# Periphery

An ambient, glanceable calendar and weather widget for macOS, built to live in your peripheral
vision: a dark Liquid Glass panel pinned to a corner of a display. It shows the meeting you're in
(or the next one) with a one-click **Join** button, a quiet agenda for the next few days, and
local weather: current conditions, an hourly curve for the rest of the day with sunrise/sunset,
and a few days at a glance. Opposite the clock: a battery dial (charge level, plus charger draw
in watts when plugged in) and upload/download throughput (bytes/s) with the active network adapter. Click the dial for
power and battery-health details. Bottom right: **Agents**, showing every Claude Code (or other
status-reporting) pane across your [Rex](https://www.superlogical.com/rex) hosts with its state
(click to jump to it), plus a box to launch Claude Code with an instruction in any Rex session.

Design rules: near-black glass, no animation, no artwork, and color only for things that need
you right now (a live or imminent meeting).

## Setup

Requires macOS 26+ and the Xcode Command Line Tools (full Xcode is **not** needed).

```sh
just install     # builds Periphery.app, copies it to ~/Applications, launches it
```

On first launch, Periphery creates `~/.config/periphery/config.json` (mode 0600). Add your
calendar's private feed URL. In Google Calendar: **Settings → your calendar → Integrate
calendar → Secret address in iCal format**. Changes to the config apply within a couple of
seconds, with no restart needed.

```json
{
  "calendars": [
    { "name": "Work", "url": "https://calendar.google.com/calendar/ical/.../basic.ics" }
  ],
  "display": "Gigabyte M32U",
  "daysAhead": 5,
  "showDeclined": false,
  "refreshMinutes": 5
}
```

| Key | Meaning |
| --- | --- |
| `calendars` | One or more iCal feeds (`https://`, `webcal://`, or `file://`). Duplicate invites across feeds are merged. |
| `display` | Display name used for the default position (top third of that screen). |
| `daysAhead` | Days after today to show (0–14). |
| `showDeclined` | Show events you've declined (struck through). |
| `selfEmails` | Optional. Your address(es), for declined detection. Usually inferred from Google's feed. |
| `refreshMinutes` | Feed polling interval. Also refreshes on wake. |
| `editor` | Optional. App for "Open Config", e.g. `"Cursor"` or a bundle id. Defaults to your `.json` handler. |
| `notion` | Optional. `{"todoPage": "<page URL or id>", "workspace": "<workspace id>"}`. Shows the newest list on a rolling to-dos page: check/uncheck, add, remove, and start a new list. Uses the [`ntn`](https://developers.notion.com) CLI's login. Set `workspace` (the id shown by `ntn whoami`) if you're logged in to more than one; otherwise `ntn`'s default is used. |
| `rex` | Optional. `{"enabled": true, "hosts": ["local", "faiz@poirot"], "launchCommand": ["claude"], "homeLaunchSubdirectory": "src"}`. Launches from a session sitting in a home folder start in `~/src` instead, avoiding Claude Code's trust prompt for `~`. Hosts default to this Mac plus everything in `rex hosts`. |
| `weather` | Optional. `{"enabled": true, "units": "fahrenheit"}`. Add `latitude`, `longitude` (and `name`) to pin a location instead of using Location Services. |

### Weather

Weather uses Location Services (approximate location, prompted on first launch) and two free,
keyless providers: [Open-Meteo](https://open-meteo.com) first, with
[MET Norway](https://api.met.no) as an automatic fallback (Open-Meteo's IPv4 endpoint is
unreachable from some networks). Sunrise/sunset are computed on-device. Units follow the
system's measurement setting unless `weather.units` is set.

The secret iCal URL grants read access to your calendar, so keep it out of the repo. It only
ever lives in the config file. The last good copy of each feed is cached in
`~/Library/Caches/Periphery` so the widget still works offline.

## Using it

- **Move:** drag anywhere on the background. **Resize:** drag an edge. Position is remembered
  per display, so unplugging and replugging a monitor puts the widget back.
- **Menu bar icon:** show/hide, refresh, Always on Top, Lock Position, Move to Display, Reset
  Position, Open Config, Launch at Login.
- Hovering the widget reveals refresh/config buttons and the last sync time.
- Zoom links open the Zoom app directly when it's installed; others open in the browser.

## Development

```sh
just test   # PeripheryCore checks (iCal parsing, recurrence, DST, meeting links)
just run    # build + launch from build/
just demo   # launch against a generated sample calendar, without touching your config
```

```
Sources/PeripheryCore/   Foundation-only logic: ICS parser, RRULE expansion, meeting links, weather decoding, solar times
Sources/Periphery/       App: NSPanel + NSGlassEffectView host, SwiftUI views, config, feed fetching
Tests/CoreChecks/        Test runner for PeripheryCore (a plain executable, see CLAUDE.md for why)
scripts/                 build-app.sh (bundles + ad-hoc signs), demo-feed.py
```

## Ideas

- Multiple widget modules / layouts
