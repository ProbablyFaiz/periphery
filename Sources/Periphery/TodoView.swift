import PeripheryCore
import SwiftUI

/// The newest list from the rolling to-dos page: check off, add, and remove items in place.
struct TodoSection: View {
    let notion: NotionStore
    private let showDone = State(initialValue: false)
    private let confirmingNewList = State(initialValue: false)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if confirmingNewList.wrappedValue {
                NewListConfirmation(notion: notion) { confirmingNewList.wrappedValue = false }
            } else {
                header
            }
            if let list = notion.list {
                let open = list.items.filter { !$0.checked }
                let done = list.items.filter(\.checked)
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 2) {
                        if open.isEmpty {
                            Text("All done")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.tertiary)
                                .padding(.vertical, 4)
                        }
                        ForEach(open) { item in TodoRow(item: item, notion: notion) }
                        if !done.isEmpty {
                            Button {
                                withAnimation(.easeOut(duration: 0.2)) { showDone.wrappedValue.toggle() }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: showDone.wrappedValue ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("\(done.count) done")
                                }
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.tertiary)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if showDone.wrappedValue {
                                ForEach(done) { item in TodoRow(item: item, notion: notion) }
                            }
                        }
                        // Directly under the items, not pinned to the bottom of the section.
                        AddTodoField(notion: notion)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
            } else if let error = notion.error {
                Text(error).font(.system(size: 14)).foregroundStyle(Theme.tertiary)
            } else {
                Text("Loading…").font(.system(size: 14)).foregroundStyle(Theme.tertiary)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            SectionLabel("To-do")
            if let list = notion.list {
                ListTitle(list: list, notion: notion)
            }
            Spacer()
            Button {
                confirmingNewList.wrappedValue = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                    Text("New list")
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.tertiary)
                .padding(.vertical, 3)
                .padding(.horizontal, 8)
                .background(Capsule().fill(Color.white.opacity(0.05)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            if let list = notion.list, !list.items.isEmpty {
                Text("\(list.remaining) left")
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(Theme.tertiary)
            }
            if notion.list != nil, notion.error != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.warning.opacity(0.75))
            }
            Button { notion.openInNotion() } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
                    .padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

struct TodoRow: View {
    let item: TodoItem
    let notion: NotionStore
    private let hover = State(initialValue: false)

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button { notion.toggle(item) } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(item.checked ? Color.white.opacity(0.45) : Color.clear)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color.white.opacity(item.checked ? 0 : 0.4), lineWidth: 1.5)
                    if item.checked {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.black.opacity(0.85))
                    }
                }
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Text(item.text)
                .font(.system(size: 17))
                .foregroundStyle(item.checked ? Theme.tertiary : Color.white.opacity(0.86))
                .strikethrough(item.checked, color: Theme.tertiary)
                .lineLimit(1)
                .opacity(item.isPending ? 0.6 : 1)

            Spacer(minLength: 8)

            Button { notion.remove(item) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
                    .padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hover.wrappedValue ? 1 : 0)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onHover { hover.wrappedValue = $0 }
    }
}

struct AddTodoField: View {
    let notion: NotionStore
    private let draft = State(initialValue: "")
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.tertiary)
                .frame(width: 18)
            TextField("Add a to-do", text: draft.projectedValue)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .foregroundStyle(Theme.primary)
                .focused($focused)
                .onSubmit {
                    notion.add(draft.wrappedValue)
                    draft.wrappedValue = ""
                    // Stay in the field so several items can be added in a row; Esc to leave.
                }
                .onExitCommand {
                    focused = false
                }
                .activatesAppWhileFocused(focused)
        }
        .padding(.vertical, 6)
    }
}

/// Inline "start a new list?" row with an editable name (defaults to today's M/D).
struct NewListConfirmation: View {
    let notion: NotionStore
    let dismiss: () -> Void
    private let name = State(initialValue: NotionTodos.defaultListTitle(for: Date()))
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text("Start new list")
                .font(.system(size: 14))
                .foregroundStyle(Theme.secondary)
            TextField("Name", text: name.projectedValue)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.primary)
                .frame(width: 90)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.07)))
                .focused($focused)
                .onSubmit(confirm)
                .onExitCommand(perform: cancel)
                .activatesAppWhileFocused(focused)
            Spacer()
            Button("Cancel", action: cancel)
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Theme.tertiary)
            Button(action: confirm) {
                Text("Start").font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.glass(.regular.tint(Theme.accent.opacity(0.3)).interactive()))
            .controlSize(.small)
            .disabled(name.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .frame(height: 24)
    }

    private func confirm() {
        notion.startNewList(title: name.wrappedValue)
        focused = false
        dismiss()
    }

    private func cancel() {
        focused = false
        dismiss()
    }
}

/// The current list's name; double-click to rename it (Return saves, Esc cancels).
struct ListTitle: View {
    let list: TodoList
    let notion: NotionStore
    private let editing = State(initialValue: false)
    private let draft = State(initialValue: "")
    /// Set once the field has really had focus. Activation and key-window changes when the field
    /// first appears briefly flip focus, so only a loss of focus *after* that should end editing.
    private let hadFocus = State(initialValue: false)
    @FocusState private var focused: Bool

    var body: some View {
        if editing.wrappedValue {
            TextField("List name", text: draft.projectedValue)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.primary)
                .frame(width: 140)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.08)))
                .focused($focused)
                .onAppear {
                    // Give activation and key-window changes a moment to settle first.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focused = true }
                }
                .onSubmit(commit)
                .onExitCommand(perform: finish)
                .onChange(of: focused) { _, isFocused in
                    if isFocused {
                        hadFocus.wrappedValue = true
                    } else if hadFocus.wrappedValue {
                        finish()  // clicked elsewhere
                    }
                }
        } else {
            Text(list.title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard list.headerBlockID != nil else { return }  // not yet saved
                    draft.wrappedValue = list.title
                    // Activate now, while the double-click is the current event, so dictation
                    // and editing shortcuts reach the field.
                    TextEntryActivation.begin()
                    editing.wrappedValue = true
                }
        }
    }

    private func commit() {
        notion.renameList(to: draft.wrappedValue)
        finish()
    }

    private func finish() {
        guard editing.wrappedValue else { return }
        editing.wrappedValue = false
        hadFocus.wrappedValue = false
        focused = false
        TextEntryActivation.end()
    }
}
