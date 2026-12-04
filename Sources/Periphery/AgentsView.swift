import AppKit
import PeripheryCore
import SwiftUI

/// Agent status across Rex hosts, plus a box to launch Claude Code in a session.
struct AgentsPanel: View {
    let rex: RexStore
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if rex.rows.isEmpty {
                Text(rex.idleCount > 0 ? "No agents need you" : "No agents running")
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.tertiary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(rex.rows.prefix(5)) { row in
                        AgentRowView(row: row, now: now, multiHost: rex.hosts.count > 1) {
                            Task { await rex.focus(row) }
                        }
                    }
                }
            }
            LaunchBar(rex: rex)
                .padding(.top, 4)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("AGENTS")
                .font(.system(size: 13.5, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(Theme.tertiary)
            Spacer()
            HStack(spacing: 6) {
                ForEach(rex.hosts) { host in
                    Text(host.name)
                        .strikethrough(rex.offline.contains(host.id), color: Theme.tertiary)
                        .foregroundStyle(rex.offline.contains(host.id) ? Theme.tertiary.opacity(0.6) : Theme.tertiary)
                }
            }
            .font(.system(size: 13))
        }
    }
}

struct AgentRowView: View {
    let row: AgentRow
    let now: Date
    let multiHost: Bool
    let action: () -> Void
    private let hover = State(initialValue: false)

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                glyph
                    .frame(width: 16)
                Text(row.session)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(row.state == .idle ? Theme.tertiary : row.state == .done ? Theme.secondary : Theme.primary)
                    .lineLimit(1)
                if multiHost {
                    Text(row.host)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.tertiary)
                }
                Text(row.message ?? row.appName)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Text(row.stateLabel)
                    .font(.system(size: 14, weight: row.needsAttention ? .semibold : .regular))
                    .foregroundStyle(row.state == .blocked ? Theme.accent : row.state == .error ? Theme.warning : Theme.secondary)
                    .fixedSize()
                if let since = row.since {
                    Text(Self.age(since, now: now))
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 44, alignment: .trailing)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(hover.wrappedValue ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.wrappedValue = $0 }
        .padding(.horizontal, -8)
    }

    @ViewBuilder
    private var glyph: some View {
        switch row.state {
        case .blocked:
            Circle().fill(Theme.accent).frame(width: 8, height: 8)
        case .error:
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.warning)
        case .working:
            // A static ring rather than a spinner: nothing should move in peripheral vision.
            Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1.5).frame(width: 10, height: 10)
        case .done:
            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.tertiary)
        case .idle:
            Circle().fill(Theme.tertiary).frame(width: 5, height: 5)
        }
    }

    static func age(_ date: Date, now: Date) -> String {
        let mins = max(0, Int(now.timeIntervalSince(date) / 60))
        if mins < 1 { return "now" }
        if mins < 60 { return "\(mins)m" }
        if mins < 60 * 24 { return "\(mins / 60)h" }
        return "\(mins / 1440)d"
    }
}

/// Host · session picker plus an instruction field. Return launches Claude Code there.
struct LaunchBar: View {
    let rex: RexStore
    private let draft = State(initialValue: "")
    @FocusState private var focused: Bool

    private var target: (host: RexHost, session: RexSession)? {
        let saved = rex.launchTarget
        let all = rex.hosts.flatMap { h in (rex.sessions[h.id] ?? []).map { (host: h, session: $0) } }
        return all.first { "\($0.host.id)|\($0.session.session_id)" == saved } ?? all.first
    }

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(rex.hosts) { host in
                    Section(host.name) {
                        ForEach(rex.sessions[host.id] ?? [], id: \.session_id) { session in
                            Button {
                                rex.launchTarget = "\(host.id)|\(session.session_id)"
                            } label: {
                                Text(session.label)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(target.map { "\($0.host.name) · \($0.session.label)" } ?? "No sessions")
                        .lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.secondary)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()

            TextField("Ask Claude to…", text: draft.projectedValue)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(Theme.primary)
                .focused($focused)
                .onSubmit(submit)
                .onExitCommand(perform: release)
                .onChange(of: focused) { _, isFocused in
                    if isFocused { TextEntryActivation.begin() } else { TextEntryActivation.end() }
                }

            // Always in the layout (just hidden when empty) so typing doesn't change the row height.
            Button(action: submit) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
            }
            .buttonStyle(.glass(.regular.tint(Theme.accent.opacity(0.35)).interactive()))
            .controlSize(.small)
            .opacity(draft.wrappedValue.isEmpty ? 0 : 1)
            .disabled(draft.wrappedValue.isEmpty)
        }
        .frame(height: 28)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(focused ? 0.07 : 0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.white.opacity(focused ? 0.16 : 0.07), lineWidth: 1))
        .overlay(alignment: .bottomLeading) {
            if let error = rex.lastLaunchError {
                Text(error).font(.system(size: 12)).foregroundStyle(Theme.warning).offset(y: 18).lineLimit(1)
            }
        }
    }

    private func submit() {
        let text = draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let target else { return }
        draft.wrappedValue = ""
        release()
        Task { await rex.launch(instruction: text, host: target.host, session: target.session) }
    }

    /// Hand the keyboard back to whatever app you were using.
    private func release() {
        focused = false
        TextEntryActivation.end()
    }
}

/// The panel normally never activates the app, so it can't steal focus. That also hides its
/// text fields from dictation tools like Wispr Flow, which type into the focused field of the
/// *frontmost* app (found via Accessibility). While a text field is being edited, make Periphery
/// frontmost, then hand activation back to the app you came from.
@MainActor
enum TextEntryActivation {
    private static var previousApp: NSRunningApplication?

    static func begin() {
        // Only for a real click into a field. SwiftUI can focus a field on its own (e.g. when
        // the panel first appears), and that must never pull activation away from your work.
        guard let event = NSApp.currentEvent,
              [.leftMouseDown, .leftMouseUp, .keyDown].contains(event.type) else { return }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        NSApp.activate()
    }

    static func end() {
        guard NSApp.isActive else { return }
        if let previousApp, !previousApp.isTerminated {
            previousApp.activate()
        } else {
            NSApp.deactivate()
        }
        previousApp = nil
    }
}
