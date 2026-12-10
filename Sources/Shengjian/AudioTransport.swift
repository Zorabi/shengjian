// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import AVFoundation
import AudioToolbox
import Foundation
import OSLog

struct AudioSnapshot: Sendable {
    var generation: Int
    var track: Track?
    var position: Double
    var duration: Double
    var hostTime: Double
    var playing: Bool
    var advanced = false
    var finished = false
    var error: String?
}

/// All file decoding, device startup, scheduling and gain changes use one control queue.
/// Both player nodes keep the same PCM format for their entire lifetime.
final class AudioTransport: @unchecked Sendable {
    let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "dongx.shengjian.audio", qos: .userInitiated)
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    private let nodes = [AVAudioPlayerNode(), AVAudioPlayerNode()]
    private var generation = 0
    private var plan = 0
    private var mode = TransitionMode.gapless
    private var fade = 4.0
    private var current: Slot?
    private var upcoming: Slot?
    private var outgoing: Slot?
    private var timer: DispatchSourceTimer?
    private var lastPublish = 0.0
    var snapshot: (@Sendable (AudioSnapshot) -> Void)?
    var needsNext: (@Sendable (Int, Int) -> Void)?
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    private final class Slot {
        let node: Int
        let track: Track
        let stream: PCMStream
        let start: Double
        let offset: Double
        let end: Double
        var scheduledFrames: Int64 = 0
        var ended = false
        var retireAt: Double?
        init(node: Int, track: Track, stream: PCMStream, start: Double, offset: Double) {
            self.node = node; self.track = track; self.stream = stream
            self.start = start; self.offset = offset; self.end = start + stream.duration - offset
        }
    }
    init() {
        for node in nodes { engine.attach(node); engine.connect(node, to: engine.mainMixerNode, format: format) }
    }
    func setVolume(_ volume: Float) { queue.async { self.engine.mainMixerNode.outputVolume = volume } }
    func start(_ track: Track, offset: Double, generation: Int) {
        queue.async { self.startOnQueue(track, offset: offset, generation: generation) }
    }
    private func startOnQueue(_ track: Track, offset: Double, generation: Int) {
        self.stopAll(); self.generation = generation
        do {
            let stream = try PCMStream(url: track.url, offset: offset, format: self.format)
            let position = stream.offset
            // Fill before opening the device; the clock starts only when both are ready.
            var initial: [AVAudioPCMBuffer] = []
            var ended = false
            for _ in 0..<3 {
                guard let buffer = try stream.read() else { ended = true; break }
                initial.append(buffer)
            }
            if !self.engine.isRunning {
                try startAudioOutput(start: { self.engine.prepare(); try self.engine.start() }, recover: { self.engine.stop() })
            }
            let slot = Slot(node: 0, track: track, stream: stream, start: Self.now + 0.06, offset: position)
            self.current = slot; self.nodes[0].volume = 1
            for buffer in initial { self.schedule(buffer, in: slot) }
            slot.ended = ended
            self.nodes[0].play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: slot.start)))
            self.publish(); self.startTimer(); self.requestNext()
        } catch { self.fail(error, track: track) }
    }
    func pause(generation: Int) {
        queue.async {
            let state = self.state()
            self.stopAll(); self.generation = generation
            if var state { state.generation = generation; state.playing = false; self.snapshot?(state) }
        }
    }
    func stop(generation: Int) { queue.async { self.stopAll(); self.generation = generation } }
    func configure(mode: TransitionMode, seconds: Double) {
        queue.async {
            guard self.mode != mode || self.fade != seconds else { return }
            self.mode = mode; self.fade = seconds
            self.refreshPlan()
        }
    }
    func refreshUpcoming() { queue.async { self.refreshPlan() } }
    private func refreshPlan() {
        tick()
        plan += 1
        guard current != nil else { return }
        // An already audible overlap completes as scheduled; the following pair uses the new mode.
        guard outgoing == nil else { return }
        if let upcoming { nodes[upcoming.node].stop() }
        upcoming = nil
        requestNext()
    }
    private func requestNext() { plan += 1; needsNext?(generation, plan) }
    func prepare(_ track: Track?, generation: Int, plan: Int) {
        queue.async {
            guard self.generation == generation, self.plan == plan, self.upcoming == nil,
                  self.outgoing == nil, let current = self.current, let track else { return }
            do {
                let stream = try PCMStream(url: track.url, offset: 0, format: self.format)
                let overlap = TransitionPlan.overlap(mode: self.mode, seconds: self.fade, remaining: current.end - max(Self.now, current.start), nextDuration: stream.duration)
                let slot = Slot(node: 1 - current.node, track: track, stream: stream, start: max(Self.now + 0.02, current.end - overlap), offset: 0)
                self.nodes[slot.node].stop(); self.nodes[slot.node].volume = overlap > 0 ? 0 : 1
                try self.fill(slot)
                self.upcoming = slot
                self.nodes[slot.node].play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: slot.start)))
            } catch {
                self.nodes[1 - current.node].stop()
                var state = self.state()
                state?.error = "下一首「\(track.title)」无法预载：\(playbackErrorDescription(error))"
                if let state { self.snapshot?(state) }
            }
        }
    }
    func crossTo(_ track: Track, generation: Int) {
        queue.async {
            guard let current = self.current else { self.startOnQueue(track, offset: 0, generation: generation); return }
            do {
                let stream = try PCMStream(url: track.url, offset: 0, format: self.format)
                if let future = self.upcoming { self.nodes[future.node].stop() }
                if let old = self.outgoing { self.nodes[old.node].stop() }
                self.upcoming = nil; self.outgoing = nil; self.plan += 1
                let start = Self.now + 0.06
                let overlap = max(0, min(0.35, current.end - start, stream.duration / 2))
                let next = Slot(node: 1 - current.node, track: track, stream: stream, start: start, offset: 0)
                current.retireAt = start + overlap
                self.nodes[next.node].stop(); self.nodes[next.node].volume = overlap > 0 ? 0 : 1
                try self.fill(next); self.upcoming = next
                self.nodes[next.node].play(at: AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: start)))
            } catch { self.startOnQueue(track, offset: 0, generation: generation) }
        }
    }
    private func schedule(_ buffer: AVAudioPCMBuffer, in slot: Slot) {
        nodes[slot.node].scheduleBuffer(buffer)
        slot.scheduledFrames += Int64(buffer.frameLength)
    }
    private func fill(_ slot: Slot) throws {
        let elapsed = max(0, Self.now - slot.start)
        while !slot.ended && Double(slot.scheduledFrames) / 48000 - elapsed < 3 {
            guard let buffer = try slot.stream.read() else { slot.ended = true; break }
            schedule(buffer, in: slot)
        }
    }
    private func startTimer() {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(25), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer; timer.resume()
    }
    private func tick() {
        guard current != nil else { return }
        let now = Self.now
        if let next = upcoming, now >= next.start {
            outgoing = current; current = next; upcoming = nil
            publish(advanced: true)
        }
        if let old = outgoing, let current {
            let end = old.retireAt ?? old.end
            if now >= end {
                nodes[old.node].stop(); outgoing = nil; nodes[current.node].volume = 1
                requestNext()
            } else {
                let progress = min(1, max(0, (now - current.start) / max(0.001, end - current.start)))
                nodes[old.node].volume = Float(1 - progress); nodes[current.node].volume = Float(progress)
            }
        }
        guard let current else { return }
        do { try fill(current) }
        catch { fail(error, track: current.track); return }
        if let next = upcoming {
            do { try fill(next) }
            catch {
                nodes[next.node].stop(); upcoming = nil
                var notice = state()
                notice?.error = "下一首「\(next.track.title)」无法预载：\(playbackErrorDescription(error))"
                if let notice { snapshot?(notice) }
            }
        }
        if let old = outgoing {
            do { try fill(old) }
            catch {
                nodes[old.node].stop(); outgoing = nil; nodes[current.node].volume = 1
                requestNext()
            }
        }
        if now >= current.end, upcoming == nil, outgoing == nil {
            var state = state()!
            state.position = state.duration; state.playing = false; state.finished = true
            stopAll(); snapshot?(state)
        } else if now - lastPublish >= 0.1 { publish() }
    }
    private func state() -> AudioSnapshot? {
        guard let current else { return nil }
        let now = Self.now
        return AudioSnapshot(generation: generation, track: current.track, position: min(current.stream.duration, current.offset + max(0, now - current.start)), duration: current.stream.duration, hostTime: now, playing: true)
    }
    private func publish(advanced: Bool = false) {
        guard var state = state() else { return }
        state.advanced = advanced; lastPublish = state.hostTime; snapshot?(state)
    }
    private func fail(_ error: Error, track: Track) {
        let state = AudioSnapshot(generation: generation, track: track, position: current?.offset ?? 0, duration: track.duration, hostTime: Self.now, playing: false, error: "无法播放「\(track.title)」：\(playbackErrorDescription(error))")
        stopAll(); snapshot?(state)
    }
    private func stopAll() {
        timer?.cancel(); timer = nil; plan += 1
        nodes.forEach { $0.stop(); $0.volume = 1 }
        current = nil; upcoming = nil; outgoing = nil
        if engine.isRunning { engine.pause() }
    }
    func flush() async { await withCheckedContinuation { continuation in queue.async { continuation.resume() } } }
    func shutdown() { queue.async { self.stopAll(); self.engine.stop() } }
}

