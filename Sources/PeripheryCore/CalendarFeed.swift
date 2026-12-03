import Foundation

public struct CalendarEvent: Identifiable, Sendable, Hashable {
    public enum Response: Sendable, Hashable { case accepted, tentative, needsAction, declined, unknown }

    public let id: String
    public let uid: String
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let location: String?
    public let notes: String?
    public let meeting: MeetingLink?
    public let calendarName: String
    public let response: Response

    public var isDeclined: Bool { response == .declined }
    public var isTentative: Bool { response == .tentative || response == .needsAction }
    public var duration: TimeInterval { end.timeIntervalSince(start) }

    public init(
        uid: String, title: String, start: Date, end: Date, isAllDay: Bool,
        location: String? = nil, notes: String? = nil, meeting: MeetingLink? = nil,
        calendarName: String = "", response: Response = .unknown
    ) {
        self.id = "\(uid)|\(Int(start.timeIntervalSince1970))"
        self.uid = uid
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.meeting = meeting
        self.calendarName = calendarName
        self.response = response
    }

    public func overlaps(_ window: DateInterval) -> Bool {
        start < window.end && max(end, start.addingTimeInterval(1)) > window.start
    }
}

/// Turns an .ics feed into concrete event occurrences within a window.
public enum CalendarFeed {
    public static func events(
        fromICS text: String,
        calendarName fallbackName: String,
        selfEmails: Set<String> = [],
        window: DateInterval,
        timeZone: TimeZone = .current
    ) -> [CalendarEvent] {
        var out: [CalendarEvent] = []
        for cal in ICSParser.parse(text) where cal.name == "VCALENDAR" {
            let feedName = cal.first("X-WR-CALNAME").map { ICSParser.unescapeText($0.value) }
            var me = Set(selfEmails.map { $0.lowercased() })
            // Google names a user's primary calendar after their email address.
            if let feedName, feedName.contains("@") { me.insert(feedName.lowercased()) }
            let name = fallbackName.isEmpty ? (feedName ?? "Calendar") : fallbackName

            let raws = cal.components(named: "VEVENT").compactMap { RawEvent($0, timeZone: timeZone, me: me) }
            for (_, group) in Dictionary(grouping: raws, by: \.uid) {
                let overrides = group.filter { $0.recurrenceID != nil }
                let overriddenStarts = Set(overrides.compactMap { $0.recurrenceID?.timeIntervalSince1970 })

                for master in group where master.recurrenceID == nil && !master.isCancelled {
                    if let rule = master.rrule {
                        let excluded = Set(master.exdates.map(\.timeIntervalSince1970)).union(overriddenStarts)
                        let starts = rule.occurrences(
                            from: master.start.date, in: master.start.timeZone,
                            overlapping: window, duration: master.duration
                        )
                        for s in starts where !excluded.contains(s.timeIntervalSince1970) {
                            out.append(master.event(startingAt: s, calendarName: name))
                        }
                    } else {
                        let e = master.event(startingAt: master.start.date, calendarName: name)
                        if e.overlaps(window) { out.append(e) }
                    }
                }
                for o in overrides where !o.isCancelled {
                    let e = o.event(startingAt: o.start.date, calendarName: name)
                    if e.overlaps(window) { out.append(e) }
                }
            }
        }
        return out.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }
}

private struct RawEvent {
    var uid: String
    var summary: String
    var location: String?
    var description: String?
    var start: ICSDateValue
    var duration: TimeInterval
    var rrule: RRule?
    var exdates: [Date]
    var recurrenceID: Date?
    var isCancelled: Bool
    var response: CalendarEvent.Response
    var meeting: MeetingLink?

    init?(_ c: ICSComponent, timeZone: TimeZone, me: Set<String>) {
        guard let dtstart = c.first("DTSTART"), let start = ICSDates.parse(dtstart, localTimeZone: timeZone) else { return nil }
        self.start = start
        uid = c.first("UID")?.value ?? UUID().uuidString
        let text = { (name: String) in c.first(name).map { ICSParser.unescapeText($0.value) } }
        summary = text("SUMMARY").flatMap { $0.isEmpty ? nil : $0 } ?? "(No title)"
        location = text("LOCATION").flatMap { $0.isEmpty ? nil : $0 }
        description = text("DESCRIPTION")

        if let dtend = c.first("DTEND"), let end = ICSDates.parse(dtend, localTimeZone: timeZone) {
            duration = max(0, end.date.timeIntervalSince(start.date))
        } else if let d = c.first("DURATION").flatMap({ ICSDates.parseDuration($0.value) }) {
            duration = max(0, d)
        } else {
            duration = start.isDateOnly ? 86_400 : 0
        }

        rrule = c.first("RRULE").flatMap { RRule($0.value, timeZone: start.timeZone) }
        exdates = c.all("EXDATE").flatMap { ICSDates.parseList($0, localTimeZone: timeZone) }.map(\.date)
        recurrenceID = c.first("RECURRENCE-ID").flatMap { ICSDates.parse($0, localTimeZone: timeZone) }?.date
        isCancelled = c.first("STATUS")?.value.uppercased() == "CANCELLED"

        var response: CalendarEvent.Response = c.first("STATUS")?.value.uppercased() == "TENTATIVE" ? .tentative : .unknown
        for attendee in c.all("ATTENDEE") {
            let email = attendee.value.lowercased().replacingOccurrences(of: "mailto:", with: "")
            guard me.contains(email) else { continue }
            switch attendee.params["PARTSTAT"]?.uppercased() {
            case "ACCEPTED": response = .accepted
            case "DECLINED": response = .declined
            case "TENTATIVE": response = .tentative
            case "NEEDS-ACTION": response = .needsAction
            default: break
            }
        }
        self.response = response

        meeting = MeetingLinkDetector.detect(in: [
            c.first("X-GOOGLE-CONFERENCE")?.value,
            c.first("URL")?.value,
            location,
            description,
        ])
    }

    func event(startingAt s: Date, calendarName: String) -> CalendarEvent {
        CalendarEvent(
            uid: uid, title: summary, start: s, end: s.addingTimeInterval(duration),
            isAllDay: start.isDateOnly, location: location, notes: description,
            meeting: meeting, calendarName: calendarName, response: response
        )
    }
}
