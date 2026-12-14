// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import Foundation
import AVFoundation
import AppKit
import CoreServices

actor LibraryScanner {
    static let extensions: Set<String> = ["mp3", "m4a", "aac", "alac", "flac", "wav", "aiff", "aif", "caf"]
    static func albumArtist(in metadata: [AVMetadataItem]) async -> String? {
        for identifier in [AVMetadataIdentifier.iTunesMetadataAlbumArtist, .id3MetadataBand] {
            for item in metadata where item.identifier == identifier {
                if let value = try? await item.load(.stringValue) {
                    let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty { return name }
                }
            }
        }
        return nil
    }
    struct Result { var tracks: [Track]; var folders: [MusicFolder]; var errors: [String] }
    func scan(folders: [MusicFolder], existing: [Track], progress: @escaping @Sendable (Int) -> Void) async -> Result {
        let old = Dictionary(existing.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var found: [String: Track] = [:]
        var updated = folders
        var errors: [String] = []
        for index in updated.indices {
            let root = updated[index].url
            var isDirectory: ObjCBool = false
            let reachable = FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory) && isDirectory.boolValue
            updated[index].available = reachable
            guard reachable else {
                for track in existing where track.url.isInside(root) { var copy = track; copy.available = false; found[copy.id] = copy }
                continue
            }
            let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
            var enumerationFailed = false
            guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { url, error in
                enumerationFailed = true
                errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                return true
            }) else { continue }
            while let url = files.nextObject() as? URL {
                if Task.isCancelled { return Result(tracks: existing, folders: folders, errors: []) }
                guard Self.extensions.contains(url.pathExtension.lowercased()) else { continue }
                if found[url.path] != nil { continue }
                do {
                    let resource = try url.resourceValues(forKeys: Set(keys))
                    guard resource.isRegularFile == true else { continue }
                    let modified = resource.contentModificationDate ?? .distantPast
                    if var cached = old[url.path], cached.modified == modified, cached.metadataRevision == 3 {
                        cached.available = true; found[cached.id] = cached
                    } else {
                        let asset = AVURLAsset(url: url)
                        let duration = try await asset.load(.duration).seconds
                        guard duration.isFinite, duration > 0 else { continue }
                        let metadata = (try? await asset.load(.commonMetadata)) ?? []
                        var title = url.deletingPathExtension().lastPathComponent
                        var artist = "未知歌手"
                        var artistCredits: [String] = []
                        var album = "未知专辑"
                        for item in metadata {
                            guard let value = try? await item.load(.stringValue), !value.isEmpty else { continue }
                            switch item.commonKey {
                            case .commonKeyTitle: title = value
                            case .commonKeyArtist: artistCredits.append(value)
                            case .commonKeyAlbumName: album = value
                            default: break
                            }
                        }
                        let fallback = FLACMetadata.read(url)
                        let allMetadata = (try? await asset.load(.metadata)) ?? []
                        let taggedAlbumArtist = await Self.albumArtist(in: allMetadata)
                        if !artistCredits.isEmpty { artist = artistCredits.joined(separator: "、") }
                        if let value = fallback.fields["TITLE"], !value.isEmpty { title = value }
                        if let value = fallback.fields["ARTIST"], !value.isEmpty { artist = value }
                        if !fallback.artists.isEmpty { artistCredits = fallback.artists }
                        if let value = fallback.fields["ALBUM"], !value.isEmpty { album = value }
                        let albumArtist = [fallback.fields["ALBUMARTIST"], fallback.fields["ALBUM ARTIST"], fallback.fields["ALBUM_ARTIST"], taggedAlbumArtist].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
                        found[url.path] = Track(url: url, title: title, artist: artist, album: album, duration: duration, modified: modified, added: old[url.path]?.added ?? Date(), artistCredits: artistCredits.isEmpty ? nil : artistCredits, albumArtist: albumArtist)
                    }
                    if found.count % 25 == 0 { progress(found.count) }
                } catch {
                    errors.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                    if var previous = old[url.path] { previous.available = false; found[previous.id] = previous }
                }
            }
            if enumerationFailed {
                for track in existing where track.url.isInside(root) && found[track.id] == nil {
                    var copy = track; copy.available = false; found[track.id] = copy
                }
            }
        }
        return Result(tracks: found.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }, folders: updated, errors: errors)
    }
}

