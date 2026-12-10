import AVFoundation
import XCTest
@testable import Shengjian

final class FormatTests: XCTestCase {
    @MainActor
    func testGeneratedFormatSamplesAndMixedRateTransitions() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHENGJIAN_FORMAT_FIXTURES"] else { throw XCTSkip("可选格式验收：设置 SHENGJIAN_FORMAT_FIXTURES 指向生成的测试音频目录") }
        let urls = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil).filter { LibraryScanner.extensions.contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
        XCTAssertEqual(urls.count, 6)
        if let flac = urls.first(where: { $0.pathExtension == "flac" }) {
            let metadata = FLACMetadata.read(flac)
            XCTAssertEqual(metadata.fields["TITLE"], "慢一点")
            XCTAssertEqual(metadata.fields["ARTIST"], "声间测试")
            XCTAssertEqual(metadata.fields["ALBUM"], "声音练习")
        }
        let player = AudioPlayer()
        let sink = AVAudioMixerNode(); player.engine.attach(sink)
        player.engine.disconnectNodeOutput(player.engine.mainMixerNode)
        player.engine.connect(player.engine.mainMixerNode, to: sink, format: nil)
        player.engine.connect(sink, to: player.engine.outputNode, format: nil)
        sink.outputVolume = 0

        var failures: [String] = []
        player.onError = { failures.append($0) }
        for (index, url) in urls.enumerated() {
            let file = try AVAudioFile(forReading: url)
            let duration = Double(file.length) / file.processingFormat.sampleRate
            XCTAssertEqual(duration, 6, accuracy: 0.1, "\(url.lastPathComponent)")
            let current = Track(url: url, title: url.lastPathComponent, artist: "测试", album: "测试", duration: duration, modified: Date())
            let nextURL = urls[(index + 1) % urls.count]
            let next = Track(url: nextURL, title: nextURL.lastPathComponent, artist: "测试", album: "测试", duration: 6, modified: Date())
            var advanced = false
            player.nextTrack = { advanced ? nil : next }
            player.didAdvance = { _ in advanced = true }
            player.configureTransition(index % 2 == 0 ? .gapless : .crossfade, seconds: 0.2)
            player.load(current, at: duration - 0.4)
            let deadline = ContinuousClock.now + .seconds(3)
            while !advanced && failures.isEmpty && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertTrue(advanced, "\(url.lastPathComponent) 未切换")
            XCTAssertEqual(player.track?.id, next.id)
            XCTAssertTrue(player.isPlaying)
            player.pause()
            print("FORMAT_OK \(url.lastPathComponent) rate=\(file.processingFormat.sampleRate) duration=\(duration)")
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
        player.stop(); await player.flush(); player.engine.stop()
    }
}
