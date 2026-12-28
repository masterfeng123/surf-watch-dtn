import Foundation
import Speech

enum TranscribeError: Error { case notAuthorized, unavailable }

/// 手錶傳來的語音（m4a）→ 中文文字
enum Transcriber {
    static func transcribe(_ audio: Data) async throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("rx-\(UUID().uuidString).m4a")
        try audio.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let status = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard status == .authorized else { throw TranscribeError.notAuthorized }
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: "zh-TW")), rec.isAvailable else {
            throw TranscribeError.unavailable
        }
        let req = SFSpeechURLRecognitionRequest(url: url)
        req.shouldReportPartialResults = false

        return try await withCheckedThrowingContinuation { c in
            let once = Once()
            rec.recognitionTask(with: req) { result, error in
                if let result, result.isFinal {
                    once.run { c.resume(returning: result.bestTranscription.formattedString) }
                } else if let error {
                    once.run { c.resume(throwing: error) }
                }
            }
        }
    }
}

private final class Once {
    private var done = false
    private let lock = NSLock()
    func run(_ f: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        done = true
        f()
    }
}
