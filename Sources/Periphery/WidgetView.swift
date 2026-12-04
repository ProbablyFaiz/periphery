import AppKit
import PeripheryCore
import SwiftUI

enum Theme {
    /// The only color in the UI, reserved for "this needs you now": live or imminent meetings.
    static let accent = Color(red: 0.46, green: 0.87, blue: 0.78)
    static let warning = Color(red: 1.0, green: 0.74, blue: 0.40)
    static let primary = Color.white.opacity(0.92)
    static let secondary = Color.white.opacity(0.55)
    static let tertiary = Color.white.opacity(0.33)
    static let hairline = Color.white.opacity(0.07)
}

struct WidgetView: View {
    let store: CalendarStore
    let weather: WeatherStore
    let stats: SystemStatsStore
    let rex: RexStore
    let notion: NotionStore
    var openConfig: () -> Void = {}
    // `State` as a stored value rather than `@State`: on the CLT-only toolchain `@State` is a
    // macro whose plugin ships with Xcode. SwiftUI discovers this storage the same way.
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        TimelineView(.everyMinute) { context in
            GeometryReader { geo in
                content(now: context.date, size: geo.size)
            }
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(WindowDragArea())
        // Darken the glass body so it reads as OLED black on any wallpaper; the glass still
        // supplies the specular rim and a faint refraction of what's behind.
        .background(
            LinearGradient(
                colors: [.black.opacity(0.62), .black.opacity(0.80)],
                startPoint: .top, endPoint: .bottom
            )
        )
        // The panel never becomes key (so it never steals focus); keep controls looking active anyway.
        .environment(\.controlActiveState, .key)
        .overlayPreferenceValue(BatteryDialAnchor.self) { anchor in
            GeometryReader { proxy in
                if stats.showingBatteryDetails, let anchor, let battery = stats.battery {
                    let dial = proxy[anchor]
                    ZStack(alignment: .topLeading) {
                        // Click anywhere outside the card (including the dial) to close it.
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { stats.showingBatteryDetails = false }
                        BatteryDetailCard(battery: battery) { stats.showingBatteryDetails = false }
                            .offset(x: dial.minX - 40, y: dial.maxY + 12)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) { cornerControls.padding(20) }
        .onHover { h in withAnimation(.easeOut(duration: 0.25)) { hoverState.wrappedValue = h } }
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func content(now: Date, size: CGSize) -> some View {
        let model = AgendaModel(events: store.events, now: now, daysAhead: store.daysAhead)
        if size.width >= 860 {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .center) {
                        ClockHeader(now: now)
                        Spacer(minLength: 20)
                        SystemStatsView(stats: stats)
                    }
                    noticeSection
                    if weather.isEnabled {
                        WeatherSection(weather: weather, now: now)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if notion.isEnabled && notion.isAvailable {
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                        TodoSection(notion: notion)
                            .frame(maxHeight: .infinity, alignment: .top)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .frame(width: (size.width * 0.47).rounded(), alignment: .leading)

                Rectangle().fill(Theme.hairline).frame(width: 1).padding(.horizontal, 34)

                VStack(alignment: .leading, spacing: 20) {
                    AgendaList(model: model, now: now, showsEmpty: store.isConfigured)
                    if rex.isEnabled && rex.isAvailable {
                        Rectangle().fill(Theme.hairline).frame(height: 1)
                        AgentsPanel(rex: rex, now: now)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center) {
                    ClockHeader(now: now)
                    Spacer(minLength: 20)
                    SystemStatsView(stats: stats)
                }
                noticeSection
                if weather.isEnabled {
                    WeatherSection(weather: weather, now: now).fixedSize(horizontal: false, vertical: true)
                }
                AgendaList(model: model, now: now, showsEmpty: store.isConfigured)
            }
        }
    }

    /// Only shown when the calendar needs setup; otherwise the agenda carries everything.
    @ViewBuilder
    private var noticeSection: some View {
        if let error = store.configError {
            NoticeCard(title: "Couldn’t read config", detail: error, actionTitle: "Open Config", action: openConfig)
        } else if !store.isConfigured {
            NoticeCard(
                title: "Connect a calendar",
                detail: "In Google Calendar, open Settings → your calendar → Integrate calendar, copy the “Secret address in iCal format”, and paste it into the config file. Changes apply automatically.",
                actionTitle: "Open Config",
                action: openConfig
            )
        }
    }

    private var cornerControls: some View {
        HStack(spacing: 10) {
            if hovering {
                if let sync = store.lastSync {
                    Text("Synced \(sync.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.tertiary)
                }
                Button { Task { await store.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 22, height: 22)
                }
                .help("Refresh")
                Button(action: openConfig) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 22, height: 22)
                }
                .help("Open config")
            }
            if !store.problems.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.warning.opacity(0.75))
                    .help(store.problems.joined(separator: "\n"))
            }
        }
        .buttonStyle(.glass)
        .controlSize(.regular)
    }
}

// MARK: - Clock

struct ClockHeader: View {
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(now, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                .font(.system(size: 76, weight: .thin))
                .monospacedDigit()
                .foregroundStyle(Theme.primary)
            Text(now, format: .dateTime.weekday(.wide).month(.wide).day())
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(Theme.secondary)
                .padding(.leading, 3)
        }
    }
}

/// Shared items for the Join chevron menu and the agenda rows' context menus.
struct MeetingLinkMenuItems: View {
    let link: MeetingLink

