// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import Foundation

enum AlbumGrouping {
    static func key(owner: String, title: String) -> String { ArtistNames.key(owner) + "\u{0}" + ArtistNames.key(title) }
    static func collections(for tracks: [Track]) -> [LibraryCollection] {
        var groups: [String: [Track]] = [:]
        var owners: [String: String] = [:]
        for album in Dictionary(grouping: tracks, by: { ArtistNames.key($0.album) }).values {
            // Explicit album artists and solo credits are evidence of ownership.
            // A duet joins an existing owner only when exactly one contributor matches.
            let anchors = Set(album.compactMap { track -> String? in
                if let owner = track.albumArtistName { return ArtistNames.key(owner) }
                return track.artists.count == 1 ? ArtistNames.key(track.artists[0]) : nil
            })
            for track in album {
                let candidates = track.artists.filter { anchors.contains(ArtistNames.key($0)) }
                let owner = track.albumArtistName ?? (candidates.count == 1 ? candidates[0] : track.artist)
                let id = key(owner: owner, title: track.album)
                owners[id] = owner
                groups[id, default: []].append(track)
            }
        }
        return groups.map { id, items in
            let title = items.first?.album ?? "未知专辑"
            let credits = Set(items.map(\.artist)).sorted().joined(separator: " ")
            return LibraryCollection(key: id, title: title, tracks: items, searchText: title + " " + (owners[id] ?? "") + " " + credits)
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.key < $1.key : order == .orderedAscending
        }
    }
}
