import Foundation

/// The agenda list: today (from now on) plus the next `daysAhead` days, derived purely from
/// events + now.
public struct AgendaModel: Sendable {
    public struct Day: Identifiable, Sendable {
        public var id: Date { date }
        public let date: Date
        public let label: String
        public let isToday: Bool
        public let allDay: [CalendarEvent]
        public let timed: [CalendarEvent]

        public var isEmpty: Bool { allDay.isEmpty && timed.isEmpty }
    }

    public let days: [Day]

    public init(events: [CalendarEvent], now: Date, daysAhead: Int, calendar cal: Calendar = .current) {
        let today = cal.startOfDay(for: now)
        days = (0...max(0, daysAhead)).compactMap { offset -> Day? in
            guard let dayStart = cal.date(byAdding: .day, value: offset, to: today),
                  let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)
            else { return nil }
            let span = DateInterval(start: dayStart, end: dayEnd)
            let allDay = events.filter { $0.isAllDay && $0.overlaps(span) }
            let timed = events.filter { e in
                guard !e.isAllDay else { return false }
                // Today keeps whatever hasn't ended yet, including meetings already in progress.
                if offset == 0 { return e.end > now && e.start < dayEnd }
                return e.start >= dayStart && e.start < dayEnd
            }
            return Day(date: dayStart, label: Self.label(for: dayStart, offset: offset), isToday: offset == 0,
                       allDay: allDay, timed: timed)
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

extension CalendarEvent {
    public func isLive(at now: Date) -> Bool { start <= now && end > now }

    /// Starts within `window` from now (but hasn't started yet).
    public func startsSoon(at now: Date, within window: TimeInterval = 10 * 60) -> Bool {
        start > now && start.timeIntervalSince(now) <= window
    }

    /// Live or about to start: the only meetings that get the accent color.
    public func needsAttention(at now: Date) -> Bool { isLive(at: now) || startsSoon(at: now) }
}
