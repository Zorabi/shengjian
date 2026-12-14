// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI

struct MainView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection = Set<String>()
    @State private var playlistName = ""
    @FocusState private var searchFocused: Bool
    @Environment(\.openSettings) private var openSettings
    private var tracks: [Track] { model.visibleTracks }
    private var grouped: Bool { ["albums", "artists", "folders"].contains(model.destination) && model.group == nil && model.query.isEmpty }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebar.frame(width: 200)
                Rectangle().fill(.primary.opacity(0.07)).frame(width: 1)
                VStack(spacing: 0) {
                    header
                    if let issue = model.playbackIssue {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                            Text(issue).font(.system(size: 12)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            SymbolButton(symbol: "xmark", title: "关闭播放提示") { model.playbackIssue = nil }
                        }.padding(.leading, 12).padding(.vertical, 4)
                            .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                            .padding(.horizontal, 28).padding(.bottom, 12)
                    }
                    if model.library.folders.isEmpty { welcome }
                    else if grouped { collectionGrid }
                    else { trackList }
                    statusBar
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.showQueue || model.showLyrics {
                    Rectangle().fill(.primary.opacity(0.07)).frame(width: 1)
                    if model.showQueue { QueuePanel().frame(width: 290) }
                    else { LyricsPanel(audio: model.audio).frame(width: 310) }
                }
            }
            Divider()
            PlaybackBar(audio: model.audio)
        }
        .frame(minWidth: model.showQueue || model.showLyrics ? 1180 : 880, minHeight: 580)
        .background(Color.canvas)
        .tint(.accent)
        .preferredColorScheme(model.preferences.colorScheme)
        .onChange(of: model.searchRequest) { _, _ in searchFocused = true }
        .alert("声间", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) { Button("知道了", role: .cancel) { model.error = nil } } message: { Text(model.error ?? "") }
        .sheet(isPresented: $model.playlistPrompt) { playlistSheet }
        .onChange(of: model.destination) { _, _ in selection = [] }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.system(size: 24, weight: .medium)).foregroundStyle(Color.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("声间").font(.system(size: 21, weight: .semibold))
                    Text("SHENGJIAN").font(.system(size: 8, weight: .medium)).tracking(2).foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 18).padding(.top, 28).padding(.bottom, 24)
            SectionCaption(text: "音乐资料库").padding(.horizontal, 22).padding(.bottom, 4)
            nav("全部音乐", "music.note.list", "songs")
            nav("专辑", "square.stack", "albums")
            nav("歌手", "person.2", "artists")
            nav("文件夹", "folder", "folders")
            nav("我的收藏", "heart", "favorites")
            HStack {
                SectionCaption(text: "播放列表")
                Spacer()
                Button { model.renamePlaylist = nil; model.playlistPrompt = true } label: { Image(systemName: "plus").font(.system(size: 11)) }
                    .buttonStyle(QuietButtonStyle()).help("新建播放列表").accessibilityLabel("新建播放列表")
            }.padding(.leading, 22).padding(.trailing, 12).padding(.top, 20)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(model.library.playlists) { playlist in
                        nav(playlist.name, "music.note", playlist.id.uuidString)
                            .contextMenu {
                                Button("重命名") { model.renamePlaylist = playlist.id; playlistName = playlist.name; model.playlistPrompt = true }
                                Button("删除播放列表", role: .destructive) { model.deletePlaylist(playlist) }
                            }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                SymbolButton(symbol: "folder.badge.plus", title: "添加音乐文件夹") { model.addFolders() }
                Spacer()
                SymbolButton(symbol: "gearshape", title: "设置") { openSettings() }
            }.padding(12)
        }
        .background(Color.primary.opacity(0.025))
    }
    private func nav(_ name: String, _ symbol: String, _ id: String) -> some View {
        Button { model.navigate(id) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 14)).frame(width: 18).foregroundStyle(model.destination == id ? Color.accent : Color.secondary)
                Text(name).font(.system(size: 13, weight: model.destination == id ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
                if id == "songs" { Text("\(model.library.tracks.count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(model.destination == id ? Color.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(QuietButtonStyle()).padding(.horizontal, 6).focusEffectDisabled()
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                if model.group != nil {
                    SymbolButton(symbol: "chevron.left", title: "返回") { model.group = nil; model.groupKey = nil }
                }
                Spacer()
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索歌曲、歌手或专辑", text: $model.query).textFieldStyle(.plain).focused($searchFocused).focusEffectDisabled().accessibilityLabel("搜索音乐")
                        .onExitCommand { searchFocused = false }
                    if !model.query.isEmpty { Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("清除搜索") }
                }.padding(.horizontal, 12).padding(.vertical, 9).frame(width: 250)
                    .background(Color.primary.opacity(searchFocused ? 0.075 : 0.04), in: RoundedRectangle(cornerRadius: 9))
            }
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    SectionCaption(text: model.query.isEmpty ? "YOUR LOCAL COLLECTION" : "SEARCH RESULTS")
                    Text(model.query.isEmpty ? model.title : "搜索结果").font(.system(size: 30, weight: .semibold, design: .rounded)).lineLimit(1)
                    Text((model.query.isEmpty ? "\(tracks.count) 首音乐" : "找到 \(tracks.count) 首音乐") + " · " + model.sortDescription)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                if !model.library.tracks.isEmpty {
                    HStack(spacing: 10) {
                        Button { if let track = tracks.first(where: \.available) { model.play(track, in: tracks) } } label: {
                            Label("播放", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .semibold)).frame(height: 20)
                        }
                        .buttonStyle(QuietButtonStyle(prominent: true)).disabled(tracks.isEmpty)
                        if !grouped {
                            Menu {
                                Button { model.toggleRecentSort() } label: {
                                    if model.sort == "最近添加" && !model.sortAscending { Label("最近添加优先", systemImage: "checkmark") }
                                    else { Text("最近添加优先") }
                                }
                                if model.selectedPlaylist != nil {
                                    Button { model.setSort("列表顺序", ascending: true) } label: {
                                        if model.sort == "列表顺序" { Label("恢复列表顺序", systemImage: "checkmark") }
                                        else { Text("恢复列表顺序") }
                                    }
                                }
                                Divider()
                                Button("恢复默认列宽") { model.columnResetID = UUID() }
                            } label: {
                                Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium))
                                    .frame(width: 24, height: 36)
                            }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .softFocus().help("更多列表操作").accessibilityLabel("更多列表操作")
                        }
                    }

                }
            }
        }.padding(.horizontal, 28).padding(.top, 24).padding(.bottom, 24)
    }
    private var welcome: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(Color.accent.opacity(0.06)).frame(width: 150, height: 150)
                Circle().stroke(Color.accent.opacity(0.16), lineWidth: 1).frame(width: 112, height: 112)
                Image(systemName: "waveform").font(.system(size: 46, weight: .ultraLight)).foregroundStyle(Color.accent)
            }
            Text("让你的音乐，有个安静的去处").font(.system(size: 22, weight: .medium))
            Text("添加音乐文件夹，开始聆听。\n音乐保留在原处，声间为你整理。")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(6)
            Button { model.addFolders() } label: { Label("添加音乐文件夹", systemImage: "folder.badge.plus") }
                .buttonStyle(QuietButtonStyle(prominent: true)).padding(.top, 8)
            Text("MP3 · AAC · ALAC · FLAC · WAV · AIFF").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.top, 8)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var trackList: some View {
        Group {
            if tracks.isEmpty {
                ContentUnavailableView(model.scanning ? "正在整理音乐" : "这里还没有音乐", systemImage: model.scanning ? "waveform" : "music.note", description: Text(model.query.isEmpty ? "添加音乐文件夹，或将歌曲加入此播放列表。" : "试试其他歌曲名、歌手或专辑。"))
            } else {
                MusicTable(entries: tracks.map { MusicEntry(id: $0.id, track: $0) }, favorites: model.library.favorites, currentID: model.current?.id,
                           canReorder: model.selectedPlaylist != nil && model.sort == "列表顺序" && model.query.isEmpty,
                           sortField: model.sort, sortAscending: model.sortAscending, columnResetID: model.columnResetID,
                           selection: $selection,
                           play: { id in if let track = model.trackMap[id] { model.play(track, in: tracks) } },
                           favorite: { model.favorite($0) },
                           menu: { trackContextMenu($0.track, model: model) },
                           remove: { ids in if let playlist = model.selectedPlaylist { for id in ids { if let track = model.trackMap[id] { model.remove(track, from: playlist) } } } },
                           move: { model.movePlaylist(from: $0, to: $1) },
                           sortChanged: { model.setSort($0, ascending: $1) })
                    .padding(.horizontal, 24)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var collectionGrid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 22)], alignment: .leading, spacing: 24) {
                ForEach(collections, id: \.key) { item in
                    Button {
                        model.group = item.title; model.groupKey = item.key
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            if model.destination == "folders" {
                                RoundedRectangle(cornerRadius: 12).fill(Color.accent.opacity(0.08)).frame(height: 140).overlay { Image(systemName: "folder").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(Color.accent) }
                            } else { CoverView(track: item.track, size: 145).frame(maxWidth: .infinity) }
                            Text(item.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text("\(item.count) 首音乐").font(.system(size: 11)).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(QuietButtonStyle())
                }
            }.padding(.horizontal, 28).padding(.vertical, 12)
        }
    }
    private struct Collection { var key: String; var title: String; var count: Int; var track: Track? }
    private var collections: [Collection] {
        if model.destination == "folders" { return model.library.folders.map { folder in Collection(key: folder.id, title: folder.url.lastPathComponent, count: model.library.tracks.filter { $0.url.isInside(folder.url) }.count) } }
        if model.destination == "artists" {
            return model.artistCollections.map { Collection(key: $0.key, title: $0.name, count: $0.tracks.count, track: $0.tracks.first) }
        }
        let groups = Dictionary(grouping: model.library.tracks) { $0.albumKey }
        return groups.map { key, items in Collection(key: key, title: model.destination == "albums" ? items.first!.album : key, count: items.count, track: items.first) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    private var statusBar: some View {
        HStack(spacing: 8) {
            if model.scanning { ProgressView().controlSize(.mini); Text("正在扫描 · \(model.scanCount) 首") }
            else { Circle().fill(Color.accent.opacity(0.8)).frame(width: 4, height: 4); Text(model.scanSummary.isEmpty ? "本地音乐 · 离线聆听" : model.scanSummary) }
            Spacer()
            if !model.library.folders.isEmpty {
                Button { model.scan() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(QuietButtonStyle()).help("刷新音乐库").accessibilityLabel("刷新音乐库").disabled(model.scanning)
            }
        }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 28).frame(height: 36)
    }
    private var playlistSheet: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(model.renamePlaylist == nil ? "新建播放列表" : "重命名播放列表").font(.title3.weight(.semibold))
            TextField("播放列表名称", text: $playlistName).textFieldStyle(.plain).padding(10).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8)).focusEffectDisabled()
                .onSubmit { submitPlaylist() }
            HStack {
                Spacer()
                Button("取消", role: .cancel) { model.playlistPrompt = false }.keyboardShortcut(.cancelAction)
                Button("保存") { submitPlaylist() }.keyboardShortcut(.defaultAction).disabled(playlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.buttonStyle(QuietButtonStyle())
        }.padding(28).frame(width: 360)
            .onAppear { if let id = model.renamePlaylist { playlistName = model.library.playlists.first { $0.id == id }?.name ?? "" } else { playlistName = "" } }
    }
    private func submitPlaylist() {
        guard !playlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.savePlaylist(name: playlistName); model.playlistPrompt = false
    }
}