extension URL {
    func isInside(_ root: URL) -> Bool {
        func contains(_ path: String, _ parent: String) -> Bool {
            path == parent || path.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
        }
        if contains(standardizedFileURL.path, root.standardizedFileURL.path) { return true }
        return contains(canonicalPath, root.canonicalPath)
    }
    // Resolve the nearest existing ancestor even when an external folder is offline.
    private var canonicalPath: String {
        var ancestor = standardizedFileURL
        var suffix: [String] = []
        while ancestor.path != "/" && !FileManager.default.fileExists(atPath: ancestor.path) {
            suffix.insert(ancestor.lastPathComponent, at: 0)
            ancestor.deleteLastPathComponent()
        }
        var resolved = ancestor.resolvingSymlinksInPath()
        for component in suffix { resolved.appendPathComponent(component) }
        return resolved.standardizedFileURL.path
    }
}

@MainActor
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    var onChange: (() -> Void)?
    func watch(_ urls: [URL]) {
        stop()
        guard !urls.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in watcher.onChange?() }
        }, &context, urls.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.5, UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot))
        if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
    }
    func stop() {
        if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
        stream = nil
    }
}

@MainActor
final class ArtworkRepository {
    static let shared = ArtworkRepository()
    private let cache = NSCache<NSString, NSImage>()
    private var missing = Set<String>()
    private var pending: [String: Task<DecodedArtwork?, Never>] = [:]
    private let worker = ArtworkWorker()
    private var generation = 0
    init() { cache.countLimit = 160; cache.totalCostLimit = 12 * 1024 * 1024 }
    func cachedImage(for track: Track, pixelSize: Int) -> NSImage? {
        cache.object(forKey: "\(track.id)-\(track.modified.timeIntervalSince1970)-\(pixelSize)" as NSString)
    }
    func invalidate() {
        Task { await worker.clearDirectoryCache() }
        generation += 1; cache.removeAllObjects(); missing.removeAll()
        pending.values.forEach { $0.cancel() }; pending.removeAll()
    }
    func image(for track: Track, pixelSize: Int = 512) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        let identity = "\(track.id)-\(track.modified.timeIntervalSince1970)"
        let key = "\(identity)-\(pixelSize)"
        if let image = cache.object(forKey: key as NSString) { return image }
        if missing.contains(identity) { return nil }
        let revision = generation
        let task: Task<DecodedArtwork?, Never>
        if let existing = pending[key] { task = existing }
        else {
            task = Task(priority: .utility) { [worker] in await worker.load(track, pixelSize: pixelSize) }
            pending[key] = task
        }
        let decoded = await task.value
        guard revision == generation else { return nil }
        pending[key] = nil
        if let existing = cache.object(forKey: key as NSString) { return existing }
        guard let decoded else {
            if missing.count >= 4000 { missing.removeAll(keepingCapacity: true) }
            missing.insert(identity); return nil
        }
        let image = NSImage(cgImage: decoded.image, size: NSSize(width: decoded.image.width, height: decoded.image.height))
        cache.setObject(image, forKey: key as NSString, cost: decoded.image.bytesPerRow * decoded.image.height)
        return image
    }
    func lyrics(for track: Track) async -> Lyrics {
        let sidecar = track.url.deletingPathExtension().appendingPathExtension("lrc")
        if let data = try? Data(contentsOf: sidecar) {
            if let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))) { return .parse(text) }
        }
        let asset = AVURLAsset(url: track.url)
        if let metadata = try? await asset.load(.metadata) {
            for item in metadata where item.identifier?.rawValue.lowercased().contains("lyric") == true || String(describing: item.key).contains("USLT") {
                if let text = try? await item.load(.stringValue), !text.isEmpty { return .parse(text) }
            }
        }
        let fields = await Task.detached { FLACMetadata.read(track.url).fields }.value
        return .parse(fields["LYRICS"] ?? fields["UNSYNCEDLYRICS"] ?? "")
    }
}
