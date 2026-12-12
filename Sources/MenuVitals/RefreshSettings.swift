import SwiftUI

final class RefreshSettings: ObservableObject {
    @Published private(set) var interval: TimeInterval
    @Published private(set) var error: String?
    var onChange: (() -> Void)?
    private let defaults: UserDefaults
    private let key: String

    init(key: String, defaults: UserDefaults = .standard, interval: TimeInterval? = nil) {
        self.key = key
        self.defaults = defaults
        if let interval {
            self.interval = interval
        } else if let minutes = defaults.object(forKey: key) as? Int, (1...1440).contains(minutes) {
            self.interval = TimeInterval(minutes * 60)
        } else {
            self.interval = 3600
        }
    }

    var minutes: String { String(Int(interval / 60)) }

    @discardableResult
    func apply(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: #"^[0-9]{1,4}$"#, options: .regularExpression) != nil,
              let minutes = Int(trimmed), (1...1440).contains(minutes) else {
            error = "刷新间隔必须是 1–1440 分钟的整数"
            return false
        }
        defaults.set(minutes, forKey: key)
        interval = TimeInterval(minutes * 60)
        error = nil
        onChange?()
        return true
    }
}

struct RefreshSettingsView: View {
    @ObservedObject var settings: RefreshSettings
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("自动刷新").font(.caption)
                TextField("60", text: $text)
                    .textFieldStyle(.roundedBorder).frame(width: 65)
                Text("分钟").font(.caption)
                Button("应用") { settings.apply(text) }
            }
            if let error = settings.error {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
        }
        .onAppear { text = settings.minutes }
    }
}
