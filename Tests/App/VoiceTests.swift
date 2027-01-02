import AVFoundation
import XCTest

@testable import DaVinci

@MainActor
final class VoiceTests: XCTestCase {
    private func buffer(_ format: AVAudioFormat, frames: AVAudioFrameCount) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for index in 0..<Int(frames) { buffer.floatChannelData![0][index] = 0.5 }
        return buffer
    }

    func testLevelCombinesAndClampsBothAudioDirections() {
        let level = VoiceLevel()
        level.set(0.4, input: true)
        level.set(0.7, input: false)
        XCTAssertEqual(level.value, 0.7)
        level.set(2, input: true)
        XCTAssertEqual(level.value, 1)
        level.clear()
        XCTAssertEqual(level.value, 0)
    }

    func testCutoffUsesMarksOrProportionalWholeWords() {
        let text = "Two blue boxes, one above the other."
        XCTAssertEqual(VoicePlayback.playedText(text, played: 300, total: 900, marks: []), "Two blue")
        XCTAssertEqual(VoicePlayback.playedText(text, played: 450, total: 900, marks: []), "Two blue boxes")
        XCTAssertEqual(VoicePlayback.playedText(text, played: 890, total: 900, marks: []), "Two blue boxes, one above the")
        XCTAssertEqual(VoicePlayback.playedText(text, played: 900, total: 900, marks: []), text)
        let marks: [VoicePlayback.Mark] = [.init(frame: 200, end: 3), .init(frame: 600, end: 8)]
        XCTAssertEqual(VoicePlayback.playedText(text, played: 450, total: 900, marks: marks), "Two")
    }

    func testRecognitionPartialsCutOnceAndFinalEndsTurn() {
        var events: [(String, Bool, Bool)] = []
        var cuts = 0
        let input = VoiceInput(words: { events.append(($0, $1, $2)) }, cut: { cuts += 1 })
        input.recognized("a", final: false)
        input.recognized("a", final: false)
        input.recognized("a sun", final: false)
        input.recognized("a sun", final: true)
        input.recognized("next", final: false)
        XCTAssertEqual(cuts, 2)
        XCTAssertEqual(events.map { $0.0 }, ["a", "a sun", "a sun", "next"])
        XCTAssertEqual(events.map { $0.1 }, [false, false, true, false])
        XCTAssertEqual(events.map { $0.2 }, [true, true, false, true])
    }

    func testDuckRestoreAndCutOffAtPlayedWord() throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        var heard: [(UInt64, String)] = []
        let voice = VoicePlayback(engine: engine, format: format) { heard.append(($0, $1)) }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try engine.start()
        defer { engine.stop() }
        voice.enqueue(number: 1, text: "one two", buffer: buffer(format, frames: 48_000),
                      marks: [.init(frame: 512, end: 3), .init(frame: 24_000, end: 7)])
        let output = buffer(format, frames: 512)
        func render() throws -> Float {
            XCTAssertEqual(try engine.renderOffline(512, to: output), .success)
            return output.floatChannelData![0][511]
        }
        _ = try render()
        let loud = try render()
        voice.sound(at: 1)
        _ = try render()
        XCTAssertLessThan(try render(), loud * 0.4)
        voice.advance(to: 1.59)
        XCTAssertLessThan(try render(), loud * 0.4)
        voice.advance(to: 1.6)
        _ = try render()
        XCTAssertGreaterThan(try render(), loud * 0.8)
        voice.recognizedWord()
        XCTAssertEqual(try render(), 0, accuracy: 0.001)
        XCTAssertEqual(heard.count, 1)
        XCTAssertEqual(heard.first?.0, 1)
        XCTAssertEqual(heard.first?.1, "one")
        voice.hush()
        XCTAssertEqual(heard.count, 1)
    }

    func testAppleVoiceRendersOfflineAndCanBeInterrupted() async throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let audio = try await VoiceSynthesis().render("The sun is blue.", format: format)
        XCTAssertGreaterThan(audio.buffer.frameLength, 4_096)
        XCTAssertEqual(audio.marks.map(\.end), [3, 7, 10, 16])
        let samples = audio.buffer.floatChannelData![0]
        XCTAssertTrue((0..<Int(audio.buffer.frameLength)).contains { abs(samples[$0]) > 0.001 })
        let engine = AVAudioEngine()
        var heard: [(UInt64, String)] = []
        let voice = VoicePlayback(engine: engine, format: format) { heard.append(($0, $1)) }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try engine.start()
        defer { engine.stop() }
        voice.enqueue(number: 1, text: "The sun is blue.", buffer: audio.buffer, marks: audio.marks)
        let output = buffer(format, frames: 512)
        for _ in 0..<4 { XCTAssertEqual(try engine.renderOffline(512, to: output), .success) }
        voice.hush()
        XCTAssertEqual(heard.count, 1)
        XCTAssertEqual(heard[0].1, "")
        XCTAssertEqual(try engine.renderOffline(512, to: output), .success)
        XCTAssertEqual(output.floatChannelData![0][511], 0, accuracy: 0.001)
        let start = engine.manualRenderingSampleTime
        voice.enqueue(number: 2, text: "The sun is blue.", buffer: audio.buffer, marks: audio.marks)
        while engine.manualRenderingSampleTime - start < audio.marks[0].frame {
            XCTAssertEqual(try engine.renderOffline(512, to: output), .success)
        }
        XCTAssertLessThan(engine.manualRenderingSampleTime - start, audio.marks[1].frame)
        voice.hush()
        XCTAssertEqual(heard.count, 2)
        XCTAssertEqual(heard[1].0, 2)
        XCTAssertEqual(heard[1].1, "The")
    }

    func testHushDoesNotReportQueuedSentencesAsHeard() throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        var heard: [(UInt64, String)] = []
        let voice = VoicePlayback(engine: engine, format: format) { heard.append(($0, $1)) }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try engine.start()
        defer { engine.stop() }
        let audio = buffer(format, frames: 48_000)
        voice.enqueue(number: 1, text: "first", buffer: audio, marks: [])
        voice.enqueue(number: 2, text: "second", buffer: audio, marks: [])
        let output = buffer(format, frames: 512)
        XCTAssertEqual(try engine.renderOffline(512, to: output), .success)
        voice.hush()
        XCTAssertEqual(heard.count, 1)
        XCTAssertEqual(heard.first?.0, 1)
        XCTAssertEqual(heard.first?.1, "")
    }
}
