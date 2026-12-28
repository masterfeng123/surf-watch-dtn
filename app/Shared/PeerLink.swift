import Foundation
import WatchConnectivity

/// 手錶 ↔ 手機的實體鏈路（WatchConnectivity）。
/// 另外內建「海況模擬」：隨機丟包、強制斷線，在家也能展示 DTN 的重傳與去重。
final class PeerLink: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var reachable = false
    @Published var lossRate: Double = 0      // 0～1：每個封包（雙向）被丟棄的機率
    @Published var forcedDown = false        // 模擬被浪捲進水裡

    var onData: ((Data) -> Void)?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var isUp: Bool {
        !forcedDown && WCSession.isSupported()
            && WCSession.default.activationState == .activated
            && WCSession.default.isReachable
    }

    /// 回傳 false = 鏈路斷（呼叫端會把資料留在 outbox）
    func send(_ data: Data) -> Bool {
        guard isUp else { return false }
        if Double.random(in: 0..<1) < lossRate { return true }   // 送出去了，但「掉進海裡」
        WCSession.default.sendMessageData(data, replyHandler: nil, errorHandler: { _ in })
        return true
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        refresh(session)
    }

    func sessionReachabilityDidChange(_ session: WCSession) { refresh(session) }

    func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        DispatchQueue.main.async {
            if self.forcedDown || Double.random(in: 0..<1) < self.lossRate { return }
            self.onData?(messageData)
        }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
    #endif

    private func refresh(_ s: WCSession) {
        let r = s.activationState == .activated && s.isReachable
        DispatchQueue.main.async { self.reachable = r }
    }
}
