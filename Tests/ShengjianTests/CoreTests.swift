import XCTest
import AVFoundation
@testable import Shengjian

final class CoreTests: XCTestCase {
    func testLRCMultipleTimestampsAndOffset() {
        let lyrics = Lyrics.parse("[ar:示例]\n[offset:-250]\n[00:02.50][00:12.5]同一句\n[00:01.00]第一句\n[01:00.001]结尾")
        XCTAssertEqual(lyrics.lines.map(\.text), ["第一句", "同一句", "同一句", "结尾"])
        XCTAssertEqual(lyrics.lines.map(\.time), [0.75, 2.25, 12.25, 59.751])
        XCTAssertNil(lyrics.active(at: 0.5))
        XCTAssertEqual(lyrics.active(at: 12.3), 2)
        XCTAssertEqual(Lyrics.parse("纯文本歌词").plain, "纯文本歌词")
    }
    func testFLACCommentsRejectTruncatedAndOversizedLengths() {
        XCTAssertTrue(FLACMetadata.comments(Data([255, 255, 255, 255])).isEmpty)
        XCTAssertTrue(FLACMetadata.comments(Data(repeating: 0, count: 5)).isEmpty)
        func length(_ value: Int) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
        let tag = Data("TITLE=中文标题".utf8)
        let data = length(0) + length(1) + length(tag.count) + tag
        XCTAssertEqual(FLACMetadata.comments(data)["TITLE"], "中文标题")
    }
    func testFolderBoundaries() {
        let root = URL(fileURLWithPath: "/Music/Rock")
        XCTAssertTrue(URL(fileURLWithPath: "/Music/Rock/Album/song.mp3").isInside(root))
        XCTAssertFalse(URL(fileURLWithPath: "/Music/Rocket/song.mp3").isInside(root))
        XCTAssertFalse(URL(fileURLWithPath: "/Music/Rock/../Other/song.mp3").isInside(root))
    }
    func testTransitionBounds() {
        XCTAssertEqual(TransitionPlan.overlap(mode: .gapless, seconds: 4, remaining: 100, nextDuration: 100), 0)
        XCTAssertEqual(TransitionPlan.overlap(mode: .crossfade, seconds: 12, remaining: 4, nextDuration: 1), 0.5)
        XCTAssertEqual(TransitionPlan.overlap(mode: .crossfade, seconds: 4, remaining: 100, nextDuration: 100), 4)
    }
    func testLegacyTrackLoadsWithoutMetadataRevision() throws {
        let track = Track(url: URL(fileURLWithPath: "/Music/sample.flac"), title: "旧记录", artist: "歌手", album: "专辑", duration: 100, modified: Date())
        let encoded = try JSONEncoder().encode(track)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "metadataRevision")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let restored = try JSONDecoder().decode(Track.self, from: legacy)
        XCTAssertEqual(restored.title, track.title)
        XCTAssertNil(restored.metadataRevision)
    }
    func testStoreRoundTripPreservesUnicodeAndQueueDuplicates() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("test.sqlite")
        let track = Track(url: URL(fileURLWithPath: "/示例/夜曲.flac"), title: "夜曲", artist: "歌手", album: "专辑", duration: 120, modified: Date(timeIntervalSince1970: 100))
        var state = LibraryState()
        state.tracks = [track]; state.favorites = [track.id]; state.playlists = [Playlist(name: "通勤", trackIDs: [track.id])]
        state.queue = [track.id, track.id]; state.queueIndex = 1; state.position = 42.5
        do { let store = try LibraryStore(url: url); try store.save(state) }
        let restored = try LibraryStore(url: url).load()
        XCTAssertEqual(restored.tracks, [track]); XCTAssertEqual(restored.queue, state.queue)
        XCTAssertEqual(restored.queueIndex, 1); XCTAssertEqual(restored.position, 42.5)
        XCTAssertEqual(restored.playlists.first?.name, "通勤"); XCTAssertEqual(restored.favorites, [track.id])
    }
    @MainActor
    func testShortcutConflictAndReset() {
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        XCTAssertNotNil(preferences.set(preferences.binding(.next), for: .previous))
        XCTAssertNotNil(preferences.set(KeyBinding(key: "q"), for: .next))
        XCTAssertNil(preferences.set(KeyBinding(key: "p", option: true), for: .playPause))
        XCTAssertEqual(Preferences(defaults: defaults).binding(.playPause).key, "p")
        preferences.bindings = [:]
        XCTAssertEqual(preferences.binding(.playPause).key, " ")
    }
    func testScannerDeduplicatesOverlappingFoldersAndRetainsOfflineTracks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let album = root.appendingPathComponent("Album")
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        let url = album.appendingPathComponent("测试.wav")
        try makeTone(at: url, seconds: 0.2, amplitude: 0.1)
        let folders = [MusicFolder(url: root, bookmark: Data()), MusicFolder(url: album, bookmark: Data())]
        let scanner = LibraryScanner()
        let first = await scanner.scan(folders: folders, existing: []) { _ in }
        XCTAssertEqual(first.tracks.count, 1); XCTAssertTrue(first.errors.isEmpty)
        let second = await scanner.scan(folders: folders, existing: first.tracks) { _ in }
        XCTAssertEqual(second.tracks, first.tracks)
        try FileManager.default.removeItem(at: album)
        let offline = await scanner.scan(folders: [folders[1]], existing: first.tracks) { _ in }
        XCTAssertEqual(offline.tracks.count, 1); XCTAssertEqual(offline.tracks.first?.available, false)
    }
}

func makeTone(at url: URL, seconds: Double, amplitude: Float, rate: Double = 48000) throws {
    let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    let count = AVAudioFrameCount(seconds * rate)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
    buffer.frameLength = count
    for channel in 0..<2 { for frame in 0..<Int(count) { buffer.floatChannelData![channel][frame] = amplitude * Float(sin(2 * Double.pi * 440 * Double(frame) / rate)) } }
    try file.write(from: buffer)
}
