import AVFoundation
import Foundation
import Combine
import Speech

private final class SpeechOnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func tryClaim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

private final class SpeechTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: SFSpeechRecognitionTask?
    private var cancelled = false

    func set(_ task: SFSpeechRecognitionTask) {
        lock.lock()
        let shouldCancel = cancelled
        self.task = task
        lock.unlock()
        if shouldCancel {
            task.cancel()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let current = task
        lock.unlock()
        current?.cancel()
    }
}

private final class SafeAudioFileWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var file: AVAudioFile?

    init?(url: URL, settings: [String: Any], commonFormat: AVAudioCommonFormat, interleaved: Bool) {
        guard let audioFile = try? AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: commonFormat,
            interleaved: interleaved
        ) else {
            return nil
        }
        self.file = audioFile
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        guard let file else { return }
        try? file.write(from: buffer)
    }

    func close() {
        lock.lock()
        defer { lock.unlock() }
        file = nil
    }
}

private func installSpeechAudioTap(
    on inputNode: AVAudioInputNode,
    format: AVAudioFormat,
    request: SFSpeechAudioBufferRecognitionRequest?,
    writer: SafeAudioFileWriter?
) {
    inputNode.removeTap(onBus: 0)
    inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        request?.append(buffer)
        writer?.write(buffer)
    }
}

@MainActor
final class SpeechDictationController: ObservableObject {
    @Published var isRecording: Bool = false
    @Published var isTranscribing: Bool = false
    @Published var detectedLanguage: String? = nil
    @Published var errorMessage: String?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var fileWriter: SafeAudioFileWriter?
    private var baseText: String = ""
    private var sessionGeneration: UInt64 = 0
    private var transcribeTask: Task<Void, Never>?
    private var recordingFileURL: URL?
    private var recordingStartedAt: Date?
    private var latestLiveTranscript: String = ""
    private var latestLiveConfidence: Float = 0
    private var primaryLocaleId: String = "zh-CN"
    private var speechAuthorized: Bool = false
    private var activeTranscribeAudio: (@Sendable (Data, String) async throws -> (text: String, language: String?))?
    private var activeOnTranscript: (@MainActor (String) -> Void)?

    nonisolated static func preferredRecognitionLocales(
        preferredLanguages: [String] = Locale.preferredLanguages,
        supportedIdentifiers: Set<String>? = nil
    ) -> [Locale] {
        let rawSupported = supportedIdentifiers ?? Set(SFSpeechRecognizer.supportedLocales().map(\.identifier))
        var supportedMap: [String: String] = [:]
        // Sort deterministically so hyphenated identifiers (e.g. "zh-CN") win over "zh_CN" if both exist.
        for id in rawSupported.sorted() {
            let norm = normalizeLocaleIdentifier(id)
            if !norm.isEmpty && supportedMap[norm] == nil {
                supportedMap[norm] = id
            }
        }

        var ordered: [(norm: String, canonical: String)] = []
        var seen: Set<String> = []

        func appendCandidate(_ canonical: String) {
            let norm = normalizeLocaleIdentifier(canonical)
            guard !norm.isEmpty, seen.insert(norm).inserted else { return }
            ordered.append((norm, canonical))
        }

        for lang in preferredLanguages {
            let trimmed = lang.trimmingCharacters(in: .whitespacesAndNewlines)
            let norm = normalizeLocaleIdentifier(trimmed)
            guard !norm.isEmpty else { continue }

            if norm == "zh-hant-hk" || norm == "zh-hant-mo" || norm == "zh-hk" || norm == "zh-mo" {
                appendCandidate("zh-HK")
            } else if norm.hasPrefix("zh-hant") || norm == "zh-tw" {
                appendCandidate("zh-TW")
            } else if norm.hasPrefix("zh-hans") || norm == "zh-cn" || norm == "zh-sg" || norm == "zh" {
                appendCandidate("zh-CN")
            } else if norm == "en" {
                appendCandidate("en-US")
            } else if norm.hasPrefix("en-") {
                if supportedMap[norm] != nil {
                    appendCandidate(trimmed.replacingOccurrences(of: "_", with: "-"))
                } else {
                    appendCandidate("en-US")
                }
            } else {
                appendCandidate(trimmed.replacingOccurrences(of: "_", with: "-"))
            }
        }

        appendCandidate("zh-CN")
        appendCandidate("en-US")

        if supportedIdentifiers == nil && supportedMap.isEmpty {
            return ordered.map { Locale(identifier: $0.canonical) }
        }

        var result: [Locale] = []
        var emitted: Set<String> = []
        for entry in ordered {
            if let matched = supportedMap[entry.norm] {
                let key = normalizeLocaleIdentifier(matched)
                if emitted.insert(key).inserted {
                    result.append(Locale(identifier: matched))
                }
            }
        }
        return result
    }

