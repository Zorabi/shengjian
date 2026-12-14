import XCTest
@testable import Shengjian

@MainActor
final class ScopedSearchTests: XCTestCase {
    func testArtistSearchKeepsCardsAndFiltersDetailWithinTheArtist() throws {
        try withLibrary { model, tracks, _ in
            model.navigate("artists"); model.query = " 莫文蔚 "
            XCTAssertTrue(model.isCollectionPage)
            XCTAssertEqual(model.collectionItems.map(\.title), ["莫文蔚"])
            XCTAssertEqual(model.collectionResultDescription, "找到 1 位歌手")
            XCTAssertEqual(Set(model.visibleTracks.map(\.id)), Set([tracks[1].id, tracks[2].id]))
            model.openCollection(key: ArtistNames.key("莫文蔚"), title: "莫文蔚")
            XCTAssertEqual(model.query, "")
            XCTAssertFalse(model.isCollectionPage)
            XCTAssertEqual(model.searchPlaceholder, "搜索这位歌手的歌曲")
            model.query = "晴天"
            XCTAssertEqual(model.visibleTracks.map(\.id), [tracks[1].id])
            model.query = "合唱"
            XCTAssertEqual(model.visibleTracks.map(\.id), [tracks[2].id])
            model.leaveCollection()
            XCTAssertEqual(model.query, "")
            XCTAssertTrue(model.isCollectionPage)
            XCTAssertEqual(model.collectionItems.count, 3)
        }
    }
    func testAlbumSearchMatchesAlbumsAndArtistsRatherThanSongTitles() throws {
        try withLibrary { model, tracks, _ in
            model.navigate("albums"); model.query = "叶惠美"
            XCTAssertEqual(model.collectionItems.map(\.title), ["叶惠美"])
            XCTAssertEqual(model.visibleTracks.map(\.id), [tracks[0].id])
            model.query = "莫文蔚"
            XCTAssertEqual(model.collectionItems.count, 2)
            let album = try XCTUnwrap(model.collectionItems.first { $0.title == "宝贝" })
            model.openCollection(key: album.key, title: album.title)
            model.query = "周杰伦"
            XCTAssertTrue(model.visibleTracks.isEmpty)
            model.query = "晴天"
            XCTAssertEqual(model.visibleTracks.map(\.id), [tracks[1].id])
        }
    }
    func testFolderSearchUsesFolderNamesAndDetailIncludesDescendantsOnly() throws {
        try withLibrary { model, tracks, _ in
            model.navigate("folders"); model.query = "晴天"
            XCTAssertTrue(model.collectionItems.isEmpty)
            XCTAssertTrue(model.visibleTracks.isEmpty)
            model.query = "夜晚"
            let folder = try XCTUnwrap(model.collectionItems.first)
            XCTAssertEqual(model.collectionItems.count, 1)
            XCTAssertEqual(folder.count, 2)
            model.openCollection(key: folder.key, title: folder.title)
            model.query = "晴天"
            XCTAssertEqual(model.visibleTracks.map(\.id), [tracks[1].id])
        }
    }
    func testFavoritesPlaylistOrderAndNavigationStayScoped() throws {
        try withLibrary { model, tracks, playlist in
            model.navigate("favorites"); model.query = "合唱"
            XCTAssertTrue(model.visibleTracks.isEmpty)
            model.query = "晴天"
            XCTAssertEqual(model.visibleTracks.count, 2)
            model.navigate(playlist.id.uuidString)
            XCTAssertEqual(model.query, "")
            XCTAssertEqual(model.searchPlaceholder, "搜索此播放列表")
            model.query = "晴天"
            XCTAssertEqual(model.visibleTracks.map(\.id), [tracks[1].id, tracks[0].id, tracks[0].id])
            model.query = "合唱"
            XCTAssertTrue(model.visibleTracks.isEmpty)
            model.navigate("songs")
            XCTAssertEqual(model.query, "")
            model.query = "合唱"
            XCTAssertEqual(model.visibleTracks.map(\.id), [tracks[2].id])
        }
    }
    func testClearingSearchAndLibraryChangesInvalidateCollectionResults() throws {
        try withLibrary { model, tracks, _ in
            model.navigate("artists"); model.query = "不存在"
            XCTAssertTrue(model.collectionItems.isEmpty)
            model.query = " \n "
            XCTAssertEqual(model.collectionItems.count, 3)
            model.query = "莫文蔚"
            XCTAssertEqual(model.collectionItems.first?.count, 2)
            model.library.tracks.removeAll { $0.id == tracks[2].id }
            XCTAssertEqual(model.collectionItems.first?.count, 1)
            XCTAssertEqual(model.visibleTracks.map(\.id), [tracks[1].id])
        }
    }
    private func withLibrary(_ body: (AppModel, [Track], Playlist) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let travel = root.appendingPathComponent("旅行"), night = root.appendingPathComponent("夜晚")
        let a = Track(url: travel.appendingPathComponent("a.mp3"), title: "晴天", artist: "周杰伦", album: "叶惠美", duration: 100, modified: Date())
        let b = Track(url: night.appendingPathComponent("子目录/b.mp3"), title: "晴天", artist: "莫文蔚", album: "宝贝", duration: 100, modified: Date())
        let c = Track(url: travel.appendingPathComponent("c.mp3"), title: "合唱", artist: "周杰伦&莫文蔚", album: "对唱", duration: 100, modified: Date())
        let d = Track(url: night.appendingPathComponent("d.mp3"), title: "叶惠美", artist: "其他歌手", album: "其他", duration: 100, modified: Date())
        let playlist = Playlist(name: "我的列表", trackIDs: [b.id, a.id, a.id])
        var state = LibraryState(); state.tracks = [a, b, c, d]; state.favorites = [a.id, b.id]; state.playlists = [playlist]
        state.folders = [MusicFolder(url: travel, bookmark: Data()), MusicFolder(url: night, bookmark: Data())]
        let db = root.appendingPathComponent("test.sqlite")
        try LibraryStore(url: db).save(state)
        let model = AppModel(preferences: Preferences(defaults: defaults), storageURL: db, systemIntegration: false)
        defer { model.shutdown() }
        try body(model, state.tracks, playlist)
    }
}
