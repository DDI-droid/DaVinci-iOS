import AVFoundation
import Foundation

@main struct Probe {
    @MainActor static func main() async throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let audio = try await VoiceSynthesis().render("The sun is blue.", format: format)
        precondition(audio.marks.map(\.end) == [3, 7, 10, 16])
        precondition(audio.marks[0].frame < audio.marks[1].frame)
        let engine = AVAudioEngine()
        var heard: [(UInt64, String)] = []
        let voice = VoicePlayback(engine: engine, format: format) { heard.append(($0, $1)) }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        try engine.start()
        let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        voice.enqueue(number: 7, text: "The sun is blue.", buffer: audio.buffer, marks: audio.marks)
        while engine.manualRenderingSampleTime < audio.marks[0].frame {
            let status = try engine.renderOffline(512, to: out)
            precondition(status == .success)
        }
        precondition(engine.manualRenderingSampleTime < audio.marks[1].frame)
        voice.hush()
        precondition(heard.count == 1 && heard[0].0 == 7 && heard[0].1 == "The")
        print("played first word: \(heard[0].1); boundaries: \(audio.marks.map(\.frame))")
        engine.stop()
    }
}