    nonisolated static func pickBestTranscription(
        _ candidates: [(localeId: String, text: String, averageConfidence: Float)]
    ) -> (localeId: String, text: String)? {
        var best: (localeId: String, text: String, confidence: Float)?
        for candidate in candidates {
            let trimmed = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let conf = candidate.averageConfidence.isFinite ? candidate.averageConfidence : 0
            guard let current = best else {
                best = (candidate.localeId, trimmed, conf)
                continue
            }
            if conf > current.confidence || (conf == current.confidence && trimmed.count > current.text.count) {
                best = (candidate.localeId, trimmed, conf)
            }
        }
        guard let best else { return nil }
        return (best.localeId, best.text)
    }

    func toggle(
        currentText: String,
        transcribeAudio: (@Sendable (Data, String) async throws -> (text: String, language: String?))? = nil,
        onTranscript: @escaping @MainActor (String) -> Void
    ) async {
        if isRecording {
            stop(cancelTranscription: false)
            return
        }
        if isTranscribing {
            return
        }
        errorMessage = nil
        detectedLanguage = nil
        let permGen = sessionGeneration
        let permissions = await requestPermissions()
        guard sessionGeneration == permGen, !isRecording, !isTranscribing else { return }
        guard permissions.micGranted && (permissions.speechAuthorized || transcribeAudio != nil) else {
            errorMessage = "请在系统设置中允许 LobeChamber 使用麦克风与语音识别权限。"
            return
        }
        self.speechAuthorized = permissions.speechAuthorized
        startRecording(
            baseText: currentText,
            speechAuthorized: permissions.speechAuthorized,
            transcribeAudio: transcribeAudio,
            onTranscript: onTranscript
        )
    }

    func stop(cancelTranscription: Bool = false) {
        if cancelTranscription {
            sessionGeneration &+= 1
            transcribeTask?.cancel()
            transcribeTask = nil
            tearDownAudioCapture()
            if let fileURL = recordingFileURL {
                try? FileManager.default.removeItem(at: fileURL)
                recordingFileURL = nil
            }
            recordingStartedAt = nil
            latestLiveTranscript = ""
            latestLiveConfidence = 0
            activeTranscribeAudio = nil
            activeOnTranscript = nil
            isRecording = false
            isTranscribing = false
            return
        }

        let wasRecording = isRecording
        let gen = sessionGeneration
        let fileURL = recordingFileURL
        let elapsed = recordingStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        let prefix = baseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : (baseText + " ")
        let liveText = latestLiveTranscript
        let liveConf = latestLiveConfidence
        let primaryLocale = primaryLocaleId
        let canUseSpeech = speechAuthorized
        let transcribeFn = activeTranscribeAudio
        let onTranscriptFn = activeOnTranscript

        tearDownAudioCapture()
        recordingFileURL = nil
        recordingStartedAt = nil
        latestLiveTranscript = ""
        latestLiveConfidence = 0
        activeTranscribeAudio = nil
        activeOnTranscript = nil
        isRecording = false

        guard wasRecording, let fileURL else {
            if let fileURL {
                try? FileManager.default.removeItem(at: fileURL)
            }
            return
        }

        guard elapsed >= 0.35,
              let data = try? Data(contentsOf: fileURL),
              !data.isEmpty,
              let onTranscriptFn else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }

        let needsOnDeviceFallback = canUseSpeech && (liveText.isEmpty || (liveConf > 0 && liveConf < 0.65))
        guard transcribeFn != nil || needsOnDeviceFallback else {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }

