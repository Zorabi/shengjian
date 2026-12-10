// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import Foundation
import AVFoundation
import ImageIO

struct DecodedArtwork: @unchecked Sendable {
    let image: CGImage
}

/// File reads and pixel decoding stay off the main actor. At most two requests run.
actor ArtworkWorker {
    private var directoryCovers: [String: URL] = [:]
    private var emptyDirectories = Set<String>()
    func clearDirectoryCache() { directoryCovers.removeAll(); emptyDirectories.removeAll() }
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private func acquire() async {
        if active < 2 { active += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if waiters.isEmpty { active -= 1 }
        else { waiters.removeFirst().resume() }
    }
    func load(_ track: Track, pixelSize: Int) async -> DecodedArtwork? {
        await acquire()
        defer { release() }
        guard !Task.isCancelled else { return nil }
        let asset = AVURLAsset(url: track.url)
        if let metadata = try? await asset.load(.commonMetadata) {
            for item in metadata where item.commonKey == .commonKeyArtwork {
                guard !Task.isCancelled else { return nil }
                if let data = try? await item.load(.dataValue), let image = Self.decode(data, pixelSize: pixelSize) { return image }
            }
        }
        guard !Task.isCancelled else { return nil }
        if let data = FLACMetadata.read(track.url, includePicture: true).picture,
           let image = Self.decode(data, pixelSize: pixelSize) { return image }
        let directory = track.url.deletingLastPathComponent()
        guard !Task.isCancelled, !emptyDirectories.contains(directory.path) else { return nil }
        let url: URL?
        if let cached = directoryCovers[directory.path] { url = cached }
        else {
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            url = files.first { ["cover", "folder", "front"].contains($0.deletingPathExtension().lastPathComponent.lowercased()) && ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            if directoryCovers.count + emptyDirectories.count >= 512 { clearDirectoryCache() }
            if let url { directoryCovers[directory.path] = url } else { emptyDirectories.insert(directory.path) }
        }
        if let url, let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) {
            return Self.thumbnail(source, pixelSize: pixelSize)
        }
        return nil
    }
    static func decode(_ data: Data, pixelSize: Int) -> DecodedArtwork? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return thumbnail(source, pixelSize: pixelSize)
    }
    private static func thumbnail(_ source: CGImageSource, pixelSize: Int) -> DecodedArtwork? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, min(1024, pixelSize)),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { DecodedArtwork(image: $0) }
    }
}
