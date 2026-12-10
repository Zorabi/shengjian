import AVFoundation
import XCTest
@testable import Shengjian

final class PCMEndTests: XCTestCase {
    func testUnspecifiedTailFailureKeepsPartialAudio() throws {
        for partial in [false, true] {
            let source = TailSource(actualSeconds: 1.49, reportedSeconds: 1.5, throwsWithPartialBuffer: partial)
            source.eofDomain = "Foundation._GenericObjCError"
            source.eofCode = 0
            let stream = try PCMStream(source: source, offset: 0, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!)
            var frames = 0
            while let buffer = try stream.read() { frames += Int(buffer.frameLength) }
            XCTAssertGreaterThan(frames, 69_600)
            XCTAssertLessThan(frames, 72_010)
        }
    }
    func testUnspecifiedReadFailureAwayFromTailIsNotIgnored() throws {
        let source = TailSource(actualSeconds: 0.1, reportedSeconds: 3, throwsWithPartialBuffer: false)
        source.eofDomain = "Foundation._GenericObjCError"
        source.eofCode = 0
        let stream = try PCMStream(source: source, offset: 0, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!)
        XCTAssertThrowsError(try stream.read()) {
            XCTAssertEqual(($0 as NSError).domain, "Foundation._GenericObjCError")
        }
    }
    func testOutputStartupRecoversOnceBeforeRetry() throws {
        var attempts = 0
        var recoveries = 0
        try startAudioOutput(start: {
            attempts += 1
            if attempts == 1 { throw NSError(domain: "Foundation._GenericObjCError", code: 0) }
        }, recover: { recoveries += 1 })
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(recoveries, 1)
    }
    func testPersistentOutputFailureStopsRetryingAndIdentifiesDeviceStage() {
        var attempts = 0
        XCTAssertThrowsError(try startAudioOutput(start: {
            attempts += 1
            throw NSError(domain: "Foundation._GenericObjCError", code: 0)
        }, recover: {})) { error in
            let description = playbackErrorDescription(error)
            XCTAssertTrue(description.contains("输出设备"))
            XCTAssertFalse(description.contains("文件是否完整"))
        }
        XCTAssertEqual(attempts, 2)
    }
    func testSuccessfulStartupDoesNotRecoverOrRetry() throws {
        var attempts = 0
        try startAudioOutput(start: { attempts += 1 }, recover: { XCTFail("成功时不应重启设备") })
        XCTAssertEqual(attempts, 1)
    }
    func testNormalEOFDoesNotDiscardFinalPartialAudio() throws {
        for throwsWithPartialBuffer in [false, true] {
            let source = TailSource(actualSeconds: 1.49, reportedSeconds: 1.5, throwsWithPartialBuffer: throwsWithPartialBuffer)
            let stream = try PCMStream(source: source, offset: 0, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!)
            var frames = 0
            while let buffer = try stream.read() { frames += Int(buffer.frameLength) }
            XCTAssertGreaterThan(frames, 69_600, "末尾有效音频不应因 EOF 被丢弃")
            XCTAssertLessThan(frames, 72_010)
            XCTAssertNil(try stream.read())
        }
    }
    func testUnexpectedReadErrorIsNotTreatedAsEOF() throws {
        let source = TailSource(actualSeconds: 1.49, reportedSeconds: 1.5, throwsWithPartialBuffer: false)
        source.forcedError = -50
        let stream = try PCMStream(source: source, offset: 0, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!)
        XCTAssertThrowsError(try stream.read()) { XCTAssertEqual(($0 as NSError).code, -50) }
    }
    func testPrematureEOFIsStillReportedAsDamagedFile() throws {
        let source = TailSource(actualSeconds: 0.1, reportedSeconds: 3, throwsWithPartialBuffer: false)
        let stream = try PCMStream(source: source, offset: 0, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!)
        XCTAssertThrowsError(try stream.read()) { XCTAssertEqual(($0 as NSError).code, Int(kAudioFileEndOfFileError)) }
    }
    @MainActor
    func testAudioErrorsUseNonModalNotice() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "dongx.shengjian.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(preferences: Preferences(defaults: defaults), storageURL: root.appendingPathComponent("state.sqlite"), systemIntegration: false)
        defer { model.shutdown() }
        model.audio.onError?("测试播放失败")
        XCTAssertNil(model.error)
        XCTAssertEqual(model.playbackIssue, "测试播放失败")
    }
}

private final class TailSource: PCMSource {
    let processingFormat = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
    let length: AVAudioFramePosition
    var framePosition: AVAudioFramePosition = 0
    let actualLength: AVAudioFramePosition
    let throwsWithPartialBuffer: Bool
    var forcedError: Int?
    var eofDomain = NSOSStatusErrorDomain
    var eofCode = Int(kAudioFileEndOfFileError)
    init(actualSeconds: Double, reportedSeconds: Double, throwsWithPartialBuffer: Bool) {
        length = Int64(reportedSeconds * 44100)
        actualLength = Int64(actualSeconds * 44100)
        self.throwsWithPartialBuffer = throwsWithPartialBuffer
    }
    func read(into buffer: AVAudioPCMBuffer, frameCount: AVAudioFrameCount) throws {
        if let forcedError { throw NSError(domain: NSOSStatusErrorDomain, code: forcedError) }
        let available = max(0, min(Int64(frameCount), actualLength - framePosition))
        buffer.frameLength = UInt32(available)
        for channel in 0..<2 {
            for frame in 0..<Int(available) { buffer.floatChannelData![channel][frame] = 0.1 }
        }
        framePosition += available
        if available == 0 || (throwsWithPartialBuffer && available < Int64(frameCount)) {
            throw NSError(domain: eofDomain, code: eofCode)
        }
    }
}
