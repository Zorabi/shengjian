// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI
import Combine
import MediaPlayer

@MainActor
final class AppModel: ObservableObject {
    @Published var library = LibraryState() { didSet { libraryRevision &+= 1 } }
    private var libraryRevision = 0
    private var artistCollectionsRevision = -1
    private var cachedArtistCollections: [ArtistCollection] = []
    var artistCollections: [ArtistCollection] {
        if artistCollectionsRevision != libraryRevision {
            cachedArtistCollections = ArtistNames.collections(for: library.tracks)
            artistCollectionsRevision = libraryRevision
        }
        return cachedArtistCollections
    }
    private var visibleCacheKey: ViewFilter?
    private var visibleCache: [Track] = []
    private struct ViewFilter: Equatable { var revision: Int; var destination: String; var query: String; var sort: String; var ascending: Bool; var group: String?; var groupKey: String? }
    @Published var query = ""
    @Published var destination = "songs"
    @Published var group: String?
    @Published var sort = "名称"
    @Published var sortAscending = true
    private var sortBeforeRecent: (field: String, ascending: Bool)?
    @Published var columnResetID = UUID()
    func setSort(_ field: String, ascending: Bool) {
        if field == "最近添加", sort != "最近添加" { sortBeforeRecent = (sort, sortAscending) }
        if field != "最近添加" { sortBeforeRecent = nil }
        sort = field; sortAscending = ascending
    }
    func toggleRecentSort() {
        if sort == "最近添加" {
            let previous = sortBeforeRecent ?? (selectedPlaylist == nil ? "名称" : "列表顺序", true)
            setSort(previous.0, ascending: previous.1)
        } else { setSort("最近添加", ascending: false) }
    }
    var sortDescription: String {
        if sort == "列表顺序" { return "列表顺序" }
        if sort == "最近添加" { return sortAscending ? "最早添加优先" : "最近添加优先" }
        return "\(sort == "名称" ? "歌曲" : sort) · \(sortAscending ? "升序" : "降序")"
    }
    @Published var showQueue = false
    @Published var showLyrics = false
    @Published var scanning = false
    @Published var scanCount = 0
    @Published var scanSummary = ""
    @Published var error: String?
    @Published var playbackIssue: String?
    @Published var playlistPrompt = false
    @Published var renamePlaylist: UUID?
    @Published var searchRequest = UUID()
    @Published var lyrics = Lyrics.parse("")
    @Published var artwork: NSImage?
    let preferences: Preferences
    let audio = AudioPlayer()
    let hotkeys = GlobalHotkeys()
    private var lookup: [String: Track] = [:]
    private var store: LibraryStore?
    private let scanner = LibraryScanner()
    private let watcher = FolderWatcher()
    private var access: [URL] = []
    private var cancellables: Set<AnyCancellable> = []
    private var scanTask: Task<Void, Never>?
    private var rescanNeeded = false
    private var watchTask: Task<Void, Never>?
    private var mediaTask: Task<Void, Never>?
    private var pendingIndex: Int?
    private var history: [Int] = []
    private var shuffleOrder: [Int] = []
    private var timer: Timer?
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var lastVolume = 0.75
    private var savedRevision = -1
    private var savedPosition = -1.0
    var current: Track? { audio.track }
    var playbackOrder: PlaybackOrder {
        if preferences.shuffle { return .shuffle }
        switch repeatMode { case .off: return .sequential; case .all: return .loopAll; case .one: return .loopOne }
    }
    func setPlaybackOrder(_ order: PlaybackOrder) {
        guard order != playbackOrder else { return }
        preferences.shuffle = order == .shuffle
        preferences.repeatRaw = (order == .loopAll ? RepeatMode.all : order == .loopOne ? .one : .off).rawValue
        shuffleOrder = []; pendingIndex = nil; audio.refreshUpcoming()
    }
    var repeatMode: RepeatMode { RepeatMode(rawValue: preferences.repeatRaw) ?? .off }
    var trackMap: [String: Track] { lookup }
    private func rebuildLookup() { lookup = Dictionary(library.tracks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    var queueTracks: [Track] { let map = trackMap; return library.queue.compactMap { map[$0] } }
    var selectedPlaylist: Playlist? { library.playlists.first { $0.id.uuidString == destination } }
    var isCollectionPage: Bool { ["artists", "albums", "folders"].contains(destination) && group == nil }
    var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var searchPlaceholder: String {
        if selectedPlaylist != nil { return "搜索此播放列表" }
        switch destination {
        case "artists": return group == nil ? "搜索歌手" : "搜索这位歌手的歌曲"
        case "albums": return group == nil ? "搜索专辑或歌手" : "搜索此专辑中的歌曲"
        case "folders": return group == nil ? "搜索文件夹" : "搜索此文件夹中的歌曲"
        case "favorites": return "搜索收藏歌曲"
        default: return "搜索歌曲、歌手或专辑"
        }
    }
    var collectionResultDescription: String {
        let noun = destination == "artists" ? "位歌手" : destination == "albums" ? "张专辑" : "个文件夹"
        return (searchTerm.isEmpty ? "" : "找到 ") + "\(collectionItems.count) \(noun)"
    }
    private var collectionRevision = -1
    private var collectionDestination = ""
    private var cachedCollections: [LibraryCollection] = []
    private var albumCollectionsRevision = -1
    private var cachedAlbumCollections: [LibraryCollection] = []
    var albumCollections: [LibraryCollection] {
        if albumCollectionsRevision != libraryRevision {
            cachedAlbumCollections = AlbumGrouping.collections(for: library.tracks)
            albumCollectionsRevision = libraryRevision
        }
        return cachedAlbumCollections
    }
    var collectionItems: [LibraryCollection] {
        if collectionRevision != libraryRevision || collectionDestination != destination {
            switch destination {
            case "artists":
                cachedCollections = artistCollections.map { LibraryCollection(key: $0.key, title: $0.name, tracks: $0.tracks, searchText: $0.name) }
            case "albums":
                cachedCollections = albumCollections
            case "folders":
                cachedCollections = library.folders.map { folder in
                    LibraryCollection(key: folder.id, title: folder.url.lastPathComponent, tracks: library.tracks.filter { $0.url.isInside(folder.url) }, searchText: folder.url.lastPathComponent)
                }
            default: cachedCollections = []
            }
            collectionRevision = libraryRevision; collectionDestination = destination
        }
        return searchTerm.isEmpty ? cachedCollections : cachedCollections.filter { $0.searchText.localizedStandardContains(searchTerm) }
    }
    func openCollection(key: String, title: String) { query = ""; groupKey = key; group = title }
    func leaveCollection() { query = ""; groupKey = nil; group = nil }
    var title: String {
        if let group { return group }
        return selectedPlaylist?.name ?? ["songs": "全部音乐", "albums": "专辑", "artists": "歌手", "folders": "文件夹", "favorites": "我的收藏" ][destination] ?? "全部音乐"
    }
    var visibleTracks: [Track] {
        let key = ViewFilter(revision: libraryRevision, destination: destination, query: query, sort: sort, ascending: sortAscending, group: group, groupKey: groupKey)
        if key == visibleCacheKey { return visibleCache }
        let result = computeVisibleTracks()
        visibleCacheKey = key; visibleCache = result
        return result
    }
    private func computeVisibleTracks() -> [Track] {
        var tracks = library.tracks
        if destination == "favorites" { tracks = tracks.filter { library.favorites.contains($0.id) } }
        else if let playlist = selectedPlaylist {
            let map = trackMap; tracks = playlist.trackIDs.compactMap { map[$0] }
        } else if let group {
            switch destination {
            case "albums": tracks = albumCollections.first { $0.key == groupKey }?.tracks ?? []
            case "artists":
                let key = groupKey ?? ArtistNames.key(group)
                tracks = tracks.filter { $0.artists.contains { ArtistNames.key($0) == key } }
            case "folders": tracks = tracks.filter { $0.url.isInside(URL(fileURLWithPath: groupKey ?? group)) }
            default: break
            }
        }
        let text = searchTerm
        if !text.isEmpty {
            if isCollectionPage {
                let ids = Set(collectionItems.flatMap { $0.tracks.map(\.id) })
                tracks = tracks.filter { ids.contains($0.id) }
            } else { tracks = tracks.filter { $0.searchText.localizedStandardContains(text) } }
        }
        if selectedPlaylist != nil && sort == "列表顺序" { return tracks }
        let ordering = sort
        let ascending = sortAscending
        return tracks.sorted { left, right in
            let a = ascending ? left : right
            let b = ascending ? right : left
            let result: ComparisonResult
            switch ordering {
            case "歌手": result = a.artist.localizedStandardCompare(b.artist)
            case "专辑": result = a.album.localizedStandardCompare(b.album)
            case "时长": result = a.duration == b.duration ? .orderedSame : a.duration < b.duration ? .orderedAscending : .orderedDescending
            case "最近添加": result = a.added.compare(b.added)
            default: result = a.title.localizedStandardCompare(b.title)
            }
            if result != .orderedSame { return result == .orderedAscending }
            let titleOrder = a.title.localizedStandardCompare(b.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return a.id < b.id
        }
    }

    @Published var groupKey: String?

    init(preferences incomingPreferences: Preferences? = nil, storageURL: URL? = nil, systemIntegration: Bool = true) {
        self.preferences = incomingPreferences ?? Preferences()
        if preferences.shuffle && preferences.repeatRaw != RepeatMode.off.rawValue { preferences.repeatRaw = RepeatMode.off.rawValue }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("dongx.shengjian")
        do {
            let candidate = try LibraryStore(url: storageURL ?? base.appendingPathComponent("library.sqlite"))
            library = try candidate.load(); store = candidate
        } catch { self.error = "资料库无法打开，已停止保存以保护现有数据：\(error.localizedDescription)" }
        rebuildLookup()
        restoreAccess()
        audio.volume = Float(preferences.volume)
        syncPlaybackPreferences()
        audio.nextTrack = { [weak self] in self?.prepareNext() }
        audio.didAdvance = { [weak self] _ in
            guard let self else { return }
            if let next = self.pendingIndex { self.history.append(self.library.queueIndex); self.library.queueIndex = next }
            self.pendingIndex = nil; self.refreshMedia(); self.persist()
        }
        audio.didFinish = { [weak self] in self?.updateNowPlaying(); self?.persist() }
        audio.onError = { [weak self] in self?.playbackIssue = $0 }
        audio.$track.removeDuplicates().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        preferences.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.syncPlaybackPreferences(); self?.objectWillChange.send() }
        }.store(in: &cancellables)
        if preferences.restoreQueue {
            let map = trackMap
            if library.queue.indices.contains(library.queueIndex), let track = map[library.queue[library.queueIndex]] {
                audio.load(track, at: library.position, autoplay: false); refreshMedia()
            }
        } else { library.queue = []; library.position = 0; library.queueIndex = 0 }
        watcher.onChange = { [weak self] in self?.scheduleScan() }
        watcher.watch(library.folders.map(\.url))
        if systemIntegration {
        hotkeys.onAction = { [weak self] in self?.perform($0) }
        hotkeys.update(preferences)
        configureRemoteCommands()
        }
        audio.$isPlaying.sink { [weak self] playing in self?.configureCheckpoint(playing: playing) }.store(in: &cancellables)
        if systemIntegration && !library.folders.isEmpty { scan() }
    }
    private func configureCheckpoint(playing: Bool) {
        timer?.invalidate(); timer = nil
        DispatchQueue.main.async { [weak self] in self?.updateNowPlaying() }
        guard playing else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.persist(); self?.updateNowPlaying() }
        }
    }
    private func syncPlaybackPreferences() {
        let mode = TransitionMode(rawValue: preferences.transition) ?? .gapless
        audio.configureTransition(mode, seconds: preferences.fadeSeconds)
        audio.volume = Float(preferences.volume)
        hotkeys.update(preferences)
    }
    func persist() {
        guard let store else { return }
        var snapshot = library
        snapshot.position = audio.position
        guard savedRevision != libraryRevision || abs(savedPosition - snapshot.position) >= 0.001 else { return }
        do {
            try store.save(snapshot)
            savedRevision = libraryRevision; savedPosition = snapshot.position
        } catch { self.error = "资料库保存失败：\(error.localizedDescription)" }
    }
    private func restoreAccess() {
        for index in library.folders.indices {
            var stale = false
            do {
                let url = try URL(resolvingBookmarkData: library.folders[index].bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
                if url.startAccessingSecurityScopedResource() { access.append(url) }
                library.folders[index].url = url
                if stale { library.folders[index].bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) }
            } catch { library.folders[index].available = false }
        }
    }
    func addFolders() {
        let panel = NSOpenPanel()
        panel.title = "添加音乐文件夹"; panel.message = "声间只读取音乐文件，不会复制或修改原文件。"
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !library.folders.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            do {
                let scoped = url.startAccessingSecurityScopedResource()
                let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
                if scoped { access.append(url) }
                library.folders.append(MusicFolder(url: url, bookmark: bookmark))
            } catch { self.error = "无法保存文件夹访问权限：\(error.localizedDescription)" }
        }
        watcher.watch(library.folders.map(\.url)); persist(); scan()
    }
    func removeFolder(_ folder: MusicFolder) {
        library.folders.removeAll { $0.id == folder.id }
        // Stop old enumeration before it can restore a removed folder.
        scanTask?.cancel(); scanning = false
        library.tracks.removeAll { track in !library.folders.contains { track.url.isInside($0.url) } }
        rebuildLookup(); pruneReferences()
        if let track = current, !library.tracks.contains(where: { $0.id == track.id }) { audio.stop(); refreshMedia() }
        watcher.watch(library.folders.map(\.url)); persist(); scan()
    }
    func scheduleScan() {
        watchTask?.cancel()
        watchTask = Task { try? await Task.sleep(for: .seconds(2)); guard !Task.isCancelled else { return }; scan() }
    }
    func scan() {
        if scanning { rescanNeeded = true; return }
        guard !library.folders.isEmpty else { return }
        scanning = true; scanCount = 0
        let folders = library.folders, existing = library.tracks
        scanTask = Task {
            let result = await scanner.scan(folders: folders, existing: existing) { count in
                Task { @MainActor in self.scanCount = count }
            }
            guard !Task.isCancelled else { return }
            library.tracks = result.tracks; library.folders = result.folders; rebuildLookup()
            scanning = false; scanCount = result.tracks.count
            scanSummary = result.errors.isEmpty ? "已更新 \(result.tracks.count) 首音乐" : "已更新 \(result.tracks.count) 首，\(result.errors.count) 个文件未能读取"
            if !result.errors.isEmpty { error = result.errors.prefix(6).joined(separator: "\n") }
            pruneReferences(); ArtworkRepository.shared.invalidate(); if current != nil { refreshMedia() }; persist()
            if rescanNeeded { rescanNeeded = false; scan() }
        }
    }
    private func pruneReferences() {
        let ids = Set(library.tracks.map(\.id))
        library.favorites.formIntersection(ids)
        for index in library.playlists.indices { library.playlists[index].trackIDs.removeAll { !ids.contains($0) } }
        let currentID = current?.id
        library.queue.removeAll { !ids.contains($0) }
        if let currentID, let index = library.queue.firstIndex(of: currentID) { library.queueIndex = index }
        else { library.queueIndex = min(library.queueIndex, max(0, library.queue.count - 1)) }
        pendingIndex = nil; history = []; shuffleOrder = []
        audio.refreshUpcoming()
    }
    func navigate(_ id: String) { sortBeforeRecent = nil; destination = id; group = nil; groupKey = nil; query = ""; sort = selectedPlaylist == nil ? "名称" : "列表顺序"; sortAscending = true }
    func play(_ track: Track, in tracks: [Track]? = nil) {
        playbackIssue = nil
        guard track.available else { error = "文件暂时不可用，请重新连接磁盘或检查文件夹权限。"; return }
        let items = (tracks ?? visibleTracks).filter(\.available)
        library.queue = items.map(\.id)
        library.queueIndex = items.firstIndex(where: { $0.id == track.id }) ?? 0
        if !library.queue.contains(track.id) { library.queue = [track.id]; library.queueIndex = 0 }
        pendingIndex = nil; history = []; shuffleOrder = []; audio.load(track); refreshMedia(); persist()
    }
    func playQueue(at index: Int) {
        playbackIssue = nil
        guard library.queue.indices.contains(index), let track = trackMap[library.queue[index]] else { return }
        guard track.available else { error = "歌曲所在文件夹暂时不可用。"; return }
        history.append(library.queueIndex); library.queueIndex = index; pendingIndex = nil
        if preferences.manualFade && audio.isPlaying { audio.crossTo(track) } else { audio.load(track) }
        refreshMedia(); persist()
    }
    func nextIndex(automatic: Bool) -> Int? {
        let count = library.queue.count
        guard count > 0 else { return nil }
        if automatic && repeatMode == .one { return library.queueIndex }
        let map = trackMap
        let valid = library.queue.indices.filter { map[library.queue[$0]]?.available == true }
        guard !valid.isEmpty else { return nil }
        if preferences.shuffle {
            if shuffleOrder.count != count || Set(shuffleOrder) != Set(library.queue.indices) {
                shuffleOrder = [library.queueIndex] + library.queue.indices.filter { $0 != library.queueIndex }.shuffled()
            }
            let ordered = shuffleOrder.filter { valid.contains($0) }
            if let position = ordered.firstIndex(of: library.queueIndex), position + 1 < ordered.count { return ordered[position + 1] }
            if repeatMode == .all {
                shuffleOrder = [library.queueIndex] + library.queue.indices.filter { $0 != library.queueIndex }.shuffled()
                return shuffleOrder.dropFirst().first(where: { valid.contains($0) }) ?? valid.first
            }
            return nil
        }
        if let next = valid.first(where: { $0 > library.queueIndex }) { return next }
        return repeatMode == .all ? valid.first : nil
    }
    private func prepareNext() -> Track? {
        let index = nextIndex(automatic: true)
        pendingIndex = index
        return index.flatMap { trackMap[library.queue[$0]] }
    }
    func next() { if let index = nextIndex(automatic: false) { playQueue(at: index) } }
    func previous() {
        if audio.position > 3 { audio.seek(0); return }
        if let index = history.popLast(), library.queue.indices.contains(index) {
            library.queueIndex = index; pendingIndex = nil
            if let track = trackMap[library.queue[index]] { audio.load(track); refreshMedia() }
        } else if library.queueIndex > 0 { playQueue(at: library.queueIndex - 1) }
    }
    func togglePlayback() {
        playbackIssue = nil
        if current == nil {
            if let index = library.queue.indices.first(where: { trackMap[library.queue[$0]]?.available == true }) { playQueue(at: index) }
            else if let track = visibleTracks.first(where: \.available) { play(track) }
        }
        else { audio.toggle(); updateNowPlaying(); persist() }
    }
    func enqueue(_ track: Track, next: Bool = false) {
        let index = next ? min(library.queueIndex + 1, library.queue.count) : library.queue.count
        library.queue.insert(track.id, at: index); pendingIndex = nil; audio.refreshUpcoming(); persist()
    }
    func removeQueue(at index: Int) {
        guard library.queue.indices.contains(index) else { return }
        history = []; shuffleOrder = []
        let wasCurrent = index == library.queueIndex
        library.queue.remove(at: index)
        if index < library.queueIndex { library.queueIndex -= 1 }
        if library.queue.isEmpty { audio.stop(); library.queueIndex = 0; refreshMedia() }
        else if wasCurrent { playQueue(at: min(index, library.queue.count - 1)) }
        else { pendingIndex = nil; audio.refreshUpcoming() }
        persist()
    }
    func moveQueue(from offsets: IndexSet, to destination: Int) {
        history = []; shuffleOrder = []
        let oldIndex = library.queueIndex
        var positions = Array(library.queue.indices)
        positions.move(fromOffsets: offsets, toOffset: destination)
        library.queue = positions.map { library.queue[$0] }
        library.queueIndex = positions.firstIndex(of: oldIndex) ?? 0
        pendingIndex = nil; audio.refreshUpcoming(); persist()
    }
    func clearQueue() { audio.stop(); library.queue = []; library.queueIndex = 0; pendingIndex = nil; refreshMedia(); persist() }
    func favorite(_ track: Track) {
        if library.favorites.contains(track.id) { library.favorites.remove(track.id) } else { library.favorites.insert(track.id) }; persist()
    }
    func savePlaylist(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let id = renamePlaylist, let index = library.playlists.firstIndex(where: { $0.id == id }) { library.playlists[index].name = name }
        else { let playlist = Playlist(name: name); library.playlists.append(playlist); navigate(playlist.id.uuidString) }
        renamePlaylist = nil; persist()
    }
    func add(_ track: Track, to playlist: Playlist) {
        guard let index = library.playlists.firstIndex(where: { $0.id == playlist.id }), !library.playlists[index].trackIDs.contains(track.id) else { return }
        library.playlists[index].trackIDs.append(track.id); persist()
    }
    func remove(_ track: Track, from playlist: Playlist) {
        guard let index = library.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        library.playlists[index].trackIDs.removeAll { $0 == track.id }; persist()
    }
    func deletePlaylist(_ playlist: Playlist) {
        library.playlists.removeAll { $0.id == playlist.id }
        if destination == playlist.id.uuidString { navigate("songs") }; persist()
    }
    func movePlaylist(from offsets: IndexSet, to destination: Int) {
        guard query.isEmpty, sort == "列表顺序", let playlist = selectedPlaylist,
              let index = library.playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        library.playlists[index].trackIDs.move(fromOffsets: offsets, toOffset: destination); persist()
    }
    func perform(_ action: PlayerAction) {
        switch action {
        case .playPause: togglePlayback(); case .previous: previous(); case .next: next()
        case .backward: audio.seek(max(0, audio.position - 5)); case .forward: audio.seek(min(audio.duration - 0.01, audio.position + 5))
        case .volumeUp: preferences.volume = min(1, preferences.volume + 0.05)
        case .volumeDown: preferences.volume = max(0, preferences.volume - 0.05)
        case .mute: if preferences.volume > 0 { lastVolume = preferences.volume; preferences.volume = 0 } else { preferences.volume = lastVolume }
        case .search: searchRequest = UUID(); case .addFolder: addFolders()
        case .newPlaylist: renamePlaylist = nil; playlistPrompt = true
        case .favorite: if let current { favorite(current) }
        case .queue: showQueue.toggle(); if showQueue { showLyrics = false }
        case .lyrics: showLyrics.toggle(); if showLyrics { showQueue = false }
        case .shuffle: setPlaybackOrder(playbackOrder == .shuffle ? .sequential : .shuffle)
        case .repeatMode: let values = PlaybackOrder.allCases; setPlaybackOrder(values[(values.firstIndex(of: playbackOrder)! + 1) % values.count])
        }
    }
    private func refreshMedia() {
        mediaTask?.cancel(); artwork = nil; lyrics = .parse(""); updateNowPlaying()
        guard let track = current else { return }
        mediaTask = Task {
            let image = await ArtworkRepository.shared.image(for: track)
            guard !Task.isCancelled else { return }; artwork = image
            let text = await ArtworkRepository.shared.lyrics(for: track)
            guard !Task.isCancelled else { return }; lyrics = text; updateNowPlaying()
        }
    }
    func updateNowPlaying() {
        guard let track = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: track.title, MPMediaItemPropertyArtist: track.artist, MPMediaItemPropertyAlbumTitle: track.album, MPMediaItemPropertyPlaybackDuration: audio.duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: audio.position, MPNowPlayingInfoPropertyPlaybackRate: audio.isPlaying ? 1.0 : 0.0]
        if let image = artwork { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = audio.isPlaying ? .playing : .paused
    }
    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func register(_ command: MPRemoteCommand, _ action: @escaping () -> Void) {
            command.isEnabled = true
            let token = command.addTarget { _ in Task { @MainActor in action() }; return .success }
            remoteTargets.append((command, token))
        }
        register(center.togglePlayPauseCommand) { [weak self] in self?.togglePlayback() }
        register(center.playCommand) { [weak self] in if self?.audio.isPlaying == false && self?.audio.isLoading == false { self?.togglePlayback() } }
        register(center.pauseCommand) { [weak self] in if self?.audio.isPlaying == true || self?.audio.isLoading == true { self?.togglePlayback() } }
        register(center.nextTrackCommand) { [weak self] in self?.next() }
        register(center.previousTrackCommand) { [weak self] in self?.previous() }
        center.changePlaybackPositionCommand.isEnabled = true
        let token = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.audio.seek(position); self?.updateNowPlaying() }
            return .success
        }
        remoteTargets.append((center.changePlaybackPositionCommand, token))
    }
    func shutdown() { timer?.invalidate(); persist(); audio.stop(); hotkeys.stop(); watcher.stop(); scanTask?.cancel(); access.forEach { $0.stopAccessingSecurityScopedResource() } }
}
