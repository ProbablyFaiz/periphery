import AppKit
import SwiftUI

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

extension View {
    /// Activates the app while a field is focused and hands activation back when it loses
    /// focus (see `TextEntryActivation`). Pass the field's `@FocusState` value.
    @MainActor
    func activatesAppWhileFocused(_ focused: Bool) -> some View {
        onChange(of: focused) { _, isFocused in
            if isFocused { TextEntryActivation.begin() } else { TextEntryActivation.end() }
        }
    }
}