        isTranscribing = true
        transcribeTask?.cancel()
        transcribeTask = Task { @MainActor [weak self] in
            defer {
                try? FileManager.default.removeItem(at: fileURL)
                if let self, self.sessionGeneration == gen {
                    self.isTranscribing = false
                    self.transcribeTask = nil
                }
            }

            if let transcribeFn {
                do {
                    let (text, lang) = try await transcribeFn(data, "audio/m4a")
                    guard !Task.isCancelled, let self, self.sessionGeneration == gen else { return }
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        self.detectedLanguage = lang
                        onTranscriptFn(prefix + trimmed)
                        return
                    }
                } catch {
                    guard !Task.isCancelled, let self, self.sessionGeneration == gen else { return }
                }
            }

            guard canUseSpeech, (liveText.isEmpty || (liveConf > 0 && liveConf < 0.65)) else {
                return
            }

            var candidates: [(localeId: String, text: String, averageConfidence: Float)] = []
            if !liveText.isEmpty {
                candidates.append((primaryLocale, liveText, liveConf))
            }

            let fallbackLocales = Self.selectFallbackLocales(
                from: Self.preferredRecognitionLocales(),
                limit: 2
            )
            for locale in fallbackLocales {
                guard !Task.isCancelled else { return }
                if let result = await Self.recognizeURL(fileURL, locale: locale, timeoutNs: 4_000_000_000) {
                    candidates.append((locale.identifier, result.text, result.averageConfidence))
                }
            }

