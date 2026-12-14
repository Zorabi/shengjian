// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import Foundation

struct Track: Codable, Identifiable, Hashable {
    var id: String { url.path }
    var url: URL
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var modified: Date
    var added: Date = Date()
    var available = true
    var metadataRevision: Int? = 3
    var artistCredits: [String]?
    var albumArtist: String?
    var albumArtistName: String? {
        guard let name = albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }
    var artists: [String] {
        let credits = artistCredits.flatMap { $0.isEmpty ? nil : $0 } ?? [artist]
        let names = ArtistNames.names(in: credits)
        return names.isEmpty ? ["未知歌手"] : names
    }
    var searchText: String { "\(title) \(artist) \(album) \(url.lastPathComponent)" }
}

struct MusicFolder: Codable, Identifiable, Hashable {
    var id: String { url.path }
    var url: URL
    var bookmark: Data
    var available = true
}

struct LibraryCollection {
    let key: String
    let title: String
    let tracks: [Track]
    let searchText: String
    var count: Int { tracks.count }
    var track: Track? { tracks.first }
}

struct Playlist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var trackIDs: [String] = []
}

struct LibraryState: Codable {
    var tracks: [Track] = []
    var folders: [MusicFolder] = []
    var playlists: [Playlist] = []
    var favorites: Set<String> = []
    var queue: [String] = []
    var queueIndex = 0
    var position = 0.0
}

enum RepeatMode: String, CaseIterable, Codable {
    case off, all, one
    var title: String { switch self { case .off: "顺序播放"; case .all: "列表循环"; case .one: "单曲循环" } }
    var symbol: String { self == .one ? "repeat.1" : "repeat" }
}

enum PlaybackOrder: String, CaseIterable {
    case sequential, shuffle, loopAll, loopOne
    var title: String {
        switch self { case .sequential: "顺序播放"; case .shuffle: "随机播放"; case .loopAll: "列表循环"; case .loopOne: "单曲循环" }
    }
    var symbol: String {
        switch self { case .sequential: "arrow.right"; case .shuffle: "shuffle"; case .loopAll: "repeat"; case .loopOne: "repeat.1" }
    }
}

enum TransitionMode: String, CaseIterable {
    case gapless, crossfade
    var title: String { self == .gapless ? "无缝播放" : "淡入淡出" }
}

struct LyricLine: Identifiable, Hashable {
    var id: Int
    var time: Double
    var text: String
}

struct Lyrics {
    var lines: [LyricLine]
    var plain: String
    static func parse(_ text: String) -> Lyrics {
        let time = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        let offsetRE = try! NSRegularExpression(pattern: #"\[offset:([+-]?\d+)\]"#, options: .caseInsensitive)
        let ns = text as NSString
        let offsetMatch = offsetRE.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
        let offset = offsetMatch.flatMap { Double(ns.substring(with: $0.range(at: 1))) }.map { $0 / 1000 } ?? 0
        var values: [(Double, String)] = []
        for raw in text.components(separatedBy: .newlines) {
            let row = raw as NSString
            let matches = time.matches(in: raw, range: NSRange(location: 0, length: row.length))
            guard let last = matches.last else { continue }
            let content = row.substring(from: last.range.location + last.range.length).trimmingCharacters(in: .whitespaces)
            for match in matches {
                let minutes = Double(row.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(row.substring(with: match.range(at: 2))) ?? 0
                values.append((max(0, minutes * 60 + seconds + offset), content))
            }
        }
        let sorted = values.enumerated().sorted { $0.element.0 == $1.element.0 ? $0.offset < $1.offset : $0.element.0 < $1.element.0 }
        return Lyrics(lines: sorted.enumerated().map { LyricLine(id: $0.offset, time: $0.element.element.0, text: $0.element.element.1) }, plain: text)
    }
    func active(at time: Double) -> Int? { lines.last(where: { $0.time <= time })?.id }
}

func clockText(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "0:00" }
    let value = max(0, Int(seconds))
    return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) : String(format: "%d:%02d", value / 60, value % 60)
}

struct TransitionPlan {
    static func overlap(mode: TransitionMode, seconds: Double, remaining: Double, nextDuration: Double) -> Double {
        guard mode == .crossfade else { return 0 }
        return max(0, min(seconds, remaining / 2, nextDuration / 2))
    }
}
