import PeripheryCore
import SwiftUI

/// Agent status across Rex hosts, plus a box to launch Claude Code in a session.
struct AgentsPanel: View {
    let rex: RexStore
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if !rex.isCollapsed {
                agents
                LaunchBar(rex: rex)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var agents: some View {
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
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button { rex.isCollapsed.toggle() } label: {
                HStack(spacing: 7) {
                    SectionLabel("Agents")
                    Image(systemName: rex.isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 12)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(rex.isCollapsed ? "Expand agents" : "Collapse agents")
            Spacer()
            if !rex.isCollapsed {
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
                    .foregroundStyle(Theme.primary)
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
                    Text(TimeText.age(since: since, now: now))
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
}

/// Host · session picker plus an instruction field. Return launches Claude Code there.
struct LaunchBar: View {
    let rex: RexStore
    private let draft = State(initialValue: "")
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(rex.hosts) { host in
                    Section(host.name) {
                        ForEach(rex.sessions[host.id] ?? [], id: \.session_id) { session in
                            Button {
                                rex.chooseLaunchTarget(host: host, session: session)
                            } label: {
                                Text(session.label)
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(rex.launchTarget.map { "\($0.host.name) · \($0.session.label)" } ?? "No sessions")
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
                .activatesAppWhileFocused(focused)

            // Always in the layout (just hidden when empty) so typing doesn't change the row height.
            Button(action: submit) {
                Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
            }
            .buttonStyle(.glass(.regular.tint(Theme.accent.opacity(0.35)).interactive()))
            .controlSize(.small)
            .opacity(draft.wrappedValue.isEmpty ? 0 : 1)
            .disabled(draft.wrappedValue.isEmpty)
        }
        // Collapsing the section removes the field without a focus change, so hand activation back here.
        .onDisappear { if focused { TextEntryActivation.end() } }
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
        guard !text.isEmpty, let target = rex.launchTarget else { return }
        draft.wrappedValue = ""
        release()
        Task { await rex.launch(instruction: text, at: target) }
    }

    /// Hand the keyboard back to whatever app you were using.
    private func release() {
        focused = false
        TextEntryActivation.end()
    }
}
