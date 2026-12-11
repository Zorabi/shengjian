// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI

struct PlaybackBar: View {
    let audio: AudioPlayer
    @EnvironmentObject private var model: AppModel
    @State private var playing = false
    @State private var loading = false
    var body: some View {
        HStack(spacing: 20) {
            HStack(spacing: 12) {
                CoverView(track: model.current, size: 52)
                VStack(alignment: .leading, spacing: 5) {
                    Text(model.current?.title ?? "此刻，听点什么").font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(model.current?.artist ?? "选择一首音乐，开始播放").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let track = model.current {
                    SymbolButton(symbol: model.library.favorites.contains(track.id) ? "heart.fill" : "heart", title: "收藏当前歌曲", active: model.library.favorites.contains(track.id)) { model.favorite(track) }
                }
            }.frame(width: 240)
            VStack(spacing: 5) {
                HStack(spacing: 14) {
                    Menu {
                        ForEach(PlaybackOrder.allCases, id: \.rawValue) { order in
                            Button { model.setPlaybackOrder(order) } label: {
                                Label(order.title, systemImage: order.symbol)
                            }
                        }
                    } label: {
                        Image(systemName: model.playbackOrder.symbol).font(.system(size: 14)).frame(width: 26, height: 26)
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.horizontal, 6)
                    .softFocus().help("播放顺序：\(model.playbackOrder.title)，点击更改")
                    .accessibilityLabel("播放顺序：\(model.playbackOrder.title)")
                    SymbolButton(symbol: "backward.end.fill", title: "上一首") { model.previous() }
                    Button { model.togglePlayback() } label: {
                        Group {
                            if loading { ProgressView().controlSize(.small).tint(.white) }
                            else { Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 17, weight: .semibold)) }
                        }.frame(width: 26, height: 26)
                    }.buttonStyle(QuietButtonStyle(prominent: true)).help("播放／暂停").accessibilityLabel(loading ? "取消准备播放" : playing ? "暂停" : "播放").softFocus()
                    SymbolButton(symbol: "forward.end.fill", title: "下一首") { model.next() }
                    Color.clear.frame(width: 38, height: 26).accessibilityHidden(true)
                }
                PlaybackProgress(audio: audio)
            }.frame(maxWidth: .infinity)
            HStack(spacing: 4) {
                SymbolButton(symbol: model.preferences.volume == 0 ? "speaker.slash" : "speaker.wave.2", title: "静音") { model.perform(.mute) }
                Slider(value: Binding(get: { model.preferences.volume }, set: { model.preferences.volume = $0 }), in: 0...1).controlSize(.mini).frame(width: 64).accessibilityLabel("音量").softFocus()
                SymbolButton(symbol: "quote.bubble", title: "歌词", active: model.showLyrics) { model.perform(.lyrics) }
                SymbolButton(symbol: "list.bullet", title: "播放队列", active: model.showQueue) { model.perform(.queue) }
            }
        }.padding(.horizontal, 22).padding(.vertical, 14).frame(height: 98)
            .background(Color.surface.opacity(0.7))
            .onReceive(audio.$isPlaying.removeDuplicates()) { playing = $0 }
            .onReceive(audio.$isLoading.removeDuplicates()) { loading = $0 }
    }
}

private struct PlaybackProgress: View {
    @ObservedObject var audio: AudioPlayer
    @EnvironmentObject private var model: AppModel
    @State private var dragging = false
    @State private var seekValue = 0.0
    var body: some View {
                HStack(spacing: 8) {
                    Text(clockText(dragging ? seekValue : audio.position)).frame(width: 40, alignment: .trailing)
                    Slider(value: Binding(get: { dragging ? seekValue : audio.position }, set: { seekValue = $0 }), in: 0...max(1, audio.duration), onEditingChanged: { editing in
                        if editing { seekValue = audio.position; dragging = true }
                        else { dragging = false; audio.seek(seekValue); model.updateNowPlaying() }
                    }).controlSize(.mini).disabled(model.current == nil).accessibilityLabel("播放进度").softFocus()
                    Text(clockText(audio.duration.rounded())).frame(width: 40, alignment: .leading)
                }.font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary)
    }
}

struct QueuePanel: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection = Set<String>()
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("播放队列").font(.system(size: 16, weight: .semibold))
                Text("\(model.library.queue.count)").font(.caption).foregroundStyle(.secondary)
                Spacer()
                SymbolButton(symbol: "xmark", title: "关闭队列") { model.showQueue = false }
            }.padding(18)
            if model.library.queue.isEmpty {
                ContentUnavailableView("队列为空", systemImage: "list.bullet", description: Text("播放音乐或将歌曲加入队列。"))
            } else {
                MusicTable(entries: model.library.queue.enumerated().compactMap { index, id in
                    model.trackMap[id].map { MusicEntry(id: String(index), track: $0) }
                }, favorites: model.library.favorites, currentID: String(model.library.queueIndex), compact: true, canReorder: true,
                           selection: $selection,
                           play: { if let index = Int($0) { model.playQueue(at: index) } },
                           favorite: { model.favorite($0) },
                           menu: { entry in
                    let menu = NSMenu()
                    if let index = Int(entry.id) {
                        menu.addItem(ActionMenuItem("播放") { model.playQueue(at: index) })
                        menu.addItem(ActionMenuItem("从队列移除") { model.removeQueue(at: index) })
                        if index > 0 { menu.addItem(ActionMenuItem("上移") { model.moveQueue(from: IndexSet(integer: index), to: index - 1) }) }
                        if index < model.library.queue.count - 1 { menu.addItem(ActionMenuItem("下移") { model.moveQueue(from: IndexSet(integer: index), to: index + 2) }) }
                    }
                    return menu
                }, remove: { ids in for index in ids.compactMap({ Int($0) }).sorted(by: >) { model.removeQueue(at: index) } },
                           move: { model.moveQueue(from: $0, to: $1) })

            }
            HStack {
                Text("拖动排序 · 双击播放").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Button("清空") { model.clearQueue() }.buttonStyle(QuietButtonStyle()).disabled(model.library.queue.isEmpty)
            }.padding(12)
        }.background(Color.primary.opacity(0.015))
    }
}
