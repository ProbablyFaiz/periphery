# Periphery: notes for Claude

Native macOS widget app (Swift 6, SwiftPM, macOS 26+). See README.md for features and layout.

## Build constraints (important)
This machine has only the Command Line Tools, not Xcode. Consequences:
- **No `@State` macro.** In this SDK `@State` is a macro whose plugin ships only with Xcode. Use
  stored `State` instead: `private let hover = State(initialValue: false)` and read/write
  `hover.wrappedValue`. Other macro-based APIs (`@Entry`, `#Preview`, `@Previewable`) are also
  unavailable. `@Observable` works (ObservationMacros is in the CLT).
- **No Swift Testing / XCTest.** Tests live in `Tests/CoreChecks/main.swift` as a plain
  executable with a tiny `expect` helper. Run with `just test`. Add new checks to the `tests`
  array at the bottom.
- The `.app` is assembled by `scripts/build-app.sh`: ad-hoc signed, with a designated
  requirement pinned to the bundle id so the Location Services grant survives rebuilds. Don't
  drop the `--requirements` flag. `just run` / `just install`.

## Architecture
- `PeripheryCore`: pure Foundation, no UI. `ICSParser` → `CalendarFeed.events(fromICS:...)`
  expands RRULEs (`RRule.occurrences`) in the event's own time zone, applies EXDATEs and
  RECURRENCE-ID overrides (including cancelled ones), and detects meeting links. `AgendaModel`
  groups events + now into day sections. Formatting that doesn't need UI (`TimeText`, `Units`)
  lives here too, so it can be checked in `CoreChecks`.
- `Periphery` app: `AppDelegate` (menu bar, window lifecycle) → `WidgetPanel` (borderless
  non-activating NSPanel whose content is an `NSGlassEffectView` hosting SwiftUI) →
  `WidgetView` (layout) → section views (`AgendaView`, `WeatherView`, `TodoView`, `AgentsView`,
  `SystemStatsView`). `CalendarStore` (@Observable, MainActor) polls feeds and the config file.
- Shared app plumbing: `poll(every:)` for store refresh loops, `AppPaths.caches` for anything
  cached on disk, `Logger.periphery(_:)`, `ProcessRunner.locate` for finding CLIs. In views,
  `Theme`, `SectionLabel` and `Hairline` (Theme.swift), and `.activatesAppWhileFocused(focused)`
  for any text field. `AppDelegate.refreshAll()` is the one place that refreshes every store
  (menu, corner button, wake from sleep).
- Weather: `WeatherStore` (location via `LocationProvider`, or fixed coords from config) →
  Open-Meteo (`WeatherForecast.decode`), falling back to MET Norway (`MetNorway.decode`).
  Both map into the same `WeatherForecast`. `SolarTimes` computes sunrise/sunset locally.
- System stats: `SystemStatsStore` polls every 2 s. Battery comes from the `AppleSmartBattery`
  IORegistry entry (`PowerTelemetryData.SystemPowerIn` = watts drawn from the charger,
  `AdapterDetails.Watts` = adapter rating). Network throughput is the 64-bit counters from
  `sysctl(NET_RT_IFLIST2)` summed over `en*` interfaces (tunnels excluded to avoid double
  counting). `NWPathMonitor` gives the primary Wi-Fi/Ethernet link, and CoreWLAN gives the SSID,
  which needs the Location Services grant the weather already has.
- Agents (Rex): `RexStore` runs a Lua sweep (`sweepScript`, written to Caches) with
  `rex [-S host] do agents.lua --json` every 5 s per host. Hosts are this Mac plus everything in
  `rex hosts`. The script must `session.attach` each session before `session.list_blocks`;
  `rex.call` returns `nil, err` rather than throwing. Status comes from the Program Status
  Protocol (`program_status`: idle/working/done/blocked/error). Claude Code builds that don't
  report status are inferred from the pane title (owner process named like `2.1.323`, spinner
  glyph = working). Lua encodes empty tables as `{}`, so decoders must accept that. Focus =
  `-C <app client> do session.select` + `rex focus`; launch = `rex run -s … -c … --interactive
  --focus=false -- claude "<instruction>"` (argv passes through intact, no quoting needed).
- The rex CLI lives inside Rex (`~/Library/Application Support/com.superlogical.rex/RexServer/
  Versions/Current/Rex Server.app/Contents/MacOS/rex`), not necessarily on PATH.
