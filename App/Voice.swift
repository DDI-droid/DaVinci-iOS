import AVFoundation
import Foundation
import Speech

final class VoiceInput {
    private let words: (String, Bool, Bool) -> Void
    private let cut: () -> Void
    private var latest = ""
    private var talking = false

    init(words: @escaping (String, Bool, Bool) -> Void, cut: @escaping () -> Void) {
        self.words = words
        self.cut = cut
    }

    func recognized(_ text: String, final: Bool) {
        if !text.isEmpty && !talking {
            talking = true
            cut()
        }
        if final || text != latest {
            words(text, final, !final && talking)
            latest = text
        }
        if final { latest = ""; talking = false }
    }

    func reset() {
        if talking { words(latest, true, false) }
        latest = ""
        talking = false
    }
}

final class VoiceSynthesis {
    enum Failure: Error { case noAudio, conversion, timedOut }

    struct Rendered {
        let buffer: AVAudioPCMBuffer
        let marks: [VoicePlayback.Mark]
    }

    private let synthesizer = AVSpeechSynthesizer()

    func render(_ text: String, format: AVAudioFormat) async throws -> Rendered {
        // Some Apple voices provide no timing markers, so word-sized audio pieces give conservative played boundaries.
        let source = text as NSString
        var ends: [Int] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.byWords, .substringNotRequired]) { _, range, _, _ in
            ends.append(NSRange(range, in: text).upperBound)
        }
        if ends.isEmpty { ends = [source.length] }
        else { ends[ends.count - 1] = source.length }
        var start = 0
        var chunks: [AVAudioPCMBuffer] = []
        var marks: [VoicePlayback.Mark] = []
        var frames: Int64 = 0
        for end in ends where end > start {
            try Task.checkCancellation()
            let part = source.substring(with: NSRange(location: start, length: end - start))
            let chunk = try await renderPiece(part, format: format)
            chunks.append(chunk)
            frames += Int64(chunk.frameLength)
            marks.append(.init(frame: frames, end: end))
            start = end
        }
        guard frames > 0, frames <= Int64(AVAudioFrameCount.max),
              let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { throw Failure.noAudio }
        result.frameLength = AVAudioFrameCount(frames)
        let target = UnsafeMutableAudioBufferListPointer(result.mutableAudioBufferList)
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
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
        return Rendered(buffer: result, marks: marks)
    }

    private func renderPiece(_ text: String, format: AVAudioFormat) async throws -> AVAudioPCMBuffer {
        try await withCheckedThrowingContinuation { continuation in
            let utterance = AVSpeechUtterance(string: text)
            let lock = NSLock()
            var chunks: [AVAudioPCMBuffer] = []
            var completed = false
            DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
                lock.lock()
                defer { lock.unlock() }
                guard !completed else { return }
                completed = true
                continuation.resume(throwing: Failure.timedOut)
            }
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

    func close() {
        hush()
        engine.detach(player)
    }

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
                self.player.stop()
                self.report(sentence.number, sentence.text)
                self.startNext()
            }
        }
        player.play()
    }
}

private final class VoiceFeed {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        self.request = request
        lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        request?.append(buffer)
        lock.unlock()
    }
}

@MainActor
final class Voice {
    private let words: (String, Bool, Bool) -> Void
    private let spoken: (UInt64, String) -> Void
    private let problem: (String) -> Void
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
    private let feeder = VoiceFeed()
    private let recognizer = SFSpeechRecognizer()
    private var engine: AVAudioEngine?
    private var playback: VoicePlayback?
    private var recognition: SFSpeechRecognitionTask?
    private var recognitionID: UInt64 = 0
    private var epoch: UInt64 = 0
    private var sentences: [(UInt64, String)] = []
    private var rendering = false
    private var renderTask: Task<Void, Never>?
    private var enabled = false
    private var lifetime: UInt64 = 0
    private var timer: Timer?
    private var notifications: [NSObjectProtocol] = []
    private lazy var input = VoiceInput(words: { [weak self] text, final, talking in
        self?.words(text, final, talking)
    }, cut: { [weak self] in
        self?.hush()
    })

    init(words: @escaping (String, Bool, Bool) -> Void, spoken: @escaping (UInt64, String) -> Void,
         problem: @escaping (String) -> Void) {
        self.words = words
        self.spoken = spoken
        self.problem = problem
    }