            guard !Task.isCancelled, let self, self.sessionGeneration == gen else { return }
            if let best = Self.pickBestTranscription(candidates) {
                self.detectedLanguage = best.localeId
                if best.text != liveText.trimmingCharacters(in: .whitespacesAndNewlines) {
                    onTranscriptFn(prefix + best.text)
                }
            }
        }
    }

    private func tearDownAudioCapture() {
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        fileWriter?.close()
        fileWriter = nil
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func requestPermissions() async -> (micGranted: Bool, speechAuthorized: Bool) {
        let micGranted: Bool
        if #available(iOS 17.0, *) {
            micGranted = await AVAudioApplication.requestRecordPermission()
        } else {
            micGranted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
        guard micGranted else { return (false, false) }
        let speechStatus = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        return (true, speechStatus == .authorized)
    }

    private func startRecording(
        baseText: String,
        speechAuthorized: Bool,
        transcribeAudio: (@Sendable (Data, String) async throws -> (text: String, language: String?))?,
        onTranscript: @escaping @MainActor (String) -> Void
    ) {
        stop(cancelTranscription: true)
        let gen = sessionGeneration
        self.baseText = baseText
        self.speechAuthorized = speechAuthorized

        let preferredLocales = Self.preferredRecognitionLocales()
        var recognizer: SFSpeechRecognizer?
        if speechAuthorized {
            for locale in preferredLocales {
                if let candidate = SFSpeechRecognizer(locale: locale), candidate.isAvailable {
                    recognizer = candidate
                    self.primaryLocaleId = locale.identifier
                    break
                }
            }
        }
        if recognizer == nil, let first = preferredLocales.first {
            self.primaryLocaleId = first.identifier
        }
        if recognizer == nil && transcribeAudio == nil {
            errorMessage = "当前设备的语音识别服务暂不可用。"
            return
        }

        let cacheDir = Self.dictationCacheDirectory()
        if let cacheDir {
            Self.cleanupOldRecordings(in: cacheDir)
        }
        let candidateFileURL = cacheDir?.appendingPathComponent("\(UUID().uuidString.lowercased()).m4a")
        var writer: SafeAudioFileWriter?

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                errorMessage = "无法初始化麦克风输入格式。"
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                return
            }

            if let candidateFileURL {
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: Int(max(1, format.channelCount)),
                    AVEncoderBitRateKey: 32000,
                ]
                writer = SafeAudioFileWriter(
                    url: candidateFileURL,
                    settings: settings,
                    commonFormat: format.commonFormat,
                    interleaved: format.isInterleaved
                )
                if writer == nil {
                    try? FileManager.default.removeItem(at: candidateFileURL)
                }
            }

            if recognizer == nil && writer == nil {
                errorMessage = "当前设备的语音识别服务暂不可用。"
                try? session.setActive(false, options: .notifyOthersOnDeactivation)
                return
            }

            let request: SFSpeechAudioBufferRecognitionRequest?
            if recognizer != nil {
                let req = SFSpeechAudioBufferRecognitionRequest()
                req.shouldReportPartialResults = true
                req.addsPunctuation = true
                request = req
            } else {
                request = nil
            }

            installSpeechAudioTap(on: inputNode, format: format, request: request, writer: writer)
            engine.prepare()
            try engine.start()

            self.audioEngine = engine
            self.recognitionRequest = request
            self.fileWriter = writer
            self.recordingFileURL = (writer != nil) ? candidateFileURL : nil
            self.recordingStartedAt = Date()
            self.latestLiveTranscript = ""
            self.latestLiveConfidence = 0
            self.activeTranscribeAudio = transcribeAudio
            self.activeOnTranscript = onTranscript
            self.isRecording = true

            if let recognizer, let request {
                let prefix = baseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : (baseText + " ")
                self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                    let formatted = result?.bestTranscription.formattedString
                    let avgConfidence = result.map { Self.averageSegmentConfidence($0.bestTranscription) }
                    let isFinal = result?.isFinal ?? false
                    let errMsg = error?.localizedDescription
                    Task { @MainActor [weak self] in
                        guard let self, self.sessionGeneration == gen else { return }
                        if let formatted, !formatted.isEmpty {
                            self.latestLiveTranscript = formatted
                            if let avgConfidence {
                                self.latestLiveConfidence = avgConfidence
                            }
                            onTranscript(prefix + formatted)
                        }
                        if (isFinal || errMsg != nil) && self.isRecording {
                            if let errMsg, self.recordingFileURL == nil && self.latestLiveTranscript.isEmpty {
                                self.errorMessage = "语音识别中断：\(errMsg)"
                            }
                            self.stop(cancelTranscription: false)
                        }
                    }
                }
            }
        } catch {
            writer?.close()
            if let candidateFileURL {
                try? FileManager.default.removeItem(at: candidateFileURL)
            }
            errorMessage = "启动语音输入失败：\(error.localizedDescription)"
            stop(cancelTranscription: true)
        }
    }

    private nonisolated static func normalizeLocaleIdentifier(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
    }

    private nonisolated static func averageSegmentConfidence(_ transcription: SFTranscription) -> Float {
        let nonZero = transcription.segments.map(\.confidence).filter { $0 > 0 }
        guard !nonZero.isEmpty else { return 0 }
        return nonZero.reduce(0, +) / Float(nonZero.count)
    }

    private nonisolated static func selectFallbackLocales(from locales: [Locale], limit: Int) -> [Locale] {
        var chosen: [Locale] = []
        var seenLangs: Set<String> = []
        for locale in locales {
            let norm = normalizeLocaleIdentifier(locale.identifier)
            let baseLang = norm.split(separator: "-").first.map(String.init) ?? norm
            if seenLangs.insert(baseLang).inserted {
                chosen.append(locale)
                if chosen.count >= limit { return chosen }
            }
        }
        for locale in locales where chosen.count < limit {
            let norm = normalizeLocaleIdentifier(locale.identifier)
            if !chosen.contains(where: { normalizeLocaleIdentifier($0.identifier) == norm }) {
                chosen.append(locale)
            }
        }
        return chosen
    }

    private nonisolated static func recognizeURL(
        _ url: URL,
        locale: Locale,
        timeoutNs: UInt64
    ) async -> (text: String, averageConfidence: Float)? {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            return nil
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        let taskBox = SpeechTaskBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<(text: String, averageConfidence: Float)?, Never>) in
                let once = SpeechOnceFlag()
                let timeoutTask = Task {
                    try? await Task.sleep(nanoseconds: timeoutNs)
                    if once.tryClaim() {
                        taskBox.cancel()
                        continuation.resume(returning: nil)
                    }
                }
                let recTask = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        timeoutTask.cancel()
                        let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                        let conf = Self.averageSegmentConfidence(result.bestTranscription)
                        if once.tryClaim() {
                            continuation.resume(returning: text.isEmpty ? nil : (text, conf))
                        }
                        return
                    }
                    if error != nil {
                        timeoutTask.cancel()
                        if once.tryClaim() {
                            continuation.resume(returning: nil)
                        }
                    }
                }
                taskBox.set(recTask)
            }
        } onCancel: {
            taskBox.cancel()
        }
    }

    private nonisolated static func dictationCacheDirectory() -> URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = caches.appendingPathComponent("VoiceDictation", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private nonisolated static func cleanupOldRecordings(in dir: URL, olderThan seconds: TimeInterval = 3600) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-seconds)
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let modified = values?.contentModificationDate ?? .distantPast
            if modified < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }
}
