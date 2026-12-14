// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        TabView {
            GeneralSettings(preferences: model.preferences).tabItem { Label("通用", systemImage: "gearshape") }
            LibrarySettings().tabItem { Label("音乐库", systemImage: "folder") }
            PlaybackSettings(preferences: model.preferences).tabItem { Label("播放", systemImage: "play.circle") }
            AppearanceSettings(preferences: model.preferences).tabItem { Label("外观与歌词", systemImage: "paintbrush") }
            VStack(spacing: 0) { ShortcutSettings(preferences: model.preferences); GlobalShortcutSettings(preferences: model.preferences, hotkeys: model.hotkeys) }.tabItem { Label("快捷键", systemImage: "keyboard") }
        }.background(SettingsWindowIdentity()).frame(width: 640, height: 480).padding(10).tint(.accent).preferredColorScheme(model.preferences.colorScheme)
    }
}
private struct GeneralSettings: View {
    @ObservedObject var preferences: Preferences
    var body: some View {
        Form {
            Section("启动与窗口") {
                Toggle("启动时恢复队列与播放位置", isOn: $preferences.restoreQueue).softFocus()
                Text("恢复后保持暂停，由你决定何时开始播放。").font(.caption).foregroundStyle(.secondary)
                Toggle("关闭主窗口后继续播放", isOn: $preferences.continueOnClose).softFocus()
            }
            Section("关于声间") {
                LabeledContent("版本", value: "0.1.13")
                LabeledContent("支持系统", value: "macOS 14 及以上")
                Text("Copyright (c) 2026 dongx\nGNU Affero General Public License v3.0").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }.formStyle(.grouped)
    }
}
private struct LibrarySettings: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("音乐文件夹").font(.headline)
            Text("只读取原文件。移除文件夹不会删除磁盘上的音乐。").font(.caption).foregroundStyle(.secondary)
            List {
                ForEach(model.library.folders) { folder in
                    HStack {
                        Image(systemName: folder.available ? "folder" : "externaldrive.badge.exclamationmark").foregroundStyle(Color.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(folder.url.lastPathComponent).font(.system(size: 12, weight: .medium))
                            Text(folder.url.path).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            if !folder.available { Text("暂时不可用，已保留音乐记录").font(.caption2).foregroundStyle(.orange) }
                        }
                        Spacer()
                        Button("移除") { model.removeFolder(folder) }.buttonStyle(QuietButtonStyle())
                    }.padding(.vertical, 6)
                }
            }.listStyle(.inset).overlay { if model.library.folders.isEmpty { ContentUnavailableView("尚未添加文件夹", systemImage: "folder") } }
            HStack {
                Button("添加文件夹…") { model.addFolders() }.buttonStyle(QuietButtonStyle(prominent: true))
                Spacer()
                if model.scanning { ProgressView().controlSize(.small); Text("已扫描 \(model.scanCount) 首").font(.caption) }
                Button("重新扫描") { model.scan() }.buttonStyle(QuietButtonStyle()).disabled(model.scanning || model.library.folders.isEmpty)
            }
        }.padding(24)
    }
}
private struct PlaybackSettings: View {
    @ObservedObject var preferences: Preferences
    var body: some View {
        Form {
            Section("歌曲衔接") {
                Picker("连续播放模式", selection: $preferences.transition) {
                    ForEach(TransitionMode.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }.pickerStyle(.segmented).softFocus()
                Text(preferences.transition == "gapless" ? "按照音频时间衔接歌曲，适合现场录音和连续专辑。" : "在前一首结束前开始下一首，两首歌曲平滑交替。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("淡化时长")
                    Slider(value: $preferences.fadeSeconds, in: 1...12, step: 0.5).accessibilityLabel("淡化时长").softFocus()
                    Text(String(format: "%.1f 秒", preferences.fadeSeconds)).monospacedDigit().frame(width: 52)
                }.disabled(preferences.transition != "crossfade")
                Toggle("手动切歌也使用短淡化", isOn: $preferences.manualFade).softFocus()
                Text("短歌曲的重叠时长自动限制为歌曲时长的一半。").font(.caption).foregroundStyle(.secondary)
            }
            Section("音量") {
                Slider(value: $preferences.volume, in: 0...1) { Text("播放器音量") }.softFocus()
            }
        }.formStyle(.grouped)
    }
}
private struct AppearanceSettings: View {
    @ObservedObject var preferences: Preferences
    var body: some View {
        Form {
            Section("外观") {
                Picker("主题", selection: $preferences.theme) { ForEach(["跟随系统", "浅色", "深色"], id: \.self) { Text($0) } }.softFocus()
            }
            Section("本地歌词") {
                HStack {
                    Text("歌词字号")
                    Slider(value: $preferences.lyricSize, in: 16...30, step: 1).accessibilityLabel("歌词字号").softFocus()
                    Text("\(Int(preferences.lyricSize))").monospacedDigit().frame(width: 30)
                }
                HStack {
                    Text("时间偏移")
                    Spacer()
                    Stepper(value: $preferences.lyricOffset, in: -60...60, step: 0.5) { Text(String(format: "%+.1f 秒", preferences.lyricOffset)).monospacedDigit() }.fixedSize()
                }
                Text("正值使歌词提前，负值使歌词延后。优先读取同名 LRC 文件，其次读取内嵌歌词。").font(.caption).foregroundStyle(.secondary)
                Button("重置歌词偏移") { preferences.lyricOffset = 0 }.buttonStyle(QuietButtonStyle())
            }
        }.formStyle(.grouped)
    }
}
struct ShortcutSettings: View {
    @ObservedObject var preferences: Preferences
    @State private var recording: PlayerAction?
    @State private var message: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("应用快捷键").font(.headline)
                Spacer()
                Button("恢复默认") { preferences.bindings = [:]; message = nil }.buttonStyle(QuietButtonStyle())
            }
            Text("点击快捷键后按下新的组合键；Esc 取消。系统媒体键可在后台控制播放。").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(PlayerAction.allCases) { action in
                        HStack {
                            Text(action.title).font(.system(size: 12))
                            Spacer()
                            Button { recording = action; message = nil } label: {
                                Text(recording == action ? "请按快捷键…" : preferences.binding(action).label)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced)).frame(width: 136)
                            }.buttonStyle(QuietButtonStyle()).background(Color.primary.opacity(recording == action ? 0.1 : 0.04), in: RoundedRectangle(cornerRadius: 6))
                        }.padding(.vertical, 5)
                        Divider().opacity(0.4)
                    }
                }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.red) }
            Text("列表使用方向键选择、回车播放、Delete 移除；Tab 切换焦点；⌘, 打开设置。").font(.caption).foregroundStyle(.secondary)
        }.padding(22)
            .background(ShortcutRecorder(active: recording != nil) { binding in
                guard let action = recording else { return }
                if let binding { message = preferences.set(binding, for: action); if message == nil { recording = nil } }
                else { recording = nil }
            })
    }
}

