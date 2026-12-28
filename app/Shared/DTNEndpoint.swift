import Foundation
import Combine

/// 一個待送的 Bundle（存在本機，直到對方 SACK 收齊才刪除 = 保管轉移）
struct DTNBundle: Codable, Identifiable {
    var id: UInt16
    var type: FrameType
    var flags: UInt8
    var origin: UInt32
    var data: Data
    var acked: [Bool]
    var lastSent: [Date?]
    var rto: [Double]
    var note: String
    var total: Int { acked.count }
    var ackedCount: Int { acked.filter { $0 }.count }
}

/// 接收中的 Bundle（也要存起來，App 重開才不會卡住）
struct RxState: Codable {
    var type: FrameType
    var flags: UInt8
    var origin: UInt32
    var parts: [Data?]
    var got: [Bool] { parts.map { $0 != nil } }
}

struct DTNStats: Codable {
    var sent = 0, retx = 0, dup = 0, bytes = 0, crcFail = 0, delivered = 0, received = 0
}

struct Delivered {
    let type: FrameType
    let bid: UInt16
    let data: Data
    let flags: FrameFlags
    let origin: UInt32
}

/// DTN 端點：分片、SACK、指數退避重傳、序號去重、持久化。
/// 手錶和手機各跑一個，傳輸層由 `transport` 注入（回傳 false 代表鏈路斷）。
@MainActor
final class DTNEndpoint: ObservableObject {
    static let fragSize = 512
    static let maxPerTick = 3
    static let rtoStart = 3.0, rtoMax = 16.0

    @Published private(set) var outbox: [DTNBundle] = []
    @Published private(set) var stats = DTNStats()

    var transport: ((Data) -> Bool)?
    var onDeliver: ((Delivered) -> Void)?
    var onCustody: ((DTNBundle) -> Void)?
    var onLog: ((String) -> Void)?

    private var rx: [UInt16: RxState] = [:]
    private var completed: [UInt16: Date] = [:]
    private var nextBid: UInt16 = 1
    private let file: URL
    private var timer: Timer?

    private struct Store: Codable {
        var outbox: [DTNBundle]
        var rx: [UInt16: RxState]
        var completed: [UInt16: Date]
        var nextBid: UInt16
        var stats: DTNStats
    }

