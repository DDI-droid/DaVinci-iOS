import AVFoundation
import Foundation
import Speech

final class VoiceSynthesis {
    enum Failure: Error { case noAudio, conversion }

    private let synthesizer = AVSpeechSynthesizer()

    func render(_ text: String, format: AVAudioFormat) async throws -> AVAudioPCMBuffer {
        try await withCheckedThrowingContinuation { continuation in
            let utterance = AVSpeechUtterance(string: text)
            let lock = NSLock()
            var chunks: [AVAudioPCMBuffer] = []
            var completed = false
            synthesizer.write(utterance, toBufferCallback: { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                lock.lock()
                defer { lock.unlock() }
                guard !completed else { return }
                if pcm.frameLength == 0 {
                    completed = true
                    do { continuation.resume(returning: try Self.join(chunks, format: format)) }
                    catch { continuation.resume(throwing: error) }
                    return
                }
                guard let copy = AVAudioPCMBuffer(pcmFormat: pcm.format, frameCapacity: pcm.frameLength) else {
                    completed = true
                    continuation.resume(throwing: Failure.noAudio)
                    return
                }
                copy.frameLength = pcm.frameLength
                let source = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
                let destination = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
                for index in 0..<source.count {
                    if let from = source[index].mData, let to = destination[index].mData {
                        memcpy(to, from, Int(source[index].mDataByteSize))
                    }
                }
                chunks.append(copy)
            }, toMarkerCallback: { _ in })
        }
    }

    private static func join(_ chunks: [AVAudioPCMBuffer], format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let first = chunks.first else { throw Failure.noAudio }
        let frames = chunks.reduce(AVAudioFrameCount(0)) { $0 + $1.frameLength }
        guard let input = AVAudioPCMBuffer(pcmFormat: first.format, frameCapacity: frames) else { throw Failure.noAudio }
        input.frameLength = frames
        let target = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
        let bytesPerFrame = Int(first.format.streamDescription.pointee.mBytesPerFrame)
        var offset = 0
        for chunk in chunks {
            let source = UnsafeMutableAudioBufferListPointer(chunk.mutableAudioBufferList)
            for index in 0..<source.count {
                if let from = source[index].mData, let to = target[index].mData {
                    memcpy(to.advanced(by: offset * bytesPerFrame), from, Int(source[index].mDataByteSize))
                }
            }
            offset += Int(chunk.frameLength)
        }
        guard let converter = AVAudioConverter(from: first.format, to: format) else { throw Failure.conversion }
        let capacity = AVAudioFrameCount(ceil(Double(frames) * format.sampleRate / first.format.sampleRate)) + 128
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw Failure.conversion }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return input
        }
        if error != nil || output.frameLength == 0 { throw Failure.conversion }
        return output
    }
}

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
