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
    var origin: UInt32? = nil
    var waitingWeb = false   // 等使用者從網頁版 Claude 貼回答案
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
            if !Agent.hasKey {
                update(id) {
                    $0.origin = d.origin
                    $0.waitingWeb = true
                    $0.status = "等你問網頁版 Claude，再把回覆貼回來"
                }
                return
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

    /// 網頁版 Claude 用的提示詞（含規則，貼上就能用）。
    func webPrompt(for id: UUID) -> String {
        let q = items.first(where: { $0.id == id })?.question ?? ""
        return """
        我正在\(spot)衝浪，用手錶語音問你問題，你的回答會傳回手錶念給我聽。
        請上網查最新資料，用繁體中文口語回答，80 字以內，先講結論、再給關鍵數字（時間、浪高、週期、風、潮汐），最後一句建議。不要列點、不要 Markdown、不要附網址。
        問題：\(q)
        """
    }

    /// 把從網頁版 Claude 複製回來的答案送進 DTN outbox。
    func submitWebAnswer(_ id: UUID, _ text: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), let origin = items[i].origin else { return }
        let packed = Compressor.pack(text)
        guard !packed.isEmpty else { return }
        let bid = dtn.enqueue(.rsp, data: Data(packed.utf8), origin: origin, note: items[i].question)
        items[i].answer = packed
        items[i].rspBid = bid
        items[i].waitingWeb = false
        items[i].status = "回覆 \(packed.utf8.count) B 已排入 outbox，等手錶連上"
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
