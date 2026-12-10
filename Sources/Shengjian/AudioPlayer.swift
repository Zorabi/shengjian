// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import AVFoundation
import Combine
import Foundation

@MainActor
final class AudioPlayer: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var position = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var track: Track?
    var volume: Float = 0.75 { didSet { transport.setVolume(volume) } }
    private(set) var transition = TransitionMode.gapless
    private(set) var fadeSeconds = 4.0
    var nextTrack: (() -> Track?)?
    var didAdvance: ((Track) -> Void)?
    var didFinish: (() -> Void)?
    var onError: ((String) -> Void)?
    private let transport = AudioTransport()
    var engine: AVAudioEngine { transport.engine }
    private var generation = 0
    private var reportedErrors = Set<String>()
    private var lastPositionHost = 0.0
    static var now: Double { AudioTransport.now }
    init() {
        transport.setVolume(volume)
        transport.snapshot = { [weak self] state in Task { @MainActor in self?.receive(state) } }
        transport.needsNext = { [weak self] generation, plan in
            Task { @MainActor in
                guard let self, self.generation == generation else { return }
                self.transport.prepare(self.nextTrack?(), generation: generation, plan: plan)
            }
        }
    }
    deinit { transport.shutdown() }
    func configureTransition(_ mode: TransitionMode, seconds: Double) {
        transition = mode; fadeSeconds = seconds
        transport.configure(mode: mode, seconds: seconds)
    }
    func load(_ track: Track, at offset: Double = 0, autoplay: Bool = true) {
        generation += 1; reportedErrors.removeAll()
        self.track = track; duration = track.duration
        position = min(max(0, offset), max(0, duration - 0.001))
        isPlaying = false; isLoading = autoplay
        if autoplay { transport.start(track, offset: position, generation: generation) }
        else { transport.stop(generation: generation) }
    }
    func crossTo(_ track: Track) {
        if isPlaying { transport.crossTo(track, generation: generation) }
        else { load(track) }
    }
    func toggle() {
        if isPlaying || isLoading { pause() }
        else if let track { load(track, at: position) }
    }
    func pause() {
        if isPlaying { position = min(duration, position + max(0, Self.now - lastPositionHost)) }
        generation += 1; isPlaying = false; isLoading = false
        transport.pause(generation: generation)
    }
    func seek(_ value: Double) {
        guard let track else { return }
        load(track, at: value, autoplay: isPlaying || isLoading)
    }
    func stop() {
        generation += 1; transport.stop(generation: generation)
        isPlaying = false; isLoading = false; track = nil; position = 0; duration = 0
    }
    func refreshUpcoming() { transport.refreshUpcoming() }
    func flush() async { await transport.flush() }
    private func receive(_ state: AudioSnapshot) {
        guard state.generation == generation else { return }
        if track != state.track { track = state.track }
        duration = state.duration; position = state.position; lastPositionHost = state.hostTime
        isLoading = false
        if isPlaying != state.playing { isPlaying = state.playing }
        if state.advanced, let track = state.track { didAdvance?(track) }
        if state.finished { didFinish?() }
        if let error = state.error, reportedErrors.insert(error).inserted { onError?(error) }
    }
}
