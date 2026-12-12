import SwiftUI
import MenuVitalsCore

struct BalanceView: View {
    @ObservedObject var store: BalanceStore
    let configureKey: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                ProviderIconView(provider: .deepseek)
                Text("DeepSeek 余额 · CNY").font(.subheadline.weight(.semibold))
                Spacer()
                Button(store.refreshing ? "刷新中…" : "刷新") { store.refresh() }
                    .disabled(!store.configured || store.refreshing)
            }
            if store.configured {
                Text(DisplayFormat.text(store.reading) { DeepSeekBalance.cny($0.total) })
                    .font(.title2.monospacedDigit())
                if let balance = store.reading.value {
                    Text("赠金 \(DeepSeekBalance.cny(balance.granted))  ·  充值 \(DeepSeekBalance.cny(balance.toppedUp))")
                        .font(.caption).monospacedDigit()
                    if !balance.isAvailable {
                        Text("账户当前无余额可供 API 调用").font(.caption).foregroundStyle(.orange)
                    }
                }
                if let notice = store.reading.notice, notice != "采样中" {
                    Text(notice).font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text("尚未配置 API Key").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let date = store.updatedAt {
                    Text("更新于 \(date.formatted(date: .omitted, time: .shortened))")
                }
                Spacer()
                Button(store.configured ? "更换 Key" : "设置 Key", action: configureKey)
            }.font(.caption)
            RefreshSettingsView(settings: store.refreshSettings)
            if let error = store.configurationError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