- Battery details: capacity keys (`DesignCapacity`, `AppleRawMaxCapacity`) are nested under
  `BatteryData` on Apple silicon. `PERIPHERY_SHOW_BATTERY=1` opens the detail card at launch
  (for screenshots).
- To-dos (Notion): `NotionStore` shells out to the `ntn` CLI (`ntn api …`), which carries
  Faiz's Notion login, so there's no integration token. `notion.workspace`
  is passed as `NOTION_WORKSPACE_ID`, because `ntn`'s default workspace changes on every login
  (to-dos live in Faiz's personal workspace). The page (`notion.todoPage` in config)
  is a rolling list: newest list at the top as a plain paragraph heading (e.g. "12/2+")
  followed by to_do blocks. `NotionTodos.currentList` parses the first list. Edits are
  optimistic, then reconciled by a refresh, and polling pauses while writes are in flight. New
  items are inserted with `position: after_block` (after the list's last item); a new list
  is a paragraph inserted with `position: start`; double-clicking the list name renames that
  heading block (the body key must match its type, which is kept in `headerBlockType`). Deleting a block moves it to Notion's trash.
- `ProcessRunner` drains stdout/stderr while the child runs. Reading only after exit
  deadlocks on outputs over ~64 KB (that's why `ntn` once "timed out").
- Logging: `Logger(subsystem: "com.probablyfaiz.periphery", ...)`.

## Design rules
Near-black glass, white text at a few opacities (`Theme`), color only for "needs you now"
(`Theme.accent`). No animation except fades on hover. Keep it quiet: this lives in peripheral
vision.

## Verifying UI changes
`just demo` launches against a generated calendar. To screenshot: find the window id with
`CGWindowListCopyWindowInfo` (owner "Periphery"), then `screencapture -x -R x,y,w,h`. Use the
screen region rather than `-l <id>`, because window-only captures render glass without its backdrop.

Never commit calendar URLs. Real config lives at `~/.config/periphery/config.json`.

## Commits
Commits are authored by Faiz only. Never add a `Co-Authored-By: Claude …` trailer (or any
other AI attribution) to commit messages or PR descriptions.

## Remembering things
Don't use Claude's memory system for this project. When something should be remembered across
sessions (preferences, decisions, gotchas), write it into this file.

## Preferences
- The widget lives in the top third of Faiz's portrait-mounted Gigabyte M32U, viewed from a
  distance: err toward larger type.
- Calendar: show 5 days after today, as one agenda list (there's no separate next-meeting card).
  Live or starting-within-10-minutes meetings get an accent-colored time. Each meeting with a
  link gets a camera button (hover reveals "Join <provider>") and a chevron menu (Copy Link /
  Open in Browser).
- Layout: left column = clock + battery/network, compact weather (sunrise/sunset right-aligned on
  the high/low line, hourly strip, 4 days), then to-dos. Right column = agenda, then agents.
- Bandwidth readout must stay calm: smoothed, redrawn at most every 6 s, and only for
  meaningful changes (`Units.isMeaningfulChange`). Small type, grey (`Theme.secondary`), in bytes/s (KB/s, MB/s), not bits.
- Popovers/overlays: draw them in-window at the root (see the battery card's
  `BatteryDialAnchor`) with a full-window click catcher, so clicking elsewhere dismisses them.
- Agents: the session name stays one color (`Theme.primary`) in every state; changing it is
  distracting. State shows only in the glyph and the state label. The header's chevron collapses
  the section to one line at the bottom (`RexStore.isCollapsed`), giving the space to the agenda.
- Launch box: never start Claude Code in a home directory (it re-prompts for trust every time).
  Home-folder sessions launch in `~/src` (`homeLaunchSubdirectory`).
- Text fields: dictation tools (Wispr Flow) and other Accessibility clients only see the
  frontmost app's focused field, so editing a field must activate the app
  (`TextEntryActivation.begin/end`), handing activation back afterwards.
- `TextEntryActivation.begin()` only activates for a real click or keypress, and the panel
  clears its first responder at launch, so nothing can steal focus on its own.
- Keep `setUpMainMenu()`: ⌘A/C/V/X/Z only work through main-menu Edit items, even in this
  menu-bar-only app. Wispr Flow inserts text by pasting, so without it dictation fails too.
- Native tooltips (`.help`) don't appear in this panel, even with
  `allowsToolTipsWhenApplicationIsInactive`. Show hover info inline in SwiftUI instead (e.g.
  calendar feed problems appear next to the corner buttons on hover). Don't add `.help`.
