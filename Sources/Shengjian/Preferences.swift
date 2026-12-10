// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI

enum PlayerAction: String, CaseIterable, Identifiable, Codable {
    case playPause, previous, next, backward, forward, volumeUp, volumeDown, mute, search, addFolder, newPlaylist, favorite, queue, lyrics, shuffle, repeatMode
    var id: String { rawValue }
    var title: String {
        switch self {
        case .playPause: "播放／暂停"; case .previous: "上一首"; case .next: "下一首"
        case .backward: "快退 5 秒"; case .forward: "快进 5 秒"; case .volumeUp: "增加音量"; case .volumeDown: "降低音量"
        case .mute: "静音"; case .search: "搜索音乐"; case .addFolder: "添加音乐文件夹"; case .newPlaylist: "新建播放列表"
        case .favorite: "收藏当前歌曲"; case .queue: "显示播放队列"; case .lyrics: "显示歌词"; case .shuffle: "切换随机播放"; case .repeatMode: "切换播放顺序"
        }
    }
    var defaultBinding: KeyBinding {
        switch self {
        case .playPause: .init(key: " ", command: false)
        case .previous: .init(key: "←"); case .next: .init(key: "→")
        case .backward: .init(key: "←", option: true); case .forward: .init(key: "→", option: true)
        case .volumeUp: .init(key: "↑"); case .volumeDown: .init(key: "↓")
        case .mute: .init(key: "m", shift: true); case .search: .init(key: "f")
        case .addFolder: .init(key: "o", shift: true); case .newPlaylist: .init(key: "n")
        case .favorite: .init(key: "l"); case .queue: .init(key: "q", shift: true)
        case .lyrics: .init(key: "l", shift: true); case .shuffle: .init(key: "s", shift: true)
        case .repeatMode: .init(key: "r", shift: true)
        }
    }
}
struct KeyBinding: Codable, Equatable {
    var key: String
    var keyCode: UInt32? = nil
    var command = true
    var shift = false
    var option = false
    var control = false
    static func == (lhs: KeyBinding, rhs: KeyBinding) -> Bool { lhs.key == rhs.key && lhs.command == rhs.command && lhs.shift == rhs.shift && lhs.option == rhs.option && lhs.control == rhs.control }
    var modifiers: EventModifiers {
        var value: EventModifiers = []
        if command { value.insert(.command) }; if shift { value.insert(.shift) }
        if option { value.insert(.option) }; if control { value.insert(.control) }
        return value
    }
    var equivalent: KeyEquivalent {
        switch key { case "←": .leftArrow; case "→": .rightArrow; case "↑": .upArrow; case "↓": .downArrow; default: KeyEquivalent(key.first ?? " ") }
    }
    var label: String { (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "") + (key == " " ? "空格" : key.uppercased()) }
}

@MainActor
final class Preferences: ObservableObject {
    private let defaults: UserDefaults
    @Published var theme: String { didSet { defaults.set(theme, forKey: "theme") } }
    @Published var transition: String { didSet { defaults.set(transition, forKey: "transition") } }
    @Published var fadeSeconds: Double { didSet { defaults.set(fadeSeconds, forKey: "fadeSeconds") } }
    @Published var lyricOffset: Double { didSet { defaults.set(lyricOffset, forKey: "lyricOffset") } }
    @Published var lyricSize: Double { didSet { defaults.set(lyricSize, forKey: "lyricSize") } }
    @Published var volume: Double { didSet { defaults.set(volume, forKey: "volume") } }
    @Published var restoreQueue: Bool { didSet { defaults.set(restoreQueue, forKey: "restoreQueue") } }
    @Published var continueOnClose: Bool { didSet { defaults.set(continueOnClose, forKey: "continueOnClose") } }
    @Published var manualFade: Bool { didSet { defaults.set(manualFade, forKey: "manualFade") } }
    @Published var shuffle: Bool { didSet { defaults.set(shuffle, forKey: "shuffle") } }
    @Published var repeatRaw: String { didSet { defaults.set(repeatRaw, forKey: "repeat") } }
    @Published var globalEnabled: Bool { didSet { defaults.set(globalEnabled, forKey: "globalEnabled") } }
    @Published var globalBindings: [String: KeyBinding] { didSet { if let data = try? JSONEncoder().encode(globalBindings) { defaults.set(data, forKey: "globalBindings") } } }
    @Published var bindings: [String: KeyBinding] { didSet { if let data = try? JSONEncoder().encode(bindings) { defaults.set(data, forKey: "bindings") } } }
    var colorScheme: ColorScheme? { theme == "浅色" ? .light : theme == "深色" ? .dark : nil }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["theme": "跟随系统", "transition": "gapless", "fadeSeconds": 4.0, "lyricOffset": 0.0, "lyricSize": 22.0, "volume": 0.75, "restoreQueue": true, "continueOnClose": true, "manualFade": false, "shuffle": false, "repeat": "off"])
        theme = defaults.string(forKey: "theme")!; transition = defaults.string(forKey: "transition")!
        fadeSeconds = defaults.double(forKey: "fadeSeconds"); lyricOffset = defaults.double(forKey: "lyricOffset")
        lyricSize = defaults.double(forKey: "lyricSize"); volume = defaults.double(forKey: "volume")
        restoreQueue = defaults.bool(forKey: "restoreQueue"); continueOnClose = defaults.bool(forKey: "continueOnClose")
        manualFade = defaults.bool(forKey: "manualFade"); shuffle = defaults.bool(forKey: "shuffle")
        repeatRaw = defaults.string(forKey: "repeat")!
        globalEnabled = defaults.bool(forKey: "globalEnabled")
        globalBindings = defaults.data(forKey: "globalBindings").flatMap { try? JSONDecoder().decode([String: KeyBinding].self, from: $0) } ?? [:]
        bindings = defaults.data(forKey: "bindings").flatMap { try? JSONDecoder().decode([String: KeyBinding].self, from: $0) } ?? [:]
    }
    func globalBinding(_ action: PlayerAction) -> KeyBinding {
        globalBindings[action.rawValue] ?? KeyBinding(key: action == .playPause ? " " : action == .previous ? "←" : "→", keyCode: action == .playPause ? 49 : action == .previous ? 123 : 124, command: true, option: true, control: true)
    }
    func binding(_ action: PlayerAction) -> KeyBinding { bindings[action.rawValue] ?? action.defaultBinding }
    func set(_ binding: KeyBinding, for action: PlayerAction) -> String? {
        if let other = PlayerAction.allCases.first(where: { $0 != action && self.binding($0) == binding }) { return "已用于「\(other.title)」" }
        if binding.command && !binding.option && !binding.control && !binding.shift && ["q", "w", ",", "h", "c", "v", "x", "a", "z", "1", "2"].contains(binding.key) { return "此快捷键由系统或文本编辑使用" }
        guard binding.command || binding.option || binding.control || binding.key == " " else { return "请至少使用 Command、Option 或 Control 修饰键" }
        bindings[action.rawValue] = binding
        return nil
    }
}
