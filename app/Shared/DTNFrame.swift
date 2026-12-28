import Foundation

/// 封包類型（TYPE 欄位）
enum FrameType: UInt8, Codable {
    case cmd = 0x01    // 手錶 → 手機：語音指令
    case rsp = 0x02    // 手機 → 手錶：摘要回覆
    case ack = 0x03    // 雙向：SACK 確認
    case alert = 0x04  // 手機 → 手錶：安全警報
}

struct FrameFlags: OptionSet {
    let rawValue: UInt8
    static let prio = FrameFlags(rawValue: 0x80)
    static let ackReq = FrameFlags(rawValue: 0x40)
}

/// 秒數時間戳（從 2024-01-01 起算，UInt32 可用 136 年）
enum DTNClock {
    static let epoch = Date(timeIntervalSince1970: 1_704_067_200)
    static func now() -> UInt32 { UInt32(max(0, Date().timeIntervalSince(epoch))) }
}

/// 無線封包
/// | VER 1 | TYPE 1 | BID 2 | IDX 1 | TOT 1 | FLAGS 1 | TS 4 | LEN 2 | PAYLOAD ≤512 | CRC16 2 |
struct DTNFrame {
    static let version: UInt8 = 1
    static let headerSize = 13

    var type: FrameType
    var bid: UInt16
    var index: UInt8
    var total: UInt8
    var flags: FrameFlags
    var timestamp: UInt32
    var payload: Data

    func encode() -> Data {
        var d = Data()
        d.append(Self.version)
        d.append(type.rawValue)
        d.appendBE(bid)
        d.append(index)
        d.append(total)
        d.append(flags.rawValue)
        d.appendBE(timestamp)
        d.appendBE(UInt16(payload.count))
        d.append(payload)
        d.appendBE(CRC16.ccitt(d))
        return d
    }

    static func decode(_ data: Data) -> DTNFrame? {
        let b = [UInt8](data)
        guard b.count >= headerSize + 2, b[0] == version, let t = FrameType(rawValue: b[1]) else { return nil }
        let len = Int(UInt16(b[11]) << 8 | UInt16(b[12]))
        guard b.count == headerSize + len + 2 else { return nil }
        let crc = UInt16(b[b.count - 2]) << 8 | UInt16(b[b.count - 1])
        guard CRC16.ccitt(Data(b[0..<(b.count - 2)])) == crc else { return nil }
        let ts = UInt32(b[7]) << 24 | UInt32(b[8]) << 16 | UInt32(b[9]) << 8 | UInt32(b[10])
        return DTNFrame(type: t,
                        bid: UInt16(b[2]) << 8 | UInt16(b[3]),
                        index: b[4], total: b[5],
                        flags: FrameFlags(rawValue: b[6]),
                        timestamp: ts,
                        payload: Data(b[headerSize..<(headerSize + len)]))
    }
}

enum CRC16 {
    /// CRC-16/CCITT-FALSE
    static func ccitt(_ data: Data) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in data {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1
            }
        }
        return crc
    }
}

extension Data {
    mutating func appendBE(_ v: UInt16) { append(UInt8(v >> 8)); append(UInt8(v & 0xFF)) }
    mutating func appendBE(_ v: UInt32) {
        append(UInt8(v >> 24)); append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 8) & 0xFF)); append(UInt8(v & 0xFF))
    }
}

/// SACK 點陣圖：第 i 片收到 → byte[i/8] 的 bit (i%8) = 1
enum SACK {
    static func encode(_ got: [Bool]) -> Data {
        var bytes = [UInt8](repeating: 0, count: (got.count + 7) / 8)
        for (i, g) in got.enumerated() where g { bytes[i / 8] |= 1 << UInt8(i % 8) }
        return Data(bytes)
    }
    static func has(_ bitmap: Data, _ i: Int) -> Bool {
        let b = [UInt8](bitmap)
        guard i / 8 < b.count else { return false }
        return b[i / 8] & (1 << UInt8(i % 8)) != 0
    }
}
