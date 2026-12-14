// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import Foundation

struct ArtistCollection {
    let key: String
    let name: String
    var tracks: [Track]
}

enum ArtistNames {
    // Split Chinese collaboration credits, while keeping Latin band names and AC/DC intact.
    private static let separator = try! NSRegularExpression(pattern: #"(?<=\p{Han})\s*[&＆]\s*(?=\p{Han})|\s+[/／]\s+|(?<=\p{Han})[/／]|[/／](?=\p{Han})|[、;；\x00]|\s+(?:feat\.?|ft\.?|featuring)\s+"#, options: .caseInsensitive)
    static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }
    static func names(in values: [String]) -> [String] {
        var seen = Set<String>()
        return values.flatMap { value in
            separator.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "\u{0}").components(separatedBy: "\u{0}")
        }.compactMap { part in
            let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(key(name)).inserted else { return nil }
            return name
        }
    }
    static func collections(for tracks: [Track]) -> [ArtistCollection] {
        var groups: [String: ArtistCollection] = [:]
        for track in tracks {
            for name in track.artists {
                let id = key(name)
                if groups[id] == nil { groups[id] = ArtistCollection(key: id, name: name, tracks: []) }
                groups[id]!.tracks.append(track)
            }
        }
        return groups.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