struct ShortcutRecorder: NSViewRepresentable {
    var active: Bool
    var onKey: (KeyBinding?) -> Void
    func makeNSView(context: Context) -> RecorderView { RecorderView() }
    func updateNSView(_ view: RecorderView, context: Context) { view.active = active; view.onKey = onKey }
    final class RecorderView: NSView {
        var active = false
        var onKey: ((KeyBinding?) -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.active, event.window == self.window else { return event }
                if event.keyCode == 53 { self.onKey?(nil); return nil }
                let arrows: [UInt16: String] = [123: "←", 124: "→", 125: "↓", 126: "↑"]
                guard let key = arrows[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased(), key.count == 1 else { return nil }
                let flags = event.modifierFlags
                self.onKey?(KeyBinding(key: key, keyCode: UInt32(event.keyCode), command: flags.contains(.command), shift: flags.contains(.shift), option: flags.contains(.option), control: flags.contains(.control)))
                return nil
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

/// SwiftUI otherwise uses the selected tab name as the window's identity in switchers.
struct SettingsWindowIdentity: NSViewRepresentable {
    func makeNSView(context: Context) -> IdentityView { IdentityView() }
    func updateNSView(_ view: IdentityView, context: Context) { view.applyTitle() }
    final class IdentityView: NSView {
        private var observer: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.applyTitle() }
            }
            applyTitle()
        }
        func applyTitle() {
            guard let window else { return }
            if window.title != "声间设置" { window.title = "声间设置" }
            if window.miniwindowTitle != "声间设置" { window.miniwindowTitle = "声间设置" }
        }
        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}
