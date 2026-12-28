import Foundation
import AVFoundation

/// 錄 3～8 秒語音，AAC 16 kHz 單聲道（約 2 KB/秒）
@MainActor
final class Recorder {
    private var rec: AVAudioRecorder?
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent("cmd.m4a")

    func start(_ done: @escaping @MainActor (Bool) -> Void) {
        AVAudioApplication.requestRecordPermission { granted in
            Task { @MainActor in
                guard granted else { done(false); return }
                do {
                    let s = AVAudioSession.sharedInstance()
                    try s.setCategory(.playAndRecord, mode: .default)
                    try s.setActive(true)
                    try? FileManager.default.removeItem(at: self.url)
                    let settings: [String: Any] = [
                        AVFormatIDKey: kAudioFormatMPEG4AAC,
                        AVSampleRateKey: 16_000,
                        AVNumberOfChannelsKey: 1,
                        AVEncoderBitRateKey: 16_000,
                    ]
                    let r = try AVAudioRecorder(url: self.url, settings: settings)
                    guard r.record(forDuration: 8) else { done(false); return }
                    self.rec = r
                    done(true)
                } catch {
                    done(false)
                }
            }
        }
    }

    func stop() -> Data? {
        rec?.stop()
        rec = nil
        return try? Data(contentsOf: url)
    }
}
