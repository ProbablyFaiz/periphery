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
