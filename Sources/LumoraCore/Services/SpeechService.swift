import Foundation
import Speech
import AVFoundation
import Observation

/// Live speech-to-text using Apple's Speech framework (real-time partial
/// results). Used by the AI composer's microphone button and the
/// "hold Space to talk" gesture. (DeepSeek has no ASR endpoint, so we use the
/// on-device/system recognizer for voice — it is what actually works offline.)
@MainActor
@Observable
public final class SpeechService {
    public static let shared = SpeechService()
    private init() {}

    public private(set) var transcript = ""
    public private(set) var isRunning = false
    public private(set) var lastError: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let engine = AVAudioEngine()

    // MARK: Public

    public func start() {
        guard !isRunning else { return }
        transcript = ""
        lastError = nil
        requestAuthorization { [weak self] granted in
            guard let self else { return }
            guard granted else {
                self.lastError = "未获得语音识别/麦克风权限"
                return
            }
            Task { @MainActor in self.beginRecognition() }
        }
    }

    public func stop() {
        guard isRunning else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isRunning = false
    }

    public func toggle() { isRunning ? stop() : start() }

    // MARK: Auth

    private func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { speechStatus in
            let speechOK = (speechStatus == .authorized)
            #if os(macOS)
            AVCaptureDevice.requestAccess(for: .audio) { micOK in
                completion(speechOK && micOK)
            }
            #else
            AVAudioApplication.requestRecordPermission { micOK in
                completion(speechOK && micOK)
            }
            #endif
        }
    }

    // MARK: Recognition

    private func beginRecognition() {
        guard let recognizer, recognizer.isAvailable else {
            lastError = "语音识别当前不可用"
            return
        }
        do {
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            request = req

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                req.append(buffer)
            }
            engine.prepare()
            try engine.start()
            isRunning = true

            task = recognizer.recognitionTask(with: req) { [weak self] result, error in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    Task { @MainActor in self.transcript = text }
                    if result.isFinal {
                        Task { @MainActor in self.stop() }
                    }
                }
                if let error {
                    Task { @MainActor in
                        self.lastError = error.localizedDescription
                        self.stop()
                    }
                }
            }
        } catch {
            lastError = "启动录音失败：\(error.localizedDescription)"
            isRunning = false
        }
    }
}
