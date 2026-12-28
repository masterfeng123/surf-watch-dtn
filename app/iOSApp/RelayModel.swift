import Foundation
import Combine

struct RelayItem: Identifiable, Codable {
    var id = UUID()
    var question: String
    var answer = ""
    var status: String
    var at = Date()
    var alert = false
    var rspBid: UInt16? = nil
}

@MainActor
final class RelayModel: ObservableObject {
    let link = PeerLink()
    let dtn = DTNEndpoint(name: "phone")
    private var bag = Set<AnyCancellable>()

    @Published var items: [RelayItem] = []
    @Published var lastLog = ""
    @Published var spot: String = UserDefaults.standard.string(forKey: "spot") ?? "宜蘭烏石港" {
        didSet { UserDefaults.standard.set(spot, forKey: "spot") }
    }

    init() {
        link.onData = { [weak self] d in self?.dtn.receive(d) }
        dtn.transport = { [weak self] d in self?.link.send(d) ?? false }
        dtn.onDeliver = { [weak self] d in self?.handle(d) }
        dtn.onLog = { [weak self] s in self?.lastLog = s }
        dtn.onCustody = { [weak self] b in
            guard let self, let i = self.items.firstIndex(where: { $0.rspBid == b.id }) else { return }
            self.items[i].status = "手錶已收齊，等安全空檔播報"
        }
        for p in [dtn.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                  link.objectWillChange.map { _ in () }.eraseToAnyPublisher()] {
            p.receive(on: RunLoop.main).sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        }
        link.activate()
    }

    private func handle(_ d: Delivered) {
        guard d.type == .cmd else { return }
        let item = RelayItem(question: "（辨識中…）", status: "收齊 \(d.data.count) B 語音，辨識中")
        items.insert(item, at: 0)
        let id = item.id
        let spot = self.spot
        Task {
            let q = (try? await Transcriber.transcribe(d.data)) ?? ""
            update(id) {
                $0.question = q.isEmpty ? "（聽不清楚）" : q
                $0.status = "AI 思考中…"
            }
            let raw = await Agent.answer(q.isEmpty ? "（語音聽不清楚，請衝浪者再說一次）" : q, spot: spot)
            let packed = Compressor.pack(raw)
            let bid = dtn.enqueue(.rsp, data: Data(packed.utf8), origin: d.origin, note: q)
            update(id) {
                $0.answer = packed
                $0.rspBid = bid
                $0.status = "回覆 \(packed.utf8.count) B 已排入 outbox，等手錶連上"
            }
        }
    }

    func sendAlert(_ text: String) {
        let t = Compressor.pack(text)
        let bid = dtn.enqueue(.alert, data: Data(t.utf8), priority: true, note: "安全警報")
        items.insert(RelayItem(question: "岸上安全警報", answer: t, status: "PRIO 插隊送出", alert: true, rspBid: bid), at: 0)
    }

    private func update(_ id: UUID, _ f: (inout RelayItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        f(&items[i])
    }
}
