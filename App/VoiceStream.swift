@preconcurrency import AVFoundation
import Foundation

// Callbacks from Apple's synthesizer are copied and converted immediately, never retained as borrowed buffers.
private final class SentenceRender {
    struct Word {
        let byteOffset: Int
        let end: Int
    }
    private let synthesizer = AVSpeechSynthesizer()
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var words: [Word] = []
    private var sourceFormat: AVAudioFormat?
    private var done = false
    private let target: AVAudioFormat
    private let buffer: (AVAudioPCMBuffer) -> Void
    private let finish: (Bool, [VoicePlayback.Mark]) -> Void

    init(text: String, format: AVAudioFormat, buffer: @escaping (AVAudioPCMBuffer) -> Void,
         finish: @escaping (Bool, [VoicePlayback.Mark]) -> Void) {
        target = format
        self.buffer = buffer
        self.finish = finish
        let timeout = max(15, min(180, Double(text.count) * 0.2 + 10))
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in self?.end(ok: false) }
        synthesizer.write(AVSpeechUtterance(string: text), toBufferCallback: { [self] audio in
            guard let pcm = audio as? AVAudioPCMBuffer else { return }
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            if pcm.frameLength == 0 {
                if let converter {
                    while true {
                        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 2048) else { finishLocked(ok: false); return }
                        var error: NSError?
                        let result = converter.convert(to: output, error: &error) { _, status in
                            status.pointee = .endOfStream
                            return nil
                        }
                        guard error == nil else { finishLocked(ok: false); return }
                        if output.frameLength > 0 { DispatchQueue.main.async { self.buffer(output) } }
                        if result == .endOfStream || output.frameLength == 0 { break }
                    }
                }
                finishLocked(ok: true)
                return
            }
            if converter == nil {
                sourceFormat = pcm.format
                converter = AVAudioConverter(from: pcm.format, to: target)
            }
            guard let converter else { finishLocked(ok: false); return }
            let capacity = AVAudioFrameCount(ceil(Double(pcm.frameLength) * target.sampleRate / pcm.format.sampleRate)) + 256
            guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { finishLocked(ok: false); return }
            var supplied = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if supplied { status.pointee = .noDataNow; return nil }
                supplied = true
                status.pointee = .haveData
                return pcm
            }
            guard error == nil else { finishLocked(ok: false); return }
            if output.frameLength > 0 { DispatchQueue.main.async { self.buffer(output) } }
        }, toMarkerCallback: { [self] markers in
            lock.lock()
            defer { lock.unlock() }
            guard !done else { return }
            for marker in markers where marker.mark == .word {
                words.append(Word(byteOffset: marker.byteSampleOffset, end: NSMaxRange(marker.textRange)))
            }
        })
    }

    private func end(ok: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if !done { finishLocked(ok: ok) }
    }

    private func finishLocked(ok: Bool) {
        done = true
        var marks: [VoicePlayback.Mark] = []
        if let sourceFormat {
            let sorted = words.sorted { $0.byteOffset < $1.byteOffset }
            let bytes = Double(sourceFormat.streamDescription.pointee.mBytesPerFrame)
            if bytes > 0 && !sorted.isEmpty {
                if sorted.count > 1 {
                    for i in 0..<(sorted.count - 1) {
                        let frame = Int64(Double(sorted[i + 1].byteOffset) / bytes * target.sampleRate / sourceFormat.sampleRate)
                        marks.append(.init(frame: frame, end: sorted[i].end))
                    }
                }
                marks.append(.init(frame: Int64.max, end: sorted.last!.end))
            }
        }
        DispatchQueue.main.async { self.finish(ok, marks) }
    }
}

// A cut can finish rendering after a later sentence has played, including across an audio restart.
// Reserve its place so the core receives heard sentences in their original order.
final class VoiceReports {
    final class Entry {
        let number: UInt64
        var text: String?
        init(_ number: UInt64, _ text: String? = nil) { self.number = number; self.text = text }
    }
    private let send: (UInt64, String) -> Void
    private var entries: [Entry] = []
    init(_ send: @escaping (UInt64, String) -> Void) { self.send = send }
    func reserve(_ number: UInt64) -> Entry {
        let entry = Entry(number)
        entries.append(entry)
        return entry
    }
    func finish(_ entry: Entry, text: String) {
        entry.text = text
        flush()
    }
    func report(_ number: UInt64, text: String) {
        entries.append(Entry(number, text))
        flush()
    }
    func clear() { entries.removeAll() }
    private func flush() {
        while let first = entries.first, let text = first.text {
            entries.removeFirst()
            send(first.number, text)
        }
    }
}

