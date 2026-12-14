// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import Foundation

/// Bounded FLAC metadata reader (RFC 9639, sections 8.6 and 8.8).
/// https://www.rfc-editor.org/rfc/rfc9639.html
struct FLACMetadata {
    var fields: [String: String] = [:]
    var picture: Data?
    var artists: [String] = []
    static func read(_ url: URL, includePicture: Bool = false) -> FLACMetadata {
        guard url.pathExtension.lowercased() == "flac", let file = try? FileHandle(forReadingFrom: url) else { return FLACMetadata() }
        defer { try? file.close() }
        guard (try? file.read(upToCount: 4)) == Data("fLaC".utf8) else { return FLACMetadata() }
        var result = FLACMetadata()
        // Restrict aggregate metadata work for malformed or deliberately oversized inputs.
        var budget = 32 * 1024 * 1024
        for _ in 0..<256 {
            guard let header = try? file.read(upToCount: 4), header.count == 4 else { break }
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            guard length <= budget else { break }
            budget -= length
            let type = header[0] & 0x7f
            if type == 4 || (type == 6 && includePicture) {
                guard let data = try? file.read(upToCount: length), data.count == length else { break }
                if type == 4 {
                    let values = commentValues(data)
                    result.fields = values.mapValues { $0.joined(separator: "、") }
                    result.artists = values["ARTIST"] ?? []
                }
                else if result.picture == nil { result.picture = pictureData(data) }
            } else {
                guard let offset = try? file.offset() else { break }
                do { try file.seek(toOffset: offset + UInt64(length)) } catch { break }
            }
            if header[0] & 0x80 != 0 { break }
        }
        return result
    }
    static func comments(_ data: Data) -> [String: String] {
        commentValues(data).mapValues { $0.joined(separator: "、") }
    }
    static func commentValues(_ data: Data) -> [String: [String]] {
        var reader = ByteReader(data: data)
        guard let vendorLength = reader.integer(littleEndian: true), reader.take(vendorLength) != nil,
              let count = reader.integer(littleEndian: true), count <= 10000 else { return [:] }
        var result: [String: [String]] = [:]
        for _ in 0..<count {
            guard let length = reader.integer(littleEndian: true), let bytes = reader.take(length),
                  let text = String(data: bytes, encoding: .utf8), let equal = text.firstIndex(of: "=") else { break }
            let key = String(text[..<equal]).uppercased()
            let value = String(text[text.index(after: equal)...])
            result[key, default: []].append(value)
        }
        return result
    }
    private static func pictureData(_ data: Data) -> Data? {
        var reader = ByteReader(data: data)
        guard reader.integer() != nil, let mimeLength = reader.integer(), let mime = reader.take(mimeLength),
              String(data: mime, encoding: .utf8) != "-->",
              let descriptionLength = reader.integer(), reader.take(descriptionLength) != nil else { return nil }
        for _ in 0..<4 { guard reader.integer() != nil else { return nil } }
        guard let length = reader.integer() else { return nil }
        return reader.take(length)
    }
}
private struct ByteReader {
    let data: Data
    var offset = 0
    mutating func take(_ count: Int) -> Data? {
        guard count >= 0, offset <= data.count, count <= data.count - offset else { return nil }
        defer { offset += count }
        return data.subdata(in: offset..<(offset + count))
    }
    mutating func integer(littleEndian: Bool = false) -> Int? {
        guard let value = take(4) else { return nil }
        let bytes = littleEndian ? Array(value.reversed()) : Array(value)
        return bytes.reduce(0) { ($0 << 8) | Int($1) }
    }
}