    var body: some View {
        Button("Copy Link", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
        }
        Button("Open in Browser", systemImage: "safari") {
            NSWorkspace.shared.open(link.url)
        }
        Divider()
        Text(link.tooltip)
    }
}

extension MeetingLink {
    /// e.g. "Zoom meeting · acme.zoom.us/j/123456789"
    var tooltip: String {
        let host = url.host ?? ""
        let path = url.path.count > 1 ? url.path : ""
        return "\(provider.displayName) meeting · \(host)\(path)"
    }
}

// MARK: - Agenda

struct AgendaList: View {
    let model: AgendaModel
    let now: Date
    let showsEmpty: Bool

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 30) {
                // A day whose only event is already in the focus card would be an empty header.
                ForEach(model.days.filter { !($0.containsFocus && $0.timed.isEmpty && $0.allDay.isEmpty) }) { day in
                    DaySection(day: day, now: now, showsEmpty: showsEmpty)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.never)
        .mask(
            LinearGradient(
                stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        )
    }
}

struct DaySection: View {
    let day: AgendaModel.Day
    let now: Date
    let showsEmpty: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(day.label.uppercased())
                .font(.system(size: 13.5, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(Theme.tertiary)

            if !day.allDay.isEmpty {
                HStack(spacing: 6) {
                    ForEach(day.allDay) { e in
                        Text(e.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                    }
                }
            }

            if day.timed.isEmpty && day.allDay.isEmpty && showsEmpty && !day.containsFocus {
                Text(day.isToday ? "Nothing else today" : "Free")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.tertiary.opacity(0.8))
            }

            ForEach(day.timed) { event in
                EventRow(event: event, now: now)
            }
        }
    }
}

struct EventRow: View {
    let event: CalendarEvent
    let now: Date
    private let joinHover = State(initialValue: false)
    private var hoveringJoin: Bool { joinHover.wrappedValue }

    var body: some View {
        let live = event.start <= now && event.end > now
        let soon = !live && event.start > now && event.start.timeIntervalSince(now) <= 10 * 60
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(TimeText.time(event.start))
                .font(.system(size: 16.5))
                .monospacedDigit()
                .foregroundStyle(live || soon ? Theme.accent.opacity(0.9) : Theme.tertiary)
                .frame(width: 92, alignment: .trailing)

            Text(event.title)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(Color.white.opacity(event.isDeclined ? 0.28 : event.isTentative ? 0.5 : 0.84))
                .strikethrough(event.isDeclined, color: .white.opacity(0.3))
                .lineLimit(1)

            Text(TimeText.compactDuration(event.duration))
                .font(.system(size: 15))
                .foregroundStyle(Theme.tertiary.opacity(0.75))
                .fixedSize()

            Spacer(minLength: 8)

            if let link = event.meeting {
                Button { MeetingOpener.open(link) } label: {
                    HStack(spacing: 7) {
                        // Native tooltips don't show for this never-active panel, so reveal the
                        // meeting type inline on hover instead.
                        if hoveringJoin {
                            Text("Join \(link.provider.displayName)")
                                .font(.system(size: 14, weight: .medium))
                                .transition(.opacity)
                        }
                        Image(systemName: "video.fill")
                            .font(.system(size: 15))
                    }
                    .foregroundStyle(Color.white.opacity(hoveringJoin ? 0.9 : 0.35))
                    .padding(5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { h in withAnimation(.easeOut(duration: 0.15)) { joinHover.wrappedValue = h } }

                Menu {
                    MeetingLinkMenuItems(link: link)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .foregroundStyle(Color.white.opacity(0.3))
                .fixedSize()
                .padding(.leading, -8)
                .help("More options")
            }
        }
    }
}

// MARK: - Notices

struct NoticeCard: View {
    let title: String
    let detail: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Theme.primary)
            Text(detail)
                .font(.system(size: 14))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(actionTitle, action: action)
                .buttonStyle(.glass)
                .controlSize(.large)
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.035)))
    }
}

// MARK: - Opening meetings

@MainActor
enum MeetingOpener {
    static func open(_ link: MeetingLink) {
        if let native = link.zoomNativeURL, NSWorkspace.shared.urlForApplication(toOpen: native) != nil {
            NSWorkspace.shared.open(native)
        } else {
            NSWorkspace.shared.open(link.url)
        }
    }
}
