import AppKit
import SwiftUI
import MenuVitalsCore

struct DashboardView: View {
    @ObservedObject var store: MonitorStore
    @ObservedObject var balance: BalanceStore
    @ObservedObject var minimax: AccountUsageStore
    let configureKey: () -> Void
    let configureMiniMax: () -> Void

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("每 2 秒更新").font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            BalanceView(store: balance, configureKey: configureKey)
            Divider()
            AccountUsageView(store: minimax, configureKey: configureMiniMax)
            Divider()
            metric("CPU 总占用", reading: store.system.cpu) { DisplayFormat.percent($0) }
            metric("内存", reading: store.system.memory) {
                "\(DisplayFormat.bytes(Double($0.used))) / \(DisplayFormat.bytes(Double($0.total)))（\(DisplayFormat.percent($0.percent))）"
            }
            metric("内存压力", reading: store.system.pressure, unavailableText: "未知") { $0.rawValue }
            metric("SWAP 已用", reading: store.system.swap) { DisplayFormat.bytes(Double($0)) }
            metric("换入 / 换出", reading: store.system.rates) {
                "\(DisplayFormat.bytes($0.incoming))/s / \(DisplayFormat.bytes($0.outgoing))/s"
            }
            Divider()
            ranking("CPU TOP3", isCPU: true)
            Text("单逻辑核 100%，多核应用可超过 100%。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            ranking("内存 TOP3", isCPU: false)
            Text("进程物理足迹合计，可能与活动监视器分组不同。")
                .font(.caption).foregroundStyle(.secondary)
            if let notice = store.rankings.notice {
                Text(notice).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let notice = store.rankings.value?.notice {
                Text(notice).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Text("仅统计当前用户可归属的应用进程；共享服务可能未计入。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("* 表示上次有效值，当前已过期").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("退出") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 410)
        }
        .frame(width: 410, height: 640)
    }

    private func metric<T>(_ title: String, reading: Reading<T>, unavailableText: String = "不可用",
                           format: @escaping (T) -> String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(reading.value == nil && reading.notice != "采样中"
                     ? unavailableText : DisplayFormat.text(reading, format: format))
                    .monospacedDigit().multilineTextAlignment(.trailing)
            }.font(.system(size: 12))
            if let notice = reading.notice, notice != "采样中" {
                Text(notice).font(.caption2).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func ranking(_ title: String, isCPU: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold))
            if let ranks = store.rankings.value {
                let apps = isCPU ? ranks.cpu : ranks.memory
                if isCPU && ranks.cpuWarmingUp {
                    Text("采样中").font(.caption).foregroundStyle(.secondary)
                } else if apps.isEmpty {
                    Text("暂无可统计的应用").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(apps) { usage in
                    HStack(spacing: 8) {
                        if let icon = store.icons[usage.app.path] {
                            Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                                .accessibilityHidden(true)
                        }
                        Text(usage.app.name).lineLimit(1).truncationMode(.middle)
                            .help(usage.app.path)
                        if usage.partial {
                            Text("部分数据").font(.caption2).foregroundStyle(.orange)
                        }
                        Spacer(minLength: 4)
                        Text(isCPU
                             ? usage.cpu.map(DisplayFormat.percent) ?? "采样中"
                             : DisplayFormat.bytes(Double(usage.memory)))
                            .monospacedDigit()
                    }.font(.system(size: 12))
                }
            } else {
                Text(store.rankings.notice ?? "采样中")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
