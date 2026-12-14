// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import AppKit

@MainActor
enum AppShortcutRouter {
    static func action(for event: NSEvent, preferences: Preferences) -> PlayerAction? {
        guard let window = event.window, window.attachedSheet == nil,
              !(window.firstResponder is NSTextView), !(window.firstResponder is NSTextField),
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return nil }
        return PlayerAction.allCases.first {
            let binding = preferences.binding($0)
            return binding.modifiers.isEmpty && binding.key == event.charactersIgnoringModifiers
        }
    }
}
