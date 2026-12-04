import Foundation
import PeripheryCore

/// What the widget shows at a given moment, derived purely from events + now.
struct AgendaModel {
    struct Day: Identifiable {
        var id: Date { date }
        let date: Date
        let label: String
        let isToday: Bool
        let allDay: [CalendarEvent]
        let timed: [CalendarEvent]
        /// The focus card's event falls on this day (and is omitted from `timed`).
        let containsFocus: Bool
    }

    /// The single event worth your attention: the meeting you're in, or the next one.
    let focus: CalendarEvent?
    /// When you're in a meeting, what comes after it.
    let upNext: CalendarEvent?
    let days: [Day]

    init(events: [CalendarEvent], now: Date, daysAhead: Int, calendar cal: Calendar = .current) {
        let timed = events.filter { !$0.isAllDay && !$0.isDeclined }
        let live = timed
            .filter { $0.start <= now && $0.end > now }
            .sorted { a, b in
                if (a.meeting != nil) != (b.meeting != nil) { return a.meeting != nil }
                return a.start > b.start
            }
            .first
        let next = timed.first { $0.start > now }

        if let live, live.end.timeIntervalSince(now) < 5 * 60, let next, next.start.timeIntervalSince(now) < 10 * 60 {
            // Last few minutes of a meeting with another one about to start: point at the next one.
            focus = next
            upNext = nil
        } else if let live {
            focus = live
            upNext = next.flatMap { $0.start.timeIntervalSince(now) < 3 * 3600 ? $0 : nil }
        } else {
            focus = next
            upNext = nil
        }

        let today = cal.startOfDay(for: now)
        // The focus event used to have its own card and was omitted here; the agenda now lists everything.
        let focusID: String? = nil
        days = (0...daysAhead).compactMap { offset -> Day? in
            guard let dayStart = cal.date(byAdding: .day, value: offset, to: today),
                  let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)
            else { return nil }
            let span = DateInterval(start: dayStart, end: dayEnd)
            let allDay = events.filter { $0.isAllDay && $0.overlaps(span) }
            let onDay = events.filter { e in
                guard !e.isAllDay else { return false }
                if offset == 0 { return e.end > now && e.start < dayEnd }
                return e.start >= dayStart && e.start < dayEnd
            }
            let dayTimed = onDay.filter { $0.id != focusID }
            return Day(date: dayStart, label: Self.label(for: dayStart, offset: offset), isToday: offset == 0,
                       allDay: allDay, timed: dayTimed, containsFocus: dayTimed.count != onDay.count)
        }
    }

    private static func label(for date: Date, offset: Int) -> String {
        switch offset {
        case 0: "Today"
        case 1: "Tomorrow"
        default: date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        }
    }
}

enum TimeText {
    static func span(_ seconds: TimeInterval) -> String {
        let mins = max(0, Int((seconds / 60).rounded(.up)))
        if mins < 60 { return "\(mins) min" }
        let h = mins / 60, m = mins % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    static func compactDuration(_ seconds: TimeInterval) -> String {
        let mins = Int((seconds / 60).rounded())
        if mins < 60 { return "\(mins)m" }
        let h = mins / 60, m = mins % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    @MainActor static let interval: DateIntervalFormatter = {
        let f = DateIntervalFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()
}
