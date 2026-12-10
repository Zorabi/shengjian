import XCTest
import AVFoundation
import Combine
@testable import Shengjian

/// Tests use silent output. No music directories are accessed.
final class AudioIntegrationTests: XCTestCase {
    func testAACWithMP3ExtensionDecodesAndSeeks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let wav = root.appendingPathComponent("input.wav")
        let mislabeled = root.appendingPathComponent("audio.mp3")
        try makeTone(at: wav, seconds: 2, amplitude: 0.1)
        let encoder = Process()
        encoder.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
        encoder.arguments = ["-f", "adts", "-d", "aac", wav.path, mislabeled.path]
        try encoder.run(); encoder.waitUntilExit()
        XCTAssertEqual(encoder.terminationStatus, 0)
        let before = try Data(contentsOf: mislabeled)
        for offset in [0.0, 1.0] {
            let stream = try PCMStream(url: mislabeled, offset: offset, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!)
            var frames = 0
            while let buffer = try stream.read() { frames += Int(buffer.frameLength) }
            XCTAssertGreaterThan(frames, offset == 0 ? 90_000 : 40_000)
        }
        XCTAssertEqual(try Data(contentsOf: mislabeled), before)
        let invalid = root.appendingPathComponent("invalid.mp3")
        try Data("invalid audio".utf8).write(to: invalid)
        XCTAssertThrowsError(try PCMStream(url: invalid, offset: 0, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!))
    }
    @MainActor
    func testProductionOutputGraphStartsAndResumes() async throws {
        guard ProcessInfo.processInfo.environment["SHENGJIAN_AUDIO_TESTS"] == "1" else { throw XCTSkip("需要本机音频引擎") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("silent.wav")
        try makeTone(at: url, seconds: 3, amplitude: 0)
        let player = AudioPlayer()
        player.volume = 0
        defer { player.stop(); player.engine.stop() }
        let track = Track(url: url, title: "输出链路测试", artist: "测试", album: "测试", duration: 3, modified: Date())
        var failures: [String] = []
        player.onError = { failures.append($0) }
        for _ in 0..<3 {
            player.load(track)
            let deadline = ContinuousClock.now + .seconds(5)
            while !player.isPlaying && failures.isEmpty && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertTrue(player.isPlaying)
            player.pause()
            await player.flush()
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
        player.stop(); await player.flush()
    }
    @MainActor
    func testGaplessHostClockSchedulingAndPauseSeek() async throws {
        try await checkTransition(mode: .gapless)
    }
    @MainActor
    func testCrossfadeHostClockScheduling() async throws {
        try await checkTransition(mode: .crossfade)
    }
    @MainActor
    func testModeAndOrderChangesKeepCurrentAudioContinuous() async throws {
        try await checkLiveModeChange(duringOverlap: false)
    }
    @MainActor
    func testModeChangeDuringOverlapCompletesAudibleFade() async throws {
        try await checkLiveModeChange(duringOverlap: true)
    }
    @MainActor
    private func checkLiveModeChange(duringOverlap: Bool) async throws {
        guard ProcessInfo.processInfo.environment["SHENGJIAN_AUDIO_TESTS"] == "1" else { throw XCTSkip("需要本机音频引擎") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("a.wav"), b = root.appendingPathComponent("b.wav")
        let length = duringOverlap ? 1.6 : 6.0
        try makeTone(at: a, seconds: length, amplitude: 0.15)
        try makeTone(at: b, seconds: length, amplitude: 0.15, rate: 44100)
        let first = Track(url: a, title: "A", artist: "测试", album: "测试", duration: length, modified: Date())
        let second = Track(url: b, title: "B", artist: "测试", album: "测试", duration: length, modified: Date())
        let player = AudioPlayer()
        let sink = AVAudioMixerNode(); player.engine.attach(sink)
        player.engine.disconnectNodeOutput(player.engine.mainMixerNode)
        player.engine.connect(player.engine.mainMixerNode, to: sink, format: nil)
        player.engine.connect(sink, to: player.engine.outputNode, format: nil); sink.outputVolume = 0
        let capture = Capture()
        player.engine.mainMixerNode.installTap(onBus: 0, bufferSize: 256, format: nil) { capture.append($0, time: $1) }
        let ready = expectation(description: "设备就绪")
        let token = player.$isPlaying.filter { $0 }.prefix(1).sink { _ in ready.fulfill() }
        let advanced = duringOverlap ? expectation(description: "下一首开始") : nil
        let following = duringOverlap ? expectation(description: "新模式用于后续衔接") : nil
        var advanceTimes: [Double] = []
        player.nextTrack = {
            if advanceTimes.isEmpty { return second }
            return duringOverlap && advanceTimes.count == 1 ? first : nil
        }
        player.didAdvance = { _ in
            advanceTimes.append(AudioPlayer.now)
            if advanceTimes.count == 1 { advanced?.fulfill() }
            if advanceTimes.count == 2 { following?.fulfill() }
        }
        player.configureTransition(duringOverlap ? .crossfade : .gapless, seconds: 0.5)
        let beforeLoad = AudioPlayer.now
        player.load(first)
        XCTAssertLessThan(AudioPlayer.now - beforeLoad, 0.1, "设备启动不能阻塞主线程")
        XCTAssertTrue(player.isLoading)
        await fulfillment(of: [ready], timeout: 6); token.cancel()
        if let advanced { await fulfillment(of: [advanced], timeout: 6) }
        else { try await Task.sleep(for: .milliseconds(500)) }
        let changedAt = AudioPlayer.now
        let position = player.position
        var stopped = false
        let state = player.$isPlaying.dropFirst().sink { if !$0 { stopped = true } }
        player.configureTransition(duringOverlap ? .gapless : .crossfade, seconds: 1)
        if !duringOverlap {
            player.refreshUpcoming() // Same operation used by playback-order changes.
            player.configureTransition(.gapless, seconds: 1)
        }
        try await Task.sleep(for: .milliseconds(350))
        state.cancel()
        XCTAssertFalse(stopped)
        XCTAssertTrue(player.isPlaying)
        XCTAssertGreaterThan(player.position, position + 0.15)
        let recorded = capture.values()
        if let firstAudible = recorded.first(where: { $0.rms > 0.01 }) {
            let startup = recorded.filter { $0.time > firstAudible.time + 0.03 && $0.time < firstAudible.time + 0.35 }
            XCTAssertGreaterThan(startup.count, 2)
            XCTAssertTrue(startup.allSatisfy { $0.rms > 0.015 }, "首次播放预载期间出现静音")
        } else { XCTFail("没有采集到音频输出") }
        let region = recorded.filter { $0.time >= changedAt - 0.05 && $0.time <= changedAt + 0.25 }
        XCTAssertGreaterThan(region.count, 2)
        XCTAssertTrue(region.allSatisfy { $0.rms > 0.015 }, "模式切换出现静音：\(region)")
        XCTAssertEqual(player.track?.id, duringOverlap ? second.id : first.id)
        if let following {
            await fulfillment(of: [following], timeout: 5)
            XCTAssertEqual(advanceTimes.count, 2)
            if advanceTimes.count == 2 {
                XCTAssertEqual(advanceTimes[1] - advanceTimes[0], length, accuracy: 0.15, "下一对歌曲应按无缝模式衔接，不再提前淡化")
            }
        }
        player.stop(); await player.flush()
        player.engine.mainMixerNode.removeTap(onBus: 0); player.engine.stop()
    }
    @MainActor
    private func checkTransition(mode: TransitionMode) async throws {
        guard ProcessInfo.processInfo.environment["SHENGJIAN_AUDIO_TESTS"] == "1" else { throw XCTSkip("设置 SHENGJIAN_AUDIO_TESTS=1 运行本机音频引擎测试") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let firstURL = root.appendingPathComponent("a.wav"), secondURL = root.appendingPathComponent("b.wav")
        try makeTone(at: firstURL, seconds: 1.6, amplitude: 0.15)
        try makeTone(at: secondURL, seconds: 1.6, amplitude: 0.15)
        let first = Track(url: firstURL, title: "A", artist: "Test", album: "Test", duration: 1.6, modified: Date())
        let second = Track(url: secondURL, title: "B", artist: "Test", album: "Test", duration: 1.6, modified: Date())
        let player = AudioPlayer()
        let sink = AVAudioMixerNode()
        player.engine.attach(sink)
        player.engine.disconnectNodeOutput(player.engine.mainMixerNode)
        player.engine.connect(player.engine.mainMixerNode, to: sink, format: nil)
        player.engine.connect(sink, to: player.engine.outputNode, format: nil)
        sink.outputVolume = 0
        let capture = Capture()
        player.engine.mainMixerNode.installTap(onBus: 0, bufferSize: 256, format: nil) { buffer, time in
            capture.append(buffer, time: time)
        }

        player.configureTransition(mode, seconds: 0.5)
        var advanced = false
        let didAdvance = expectation(description: "预载歌曲开始播放")
        var playingAtAdvance = false
        var failure: String?
        player.nextTrack = { advanced ? nil : second }
        player.didAdvance = { _ in advanced = true; playingAtAdvance = player.isPlaying; didAdvance.fulfill() }
        player.onError = { failure = $0 }
        player.load(first)
        await fulfillment(of: [didAdvance], timeout: 6)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNil(failure)
        XCTAssertTrue(advanced); XCTAssertEqual(player.track?.id, second.id)
        XCTAssertTrue(playingAtAdvance)
        let samples = capture.values()
        XCTAssertGreaterThan(samples.count, 10)
        // Across the transition there must be continuous non-silent rendered audio.
        let start = samples.first(where: { $0.rms > 0.01 })?.time ?? 0
        let transition = mode == .gapless ? 1.6 : 1.1
        let region = samples.filter { $0.time > start + transition - 0.15 && $0.time < start + transition + 0.3 }
        XCTAssertGreaterThan(region.count, 2)
        XCTAssertTrue(region.allSatisfy { $0.rms > 0.015 }, "检测到切歌时输出静音：\(region)")
        player.pause()
        let paused = player.position
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(player.position, paused, accuracy: 0.01)
        player.seek(0.4)
        XCTAssertEqual(player.position, 0.4, accuracy: 0.01)
        XCTAssertFalse(player.isPlaying)
        player.stop(); await player.flush()
        player.engine.mainMixerNode.removeTap(onBus: 0); player.engine.stop()
    }
}
private final class Capture: @unchecked Sendable {
    struct Value: CustomStringConvertible { let time: Double; let rms: Double; var description: String { "\(time):\(rms)" } }
    private let lock = NSLock()
    private var samples: [Value] = []
    func append(_ buffer: AVAudioPCMBuffer, time: AVAudioTime) {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        var sum = 0.0
        for i in 0..<count { sum += Double(data[i] * data[i]) }
        let value = Value(time: AVAudioTime.seconds(forHostTime: time.hostTime), rms: sqrt(sum / Double(count)))
        lock.lock(); samples.append(value); lock.unlock()
    }
    func values() -> [Value] { lock.lock(); defer { lock.unlock() }; return samples }
}
