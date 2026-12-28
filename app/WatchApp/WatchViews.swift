import SwiftUI

@main
struct SurfWatchApp: App {
    @StateObject private var model = WatchModel()
    var body: some Scene {
        WindowGroup { WatchHome().environmentObject(model) }
    }
}

private let buoy = Color(red: 1, green: 0.36, blue: 0.18)

struct WatchHome: View {
    @EnvironmentObject var m: WatchModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    HStack(spacing: 4) {
                        Circle().fill(m.linkUp ? Color.green : Color.red).frame(width: 8, height: 8)
                        Text(m.linkUp ? "鏈路通" : "鏈路斷").font(.footnote)
                        Spacer()
                        Text(m.safety.isSafe ? "安全空檔" : "活動中")
                            .font(.footnote)
                            .foregroundStyle(m.safety.isSafe ? .green : .orange)
                    }

                    Button(action: m.toggleRecord) {
                        ZStack {
                            Circle().fill(m.isRecording ? Color.red : buoy)
                            Image(systemName: m.isRecording ? "stop.fill" : "mic.fill")
                                .font(.system(size: 34, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 92, height: 92)
                    }
                    .buttonStyle(.plain)
                    Text(m.isRecording ? "說完再按一次" : "按下說指令").font(.caption2)

                    HStack {
                        stat("待送", m.dtn.outbox.count)
                        stat("待播", m.pending.count)
                        stat("重傳", m.dtn.stats.retx)
                    }

                    if let first = m.dtn.outbox.first {
                        ProgressView(value: Double(first.ackedCount), total: Double(first.total)) {
                            Text("上傳 #\(String(format: "%04X", first.id))  \(first.ackedCount)/\(first.total) 片")
                                .font(.caption2)
                        }
                        .tint(buoy)
                    }

                    if !m.pending.isEmpty {
                        Button("立即播報（\(m.pending.count)）") { m.playNext() }
                            .tint(m.pending.first?.alert == true ? .red : .blue)
                    }

                    ForEach(m.history.prefix(5)) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.text).font(.caption)
                            if let l = r.playedLatency {
                                Text((r.alert ? "警報 · " : "") + "端到端 \(l) 秒")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                        .background(r.alert ? Color.red.opacity(0.25) : Color.gray.opacity(0.2),
                                    in: RoundedRectangle(cornerRadius: 8))
                    }

                    NavigationLink("海況模擬與設定") { SimSettings() }
                    Text(m.lastLog).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("衝浪助理")
        }
    }

    private func stat(_ label: String, _ v: Int) -> some View {
        VStack(spacing: 0) {
            Text("\(v)").font(.headline)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct SimSettings: View {
    @EnvironmentObject var m: WatchModel
    var body: some View {
        List {
            Picker("海況（丟包率）", selection: $m.seaMode) {
                Text("平穩 0%").tag(0)
                Text("起風 20%").tag(1)
                Text("大浪 45%").tag(2)
            }
            Toggle("模擬落水斷線", isOn: $m.simUnderwater)
            Toggle("安全空檔自動播報", isOn: $m.autoPlay)
            Section("統計") {
                Text("送出 \(m.dtn.stats.sent) 片 · 重傳 \(m.dtn.stats.retx)")
                Text("重複丟棄 \(m.dtn.stats.dup) · CRC 錯 \(m.dtn.stats.crcFail)")
                Text("空中流量 \(m.dtn.stats.bytes / 1024) KB")
                Text(String(format: "手腕動量 %.3f g", m.safety.motion))
            }
            Button("清除紀錄", role: .destructive) { m.clearAll() }
        }
        .navigationTitle("模擬")
    }
}
