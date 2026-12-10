import AppKit
import ImageIO
import SwiftUI
import XCTest
@testable import Shengjian

final class RenderingTests: XCTestCase {
    func testArtworkDecodesOnlyRequestedPixels() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2048, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.6, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2048, height: 1024))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let small = try XCTUnwrap(ArtworkWorker.decode(data as Data, pixelSize: 80))
        XCTAssertEqual(small.image.width, 80); XCTAssertEqual(small.image.height, 40)
        XCTAssertLessThanOrEqual(small.image.bytesPerRow * small.image.height, 20_000)
        let large = try XCTUnwrap(ArtworkWorker.decode(data as Data, pixelSize: 512))
        XCTAssertEqual(large.image.width, 512)
        XCTAssertNil(ArtworkWorker.decode(Data([0, 1, 2]), pixelSize: 80))
    }
    @MainActor
    func testPlaybackAndFavoriteChangesDoNotReloadWholeTable() {
        _ = NSApplication.shared
        let track = Track(url: URL(fileURLWithPath: "/test/song.mp3"), title: "歌曲", artist: "歌手", album: "专辑", duration: 120, modified: Date())
        let entry = MusicEntry(id: track.id, track: track)
        var view = MusicTable(entries: [entry], favorites: [], selection: .constant([]), play: { _ in }, favorite: { _ in }, menu: { _ in NSMenu() })
        let coordinator = MusicTable.Coordinator(view)
        let table = CountedTable(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        table.dataSource = coordinator
        coordinator.table = table
        table.fullReloads = 0
        view.currentID = track.id; coordinator.update(view)
        view.favorites = [track.id]; coordinator.update(view)
        XCTAssertEqual(table.fullReloads, 0)
        view.entries = []; coordinator.update(view)
        XCTAssertEqual(table.fullReloads, 1)
    }
    @MainActor
    func testSettingsWindowKeepsAppSpecificTitleAcrossTabs() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let identity = SettingsWindowIdentity.IdentityView()
        window.contentView = identity
        identity.applyTitle()
        XCTAssertEqual(window.title, "声间设置")
        window.title = "播放"
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        XCTAssertEqual(window.title, "声间设置")
        XCTAssertEqual(window.miniwindowTitle, "声间设置")
        window.close()
    }
    @MainActor
    func testHeaderSortAndColumnWidthsUseNativeControls() throws {
        _ = NSApplication.shared
        var changes: [(String, Bool)] = []
        let view = MusicTable(entries: [], favorites: [], sortField: "名称", selection: .constant([]), play: { _ in }, favorite: { _ in }, menu: { _ in NSMenu() }, sortChanged: { changes.append(($0, $1)) })
        let coordinator = MusicTable.Coordinator(view)
        let scroll = view.makeScrollView(coordinator: coordinator)
        scroll.frame = NSRect(x: 0, y: 0, width: 900, height: 400)
        scroll.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(coordinator.table)
        let title = try XCTUnwrap(table.tableColumns.first { $0.identifier.rawValue == "title" })
        let artist = try XCTUnwrap(table.tableColumns.first { $0.identifier.rawValue == "artist" })
        XCTAssertTrue(table.allowsColumnResizing)
        XCTAssertTrue(title.resizingMask.contains(.userResizingMask))
        XCTAssertTrue(artist.resizingMask.contains(.userResizingMask))
        title.width = 220; artist.width = 180
        scroll.frame.size.width = 650
        scroll.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(title.width, 180)
        XCTAssertEqual(artist.width, 180, accuracy: 1)
        XCTAssertEqual(table.rect(ofColumn: table.numberOfColumns - 1).maxX, scroll.contentSize.width, accuracy: 1)
        title.width = 20
        (scroll as? MusicScrollView)?.fitColumns(preserving: title)
        XCTAssertGreaterThanOrEqual(title.width, 180)
        artist.width = 10000
        (scroll as? MusicScrollView)?.fitColumns(preserving: artist)
        XCTAssertLessThanOrEqual(artist.width, 300)
        XCTAssertEqual(table.rect(ofColumn: table.numberOfColumns - 1).maxX, scroll.contentSize.width, accuracy: 1)
        (scroll as? MusicScrollView)?.resetColumnWidths()
        XCTAssertEqual(artist.width, 132, accuracy: 1)
        scroll.frame.size.width = 1400
        scroll.layoutSubtreeIfNeeded()
        XCTAssertEqual(table.rect(ofColumn: table.numberOfColumns - 1).maxX, scroll.contentSize.width, accuracy: 1)
        coordinator.update(view)
        XCTAssertTrue(changes.isEmpty, "同步表头指示器不应再次触发排序")
        table.sortDescriptors = [NSSortDescriptor(key: "artist", ascending: true)]
        XCTAssertEqual(changes.last?.0, "歌手"); XCTAssertEqual(changes.last?.1, true)
        table.sortDescriptors = [NSSortDescriptor(key: "artist", ascending: false)]
        XCTAssertEqual(changes.last?.0, "歌手"); XCTAssertEqual(changes.last?.1, false)
    }
    @MainActor
    func testPausedAudioEngineIsStopped() {
        let player = AudioPlayer()
        XCTAssertFalse(player.engine.isRunning)
        player.pause()
        XCTAssertFalse(player.engine.isRunning)
    }
}
@MainActor
private final class CountedTable: PlayerTable {
    var fullReloads = 0
    override func reloadData() { fullReloads += 1; super.reloadData() }
}
