// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import SwiftUI

extension Color {
    static let accent = Color(red: 0.72, green: 0.35, blue: 0.22)
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let surface = Color(nsColor: .controlBackgroundColor)
}

struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View { QuietButtonBody(configuration: configuration, prominent: prominent) }
}
private struct QuietButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var hover = false
    var body: some View {
        configuration.label
            .padding(.horizontal, 10).padding(.vertical, 8)
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .background(prominent ? Color.accent.opacity(configuration.isPressed ? 0.75 : 1) : Color.primary.opacity(configuration.isPressed ? 0.12 : focused ? 0.10 : hover ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? 1 : 0.35)
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .onHover { hover = $0 }
            .focusEffectDisabled()
    }
}

struct SymbolButton: View {
    var symbol: String
    var title: String
    var active = false
    var action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(active ? Color.accent : Color.primary).frame(width: 20, height: 20) }
            .buttonStyle(QuietButtonStyle()).help(title).accessibilityLabel(title).focusEffectDisabled()
    }
}

struct CoverView: View {
    let track: Track?
    var size: CGFloat = 44
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: max(5, size * 0.09))
                .fill(LinearGradient(colors: [Color.accent.opacity(0.22), Color.accent.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { Image(systemName: "waveform").font(.system(size: size * 0.34, weight: .light)).foregroundStyle(Color.accent.opacity(0.65)) }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: max(5, size * 0.09)))
        .accessibilityHidden(true)
        .task(id: track.map { "\($0.id)-\($0.modified)" }) {
            image = nil
            if let track { let result = await ArtworkRepository.shared.image(for: track, pixelSize: Int(ceil(size * 2))); if !Task.isCancelled { image = result } }
        }
    }
}

struct SectionCaption: View {
    var text: String
    var body: some View { Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).tracking(1.5) }
}

private struct SoftFocus: ViewModifier {
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        content.focused($focused).focusEffectDisabled()
            .background(Color.primary.opacity(focused ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 7))
    }
}
extension View {
    func softFocus() -> some View { modifier(SoftFocus()) }
}
