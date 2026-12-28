import Foundation
import CoreMotion

/// 安全空檔偵測：最近 3 秒手腕加速度很小 → 判定坐在板上等浪，可以播報。
/// 划水、乘浪、被浪捲時加速度大，回覆會留在手錶裡等。
final class SafeWindow: ObservableObject {
    @Published private(set) var isSafe = false
    @Published private(set) var motion: Double = 0

    private let mm = CMMotionManager()
    private var samples: [Double] = []
    static let threshold = 0.06   // g

    func start() {
        guard mm.isDeviceMotionAvailable else { isSafe = true; return }   // 模擬器：當作安全
        mm.deviceMotionUpdateInterval = 0.1
        mm.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let a = m?.userAcceleration else { return }
            self.samples.append((a.x * a.x + a.y * a.y + a.z * a.z).squareRoot())
            if self.samples.count > 30 { self.samples.removeFirst() }
            let avg = self.samples.reduce(0, +) / Double(self.samples.count)
            self.motion = avg
            let safe = self.samples.count >= 30 && avg < Self.threshold
            if safe != self.isSafe { self.isSafe = safe }
        }
    }
}