    init(name: String) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("dtn-\(name).json")
        load()
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pump() }
        }
    }

    // MARK: 發送

    @discardableResult
    func enqueue(_ type: FrameType, data: Data, priority: Bool = false,
                 origin: UInt32? = nil, note: String = "") -> UInt16? {
        let n = max(1, Int((Double(data.count) / Double(Self.fragSize)).rounded(.up)))
        guard n <= 255 else { log("資料太大（\(data.count) B），超過 255 片"); return nil }
        let bid = nextBid
        nextBid = nextBid &+ 1
        if nextBid == 0 { nextBid = 1 }
        var flags: FrameFlags = .ackReq
        if priority { flags.insert(.prio) }
        let b = DTNBundle(id: bid, type: type, flags: flags.rawValue, origin: origin ?? DTNClock.now(),
                          data: data, acked: Array(repeating: false, count: n),
                          lastSent: Array(repeating: nil, count: n),
                          rto: Array(repeating: Self.rtoStart, count: n), note: note)
        if priority { outbox.insert(b, at: 0) } else { outbox.append(b) }
        log("#\(hex(bid)) 排入 outbox：\(data.count) B，\(n) 片")
        save()
        pump()
        return bid
    }

    func pump() {
        guard let transport, !outbox.isEmpty else { return }
        let now = Date()
        var sent = 0
        var changed = false
        outer: for bi in outbox.indices {
            for i in 0..<outbox[bi].total where !outbox[bi].acked[i] {
                if let last = outbox[bi].lastSent[i], now.timeIntervalSince(last) < outbox[bi].rto[i] { continue }
                let f = frame(outbox[bi], i)
                let bytes = f.encode()
                guard transport(bytes) else { break outer }   // 鏈路斷：留在本機，等下次空檔
                if outbox[bi].lastSent[i] != nil {
                    stats.retx += 1
                    outbox[bi].rto[i] = min(Self.rtoMax, outbox[bi].rto[i] * 2)
                }
                outbox[bi].lastSent[i] = now
                stats.sent += 1
                stats.bytes += bytes.count
                changed = true
                sent += 1
                if sent >= Self.maxPerTick { break outer }
            }
        }
        if changed { save() }
    }

    private func frame(_ b: DTNBundle, _ i: Int) -> DTNFrame {
        let start = i * Self.fragSize
        let end = min(b.data.count, start + Self.fragSize)
        return DTNFrame(type: b.type, bid: b.id, index: UInt8(i), total: UInt8(b.total),
                        flags: FrameFlags(rawValue: b.flags), timestamp: b.origin,
                        payload: start < end ? b.data.subdata(in: start..<end) : Data())
    }

    // MARK: 接收

    func receive(_ data: Data) {
        guard let f = DTNFrame.decode(data) else { stats.crcFail += 1; return }
        if f.type == .ack { handleAck(f); return }

        let total = Int(f.total)
        guard total > 0, Int(f.index) < total else { return }

        if completed[f.bid] != nil {
            stats.dup += 1                       // 整包早就收齊：丟棄，但補一個完整 ACK
            sendAck(f.bid, Array(repeating: true, count: total))
            return
        }
        var st = rx[f.bid] ?? RxState(type: f.type, flags: f.flags.rawValue, origin: f.timestamp,
                                      parts: Array(repeating: nil, count: total))
        guard st.parts.count == total else { return }
        if st.parts[Int(f.index)] != nil {
            stats.dup += 1
        } else {
            st.parts[Int(f.index)] = f.payload
        }
        sendAck(f.bid, st.got)

        if st.parts.allSatisfy({ $0 != nil }) {
            rx[f.bid] = nil
            completed[f.bid] = Date()
            stats.received += 1
            let payload = st.parts.reduce(into: Data()) { $0.append($1!) }
            log("#\(hex(f.bid)) 收齊 \(total) 片")
            save()
            onDeliver?(Delivered(type: st.type, bid: f.bid, data: payload,
                                 flags: FrameFlags(rawValue: st.flags), origin: st.origin))
        } else {
            rx[f.bid] = st
            save()
        }
    }

    private func sendAck(_ bid: UInt16, _ got: [Bool]) {
        let f = DTNFrame(type: .ack, bid: bid, index: 0, total: UInt8(got.count), flags: [],
                         timestamp: DTNClock.now(), payload: SACK.encode(got))
        _ = transport?(f.encode())   // ACK 不重送；對方重送時會再回一次
    }

    private func handleAck(_ f: DTNFrame) {
        guard let bi = outbox.firstIndex(where: { $0.id == f.bid }) else { return }
        for i in 0..<outbox[bi].total where SACK.has(f.payload, i) { outbox[bi].acked[i] = true }
        if outbox[bi].acked.allSatisfy({ $0 }) {
            let b = outbox.remove(at: bi)
            stats.delivered += 1
            log("#\(hex(b.id)) 對方已收齊，保管責任轉移")
            onCustody?(b)
        }
        save()
    }

    // MARK: 其他

    func resetStats() { stats = DTNStats(); save() }

    private func log(_ s: String) { onLog?(s) }
    private func hex(_ v: UInt16) -> String { String(format: "%04X", v) }

    private func load() {
        guard let d = try? Data(contentsOf: file),
              let s = try? JSONDecoder().decode(Store.self, from: d) else { return }
        outbox = s.outbox; rx = s.rx; completed = s.completed; nextBid = s.nextBid; stats = s.stats
    }

    private func save() {
        let cutoff = Date().addingTimeInterval(-86_400)
        completed = completed.filter { $0.value > cutoff }
        let s = Store(outbox: outbox, rx: rx, completed: completed, nextBid: nextBid, stats: stats)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: file, options: .atomic) }
    }
}
