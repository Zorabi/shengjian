import AVFoundation
import XCTest
@testable import Shengjian

final class AlbumGroupingTests: XCTestCase {
    private func track(_ name: String, artist: String, album: String = "同名专辑", owner: String? = nil) -> Track {
        Track(url: URL(fileURLWithPath: "/test/\(name).mp3"), title: name, artist: artist, album: album, duration: 100, modified: Date(), albumArtist: owner)
    }
    func testSoloAlbumAndGuestDuetBecomeOneNineTrackAlbum() {
        let tracks = (0..<8).map { track("独唱\($0)", artist: "许嵩", album: "不如吃茶去") }
            + [track("惊鸿一面", artist: "许嵩&黄龄", album: "不如吃茶去")]
        let albums = AlbumGrouping.collections(for: tracks)
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.count, 9)
        XCTAssertEqual(albums.first?.tracks.last?.artist, "许嵩&黄龄")
    }
    func testExplicitAlbumArtistOverridesSongCreditsAndKeepsOtherReleasesSeparate() {
        let tracks = [track("A", artist: "甲", owner: "群星"), track("B", artist: "乙", owner: "群星"), track("C", artist: "甲", owner: "其他专辑歌手")]
        let albums = AlbumGrouping.collections(for: tracks)
        XCTAssertEqual(albums.count, 2)
        XCTAssertEqual(albums.first { $0.key == AlbumGrouping.key(owner: "群星", title: "同名专辑") }?.count, 2)
    }
    func testSameTitleAndAmbiguousDuetsAreNotBlindlyMerged() {
        let tracks = [track("A", artist: "甲"), track("B", artist: "乙"), track("C", artist: "甲&乙")]
        XCTAssertEqual(AlbumGrouping.collections(for: tracks).count, 3)
        let other = [track("D", artist: "Simon & Garfunkel"), track("E", artist: "AC/DC")]
        XCTAssertEqual(AlbumGrouping.collections(for: other).count, 2)
    }
    func testWhitespaceCaseAndLegacyMetadata() throws {
        let first = track("A", artist: "A", album: " Album ", owner: " Singer ")
        let second = track("B", artist: "B", album: "album", owner: "singer")
        XCTAssertEqual(AlbumGrouping.collections(for: [first, second]).count, 1)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(first)) as? [String: Any])
        old.removeValue(forKey: "albumArtist")
        let restored = try JSONDecoder().decode(Track.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(restored.albumArtist)
        XCTAssertEqual(restored.id, first.id)
        XCTAssertEqual(restored.artist, first.artist)
        XCTAssertEqual(restored.album, first.album)
    }
    func testAlbumArtistMetadataIdentifiersAndPriority() async {
        func item(_ id: AVMetadataIdentifier, _ name: String) -> AVMetadataItem {
            let value = AVMutableMetadataItem(); value.identifier = id; value.value = name as NSString; return value
        }
        let band = item(.id3MetadataBand, " 主唱 ")
        let itunes = item(.iTunesMetadataAlbumArtist, "专辑歌手")
        let chosen = await LibraryScanner.albumArtist(in: [band, itunes])
        XCTAssertEqual(chosen, "专辑歌手")
        let fallback = await LibraryScanner.albumArtist(in: [item(.iTunesMetadataAlbumArtist, " "), band])
        XCTAssertEqual(fallback, "主唱")
        let missing = await LibraryScanner.albumArtist(in: [item(.commonIdentifierArtist, "歌曲歌手")])
        XCTAssertNil(missing)
    }
    @MainActor
    func testAlbumCardDetailAndScopedSearchUseSameMembership() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let solo = track("独唱", artist: "许嵩", album: "不如吃茶去")
        let duet = track("惊鸿一面", artist: "许嵩&黄龄", album: "不如吃茶去")
        var state = LibraryState(); state.tracks = [solo, duet]; state.queue = [duet.id]; state.favorites = [duet.id]
        let db = root.appendingPathComponent("test.sqlite")
        try LibraryStore(url: db).save(state)
        let model = AppModel(preferences: Preferences(defaults: defaults), storageURL: db, systemIntegration: false)
        defer { model.shutdown() }
        model.navigate("albums"); model.query = "黄龄"
        let album = try XCTUnwrap(model.collectionItems.first)
        XCTAssertEqual(model.collectionItems.count, 1)
        XCTAssertEqual(album.count, 2)
        model.openCollection(key: album.key, title: album.title)
        XCTAssertEqual(model.visibleTracks.count, 2)
        model.query = "惊鸿"
        XCTAssertEqual(model.visibleTracks.map(\.id), [duet.id])
        XCTAssertEqual(model.library.queue, state.queue)
        XCTAssertEqual(model.library.favorites, state.favorites)
        model.library.tracks[1].albumArtist = "其他人"
        XCTAssertEqual(model.albumCollections.count, 2)
    }
}