// All sentence bookkeeping is on the main queue; only sound(at:) is called from the input tap.
final class StreamPlayback {
    private final class Sentence {
        let number: UInt64
        let text: String
        var start: Int64 = 0
        var frames: Int64 = 0
        var complete = false
        var live = true
        var cut: Int64?
        var reportEntry: VoiceReports.Entry?
        var marks: [VoicePlayback.Mark] = []
        var render: SentenceRender?
        init(_ number: UInt64, _ text: String) { self.number = number; self.text = text }
    }
    let player = AVAudioPlayerNode()
    private let engine: AVAudioEngine
    private let format: AVAudioFormat
    private let reports: VoiceReports
    private let problem: () -> Void
    private let didSchedule: ((UInt64, AVAudioPCMBuffer) -> Void)?
    private let didRender: ((UInt64, Int64, [VoicePlayback.Mark]) -> Void)?
    private var active: [Sentence] = []
    private var pending: [Sentence] = []
    private var rendering: Sentence?
    private var scheduled: Int64 = 0
    private var startedAt: Int64?
    private let soundLock = NSLock()
    private var lastSound: TimeInterval?

    init(engine: AVAudioEngine, format: AVAudioFormat, report: @escaping (UInt64, String) -> Void,
         problem: @escaping () -> Void, didSchedule: ((UInt64, AVAudioPCMBuffer) -> Void)? = nil,
         didRender: ((UInt64, Int64, [VoicePlayback.Mark]) -> Void)? = nil, reports: VoiceReports? = nil) {
        self.engine = engine
        self.format = format
        self.reports = reports ?? VoiceReports(report)
        self.problem = problem
        self.didSchedule = didSchedule
        self.didRender = didRender
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func speak(number: UInt64, text: String) {
        tick()
        guard pending.count + active.count < 100 else { return }
        pending.append(Sentence(number, text))
        startRendering()
    }

    private func startRendering() {
        guard rendering == nil, !pending.isEmpty else { return }
        let sentence = pending.removeFirst()
        sentence.start = scheduled
        rendering = sentence
        active.append(sentence)
        sentence.render = SentenceRender(text: sentence.text, format: format, buffer: { [self, sentence] buffer in
            sentence.frames += Int64(buffer.frameLength)
            guard sentence.live else { return }
            self.scheduled += Int64(buffer.frameLength)
            if self.startedAt == nil { self.startedAt = self.engine.isInManualRenderingMode ? self.engine.manualRenderingSampleTime : 0 }
            self.player.scheduleBuffer(buffer)
            if !self.player.isPlaying { self.player.play() }
            self.didSchedule?(sentence.number, buffer)
        }, finish: { [self, sentence] ok, marks in
            let ok = ok && sentence.frames > 0
            sentence.complete = ok
            sentence.marks = marks
            sentence.render = nil
            self.didRender?(sentence.number, sentence.frames, marks)
            if let cut = sentence.cut, let entry = sentence.reportEntry {
                self.reports.finish(entry, text: ok ? VoicePlayback.playedText(sentence.text, played: cut, total: sentence.frames, marks: marks) : "")
                sentence.cut = nil
                sentence.reportEntry = nil
            }
            guard sentence.live else { return }
            if !ok {
                self.problem()
                self.hush()
                return
            }
            self.rendering = nil
            self.startRendering()
            self.tick()
        })
    }

    func sound(at now: TimeInterval) {
        soundLock.lock()
        lastSound = now
        player.volume = 0.25
        soundLock.unlock()
    }

    func advance(to now: TimeInterval) {
        soundLock.lock()
        if let lastSound, now - lastSound >= 0.6 { self.lastSound = nil; player.volume = 1 }
        soundLock.unlock()
        tick()
    }

    private func played() -> Int64 {
        guard let startedAt else { return 0 }
        if engine.isInManualRenderingMode { return max(0, engine.manualRenderingSampleTime - startedAt) }
        guard let time = player.lastRenderTime, let at = player.playerTime(forNodeTime: time) else { return 0 }
        return max(0, at.sampleTime - Int64(ceil(player.outputPresentationLatency * at.sampleRate)))
    }

    private func tick() {
        let frame = played()
        while let first = active.first, first.complete, frame >= first.start + first.frames {
            active.removeFirst()
            first.live = false
            reports.report(first.number, text: first.text)
        }
        if active.isEmpty && rendering == nil && pending.isEmpty && startedAt != nil {
            player.stop()
            startedAt = nil
            scheduled = 0
        }
    }

    func hush() {
        tick()
        let frame = played()
        if let sentence = active.first, startedAt != nil, sentence.frames > 0, frame > sentence.start {
            let cut = max(0, min(sentence.frames, frame - sentence.start))
            if sentence.complete {
                reports.report(sentence.number, text: VoicePlayback.playedText(sentence.text, played: cut, total: sentence.frames, marks: sentence.marks))
            } else {
                sentence.reportEntry = reports.reserve(sentence.number)
                sentence.cut = cut
            }
        }
        for sentence in active { sentence.live = false }
        active.removeAll()
        pending.removeAll()
        rendering = nil
        player.stop()
        startedAt = nil
        scheduled = 0
    }

    func close() {
        hush()
        engine.detach(player)
    }
}
