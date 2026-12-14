import XCTest
@testable import Shengjian

final class ArtistGroupingTests: XCTestCase {
    func testChineseAmpersandCreditsFromReportedLibraryJoinSoloArtist() {
        let collaborators = ["黄品源", "吕俊哲", "任贤齐", "声音乐团", "王力宏"]
        let root = URL(fileURLWithPath: "/test")
        let solo = Track(url: root.appendingPathComponent("solo.mp3"), title: "独唱", artist: "莫文蔚", album: "专辑", duration: 100, modified: Date())
        var tracks = [solo]
        for (index, collaborator) in collaborators.enumerated() {
            let credit = "莫文蔚&" + collaborator
            XCTAssertEqual(ArtistNames.names(in: [credit]), ["莫文蔚", collaborator])
            var track = Track(url: root.appendingPathComponent("duet-\(index).mp3"), title: "合唱", artist: credit, album: "专辑", duration: 100, modified: Date())
            // Rescanned libraries may have the same combined string in a structured tag.
            track.artistCredits = [credit]
            tracks.append(track)
        }
        let groups = ArtistNames.collections(for: tracks)
        XCTAssertEqual(groups.count, 6)
        XCTAssertEqual(groups.first { $0.name == "莫文蔚" }?.tracks.count, 6)
        XCTAssertFalse(groups.contains { $0.name.contains("&") })
        for collaborator in collaborators {
            XCTAssertEqual(groups.first { $0.name == collaborator }?.tracks.count, 1)
        }
        XCTAssertEqual(tracks[1].artist, "莫文蔚&黄品源")
        XCTAssertEqual(ArtistNames.names(in: [" 莫文蔚 ＆ 任贤齐 ", "莫文蔚&莫文蔚&黄品源"]), ["莫文蔚", "任贤齐", "黄品源"])
    }
    func testConservativeSplittingAndDeduplication() {
        XCTAssertEqual(ArtistNames.names(in: ["周杰伦 / 费玉清", "周杰伦、周杰伦", " 林俊杰；孙燕姿 "]), ["周杰伦", "费玉清", "林俊杰", "孙燕姿"])
        XCTAssertEqual(ArtistNames.names(in: ["周杰伦/费玉清"]), ["周杰伦", "费玉清"])
        XCTAssertEqual(ArtistNames.names(in: ["A feat. B", "C FT. D", "E featuring F"]), ["A", "B", "C", "D", "E", "F"])
        XCTAssertEqual(ArtistNames.names(in: ["Simon & Garfunkel", "Earth, Wind & Fire", "AC/DC"]), ["Simon & Garfunkel", "Earth, Wind & Fire", "AC/DC"])
        XCTAssertEqual(ArtistNames.names(in: ["A", "a", " A "]), ["A"])
    }
    func testLegacyTracksAndStructuredCreditsPreserveIdentityAndDisplay() throws {
        var track = Track(url: URL(fileURLWithPath: "/test/duet.mp3"), title: "合唱", artist: "原始显示名称", album: "专辑", duration: 100, modified: Date())
        track.artistCredits = ["周杰伦", "费玉清"]
        XCTAssertEqual(track.artists, ["周杰伦", "费玉清"])
        let restored = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(track))
        XCTAssertEqual(restored, track)
        XCTAssertEqual(restored.artist, "原始显示名称")
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(track)) as? [String: Any])
        legacy.removeValue(forKey: "artistCredits")
        legacy["artist"] = "周杰伦、费玉清"
        let old = try JSONDecoder().decode(Track.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertEqual(old.artists, ["周杰伦", "费玉清"])
        XCTAssertEqual(old.id, track.id)
    }
    func testRepeatedFLACArtistTagsStaySeparate() throws {
        func length(_ value: Int) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
        let entries = ["ARTIST=Simon & Garfunkel", "ARTIST=费玉清"]
        var comments = length(0) + length(entries.count)
        for text in entries { let bytes = Data(text.utf8); comments += length(bytes.count) + bytes }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".flac")
        defer { try? FileManager.default.removeItem(at: path) }
        let size = comments.count
        try (Data("fLaC".utf8) + Data([0x84, UInt8(size >> 16), UInt8(truncatingIfNeeded: size >> 8), UInt8(truncatingIfNeeded: size)]) + comments).write(to: path)
        let tags = FLACMetadata.read(path)
        XCTAssertEqual(tags.artists, ["Simon & Garfunkel", "费玉清"])
        XCTAssertEqual(tags.fields["ARTIST"], "Simon & Garfunkel、费玉清")
    }
    @MainActor
    func testDuetAppearsInBothArtistPagesWithoutDuplicatingLibraryOrQueue() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let duet = Track(url: root.appendingPathComponent("duet.mp3"), title: "合唱", artist: "周杰伦&费玉清", album: "A", duration: 100, modified: Date())
        let solo = Track(url: root.appendingPathComponent("solo.mp3"), title: "独唱", artist: "周杰伦", album: "B", duration: 100, modified: Date())
        var state = LibraryState(); state.tracks = [duet, solo]; state.queue = [duet.id, solo.id]; state.favorites = [duet.id]
        let db = root.appendingPathComponent("test.sqlite")
        try LibraryStore(url: db).save(state)
        let model = AppModel(preferences: Preferences(defaults: defaults), storageURL: db, systemIntegration: false)
        defer { model.shutdown() }
        XCTAssertEqual(model.artistCollections.count, 2)
        model.navigate("artists")
        for name in ["周杰伦", "费玉清"] {
            model.group = name; model.groupKey = ArtistNames.key(name)
            XCTAssertTrue(model.visibleTracks.contains { $0.id == duet.id })
        }
        XCTAssertEqual(model.visibleTracks.count, 1)
        XCTAssertEqual(model.library.tracks.count, 2)
        XCTAssertEqual(model.library.queue, state.queue)
        XCTAssertEqual(model.library.favorites, state.favorites)
        model.library.tracks.removeAll { $0.id == duet.id }
        XCTAssertEqual(model.artistCollections.count, 1, "资料库变化后聚合缓存必须失效")
    }
}
