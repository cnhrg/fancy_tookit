import SwiftUI
import MenuVitalsCore

struct AccountUsageView: View {
    @ObservedObject var store: AccountUsageStore
    let configureKey: () -> Void
    @State private var allowanceText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                ProviderIconView(provider: store.provider == .minimax ? .minimax : .copilot)
                Text(store.provider.title).font(.subheadline.weight(.semibold))
                Spacer()
                Button(store.refreshing ? "刷新中…" : "刷新") { store.refresh() }
                    .disabled(!store.configured || store.refreshing)
                Button(store.configured ? "更换 Key" : "设置 Key", action: configureKey)
            }
            if !store.configured {
                Text(store.provider == .minimax ? "需配置国内订阅 Key" : "需配置 fine-grained PAT，Plan 用户权限：只读")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let usage = store.reading.value {
                switch usage {
                case .minimax(let quotas):
                    ForEach(quotas) { quota in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(quota.name).font(.caption.weight(.semibold))
                            window("当前窗口", quota.interval)
                            window("周窗口", quota.weekly)
                        }
                    }
                case .copilot(let credits):
                    Text("已用 \(DisplayFormat.percent(credits.usedPercent(allowance: store.allowance)))")
                        .font(.headline).monospacedDigit()
                    ProgressView(value: min(100, max(0, credits.usedPercent(allowance: store.allowance))), total: 100)
                    Text("\(number(credits.used)) / \(number(store.allowance)) AI Credits")
                        .font(.caption).monospacedDigit()
                    Text("估算剩余 \(number(credits.remaining(allowance: store.allowance))) · 计费用量 \(number(credits.paid))")
                        .font(.caption)
                    Text("重置 \(date(credits.resetAt))").font(.caption).foregroundStyle(.secondary)
                    Text("个人账单报告可能延迟；不含组织付费用量或额外预算。")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let notice = store.reading.notice, store.configured {
                Text(notice == "采样中" ? "查询中…" : notice).font(.caption).foregroundStyle(.orange)
            }
            if store.provider == .copilot {
                HStack {
                    Text("Max 月额度").font(.caption)
                    TextField("20000", text: $allowanceText).textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    Button("应用") { store.setAllowance(allowanceText) }
                }
                Text("默认 20,000（基础 + Flex）；请按 GitHub 用量页校准，CP ~ 为估算剩余比例。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                if let updated = store.updatedAt {
                    Text("更新于 \(updated.formatted(date: .omitted, time: .shortened))")
                }
            }.font(.caption2).foregroundStyle(.secondary)
            RefreshSettingsView(settings: store.refreshSettings)
            if let error = store.configurationError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear { allowanceText = number(store.allowance) }
    }

    private func window(_ title: String, _ window: UsageWindow) -> some View {
        Text("\(title)：\(window.description)"
             + (window.resetAt.map { " · 重置 \(date($0))" } ?? ""))
            .font(.caption).monospacedDigit()
    }
    private func date(_ value: Date) -> String { value.formatted(date: .abbreviated, time: .shortened) }
    private func number(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }
}
