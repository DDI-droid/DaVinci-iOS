import AVFoundation
import Foundation
import Speech

final class VoicePlayback {
    struct Mark {
        let frame: Int64
        let end: Int
    }

    private struct Sentence {
        let number: UInt64
        let text: String
        let buffer: AVAudioPCMBuffer
        let marks: [Mark]
    }

    let player = AVAudioPlayerNode()
    private let engine: AVAudioEngine
    private let report: (UInt64, String) -> Void
    private var pending: [Sentence] = []
    private var current: Sentence?
    private var startedAt: Int64 = 0
    private var generation: UInt64 = 0
    private var lastSound: TimeInterval?
    private let soundLock = NSLock()

    init(engine: AVAudioEngine, format: AVAudioFormat, report: @escaping (UInt64, String) -> Void) {
        self.engine = engine
        self.report = report
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func enqueue(number: UInt64, text: String, buffer: AVAudioPCMBuffer, marks: [Mark]) {
        pending.append(Sentence(number: number, text: text, buffer: buffer, marks: marks))
        startNext()
    }

    func sound(at now: TimeInterval) {
        soundLock.lock()
        lastSound = now
        player.volume = 0.25
        soundLock.unlock()
    }

    func advance(to now: TimeInterval) {
        soundLock.lock()
        defer { soundLock.unlock() }
        guard let lastSound, now - lastSound >= 0.6 else { return }
        self.lastSound = nil
        player.volume = 1
    }

    func recognizedWord() { hush() }

    func hush() {
        pending.removeAll()
        guard let sentence = current else { return }
        let played = playedFrames()
        generation &+= 1
        current = nil
        player.stop()
        let end = sentence.marks.filter { $0.frame <= played }.map(\.end).max() ?? 0
        let text = sentence.text as NSString
        report(sentence.number, text.substring(to: min(max(end, 0), text.length)))
    }

    private func playedFrames() -> Int64 {
        if engine.isInManualRenderingMode { return max(0, engine.manualRenderingSampleTime - startedAt) }
        guard let time = player.lastRenderTime, let at = player.playerTime(forNodeTime: time) else { return 0 }
        let latency = Int64(ceil(player.outputPresentationLatency * at.sampleRate))
        return max(0, at.sampleTime - latency)
    }

    private func startNext() {
        guard current == nil, !pending.isEmpty else { return }
        let sentence = pending.removeFirst()
        current = sentence
        startedAt = engine.isInManualRenderingMode ? engine.manualRenderingSampleTime : 0
        generation &+= 1
        let turn = generation
        player.scheduleBuffer(sentence.buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == turn, self.current != nil else { return }
                self.current = nil
                self.report(sentence.number, sentence.text)
                self.startNext()
            }
        }
        player.play()
    }
}
