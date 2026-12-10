import XCTest
@testable import Shengjian

final class LibraryScaleTests: XCTestCase {
    func test2100TrackScanAndIncrementalRefresh() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let tone = root.appendingPathComponent("0000.wav")
        try makeTone(at: tone, seconds: 0.05, amplitude: 0.1)
        for i in 1..<2100 { try FileManager.default.linkItem(at: tone, to: root.appendingPathComponent(String(format: "%04d.wav", i))) }
        let scanner = LibraryScanner()
        let folder = MusicFolder(url: root, bookmark: Data())
        let start = Date()
        let first = await scanner.scan(folders: [folder], existing: []) { _ in }
        let initial = Date().timeIntervalSince(start)
        XCTAssertEqual(first.tracks.count, 2100); XCTAssertTrue(first.errors.isEmpty)
        let cachedStart = Date()
        let second = await scanner.scan(folders: [folder], existing: first.tracks) { _ in }
        XCTAssertEqual(first.tracks, second.tracks)
        print("SCAN_BENCHMARK initial=\(initial)s cached=\(Date().timeIntervalSince(cachedStart))s count=2100")
    }
    @MainActor
    func testTableSortingDirectionAndNonHeaderOrders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let a = Track(url: root.appendingPathComponent("a.wav"), title: "A", artist: "Z", album: "B", duration: 120, modified: Date(), added: Date(timeIntervalSince1970: 1))
        let b = Track(url: root.appendingPathComponent("b.wav"), title: "B", artist: "A", album: "A", duration: 30, modified: Date(), added: Date(timeIntervalSince1970: 2))
        var state = LibraryState(); state.tracks = [a, b]
        let playlist = Playlist(name: "原始顺序", trackIDs: [b.id, a.id]); state.playlists = [playlist]
        let url = root.appendingPathComponent("state.sqlite")
        try LibraryStore(url: url).save(state)
        let model = AppModel(preferences: Preferences(defaults: defaults), storageURL: url, systemIntegration: false)
        defer { model.shutdown() }
        for field in ["名称", "歌手", "专辑", "时长"] {
            model.setSort(field, ascending: true)
            let ascending = model.visibleTracks.map(\.id)
            model.setSort(field, ascending: false)
            XCTAssertEqual(model.visibleTracks.map(\.id), Array(ascending.reversed()))
        }
        model.setSort("时长", ascending: true)
        XCTAssertEqual(model.visibleTracks.first?.id, b.id)
        model.setSort("歌手", ascending: false)
        model.toggleRecentSort()
        XCTAssertEqual(model.visibleTracks.first?.id, b.id)
        XCTAssertEqual(model.sortDescription, "最近添加优先")
        model.toggleRecentSort()
        XCTAssertEqual(model.sort, "歌手")
        XCTAssertFalse(model.sortAscending)
        model.toggleRecentSort()
        model.setSort("时长", ascending: true)
        model.toggleRecentSort(); model.toggleRecentSort()
        XCTAssertEqual(model.sort, "时长"); XCTAssertTrue(model.sortAscending)
        model.navigate(playlist.id.uuidString)
        XCTAssertEqual(model.sortDescription, "列表顺序")
        XCTAssertEqual(model.visibleTracks.map(\.id), [b.id, a.id])
        model.toggleRecentSort(); model.toggleRecentSort()
        XCTAssertEqual(model.sort, "列表顺序")
        XCTAssertEqual(model.visibleTracks.map(\.id), [b.id, a.id])
    }
    @MainActor
    func testQueueReorderAndPlaylistPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let tracks = (0..<3).map { Track(url: root.appendingPathComponent("\($0).wav"), title: "歌曲\($0)", artist: "歌手", album: "专辑", duration: 10, modified: Date()) }
        var state = LibraryState(); state.tracks = tracks; state.queue = [tracks[0].id, tracks[1].id, tracks[0].id, tracks[2].id]; state.queueIndex = 2
        let url = root.appendingPathComponent("state.sqlite")
        try LibraryStore(url: url).save(state)
        let model = AppModel(preferences: Preferences(defaults: defaults), storageURL: url, systemIntegration: false)
        defer { model.shutdown() }
        model.moveQueue(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(model.library.queueIndex, 0)
        XCTAssertEqual(model.library.queue, [tracks[0].id, tracks[0].id, tracks[1].id, tracks[2].id])
        model.removeQueue(at: 2)
        XCTAssertEqual(model.library.queue.count, 3); XCTAssertEqual(model.library.queueIndex, 0)
        model.savePlaylist(name: "  夜间  ")
        let playlist = try XCTUnwrap(model.selectedPlaylist)
        XCTAssertEqual(playlist.name, "夜间")
        model.add(tracks[0], to: playlist); model.add(tracks[0], to: playlist); model.add(tracks[1], to: playlist)
        XCTAssertEqual(model.selectedPlaylist?.trackIDs.count, 2)
        model.movePlaylist(from: IndexSet(integer: 1), to: 0)
        XCTAssertEqual(model.selectedPlaylist?.trackIDs, [tracks[1].id, tracks[0].id])
        for order in PlaybackOrder.allCases {
            model.setPlaybackOrder(order)
            XCTAssertEqual(model.playbackOrder, order)
            XCTAssertFalse(model.preferences.shuffle && model.repeatMode != .off)
        }
        model.setPlaybackOrder(.sequential)
        model.preferences.shuffle = true
        model.library.queue = tracks.map(\.id); model.library.queueIndex = 0
        var visited = Set([0])
        while let next = model.nextIndex(automatic: true) {
            XCTAssertFalse(visited.contains(next)); visited.insert(next); model.library.queueIndex = next
            if visited.count > 3 { XCTFail("随机播放不应无限重复"); break }
        }
        XCTAssertEqual(visited.count, 3)
        model.preferences.repeatRaw = RepeatMode.all.rawValue
        XCTAssertNotNil(model.nextIndex(automatic: true))
        model.favorite(tracks[0]); model.persist()
        let saved = try LibraryStore(url: url).load()
        XCTAssertTrue(saved.favorites.contains(tracks[0].id)); XCTAssertEqual(saved.playlists.first?.trackIDs, [tracks[1].id, tracks[0].id])
    }
}
