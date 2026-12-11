import AppKit
import XCTest
@testable import Shengjian

final class LyricsInteractionTests: XCTestCase {
    @MainActor
    func testNativeUserScrollingPausesFollowButProgrammaticMovementDoesNot() async throws {
        _ = NSApplication.shared
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 310, height: 400))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 310, height: 2000))
        let probe = LyricUserScrollObserver.Probe(frame: .zero)
        document.addSubview(probe); scroll.documentView = document
        var browsed = 0
        probe.onBrowse = { browsed += 1 }
        probe.attach()
        try await Task.sleep(for: .milliseconds(20))
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 500))
        XCTAssertEqual(browsed, 0, "自动定位不能误判为手动浏览")
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        XCTAssertEqual(browsed, 1)
        probe.disconnect()
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        XCTAssertEqual(browsed, 1, "关闭面板后不再接收滚动通知")
    }
    @MainActor
    func testLyricsDefaultsKeepExplicitFontSize() {
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(Preferences(defaults: defaults).lyricSize, 20)
        defaults.set(26.0, forKey: "lyricSize")
        XCTAssertEqual(Preferences(defaults: defaults).lyricSize, 26)
    }
}
