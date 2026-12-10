// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI
import Carbon

@MainActor
final class GlobalHotkeys: ObservableObject {
    @Published private(set) var error: String?
    private var refs: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private var configuration = ""
    var onAction: ((PlayerAction) -> Void)?
    static let actions: [PlayerAction] = [.playPause, .previous, .next]
    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard result == noErr, id.signature == 0x534A4854, id.id < 3 else { return OSStatus(eventNotHandledErr) }
            let hotkeys = Unmanaged<GlobalHotkeys>.fromOpaque(context).takeUnretainedValue()
            let index = Int(id.id)
            Task { @MainActor in hotkeys.onAction?(GlobalHotkeys.actions[index]) }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func update(_ preferences: Preferences) {
        let signature = String(preferences.globalEnabled) + Self.actions.map { preferences.globalBinding($0).label + String(preferences.globalBinding($0).keyCode ?? 0) }.joined()
        guard configuration != signature else { return }
        configuration = signature
        refs.forEach { UnregisterEventHotKey($0) }; refs = []; error = nil
        guard preferences.globalEnabled else { return }
        for (index, action) in Self.actions.enumerated() {
            let binding = preferences.globalBinding(action)
            guard let code = binding.keyCode else { continue }
            var modifiers: UInt32 = 0
            if binding.command { modifiers |= UInt32(cmdKey) }; if binding.shift { modifiers |= UInt32(shiftKey) }
            if binding.option { modifiers |= UInt32(optionKey) }; if binding.control { modifiers |= UInt32(controlKey) }
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(code, modifiers, EventHotKeyID(signature: 0x534A4854, id: UInt32(index)), GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref { refs.append(ref) }
            else { error = "「\(action.title)」全局快捷键无法注册，可能已被其他应用占用。" }
        }
    }
    func stop() { refs.forEach { UnregisterEventHotKey($0) }; refs = []; if let handler { RemoveEventHandler(handler) }; handler = nil }
}

struct GlobalShortcutSettings: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var hotkeys: GlobalHotkeys
    @State private var recording: PlayerAction?
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("启用全局播放快捷键", isOn: $preferences.globalEnabled).softFocus().font(.system(size: 12))
            if preferences.globalEnabled {
                HStack {
                    ForEach(GlobalHotkeys.actions) { action in
                        Button { recording = action; error = nil } label: {
                            VStack(spacing: 4) {
                                Text(action.title).font(.system(size: 10))
                                Text(recording == action ? "请按组合键…" : preferences.globalBinding(action).label).font(.system(size: 10, design: .monospaced))
                            }.frame(maxWidth: .infinity)
                        }.buttonStyle(QuietButtonStyle())
                    }
                }
            }
            if let error = error ?? hotkeys.error { Text(error).font(.caption2).foregroundStyle(.red) }
        }.padding(.horizontal, 22).padding(.bottom, 12)
            .background(ShortcutRecorder(active: recording != nil) { binding in
                guard let action = recording else { return }
                guard let binding else { recording = nil; return }
                guard binding.command || binding.control || binding.option else { error = "全局快捷键需要 Command、Control 或 Option 修饰键"; return }
                guard !GlobalHotkeys.actions.contains(where: { $0 != action && preferences.globalBinding($0) == binding }) else { error = "全局快捷键重复"; return }
                preferences.globalBindings[action.rawValue] = binding; recording = nil
            })
    }
}
