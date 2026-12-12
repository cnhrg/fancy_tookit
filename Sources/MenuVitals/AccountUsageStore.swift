import AppKit
import MenuVitalsCore

final class AccountUsageStore: ObservableObject {
    let provider: UsageProvider
    @Published private(set) var reading: Reading<AccountUsage> = .loading
    @Published private(set) var configured = false
    @Published private(set) var refreshing = false
    @Published private(set) var updatedAt: Date?
    @Published private(set) var configurationError: String?
    @Published private(set) var allowance: Decimal
    var onUpdate: (() -> Void)?
    private let client: AccountUsageClient
    private let service: String
    private let defaults: UserDefaults
    let refreshSettings: RefreshSettings
    private var refreshInterval: TimeInterval { refreshSettings.interval }
    private var key: String?
    private var task: Task<Void, Never>?
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var nextRefresh: Date?
    private var revision = 0
    private var stopped = false

    init(provider: UsageProvider, client: AccountUsageClient = AccountUsageClient(),
         service: String? = nil, defaults: UserDefaults = .standard,
         refreshInterval: TimeInterval? = nil) {
        self.provider = provider
        self.client = client
        self.service = service ?? provider.service
        self.defaults = defaults
        refreshSettings = RefreshSettings(key: "\(provider.rawValue).refreshMinutes",
                                          defaults: defaults, interval: refreshInterval)
        let saved = defaults.string(forKey: "copilot.monthlyCredits")
            .flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        allowance = saved.flatMap { !$0.isNaN && $0 > 0 ? $0 : nil } ?? 20_000
        refreshSettings.onChange = { [weak self] in
            guard let self, !self.stopped, !self.refreshing, self.key != nil else { return }
            self.scheduleRefresh()
        }
    }

    var menuTitle: String {
        let prefix = provider == .minimax ? "MM" : "CP"
        guard configured else { return "\(prefix) ?" }
        switch reading {
        case .loading: return "\(prefix) …"
        case .unavailable: return "\(prefix) ?"
        case .value(let value): return value.menu(allowance: allowance)
        case .stale(let value, _): return value.menu(allowance: allowance) + "*"
        }
    }

    func start() {
        do {
            key = try BalanceKeychain.load(service: service)
            configured = key != nil
            if configured { refresh() }
        } catch { configurationError = error.localizedDescription }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, let next = self.nextRefresh, Date() >= next else { return }
            self.refresh()
        }
        onUpdate?()
    }

    func save(_ value: String) -> Bool {
        do {
            try DeepSeekBalanceClient.validateKey(value)
            if provider == .minimax && !value.hasPrefix("sk-cp-") {
                configurationError = "请填写 MiniMax 订阅 Key（sk-cp-），不是按量付费 Key"
                return false
            }
            try BalanceKeychain.save(value, service: service)
            reset()
            key = value
            configured = true
            configurationError = nil
            refresh()
            return true
        } catch { configurationError = error.localizedDescription; return false }
    }

    @discardableResult
    func setAllowance(_ text: String) -> Bool {
        guard text.range(of: #"^[0-9]{1,9}(\.[0-9]{1,4})?$"#,
                         options: .regularExpression) != nil,
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN, value > 0 else {
            configurationError = UsageError.invalidAllowance.localizedDescription
            return false
        }
        allowance = value
        defaults.set(text, forKey: "copilot.monthlyCredits")
        configurationError = nil
        onUpdate?()
        return true
    }

    func remove() {
        do {
            try BalanceKeychain.remove(service: service)
            reset()
            key = nil
            configured = false
            configurationError = nil
            onUpdate?()
        } catch { configurationError = error.localizedDescription }
    }

    private func reset() {
        revision += 1
        task?.cancel()
        task = nil
        timer?.invalidate()
        nextRefresh = nil
        reading = .loading
        updatedAt = nil
        refreshing = false
    }

    func refresh() {
        guard !stopped, !refreshing, let key else { return }
        timer?.invalidate()
        refreshing = true
        let revision = self.revision
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let value = try await self.client.fetch(provider: self.provider, key: key)
                guard !Task.isCancelled, !self.stopped, self.revision == revision else { return }
                self.reading = .value(value)
                self.updatedAt = Date()
            } catch {
                guard !Task.isCancelled, !self.stopped, self.revision == revision else { return }
                self.reading.fail(error.localizedDescription)
            }
            self.refreshing = false
            self.task = nil
            self.scheduleRefresh()
            self.onUpdate?()
        }
        onUpdate?()
    }

    private func scheduleRefresh() {
        timer?.invalidate()
        nextRefresh = Date().addingTimeInterval(refreshInterval)
        let timer = Timer(timeInterval: refreshInterval, repeats: false) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        stopped = true
        reset()
        client.invalidate()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        key = nil
    }
}
