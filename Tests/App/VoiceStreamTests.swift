import AVFoundation
import XCTest
@testable import DaVinci

@MainActor
final class VoiceStreamTests: XCTestCase {
    private let text = "Two blue boxes, one above the other."

    func testDeferredCutReportsBeforeLaterSentencesAndDoesNotSurviveStop() {
        var heard: [UInt64] = []
        let reports = VoiceReports { number, _ in heard.append(number) }
        let first = reports.reserve(1)
        reports.report(2, text: "later")
        XCTAssertEqual(heard, [])
        reports.finish(first, text: "earlier")
        XCTAssertEqual(heard, [1, 2])
        let stale = reports.reserve(3)
        reports.clear()
        reports.report(4, text: "new session")
        reports.finish(stale, text: "old session")
        XCTAssertEqual(heard, [1, 2, 4])
    }

    func testAppleBuffersPassThroughPlayerAndNextSentenceIsPreparedDuringPlayback() async throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try engine.start()
        defer { engine.stop() }
        let firstBuffer = expectation(description: "first Apple buffer scheduled")
        let allRendered = expectation(description: "both Apple sentences rendered")
        var finished: [UInt64] = []
        var samples: [Float] = []
        var firstWasStreaming = false
        var secondPreparedWhileFirstPlaying = false
        var heard: [String] = []
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        var initial: [Float] = []
        let player = StreamPlayback(engine: engine, format: format, report: { _, text in heard.append(text) }, problem: {
            XCTFail("Apple synthesis failed")
        }, didSchedule: { number, buffer in
            if samples.isEmpty {
                firstWasStreaming = finished.isEmpty
                let count = min(256, buffer.frameLength)
                XCTAssertEqual(try? engine.renderOffline(count, to: output), .success)
                initial = Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(count)))
                firstBuffer.fulfill()
            }
            if number == 2 && !secondPreparedWhileFirstPlaying {
                secondPreparedWhileFirstPlaying = engine.manualRenderingSampleTime > 0 && engine.manualRenderingSampleTime < Int64(samples.count)
            }
            samples.append(contentsOf: UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }, didRender: { number, _, _ in
            finished.append(number)
            if number == 2 { allRendered.fulfill() }
        })
        player.speak(number: 1, text: text)
        player.speak(number: 2, text: "And another sentence follows.")
        await fulfillment(of: [firstBuffer, allRendered], timeout: 120)
        XCTAssertTrue(firstWasStreaming)
        XCTAssertTrue(secondPreparedWhileFirstPlaying)
        XCTAssertEqual(finished, [1, 2])
        XCTAssertGreaterThan(samples.count, 4096)
        var offset = initial.count
        var largestDifference: Float = 0
        for i in initial.indices { largestDifference = max(largestDifference, abs(initial[i] - samples[i])) }
        while offset < samples.count {
            let count = min(512, samples.count - offset)
            XCTAssertEqual(try engine.renderOffline(AVAudioFrameCount(count), to: output), .success)
            let actual = output.floatChannelData![0]
            for i in 0..<count { largestDifference = max(largestDifference, abs(actual[i] - samples[offset + i])) }
            offset += count
        }
        XCTAssertLessThan(largestDifference, 0.0001, "Player must pass each Apple buffer through without a gap or alteration")
        player.advance(to: 0)
        XCTAssertEqual(heard, [text, "And another sentence follows."])
        player.close()
    }

    func testHushWhileAppleStillRendersReportsAfterTotalIsKnown() async throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try engine.start()
        defer { engine.stop() }
        let done = expectation(description: "interrupted synthesis completed")
        var total: Int64 = 0
        var marks: [VoicePlayback.Mark] = []
        var heard: [String] = []
        var stopped = false
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        var player: StreamPlayback!
        player = StreamPlayback(engine: engine, format: format, report: { _, text in heard.append(text) }, problem: {
            XCTFail("Apple synthesis failed")
        }, didSchedule: { _, _ in
            guard !stopped else { return }
            stopped = true
            XCTAssertEqual(try? engine.renderOffline(512, to: output), .success)
            player.hush()
        }, didRender: { _, frames, value in
            total = frames
            marks = value
            done.fulfill()
        })
        player.speak(number: 1, text: text)
        await fulfillment(of: [done], timeout: 120)
        XCTAssertTrue(stopped)
        XCTAssertGreaterThan(total, 512)
        XCTAssertEqual(heard, [VoicePlayback.playedText(text, played: 512, total: total, marks: marks)])
        XCTAssertEqual(try engine.renderOffline(512, to: output), .success)
        XCTAssertEqual(output.floatChannelData![0][511], 0, accuracy: 0.0001)
        player.close()
    }

    func testRealAppleAudioInterruptedAtThirdHalfAndNearlyEnd() async throws {
        for fraction in [1.0 / 3.0, 0.5, 0.98] {
            let engine = AVAudioEngine()
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            try engine.start()
            let done = expectation(description: "Apple sentence rendered at \(fraction)")
            var total: Int64 = 0
            var marks: [VoicePlayback.Mark] = []
            var heard: [String] = []
            let player = StreamPlayback(engine: engine, format: format, report: { _, text in heard.append(text) }, problem: {
                XCTFail("Apple synthesis failed")
            }, didSchedule: { _, buffer in total += Int64(buffer.frameLength) }, didRender: { _, _, value in
                marks = value
                done.fulfill()
            })
            player.speak(number: 1, text: text)
            await fulfillment(of: [done], timeout: 120)
            XCTAssertGreaterThan(total, 4096)
            let cutoff = Int64(Double(total) * fraction)
            let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
            var played: Int64 = 0
            while played < cutoff {
                let count = min(Int64(512), cutoff - played)
                XCTAssertEqual(try engine.renderOffline(AVAudioFrameCount(count), to: output), .success)
                played += count
            }
            player.hush()
            XCTAssertEqual(heard, [VoicePlayback.playedText(text, played: cutoff, total: total, marks: marks)])
            XCTAssertEqual(try engine.renderOffline(512, to: output), .success)
            XCTAssertEqual(output.floatChannelData![0][511], 0, accuracy: 0.0001)
            player.close()
            engine.stop()
        }
    }
}
