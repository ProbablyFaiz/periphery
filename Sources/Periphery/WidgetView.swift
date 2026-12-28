import AppKit
import PeripheryCore
import SwiftUI

struct WidgetView: View {
    let store: CalendarStore
    let weather: WeatherStore
    let stats: SystemStatsStore
    let rex: RexStore
    let notion: NotionStore
    var refresh: () -> Void = {}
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
        let agenda = AgendaList(
            model: AgendaModel(events: store.events, now: now, daysAhead: store.daysAhead),
            now: now, showsEmpty: store.isConfigured)
        if size.width >= 860 {
            // Left: clock, stats, weather, to-dos. Right: agenda, agents.
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 28) {
                    header(now: now)
                    if notion.isEnabled && notion.isAvailable {
                        Hairline()
                        TodoSection(notion: notion)
                            .frame(maxHeight: .infinity, alignment: .top)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .frame(width: (size.width * 0.47).rounded(), alignment: .leading)

                Hairline(vertical: true).padding(.horizontal, 34)

                VStack(alignment: .leading, spacing: 20) {
                    agenda
                    if rex.isEnabled && rex.isAvailable {
                        Hairline()
                        AgentsPanel(rex: rex, now: now)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 22) {
                header(now: now)
                agenda
            }
        }
    }

    /// Clock and system stats, any setup notice, then weather. Leads both layouts.
    @ViewBuilder
    private func header(now: Date) -> some View {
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
                // Native tooltips never show in this panel, so feed problems appear inline on hover.
                if !store.problems.isEmpty {
                    Text(store.problems.joined(separator: "  ·  "))
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.warning.opacity(0.75))
                        .lineLimit(1)
                        .frame(maxWidth: 520, alignment: .trailing)
                } else if let sync = store.lastSync {
                    Text("Synced \(sync.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.tertiary)
                }
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 22, height: 22)
                }
                Button(action: openConfig) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 22, height: 22)
                }
            }
            if !store.problems.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.warning.opacity(0.75))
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
