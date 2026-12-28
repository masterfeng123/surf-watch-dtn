import Foundation
import AVFoundation
import Combine
import WatchKit

struct Reply: Codable, Identifiable {
    var id = UUID()
    var text: String
    var alert: Bool
    var origin: UInt32
    var playedLatency: Int? = nil
}

@MainActor
final class WatchModel: ObservableObject {
    let link = PeerLink()
    let dtn = DTNEndpoint(name: "watch")
    let safety = SafeWindow()
    private let recorder = Recorder()
    private let speaker = AVSpeechSynthesizer()
    private var bag = Set<AnyCancellable>()

    @Published var isRecording = false
    @Published var pending: [Reply] = [] { didSet { persist() } }
    @Published var history: [Reply] = [] { didSet { persist() } }
    @Published var lastLog = "準備好了"
    @Published var autoPlay = true
    @Published var seaMode = 0 { didSet { link.lossRate = [0, 0.2, 0.45][seaMode] } }
    @Published var simUnderwater = false { didSet { link.forcedDown = simUnderwater } }

    init() {
        link.onData = { [weak self] d in self?.dtn.receive(d) }
        dtn.transport = { [weak self] d in self?.link.send(d) ?? false }
        dtn.onDeliver = { [weak self] d in self?.deliver(d) }
        dtn.onLog = { [weak self] s in self?.lastLog = s }
        for p in [dtn.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                  link.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                  safety.objectWillChange.map { _ in () }.eraseToAnyPublisher()] {
            p.receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        }
        restore()
        link.activate()
        safety.start()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    var linkUp: Bool { link.reachable && !simUnderwater }

    func toggleRecord() {
        if isRecording {
            isRecording = false
            if let data = recorder.stop(), data.count > 0 {
                dtn.enqueue(.cmd, data: data, note: "語音指令")
                WKInterfaceDevice.current().play(.click)
            }
        } else {
            recorder.start { [weak self] ok in
                self?.isRecording = ok
                if !ok { self?.lastLog = "無法錄音，請允許麥克風" }
                else { WKInterfaceDevice.current().play(.start) }
            }
        }
    }

    private func deliver(_ d: Delivered) {
        let r = Reply(text: String(decoding: d.data, as: UTF8.self), alert: d.type == .alert, origin: d.origin)
        if r.alert {
            // 安全警報：不等安全空檔，立刻連續強震動
            for k in 0..<3 {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(k) * 700_000_000)
                    WKInterfaceDevice.current().play(.failure)
                }
            }
            pending.insert(r, at: 0)
        } else {
            pending.append(r)
        }
    }

    private func tick() {
        if autoPlay && safety.isSafe && !speaker.isSpeaking && !isRecording && !pending.isEmpty { playNext() }
    }

    func playNext() {
        guard !pending.isEmpty else { return }
        var r = pending.removeFirst()
        r.playedLatency = Int(DTNClock.now()) - Int(r.origin)
        history.insert(r, at: 0)
        if history.count > 20 { history.removeLast() }
        WKInterfaceDevice.current().play(.notification)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            let u = AVSpeechUtterance(string: r.text)
            u.voice = AVSpeechSynthesisVoice(language: "zh-TW")
            u.rate = 0.52
            self.speaker.speak(u)
        }
    }

    func clearAll() {
        pending = []; history = []; dtn.resetStats()
    }

    // MARK: 持久化（回覆在播報前不能遺失）
    private let key = "replies.v1"
    private struct Saved: Codable { var pending: [Reply]; var history: [Reply] }
    private var restoring = false
    private func persist() {
        guard !restoring, let d = try? JSONEncoder().encode(Saved(pending: pending, history: history)) else { return }
        UserDefaults.standard.set(d, forKey: key)
    }
    private func restore() {
        guard let d = UserDefaults.standard.data(forKey: key),
              let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        restoring = true
        pending = s.pending; history = s.history
        restoring = false
    }
}