protocol PCMSource: AnyObject {
    var processingFormat: AVAudioFormat { get }
    var length: AVAudioFramePosition { get }
    var framePosition: AVAudioFramePosition { get set }
    func read(into buffer: AVAudioPCMBuffer, frameCount: AVAudioFrameCount) throws
}
extension AVAudioFile: PCMSource {}

/// Explicit type hints recover ADTS AAC files saved with an MP3 extension.
final class HintedPCMSource: PCMSource {
    let processingFormat: AVAudioFormat
    let length: AVAudioFramePosition
    private let audioFile: AudioFileID
    private let extended: ExtAudioFileRef
    private var seekError: OSStatus = noErr
    var framePosition: AVAudioFramePosition {
        get { var value: Int64 = 0; ExtAudioFileTell(extended, &value); return value }
        set { seekError = ExtAudioFileSeek(extended, newValue) }
    }
    init(url: URL) throws {
        var opened: AudioFileID?
        var status = AudioFileOpenURL(url as CFURL, .readPermission, kAudioFileAAC_ADTSType, &opened)
        guard status == noErr, let opened else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        var wrapped: ExtAudioFileRef?
        status = ExtAudioFileWrapAudioFileID(opened, false, &wrapped)
        guard status == noErr, let wrapped else {
            AudioFileClose(opened)
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        do {
            var description = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try Self.check(ExtAudioFileGetProperty(wrapped, kExtAudioFileProperty_FileDataFormat, &size, &description))
            guard let format = AVAudioFormat(standardFormatWithSampleRate: description.mSampleRate, channels: description.mChannelsPerFrame) else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioFileUnsupportedDataFormatError))
            }
            try Self.check(ExtAudioFileSetProperty(wrapped, kExtAudioFileProperty_ClientDataFormat, size, format.streamDescription))
            var frames: Int64 = 0
            size = UInt32(MemoryLayout<Int64>.size)
            try Self.check(ExtAudioFileGetProperty(wrapped, kExtAudioFileProperty_FileLengthFrames, &size, &frames))
            processingFormat = format; length = frames
        } catch {
            ExtAudioFileDispose(wrapped); AudioFileClose(opened); throw error
        }
        audioFile = opened; extended = wrapped
    }
    deinit { ExtAudioFileDispose(extended); AudioFileClose(audioFile) }
    func read(into buffer: AVAudioPCMBuffer, frameCount: AVAudioFrameCount) throws {
        try Self.check(seekError)
        var count = frameCount
        buffer.frameLength = frameCount
        try Self.check(ExtAudioFileRead(extended, &count, buffer.mutableAudioBufferList))
        buffer.frameLength = count
    }
    private static func check(_ status: OSStatus) throws {
        if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

/// Bounded streaming conversion: a one-second output chunk and three seconds queued per node.
final class PCMStream {
    let file: PCMSource
    let converter: AVAudioConverter
    let format: AVAudioFormat
    let duration: Double
    let offset: Double
    private var ended = false
    private var inputEnded = false
    convenience init(url: URL, offset: Double, format: AVAudioFormat) throws {
        let source: PCMSource
        do { source = try AVAudioFile(forReading: url) }
        catch {
            let original = error
            do { source = try HintedPCMSource(url: url) }
            catch { throw audioFailure(original, stage: "读取文件") }
        }
        try self.init(source: source, offset: offset, format: format)
    }
    init(source: PCMSource, offset: Double, format: AVAudioFormat) throws {
        file = source
        let rate = file.processingFormat.sampleRate
        guard file.length > 0, rate > 0, let converter = AVAudioConverter(from: file.processingFormat, to: format) else { throw NSError(domain: "Audio", code: 1, userInfo: [NSLocalizedDescriptionKey: "不支持此音频格式"]) }
        self.converter = converter; self.format = format
        duration = Double(file.length) / rate
        let frame = min(max(0, AVAudioFramePosition(offset * rate)), file.length - 1)
        self.offset = Double(frame) / rate
        file.framePosition = frame
        converter.primeMethod = .none
    }
    func read() throws -> AVAudioPCMBuffer? {
        if ended { return nil }
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        var conversionError: NSError?
        var inputError: Error?
        let status = converter.convert(to: output, error: &conversionError) { count, state in
            if self.inputEnded || self.file.framePosition >= self.file.length { state.pointee = .endOfStream; return nil }
            let input = AVAudioPCMBuffer(pcmFormat: self.file.processingFormat, frameCapacity: max(1, count))!
            do {
                let remaining = AVAudioFrameCount(min(Int64(max(1, count)), self.file.length - self.file.framePosition))
                try self.file.read(into: input, frameCount: remaining)
                state.pointee = input.frameLength > 0 ? .haveData : .endOfStream
                return input.frameLength > 0 ? input : nil
            } catch {
                let ns = error as NSError
                let remaining = self.file.length - self.file.framePosition
                let tailTolerance = max(4096, Int64(self.file.processingFormat.sampleRate * 0.1))
                let explicitEOF = ns.domain == NSOSStatusErrorDomain && ns.code == Int(kAudioFileEndOfFileError)
                let unspecifiedReadFailure = ns.domain == "Foundation._GenericObjCError" && ns.code == 0
                if (explicitEOF || unspecifiedReadFailure) && remaining >= 0 && remaining <= tailTolerance {
                    Logger(subsystem: "dongx.shengjian", category: "playback").info("尾部读取结束 position=\(self.file.framePosition) length=\(self.file.length) buffered=\(input.frameLength) domain=\(ns.domain, privacy: .public) code=\(ns.code)")
                    self.inputEnded = true
                    state.pointee = input.frameLength > 0 ? .haveData : .endOfStream
                    return input.frameLength > 0 ? input : nil
                }
                Logger(subsystem: "dongx.shengjian", category: "playback").error("读取失败 position=\(self.file.framePosition) length=\(self.file.length) buffered=\(input.frameLength) domain=\(ns.domain, privacy: .public) code=\(ns.code)")
                inputError = error; state.pointee = .endOfStream; return nil
            }
        }
        if let inputError { throw audioFailure(inputError, stage: "读取音频") }
        if let conversionError { throw audioFailure(conversionError, stage: "转换音频") }
        if status == .error {
            throw audioFailure(NSError(domain: "AudioConverter", code: -1), stage: "转换音频")
        }
        if status == .endOfStream || output.frameLength == 0 { ended = true }
        return output.frameLength > 0 ? output : nil
    }
}

func playbackErrorDescription(_ error: Error) -> String {
    let ns = error as NSError
    let stage = ns.userInfo["ShengjianAudioStage"] as? String ?? "播放音频"
    Logger(subsystem: "dongx.shengjian", category: "playback").error("阶段=\(stage, privacy: .public) domain=\(ns.domain, privacy: .public) code=\(ns.code)")
    let diagnostic = "（\(stage)，\(ns.domain): \(ns.code)）"
    if stage == "启动输出设备" {
        return "无法启动音频输出，恢复尝试未成功。请检查当前输出设备后重试。\(diagnostic)"
    }
    if ns.domain.contains("GenericObjCError") {
        return "系统未能完成\(stage)，请重试。\(diagnostic)"
    }
    if ns.domain == NSOSStatusErrorDomain && ns.code == Int(kAudioFileEndOfFileError) {
        return "音频文件提前结束，可能存在截断或数据不完整。"
    }
    return "\(ns.localizedDescription)\(diagnostic)"
}

func audioFailure(_ error: Error, stage: String) -> NSError {
    let ns = error as NSError
    var info = ns.userInfo
    info["ShengjianAudioStage"] = stage
    return NSError(domain: ns.domain, code: ns.code, userInfo: info)
}

/// Only device startup is retried, before any audio is scheduled or audible.
func startAudioOutput(start: () throws -> Void, recover: () -> Void) throws {
    do { try start() }
    catch {
        recover()
        do { try start() }
        catch { throw audioFailure(error, stage: "启动输出设备") }
    }
}
