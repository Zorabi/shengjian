// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI
import Combine

struct LyricsPanel: View {
    let audio: AudioPlayer
    @EnvironmentObject private var model: AppModel
    @State private var showOptions = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("歌词").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                SymbolButton(symbol: "slider.horizontal.3", title: "歌词显示选项") { showOptions.toggle() }
                    .popover(isPresented: $showOptions) { LyricsOptions(preferences: model.preferences) }
                SymbolButton(symbol: "xmark", title: "关闭歌词") { model.showLyrics = false }
            }.padding(.leading, 24).padding(.trailing, 12).padding(.top, 12)
            HStack(spacing: 12) {
                CoverView(track: model.current, size: 48)
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.current?.title ?? "还未选择歌曲")
                        .font(.system(size: 15, weight: .semibold)).lineLimit(2)
                    Text(model.current?.artist ?? "选一首音乐，开始聆听")
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 20)
            Rectangle().fill(.primary.opacity(0.06)).frame(height: 1).padding(.horizontal, 24)
            if model.lyrics.lines.isEmpty {
                if model.lyrics.plain.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "text.quote").font(.system(size: 24, weight: .light)).foregroundStyle(.secondary)
                        Text(model.current == nil ? "歌词随音乐出现" : "暂无本地歌词").font(.system(size: 14, weight: .medium))
                        Text("支持同名 LRC 文件和内嵌歌词")
                            .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        Text(model.lyrics.plain).font(.system(size: 16)).foregroundStyle(.secondary)
                            .lineSpacing(8).frame(maxWidth: .infinity, alignment: .leading).padding(24)
                    }
                    Text("此歌词未包含时间信息").font(.system(size: 11)).foregroundStyle(.secondary).padding(.bottom, 16)
                }
            } else {
                LyricScroller(audio: audio)
                Text("点击歌词跳转播放")
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 14)
            }
        }.background(Color.surface.opacity(0.55))
    }
}

private struct LyricsOptions: View {
    @ObservedObject var preferences: Preferences
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("歌词显示").font(.system(size: 13, weight: .semibold))
            HStack {
                Text("当前句字号")
                Spacer()
                Text("\(Int(preferences.lyricSize))").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $preferences.lyricSize, in: 16...30, step: 1).accessibilityLabel("当前句字号").softFocus()
            Stepper(value: $preferences.lyricOffset, in: -60...60, step: 0.5) {
                Text(String(format: "时间偏移 %+.1f 秒", preferences.lyricOffset)).monospacedDigit()
            }
            Text("正值提前，负值延后").font(.system(size: 11)).foregroundStyle(.secondary)
            Button("恢复默认显示") { preferences.lyricSize = 20; preferences.lyricOffset = 0 }
                .buttonStyle(QuietButtonStyle())
        }.font(.system(size: 12)).padding(20).frame(width: 260)
    }
}

private struct LyricScroller: View {
    let audio: AudioPlayer
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var active: Int?
    @State private var following = true
    private var target: Int? { active ?? model.lyrics.lines.first?.id }
    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(model.lyrics.lines) { line in
                            LyricRow(text: line.text, current: line.id == active, size: model.preferences.lyricSize) {
                                following = true
                                audio.seek(max(0, line.time - model.preferences.lyricOffset))
                                model.updateNowPlaying()
                                move(proxy, to: line.id)
                            }.id(line.id)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, max(24, geometry.size.height / 2 - 30))
                    .background(LyricUserScrollObserver { following = false })
                }
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 20)
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 28)
                    }
                }
                .overlay(alignment: .bottom) {
                    if !following {
                        Button { following = true; move(proxy, to: target) } label: {
                            Label("回到当前歌词", systemImage: "scope").font(.system(size: 12, weight: .medium))
                        }.buttonStyle(QuietButtonStyle())
                            .background(.regularMaterial, in: Capsule()).padding(.bottom, 8)
                    }
                }
                .onChange(of: target, initial: true) { _, value in if following { move(proxy, to: value) } }
                .onChange(of: model.lyrics.lines) { _, _ in reset(proxy) }
                .onChange(of: model.preferences.lyricOffset) { _, _ in updateActive() }
                .onChange(of: model.preferences.lyricSize) { _, _ in if following { move(proxy, to: target) } }
                .onReceive(audio.$position.map { model.lyrics.active(at: $0 + model.preferences.lyricOffset) }.removeDuplicates()) { active = $0 }
            }
        }
    }
    private func updateActive() { active = model.lyrics.active(at: audio.position + model.preferences.lyricOffset) }
    private func reset(_ proxy: ScrollViewProxy) {
        following = true; updateActive()
        move(proxy, to: target, animated: false)
    }
    private func move(_ proxy: ScrollViewProxy, to id: Int?, animated: Bool = true) {
        guard let id else { return }
        withAnimation(animated && !reduceMotion ? .easeInOut(duration: 0.24) : nil) { proxy.scrollTo(id, anchor: .center) }
    }
}

private struct LyricRow: View {
    let text: String
    let current: Bool
    let size: Double
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var content: String { text.isEmpty ? "♪" : text }
    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                Capsule().fill(current ? highlight : .clear).frame(width: 3, height: 18)
                ZStack(alignment: .leading) {
                    // Reserve the larger text's space so a new active line never shifts the layout.
                    Text(content).font(.system(size: size, weight: .semibold)).hidden().accessibilityHidden(true)
                    Text(content).font(.system(size: current ? size : max(14, size - 2), weight: current ? .semibold : .regular))
                        .foregroundStyle(current ? highlight : Color.secondary)
                }.lineSpacing(6).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.vertical, 4)
        }.buttonStyle(QuietButtonStyle())
            .accessibilityLabel(content).accessibilityAddTraits(current ? [.isSelected] : [])
    }
    private var highlight: Color { scheme == .dark ? Color(red: 0.94, green: 0.67, blue: 0.51) : .accent }
}

/// Native live-scroll notifications distinguish user browsing from scrollTo animations.
struct LyricUserScrollObserver: NSViewRepresentable {
    var onBrowse: () -> Void
    func makeNSView(context: Context) -> Probe { let view = Probe(); view.onBrowse = onBrowse; return view }
    func updateNSView(_ view: Probe, context: Context) { view.onBrowse = onBrowse; view.attach() }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.disconnect() }
    final class Probe: NSView {
        var onBrowse: (() -> Void)?
        private weak var observed: NSScrollView?
        private var token: NSObjectProtocol?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
        func attach() {
            DispatchQueue.main.async { [weak self] in
                guard let self, let scroll = self.enclosingScrollView, self.observed !== scroll else { return }
                self.disconnect(); self.observed = scroll
                self.token = NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in self?.onBrowse?() }
            }
        }
        func disconnect() { if let token { NotificationCenter.default.removeObserver(token) }; token = nil; observed = nil }
        deinit { if let token { NotificationCenter.default.removeObserver(token) } }
    }
}
