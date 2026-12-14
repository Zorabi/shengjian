import AppKit
import XCTest
@testable import Shengjian

final class KeyboardFocusTests: XCTestCase {
    @MainActor
    func testLibraryIsTheInitialKeyViewInsteadOfSearch() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = NSView(frame: window.contentView!.bounds)
        let search = NSTextField(frame: NSRect(x: 0, y: 350, width: 200, height: 30))
        content.addSubview(search)
        window.initialFirstResponder = search
        let table = PlayerTable(frame: NSRect(x: 0, y: 0, width: 600, height: 340))
        content.addSubview(table)
        window.contentView = content
        XCTAssertTrue(window.initialFirstResponder === table)
    }
    @MainActor
    func testSpaceAndRepeatsStayPlaybackShortcutsExceptWhileEditing() throws {
        _ = NSApplication.shared
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let table = PlayerTable(frame: window.contentView!.bounds)
        window.contentView!.addSubview(table)
        window.makeFirstResponder(table)
        func event(repeatKey: Bool = false, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: repeatKey, keyCode: 49))
        }
        XCTAssertEqual(AppShortcutRouter.action(for: try event(), preferences: preferences), .playPause)
        XCTAssertEqual(AppShortcutRouter.action(for: try event(repeatKey: true), preferences: preferences), .playPause)
        XCTAssertNil(AppShortcutRouter.action(for: try event(flags: .command), preferences: preferences))
        let editor = NSTextView(frame: table.frame)
        window.contentView!.addSubview(editor)
        window.makeFirstResponder(editor)
        XCTAssertNil(AppShortcutRouter.action(for: try event(), preferences: preferences))
        editor.insertText("hello world", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertEqual(editor.string, "hello world")
        window.makeFirstResponder(table)
        XCTAssertEqual(AppShortcutRouter.action(for: try event(), preferences: preferences), .playPause)
    }
}
