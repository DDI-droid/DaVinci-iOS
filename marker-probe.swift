import AVFoundation
import Foundation

final class State: @unchecked Sendable {
    let lock = NSLock()
    var total: UInt64 = 0
    var finished = false
    func buffer(_ value: AVAudioBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let b = value as? AVAudioPCMBuffer else { return }
        print("BUFFER frames=\(b.frameLength) prior=\(total) bytesPerFrame=\(b.format.streamDescription.pointee.mBytesPerFrame)")
        total += UInt64(b.frameLength)
        if b.frameLength == 0 { finished = true }
    }
    func markers(_ values: [AVSpeechSynthesisMarker]) {
        lock.lock(); defer { lock.unlock() }
        for m in values { print("MARK type=\(m.mark) offset=\(m.byteSampleOffset) text=\(m.textRange) total=\(total)") }
    }
    func done() -> Bool { lock.lock(); defer { lock.unlock() }; return finished }
}

@main struct Probe {
    @MainActor static func main() async {
        let state = State()
        let synth = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: "Hello there, how are you today?")
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        synth.write(utterance, toBufferCallback: { state.buffer($0) }, toMarkerCallback: { state.markers($0) })
        for _ in 0..<200 {
            if state.done() { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        print("TIMED OUT")
    }
}