    func start() async {
        guard !enabled else { return }
        lifetime &+= 1
        let version = lifetime
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        let microphone = await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) }
        }
        guard lifetime == version else { return }
        guard speech == .authorized && microphone else {
            problem("Allow microphone and speech recognition in Settings to use voice.")
            return
        }
        enabled = true
        let center = NotificationCenter.default
        notifications.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let kind = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
            Task { @MainActor in
                guard let self else { return }
                if kind == AVAudioSession.InterruptionType.began.rawValue { self.pauseAudio() }
                else if kind == AVAudioSession.InterruptionType.ended.rawValue { self.openAudio() }
            }
        })
        notifications.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
            Task { @MainActor in
                guard let self, reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue ||
                        reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                self.pauseAudio()
                self.openAudio()
            }
        })
        openAudio()
    }

    func stop() {
        lifetime &+= 1
        enabled = false
        pauseAudio()
        for notification in notifications { NotificationCenter.default.removeObserver(notification) }
        notifications.removeAll()
    }

    func speak(number: UInt64, text: String) {
        guard sentences.count < 100 else { return }
        sentences.append((number, text))
        renderNext()
    }

    func hush() {
        epoch &+= 1
        sentences.removeAll()
        renderTask?.cancel()
        renderTask = nil
        rendering = false
        playback?.hush()
    }

    private func renderNext() {
        guard enabled, playback != nil, !rendering, !sentences.isEmpty else { return }
        let sentence = sentences.removeFirst()
        let version = epoch
        rendering = true
        renderTask = Task { [weak self] in
            guard let self else { return }
            do {
                let audio = try await VoiceSynthesis().render(sentence.1, format: self.format)
                guard self.epoch == version, self.enabled else { return }
                self.playback?.enqueue(number: sentence.0, text: sentence.1, buffer: audio.buffer, marks: audio.marks)
            } catch {
                if self.epoch == version { self.problem("Apple voice could not render this sentence.") }
            }
            guard self.epoch == version else { return }
            self.renderTask = nil
            self.rendering = false
            self.renderNext()
        }
    }

    private func openAudio() {
        guard enabled, engine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            try inputNode.setVoiceProcessingEnabled(true)
            let playback = VoicePlayback(engine: engine, format: format) { [weak self] number, text in
                self?.spoken(number, text)
            }
            let feeder = feeder
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputNode.outputFormat(forBus: 0)) { [weak self] buffer, _ in
                feeder.append(buffer)
                guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
                var power: Float = 0
                for i in 0..<Int(buffer.frameLength) { power += samples[i] * samples[i] }
                guard sqrt(power / Float(buffer.frameLength)) > 0.012 else { return }
                let now = ProcessInfo.processInfo.systemUptime
                Task { @MainActor in self?.playback?.sound(at: now) }
            }
            self.engine = engine
            self.playback = playback
            startRecognition()
            try engine.start()
            renderNext()
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.playback?.advance(to: ProcessInfo.processInfo.systemUptime)
                    if self.recognition == nil { self.startRecognition() }
                }
            }
            problem("")
        } catch {
            pauseAudio()
            problem("Voice audio could not start: \(error.localizedDescription)")
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.openAudio() }
            }
        }
    }

    private func startRecognition() {
        guard enabled, engine != nil, recognition == nil, let recognizer, recognizer.isAvailable else { return }
        recognitionID &+= 1
        let id = recognitionID
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        feeder.set(request)
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let transcript = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.recognitionID == id, self.enabled else { return }
                if let transcript { self.input.recognized(transcript, final: final) }
                if final || failed {
                    if failed { self.input.reset() }
                    self.recognition = nil
                    self.feeder.set(nil)
                    self.recognitionID &+= 1
                    try? await Task.sleep(for: .milliseconds(300))
                    if self.enabled && self.engine != nil { self.startRecognition() }
                }
            }
        }
    }

    private func pauseAudio() {
        recognitionID &+= 1
        feeder.set(nil)
        recognition?.cancel()
        recognition = nil
        input.reset()
        hush()
        timer?.invalidate()
        timer = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            playback?.close()
        }
        playback = nil
        engine = nil
    }
}
