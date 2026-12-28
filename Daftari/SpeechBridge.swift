import Foundation
import AVFoundation
import Speech
import WebKit

/// Native dictation for the web page. The page keeps using the standard
/// SpeechRecognition API; a small script injected by WebShell maps that API onto
/// this bridge, because WKWebView has no speech recognition of its own.
final class SpeechBridge: NSObject, WKScriptMessageHandler {
    static let handlerName = "daftariSpeech"
    private weak var shell: WebShell?
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let engine = AVAudioEngine()
    private var activeId = ""
    private var limit: DispatchWorkItem?

    init(shell: WebShell) {
        self.shell = shell
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.handlerName, let body = message.body as? [String: Any] else { return }
        let action = (body["action"] as? String) ?? ""
        let id = (body["id"] as? String) ?? ""
        switch action {
        case "start": start(id: id, lang: (body["lang"] as? String) ?? "ar-SA")
        case "stop": stop(abort: false)
        case "abort": stop(abort: true)
        default: break
        }
    }

    private func start(id: String, lang: String) {
        stop(abort: true)
        activeId = id
        let locale = Locale(identifier: Self.normalizedLocale(lang))
        recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer()
        guard let recognizer, recognizer.isAvailable else {
            fail("service-not-allowed", "Speech recognition is not available right now.")
            return
        }
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            guard let self else { return }
            guard status == .authorized else {
                self.fail(status == .denied || status == .restricted ? "not-allowed" : "service-not-allowed",
                          "Speech recognition permission was not granted.")
                return
            }
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                guard granted else {
                    self.fail("not-allowed", "Microphone permission was not granted.")
                    return
                }
                DispatchQueue.main.async { self.begin(recognizer: recognizer, id: id) }
            }
        }
    }

    private func begin(recognizer: SFSpeechRecognizer, id: String) {
        guard activeId == id, engine.isRunning == false else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            if #available(iOS 13.0, *) { request.requiresOnDeviceRecognition = false }
            self.request = request
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.inputFormat(forBus: 0)) { buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    self.send(["type": "result", "text": text, "isFinal": result.isFinal])
                    if result.isFinal { self.finish() }
                    return
                }
                if let error {
                    self.handle(error)
                }
            }
            let cap = DispatchWorkItem { [weak self] in self?.stop(abort: false) }
            limit = cap
            DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: cap)
        } catch {
            fail("audio-capture", error.localizedDescription)
        }
    }

    private func stop(abort: Bool) {
        limit?.cancel()
        limit = nil
        guard !activeId.isEmpty else { return }
        if abort {
            task?.cancel()
            finish()
            return
        }
        request?.endAudio()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.finish()
        }
    }

    private func finish() {
        guard !activeId.isEmpty else { return }
        limit?.cancel()
        limit = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        task = nil
        request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        send(["type": "end"])
        activeId = ""
    }

    private func fail(_ code: String, _ message: String) {
        send(["type": "error", "error": code, "message": message])
        finish()
    }

    private func handle(_ error: Error) {
        let ns = error as NSError
        if ns.domain == "kAFAssistantErrorDomain" {
            if ns.code == 203 {
                fail("no-speech", "No speech was heard.")
                return
            }
            if ns.code == 216 || ns.code == 1110 || ns.code == 301 {
                finish()
                return
            }
        }
        fail("network", ns.localizedDescription)
    }

    private func send(_ payload: [String: Any]) {
        var body = payload
        body["id"] = activeId
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let json = String(data: data, encoding: .utf8) else { return }
        let js = "window.dispatchEvent(new CustomEvent('daftari-speech', { detail: \(json) }));"
        DispatchQueue.main.async { [weak self] in self?.shell?.runJS(js) }
    }

    static func normalizedLocale(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value.isEmpty { return "ar-SA" }
        if value.contains("-") || value.contains("_") { return value.replacingOccurrences(of: "_", with: "-") }
        switch value {
        case "ar": return "ar-SA"
        case "en": return "en-US"
        case "hi": return "hi-IN"
        case "bn": return "bn-BD"
        case "fil": return "fil-PH"
        case "id": return "id-ID"
        default: return value
        }
    }
}
