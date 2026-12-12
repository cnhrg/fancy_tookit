import AppKit
import MenuVitalsCore

final class BalanceStore: ObservableObject {
    @Published private(set) var reading: Reading<DeepSeekBalance> = .loading
    @Published private(set) var configured = false
    @Published private(set) var refreshing = false
    @Published private(set) var updatedAt: Date?
    @Published private(set) var configurationError: String?
    var onUpdate: (() -> Void)?
    private let client: DeepSeekBalanceClient
    private let keychainService: String
    let refreshSettings: RefreshSettings
    private var refreshInterval: TimeInterval { refreshSettings.interval }
    private var key: String?
    private var task: URLSessionDataTask?
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var revision = 0
    private var nextRefresh: Date?
    private var stopped = false

    init(client: DeepSeekBalanceClient = DeepSeekBalanceClient(),
         keychainService: String = "local.menuvitals.deepseek",
         refreshInterval: TimeInterval? = nil, defaults: UserDefaults = .standard) {
        self.client = client
        self.keychainService = keychainService
        refreshSettings = RefreshSettings(key: "deepseek.refreshMinutes", defaults: defaults,
                                          interval: refreshInterval)
        refreshSettings.onChange = { [weak self] in
            guard let self, !self.stopped, !self.refreshing, self.key != nil else { return }
            self.scheduleRefresh()
        }
    }

    var menuTitle: String {
        guard configured else { return " CNY ?" }
        let suffix: String
        switch reading {
        case .value: suffix = ""
        case .stale: suffix = "*"
        case .loading: return " CNY …"
        case .unavailable: return " CNY ?"
        }
        return " " + (reading.value.map { DeepSeekBalance.cny($0.total) } ?? "?") + suffix
    }

    var summary: String {
        guard configured else { return configurationError ?? "DeepSeek 余额未配置，请在面板中保存 API Key" }
        let value = DisplayFormat.text(reading) { DeepSeekBalance.cny($0.total) }
        return "DeepSeek CNY 余额：\(value)" + (reading.notice.map { "，\($0)" } ?? "")
    }

    func start() {
        do {
            key = try BalanceKeychain.load(service: keychainService)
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
            try BalanceKeychain.save(value, service: keychainService)
            reset()
            key = value
            configured = true
            configurationError = nil
            refresh()
            return true
        } catch {
            configurationError = error.localizedDescription
            return false
        }
    }

    func remove() {
        do {
            try BalanceKeychain.remove(service: keychainService)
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
        refreshing = false
        reading = .loading
        updatedAt = nil
    }

    func refresh() {
        guard !stopped, !refreshing, let key else { return }
        timer?.invalidate()
        refreshing = true
        let revision = self.revision
        task = client.fetch(key: key) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, !self.stopped, self.revision == revision else { return }
                self.refreshing = false
                self.task = nil
                switch result {
                case .success(let balance):
                    self.reading = .value(balance)
                    self.updatedAt = Date()
                case .failure(let error):
                    self.reading.fail(error.localizedDescription)
                }
                self.scheduleRefresh()
                self.onUpdate?()
            }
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
        revision += 1
        timer?.invalidate()
        task?.cancel()
        client.invalidate()
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        key = nil
    }
}
