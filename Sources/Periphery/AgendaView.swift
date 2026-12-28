import AppKit
import PeripheryCore
import SwiftUI

// MARK: - Agenda

struct AgendaList: View {
    let model: AgendaModel
    let now: Date
    let showsEmpty: Bool

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 30) {
                ForEach(model.days) { day in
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
            SectionLabel(day.label)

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

            if day.isEmpty && showsEmpty {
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
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(TimeText.time(event.start))
                .font(.system(size: 16.5))
                .monospacedDigit()
                .foregroundStyle(event.needsAttention(at: now) ? Theme.accent.opacity(0.9) : Theme.tertiary)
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
            }
        }
    }
}

// MARK: - Meeting links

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
