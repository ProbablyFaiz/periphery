import Foundation
import PeripheryCore

private let la = TimeZone(identifier: "America/Los_Angeles")!

private func date(_ s: String, _ tz: TimeZone = la) -> Date {
    ICSDates.parse(s, tzid: nil, valueType: nil, localTimeZone: tz)!.date
}

private func window(_ from: String, _ to: String) -> DateInterval {
    DateInterval(start: date(from), end: date(to))
}

private func feed(_ events: String, calName: String = "me@example.com") -> String {
    """
    BEGIN:VCALENDAR\r
    VERSION:2.0\r
    X-WR-CALNAME:\(calName)\r
    \(events)\r
    END:VCALENDAR\r
    """
}

enum ParserTests {
    static func unfoldsLinesAndParsesParams() {
        let text = "BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nSUMMARY:Long\r\n  title\r\nDTSTART;TZID=\"America/New_York\":20261203T090000\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"
        let ev = ICSParser.parse(text)[0].components(named: "VEVENT")[0]
        expect(ev.first("SUMMARY")?.value == "Long title")
        expect(ev.first("DTSTART")?.params["TZID"] == "America/New_York")
    }

    static func unescapesText() {
        expect(ICSParser.unescapeText(#"a\, b\; c\nd\\e"#) == "a, b; c\nd\\e")
    }

    static func parsesDurations() {
        expect(ICSDates.parseDuration("PT1H30M") == 5400)
        expect(ICSDates.parseDuration("P1D") == 86400)
        expect(ICSDates.parseDuration("-PT15M") == -900)
    }

    static func resolvesWindowsTimeZones() {
        expect(ICSDates.resolveTimeZone("Pacific Standard Time")?.identifier == "America/Los_Angeles")
        expect(ICSDates.resolveTimeZone("/citadel.org/20190101_1/Europe/London")?.identifier == "Europe/London")
    }
}

enum RecurrenceTests {
    static func weeklyByDayWithExdateAndOverride() {
        let ics = feed("""
        BEGIN:VEVENT\r
        UID:standup\r
        SUMMARY:Standup\r
        DTSTART;TZID=America/Los_Angeles:20261130T093000\r
        DTEND;TZID=America/Los_Angeles:20261130T094500\r
        RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR\r
        EXDATE;TZID=America/Los_Angeles:20261202T093000\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:standup\r
        SUMMARY:Standup (moved)\r
        RECURRENCE-ID;TZID=America/Los_Angeles:20261204T093000\r
        DTSTART;TZID=America/Los_Angeles:20261204T110000\r
        DTEND;TZID=America/Los_Angeles:20261204T111500\r
        END:VEVENT
        """)
        let events = CalendarFeed.events(
            fromICS: ics, calendarName: "", window: window("20261130T000000", "20261208T000000"), timeZone: la
        )
        expect(events.map(\.title) == ["Standup", "Standup (moved)", "Standup"])
        expect(events.map(\.start) == [date("20261130T093000"), date("20261204T110000"), date("20261207T093000")])
    }

    static func keepsWallClockAcrossDST() {
        // DST ends Nov 1 2026 in the US; a 9am weekly meeting must stay at 9am local.
        let rule = RRule("FREQ=WEEKLY;COUNT=3", timeZone: la)!
        let starts = rule.occurrences(
            from: date("20261026T090000"), in: la,
            overlapping: window("20261001T000000", "20261201T000000"), duration: 1800
        )
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = la
        expect(starts.count == 3)
        expect(starts.allSatisfy { cal.component(.hour, from: $0) == 9 })
    }

    static func monthlyNthWeekdayAndLastFriday() {
        let second = RRule("FREQ=MONTHLY;BYDAY=2TU", timeZone: la)!
        let s = second.occurrences(
            from: date("20260908T100000"), in: la,
            overlapping: window("20261101T000000", "20270101T000000"), duration: 3600
        )
        expect(s == [date("20261110T100000"), date("20261208T100000")])

        let last = RRule("FREQ=MONTHLY;BYDAY=-1FR", timeZone: la)!
        let l = last.occurrences(
            from: date("20260130T160000"), in: la,
            overlapping: window("20261201T000000", "20270101T000000"), duration: 3600
        )
        expect(l == [date("20261225T160000")])
    }

    static func honoursUntilAndCount() {
        let until = RRule("FREQ=DAILY;UNTIL=20261203T235959Z", timeZone: la)!
        let u = until.occurrences(
            from: date("20261201T080000"), in: la,
            overlapping: window("20261130T000000", "20261210T000000"), duration: 600
        )
        expect(u.count == 3)

        // COUNT is measured from DTSTART, not from the window.
        let count = RRule("FREQ=DAILY;COUNT=5", timeZone: la)!
        let c = count.occurrences(
            from: date("20261201T080000"), in: la,
            overlapping: window("20261204T000000", "20261210T000000"), duration: 600
        )
        expect(c == [date("20261204T080000"), date("20261205T080000")])
    }

    static func cancelledOverrideRemovesOccurrence() {
        let ics = feed("""
        BEGIN:VEVENT\r
        UID:sync\r
        SUMMARY:Sync\r
        DTSTART:20261201T170000Z\r
        DTEND:20261201T173000Z\r
        RRULE:FREQ=DAILY;COUNT=3\r
        END:VEVENT\r
        BEGIN:VEVENT\r
        UID:sync\r
        RECURRENCE-ID:20261202T170000Z\r
        DTSTART:20261202T170000Z\r
        STATUS:CANCELLED\r
        END:VEVENT
        """)
        let events = CalendarFeed.events(
            fromICS: ics, calendarName: "", window: window("20261201T000000", "20261205T000000"), timeZone: la
        )
        expect(events.count == 2)
    }
}

enum EventDetailTests {
    static func allDayEventsUseLocalMidnight() {
        let ics = feed("""
        BEGIN:VEVENT\r
        UID:ooo\r
        SUMMARY:Out of office\r
        DTSTART;VALUE=DATE:20261203\r
        DTEND;VALUE=DATE:20261205\r
        END:VEVENT
        """)
        let e = CalendarFeed.events(
            fromICS: ics, calendarName: "", window: window("20261204T000000", "20261205T000000"), timeZone: la
        )
        expect(e.count == 1)
        expect(e[0].isAllDay)
        expect(e[0].start == date("20261203T000000"))
    }

    static func detectsDeclinedForCalendarOwner() {
        let ics = feed("""
        BEGIN:VEVENT\r
        UID:x\r
        SUMMARY:Optional thing\r
        DTSTART:20261203T200000Z\r
        DTEND:20261203T210000Z\r
        ATTENDEE;CN=Me;PARTSTAT=DECLINED:mailto:me@example.com\r
        ATTENDEE;PARTSTAT=ACCEPTED:mailto:other@example.com\r
        END:VEVENT
        """)
        let e = CalendarFeed.events(
            fromICS: ics, calendarName: "", window: window("20261203T000000", "20261204T000000"), timeZone: la
        )
        expect(e.first?.isDeclined == true)
    }

    static func extractsMeetingLinks() {
        let google = "-::~:~::~:~:~:~:~:~::-\\nJoin with Google Meet: https://meet.google.com/abc-defg-hij\\nOr dial: +1 555"
        expect(MeetingLinkDetector.detect(in: [nil, nil, ICSParser.unescapeText(google)])?.url.absoluteString
            == "https://meet.google.com/abc-defg-hij")

        let zoomHTML = #"<a href="https://acme.zoom.us/j/123456789?pwd=abc&amp;from=addon">Join</a>"#
        let zoom = MeetingLinkDetector.detect(in: [nil, "Conference room 4", zoomHTML])
        expect(zoom?.provider == .zoom)
        expect(zoom?.url.absoluteString == "https://acme.zoom.us/j/123456789?pwd=abc&from=addon")
        expect(zoom?.zoomNativeURL?.absoluteString == "zoommtg://acme.zoom.us/join?action=join&confno=123456789&pwd=abc")

        let teams = "Microsoft Teams meeting\nhttps://teams.microsoft.com/l/meetup-join/19%3ameeting_abc%40thread.v2/0?context=%7b%7d"
        expect(MeetingLinkDetector.detect(in: [teams])?.provider == .teams)
        expect(MeetingLinkDetector.detect(in: ["https://example.com/agenda"]) == nil)
    }
}

enum WeatherTests {
    static func decodesOpenMeteoAndSelectsHours() {
        // 2026-12-03 00:00 America/Los_Angeles = 1764748800 + offset; use hourly steps from local midnight.
        let midnight = date("20261203T000000")
        let t0 = Int(midnight.timeIntervalSince1970)
        let hours = (0..<48).map { t0 + $0 * 3600 }
        let json = """
        {"timezone":"America/Los_Angeles","utc_offset_seconds":-28800,
         "current":{"time":\(t0 + 15*3600),"temperature_2m":54.2,"apparent_temperature":51.0,"weather_code":2,"is_day":1},
         "hourly":{"time":\(hours),"temperature_2m":\(hours.indices.map { 45.0 + Double($0 % 24) / 2 }),
                   "precipitation_probability":[\(hours.indices.map { $0 == 17 ? "60" : "null" }.joined(separator: ","))],
                   "weather_code":\(hours.map { _ in 3 }),"is_day":\(hours.map { _ in 1 })},
         "daily":{"time":[\(t0),\(t0 + 86400),\(t0 + 2*86400)],"weather_code":[2,61,0],
                  "temperature_2m_max":[58,55,60],"temperature_2m_min":[44,47,41],
                  "precipitation_probability_max":[60,80,0],"sunrise":[null,null,null],"sunset":[null,null,null]}}
        """
        let f = try! WeatherForecast.decode(Data(json.utf8))
        expect(f.current.temperature == 54.2)
        expect(f.hours.count == 48)
        expect(f.hours[17].precipitationChance == 60)
        expect(f.hours[0].precipitationChance == nil)

        let now = date("20261203T152000")
        let upcoming = f.upcomingHours(from: now)
        expect(upcoming.first?.time == date("20261203T150000"))   // starts at the current hour
        expect(upcoming.count == 9)                                 // 15:00–23:00

        let late = f.upcomingHours(from: date("20261203T223000"))
        expect(late.count == 9)                                     // padded into tomorrow

        expect(f.upcomingDays(from: now, count: 5).count == 2)
        expect(f.precipitationSoon(from: now)?.time == date("20261203T170000"))
        expect(WeatherCondition.symbol(0, isDay: false) == "moon.stars")
    }

    static func computesSunriseSunset() {
        // Palo Alto, Dec 3 2026: sunrise ≈ 7:05 AM, sunset ≈ 4:51 PM PST (NOAA).
        let sun = SolarTimes.day(containing: date("20261203T120000"), latitude: 37.4419, longitude: -122.1430, timeZone: la)!
        expect(abs(sun.sunrise.timeIntervalSince(date("20261203T070500"))) < 4 * 60)
        expect(abs(sun.sunset.timeIntervalSince(date("20261203T165100"))) < 4 * 60)
        // Midsummer above the Arctic Circle: no sunset.
        expect(SolarTimes.day(containing: date("20260621T120000"), latitude: 78.2, longitude: 15.6, timeZone: la) == nil)
    }

    static func decodesMetNorway() {
        let json = """
        {"properties":{"timeseries":[
          {"time":"2026-12-03T23:00:00Z","data":{"instant":{"details":{"air_temperature":10.0}},
            "next_1_hours":{"summary":{"symbol_code":"lightrainshowers_day"},"details":{"precipitation_amount":0.6}}}},
          {"time":"2026-12-04T00:00:00Z","data":{"instant":{"details":{"air_temperature":9.0}},
            "next_1_hours":{"summary":{"symbol_code":"clearsky_night"},"details":{"precipitation_amount":0.0}}}},
          {"time":"2026-12-04T06:00:00Z","data":{"instant":{"details":{"air_temperature":5.0}},
            "next_6_hours":{"summary":{"symbol_code":"cloudy"},"details":{"precipitation_amount":0.0}}}}
        ]}}
        """
        let f = try! MetNorway.decode(Data(json.utf8), fahrenheit: true, timeZone: la)
        expect(f.current.temperature == 50)              // 10 °C
        expect(f.current.code == 80)                     // rain showers
        expect(f.hours[1].isDay == false)
        expect(f.hours[0].precipitationLikely)
        expect(f.hours[2].code == 3)                     // falls back to next_6_hours
        expect(f.days.count == 1)                        // Dec 3 local (3 pm, 4 pm, 10 pm)
        expect(f.days.first?.low == 41)
    }
}

enum UnitTests {
    static func formatsByteRates() {
        expect(Units.byteRate(bytesPerSecond: 0) == "0 KB/s")
        expect(Units.byteRate(bytesPerSecond: 84_400) == "84 KB/s")
        expect(Units.byteRate(bytesPerSecond: 1_550_000) == "1.6 MB/s")
        expect(Units.byteRate(bytesPerSecond: 39_000_000) == "39 MB/s")
        expect(Units.byteRate(bytesPerSecond: 1_240_000_000) == "1.24 GB/s")
        expect(Units.rate(previous: 1_000, current: 3_000, seconds: 2) == 1_000)
        expect(Units.rate(previous: 5_000, current: 10, seconds: 2) == 0)   // counter reset
        expect(!Units.isMeaningfulChange(from: 10_000, to: 40_000))          // idle noise, below floor
        expect(!Units.isMeaningfulChange(from: 5_000_000, to: 5_600_000))    // 12% wobble
        expect(Units.isMeaningfulChange(from: 5_000_000, to: 9_000_000))     // real jump
        expect(Units.isMeaningfulChange(from: 2_000_000, to: 5_000))         // transfer finished
    }
}

enum AgentTests {
    static func summarizesRexSweeps() {
        let json = """
        {"agents":[
          {"session_id":"s1","session":"mesa-dos","block_id":"b1","title":"Claude Code",
           "records":[{"state":"done","app":"claude-code","effective_app":"claude-code","updated_at":"2026-12-03T15:50:28.070201360-08:00"}]},
          {"session_id":"s2","session":"slab","block_id":"b2",
           "records":[{"state":"blocked","kind":"permission","app":"claude-code","msg":"UnVuIGxzPw==","updated_at":"2026-12-03T15:58:00-08:00"}]},
          {"session_id":"s3","session":"wolfe","block_id":"b3",
           "records":[{"state":"idle","app":"claude-code"}]},
          {"session_id":"s4","session":"old","block_id":"b4",
           "records":[{"state":"done","app":"claude-code","updated_at":"2026-12-03T09:00:00-08:00"}]},
          {"session_id":"s5","session":"fontain","block_id":"b5",
           "records":[{"state":"working","app":"codex","progress":40,"updated_at":"2026-12-03T15:55:00-08:00"}]}
        ],"sessions":[{"session_id":"s1","label":"mesa-dos","cwd":"file://poirot/home/faiz/src/caldera/mesa"}]}
        """
        let sweep = try! JSONDecoder().decode(RexSweep.self, from: Data(json.utf8))
        expect(sweep.sessions.first?.directory == "/home/faiz/src/caldera/mesa")

        let summary = AgentBoard.summarize([("poirot", sweep)], now: date("20261203T160000"))
        expect(summary.rows.map(\.session) == ["slab", "fontain", "mesa-dos", "wolfe"])  // blocked, working, done, idle; stale done dropped
        expect(summary.idleCount == 1)
        expect(summary.rows[0].stateLabel == "needs permission")
        expect(summary.rows[0].message == "Run ls?")                             // base64 msg decoded
        expect(summary.rows[1].stateLabel == "working 40%")
        expect(summary.rows[1].appName == "Codex")

        let empty = try! JSONDecoder().decode(RexSweep.self, from: Data(#"{"agents":{},"sessions":{}}"#.utf8))
        expect(empty.agents.isEmpty)                                               // Lua's empty-table quirk
    }
}

enum FormattingTests {
    static func formatsDurationsAgesAndDegrees() {
        expect(TimeText.compactDuration(25 * 60) == "25m")
        expect(TimeText.compactDuration(60 * 60) == "1h")
        expect(TimeText.compactDuration(95 * 60) == "1h 35m")
        expect(TimeText.compactDuration(-60) == "0m")
        let now = date("20261204T120000")
        expect(TimeText.age(since: now.addingTimeInterval(-30), now: now) == "now")
        expect(TimeText.age(since: now.addingTimeInterval(-12 * 60), now: now) == "12m")
        expect(TimeText.age(since: now.addingTimeInterval(-3 * 3600 - 59), now: now) == "3h")
        expect(TimeText.age(since: now.addingTimeInterval(-50 * 3600), now: now) == "2d")
        expect(TimeText.age(since: now.addingTimeInterval(60), now: now) == "now")  // clock skew
        expect(Units.degrees(71.6) == "72°")
        expect(Units.degrees(-0.4) == "0°")
        expect(WeatherCondition.isSnow(77) && !WeatherCondition.isSnow(63))
    }
}

enum AgendaTests {
    static func groupsEventsIntoDays() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = la
        let now = date("20261204T103000")
        func event(_ uid: String, _ start: String, _ end: String, allDay: Bool = false) -> CalendarEvent {
            CalendarEvent(uid: uid, title: uid, start: date(start), end: date(end), isAllDay: allDay)
        }
        let events = [
            event("ended", "20261204T090000", "20261204T100000"),
            event("live", "20261204T100000", "20261204T110000"),
            event("soon", "20261204T103500", "20261204T110000"),
            event("later", "20261204T150000", "20261204T160000"),
            event("trip", "20261204T000000", "20261206T000000", allDay: true),
            event("tomorrow", "20261205T093000", "20261205T100000"),
            event("too-far", "20261208T093000", "20261208T100000"),
        ]
        let model = AgendaModel(events: events, now: now, daysAhead: 2, calendar: cal)
        expect(model.days.count == 3)
        expect(model.days.map(\.label).prefix(2) == ["Today", "Tomorrow"])
        // Today drops what's over but keeps the meeting in progress.
        expect(model.days[0].timed.map(\.uid) == ["live", "soon", "later"])
        expect(model.days[0].allDay.map(\.uid) == ["trip"])
        expect(model.days[1].timed.map(\.uid) == ["tomorrow"])
        expect(model.days[1].allDay.map(\.uid) == ["trip"])        // multi-day spans both
        expect(model.days[2].isEmpty)
        // Accent only for live or within 10 minutes.
        let byID = Dictionary(uniqueKeysWithValues: events.map { ($0.uid, $0) })
        expect(byID["live"]!.needsAttention(at: now) && byID["live"]!.isLive(at: now))
        expect(byID["soon"]!.needsAttention(at: now) && !byID["soon"]!.isLive(at: now))
        expect(!byID["later"]!.needsAttention(at: now))
        expect(!byID["ended"]!.needsAttention(at: now))
    }
}

enum TodoTests {
    static func parsesNewestListAndBuildsRequests() {
        func todo(_ id: String, _ text: String, _ checked: Bool) -> String {
            #"{"id":"\#(id)","type":"to_do","to_do":{"rich_text":[{"plain_text":"\#(text)"}],"checked":\#(checked)}}"#
        }
        func para(_ id: String, _ text: String) -> String {
            #"{"id":"\#(id)","type":"paragraph","paragraph":{"rich_text":[\#(text.isEmpty ? "" : #"{"plain_text":"\#(text)"}"#)]}}"#
        }
        let blocks = [para("h1", "12/2+"), todo("a", "Laundry", true), para("blank", ""), todo("b", "Mount SB painting", false),
                      para("h2", "11/19"), todo("c", "Breakfast", true)]
        let json = #"{"results":[\#(blocks.joined(separator: ","))]}"#
        let list = try! NotionTodos.currentList(fromBlocksJSON: Data(json.utf8))!
        expect(list.title == "12/2+")
        expect(list.items.map(\.text) == ["Laundry", "Mount SB painting"])   // stops at the older list
        expect(list.remaining == 1)
        expect(list.insertAfterBlockID == "b")                               // new items join this list
        expect(list.headerBlockType == "paragraph")
        expect(NotionTodos.textBody("12/2–12/9", blockType: "paragraph") == #"{"paragraph":{"rich_text":[{"text":{"content":"12/2–12/9"},"type":"text"}]}}"#)

        let empty = try! NotionTodos.currentList(fromBlocksJSON: Data(#"{"results":[\#(para("h", "12/5"))]}"#.utf8))!
        expect(empty.items.isEmpty && empty.insertAfterBlockID == "h")

        let body = NotionTodos.appendBody(text: "Buy \"milk\"", afterBlockID: "b")
        expect(body.contains(#""after_block":{"id":"b"}"#) && body.contains(#"Buy \"milk\""#))
        expect(NotionTodos.checkedBody(true) == #"{"to_do":{"checked":true}}"#)
        expect(NotionTodos.newListBody(title: "12/3").contains(#""position":{"type":"start"}"#))
        expect(NotionTodos.defaultListTitle(for: date("20261203T090000"), calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = la; return c }()) == "12/3")
        let pending = TodoItem.pending(text: "Call mom")
        expect(pending.isPending && !pending.checked && pending.text == "Call mom")
        expect(!TodoItem(id: "abc", text: "x", checked: false).isPending)
    }
}

// MARK: - Minimal harness (Swift Testing needs full Xcode; this runs with just the CLT)

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var currentTest = ""

func expect(_ condition: @autoclosure () -> Bool, file: StaticString = #fileID, line: UInt = #line) {
    if !condition() {
        failures += 1
        print("  ✘ \(currentTest) — expectation failed at \(file):\(line)")
    }
}

let tests: [(String, () -> Void)] = [
    ("TodoTests.parsesNewestListAndBuildsRequests", TodoTests.parsesNewestListAndBuildsRequests),
    ("AgentTests.summarizesRexSweeps", AgentTests.summarizesRexSweeps),
    ("UnitTests.formatsByteRates", UnitTests.formatsByteRates),
    ("FormattingTests.formatsDurationsAgesAndDegrees", FormattingTests.formatsDurationsAgesAndDegrees),
    ("AgendaTests.groupsEventsIntoDays", AgendaTests.groupsEventsIntoDays),
    ("WeatherTests.decodesOpenMeteoAndSelectsHours", WeatherTests.decodesOpenMeteoAndSelectsHours),
    ("WeatherTests.decodesMetNorway", WeatherTests.decodesMetNorway),
    ("WeatherTests.computesSunriseSunset", WeatherTests.computesSunriseSunset),
    ("ParserTests.unfoldsLinesAndParsesParams", ParserTests.unfoldsLinesAndParsesParams),
    ("ParserTests.unescapesText", ParserTests.unescapesText),
    ("ParserTests.parsesDurations", ParserTests.parsesDurations),
    ("ParserTests.resolvesWindowsTimeZones", ParserTests.resolvesWindowsTimeZones),
    ("RecurrenceTests.weeklyByDayWithExdateAndOverride", RecurrenceTests.weeklyByDayWithExdateAndOverride),
    ("RecurrenceTests.keepsWallClockAcrossDST", RecurrenceTests.keepsWallClockAcrossDST),
    ("RecurrenceTests.monthlyNthWeekdayAndLastFriday", RecurrenceTests.monthlyNthWeekdayAndLastFriday),
    ("RecurrenceTests.honoursUntilAndCount", RecurrenceTests.honoursUntilAndCount),
    ("RecurrenceTests.cancelledOverrideRemovesOccurrence", RecurrenceTests.cancelledOverrideRemovesOccurrence),
    ("EventDetailTests.allDayEventsUseLocalMidnight", EventDetailTests.allDayEventsUseLocalMidnight),
    ("EventDetailTests.detectsDeclinedForCalendarOwner", EventDetailTests.detectsDeclinedForCalendarOwner),
    ("EventDetailTests.extractsMeetingLinks", EventDetailTests.extractsMeetingLinks),
]

for (name, run) in tests {
    currentTest = name
    let before = failures
    run()
    if failures == before { print("  ✔ \(name)") }
}
print(failures == 0 ? "\nAll \(tests.count) checks passed." : "\n\(failures) expectation(s) failed.")
exit(failures == 0 ? 0 : 1)
