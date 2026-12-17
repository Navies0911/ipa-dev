import AVFoundation
import Foundation
import Observation
import Speech

private func installSpeechAudioTap(
    on inputNode: AVAudioInputNode,
    format: AVAudioFormat,
    request: SFSpeechAudioBufferRecognitionRequest
) {
    inputNode.removeTap(onBus: 0)
    inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
        request.append(buffer)
    }
}

@MainActor
@Observable
final class SpeechDictationController {
    var isRecording: Bool = false
    var errorMessage: String?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var baseText: String = ""

    func toggle(currentText: String, onTranscript: @escaping @MainActor (String) -> Void) async {
        if isRecording {
            stop()
            return
        }
        errorMessage = nil
        let authorized = await requestPermissions()
        guard authorized else {
            errorMessage = "请在系统设置中允许 LobeChamber 使用麦克风与语音识别权限。"
            return
        }
        startRecording(baseText: currentText, onTranscript: onTranscript)
    }

    func stop() {
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func requestPermissions() async -> Bool {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard speechStatus == .authorized else { return false }
        let micGranted = await AVAudioApplication.requestRecordPermission()
        return micGranted
    }

    private func startRecording(baseText: String, onTranscript: @escaping @MainActor (String) -> Void) {
        let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "当前设备的语音识别服务暂不可用。"
            return
        }

        stop()
        self.baseText = baseText

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let engine = AVAudioEngine()
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else {
                errorMessage = "无法初始化麦克风输入格式。"
                return
            }

            installSpeechAudioTap(on: inputNode, format: format, request: request)
            engine.prepare()
            try engine.start()

            self.audioEngine = engine
            self.recognitionRequest = request
            self.isRecording = true

            let prefix = baseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : (baseText + " ")
            self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let formatted = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let errMsg = error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let formatted, !formatted.isEmpty {
                        onTranscript(prefix + formatted)
                    }
                    if isFinal || errMsg != nil {
                        if let errMsg, self.isRecording {
                            self.errorMessage = "语音识别中断：\(errMsg)"
                        }
                        self.stop()
                    }
                }
            }
        } catch {
            errorMessage = "启动语音输入失败：\(error.localizedDescription)"
            stop()
        }
    }
}
