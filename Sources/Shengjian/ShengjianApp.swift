// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI

@main
struct ShengjianApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = makeApplicationModel()
    var body: some Scene {
        Window("声间", id: "main") {
            MainView().environmentObject(model)
                .onAppear { delegate.model = model; delegate.installKeyboardMonitor() }
        }
        .defaultSize(width: 1120, height: 730)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .newItem) {
                actionButton(.addFolder)
                actionButton(.newPlaylist)
            }
            CommandMenu("播放") {
                ForEach([PlayerAction.playPause, .previous, .next, .backward, .forward, .volumeUp, .volumeDown, .mute, .shuffle, .repeatMode, .favorite]) { action in actionButton(action) }
            }
            CommandMenu("浏览") {
                ForEach([PlayerAction.search, .queue, .lyrics]) { action in actionButton(action) }
                Divider()
                Button("全部音乐") { model.navigate("songs") }.keyboardShortcut("1", modifiers: .command)
                Button("我的收藏") { model.navigate("favorites") }.keyboardShortcut("2", modifiers: .command)
            }
        }
        Settings { SettingsView().environmentObject(model) }
    }
    @ViewBuilder
    private func actionButton(_ action: PlayerAction) -> some View {
        let binding = model.preferences.binding(action)
        if binding.modifiers.isEmpty {
            Button(action.title) { model.perform(action) }
        } else {
            Button(action.title) { model.perform(action) }.keyboardShortcut(binding.equivalent, modifiers: binding.modifiers)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    private var monitor: Any?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { sender.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title == "声间" })?.makeKeyAndOrderFront(nil) }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { model?.shutdown() }
    func installKeyboardMonitor() {
        guard monitor == nil else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowClosing(_:)), name: NSWindow.willCloseNotification, object: nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let model = self.model, !event.isARepeat,
                  event.window?.title == "声间",
                  !(event.window?.firstResponder is NSTextView), !(event.window?.firstResponder is NSTextField),
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return event }
            if let action = PlayerAction.allCases.first(where: { model.preferences.binding($0).modifiers.isEmpty && model.preferences.binding($0).key == event.charactersIgnoringModifiers }) {
                model.perform(action); return nil
            }
            return event
        }
    }
    @objc private func windowClosing(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window.title == "声间", let model else { return }
        if !model.preferences.continueOnClose && (model.audio.isPlaying || model.audio.isLoading) { model.audio.pause(); model.updateNowPlaying() }
        model.persist()
    }
}

@MainActor
private func makeApplicationModel() -> AppModel {
    #if DEBUG
    // An isolated, opt-in UI validation environment; never uses the personal library.
    let qaRoot = ProcessInfo.processInfo.environment["SHENGJIAN_UI_TEST_ROOT"] ?? (Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true ? Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("fixtures").path : nil)
    if let root = qaRoot {
        let directory = URL(fileURLWithPath: root)
        let database = directory.appendingPathComponent("ui-test.sqlite")
        if !FileManager.default.fileExists(atPath: database.path) {
            do {
                let folder = directory.appendingPathComponent("Music")
                var state = LibraryState()
                state.folders = [MusicFolder(url: folder, bookmark: try folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))]
                try LibraryStore(url: database).save(state)
            } catch { NSLog("UI test state: %@", error.localizedDescription) }
        }
        return AppModel(preferences: Preferences(defaults: UserDefaults(suiteName: "dongx.shengjian.ui-test")!), storageURL: database)
    }
    #endif
    return AppModel()
}
