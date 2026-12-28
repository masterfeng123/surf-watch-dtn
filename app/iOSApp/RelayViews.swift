import SwiftUI

@main
struct SurfRelayApp: App {
    @StateObject private var model = RelayModel()
    var body: some Scene {
        WindowGroup { RelayHome().environmentObject(model) }
    }
}

struct RelayHome: View {
    @EnvironmentObject var m: RelayModel
    @State private var alertText = "安全警報：北側出現離岸流，請往南邊划回岸。"
    @State private var key = ""
    @State private var hasKey = Keychain.read(Keychain.apiKey) != nil

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Circle().fill(m.link.reachable ? Color.green : Color.red).frame(width: 10, height: 10)
                        Text(m.link.reachable ? "手錶連線中" : "手錶離線（DTN 暫存中）")
                        Spacer()
                        Text("待下傳 \(m.dtn.outbox.count)").foregroundStyle(.secondary)
                    }
                    HStack {
                        stat("收齊", m.dtn.stats.received)
                        stat("重傳", m.dtn.stats.retx)
                        stat("重複丟棄", m.dtn.stats.dup)
                        stat("KB", m.dtn.stats.bytes / 1024)
                    }
                    if !m.lastLog.isEmpty {
                        Text(m.lastLog).font(.caption).foregroundStyle(.secondary)
                    }
                }

                Section("岸上推播") {
                    TextField("警報內容", text: $alertText, axis: .vertical)
                    Button("送出安全警報（優先權）") { m.sendAlert(alertText) }
                        .tint(.orange)
                }

                Section("對話紀錄") {
                    if m.items.isEmpty {
                        Text("在手錶上按麥克風說一句話，會出現在這裡。").foregroundStyle(.secondary)
                    }
                    ForEach(m.items) { it in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(it.question).font(.headline)
                                .foregroundStyle(it.alert ? Color.orange : Color.primary)
                            if !it.answer.isEmpty { Text(it.answer) }
                            Text(it.at.formatted(date: .omitted, time: .standard) + " · " + it.status)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    TextField("浪點", text: $m.spot)
                    SecureField("Anthropic API 金鑰", text: $key)
                    Button("儲存金鑰") {
                        Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines), for: Keychain.apiKey)
                        key = ""
                        hasKey = Keychain.read(Keychain.apiKey) != nil
                    }
                } header: {
                    Text("AI 設定")
                } footer: {
                    Text(hasKey ? "已設定金鑰：使用 Claude + 網路搜尋回答即時浪況。"
                                : "未設定金鑰：使用離線示範模式。")
                }
            }
            .navigationTitle("衝浪中繼站")
        }
    }

    private func stat(_ label: String, _ v: Int) -> some View {
        VStack {
            Text("\(v)").font(.title3.bold())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
