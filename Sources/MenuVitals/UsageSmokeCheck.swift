import AppKit
import MenuVitalsCore

private final class UsageSmokeProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var counts: [String: Int] = [:]
    static func count(_ host: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return counts[host, default: 0]
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let identity = url.path == "/user"
        Self.lock.lock()
        if !identity { Self.counts[url.host ?? "", default: 0] += 1 }
        let count = Self.counts[url.host ?? "", default: 0]
        Self.lock.unlock()
        let data: Data
        if identity {
            data = Data(#"{"login":"octocat"}"#.utf8)
        } else if url.host == "api.minimax.cn" {
            data = Data("""
            {"base_resp":{"status_code":0},"model_remains":[
            {"model_name":"general","current_interval_remaining_percent":80,
            "current_interval_status":1,"current_weekly_status":3}]}
            """.utf8)
        } else {
            let queries = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let year = queries.first(where: { $0.name == "year" })?.value ?? "0"
            let month = queries.first(where: { $0.name == "month" })?.value ?? "0"
            data = Data("""
            {"user":"octocat","timePeriod":{"year":\(year),"month":\(month)},"usageItems":[
            {"product":"Copilot AI Credits","unitType":"ai-credits","grossQuantity":2000,"netQuantity":0}]}
            """.utf8)
        }
        let code = !identity && count == 3 ? 403 : 200
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class UsageSmokeCheck {
    private var provider = UsageProvider.minimax
    private var service = ""
    private let suite = "local.menuvitals.usage-smoke.\(UUID().uuidString)"
    private var defaults: UserDefaults?
    private var store: AccountUsageStore?
    private var settings: KeySettingsWindow?
    private var completion: ((String?) -> Void)?
    private var timeout: Timer?
    private var step = 0

    func run(completion: @escaping (String?) -> Void) {
        self.completion = completion
        defaults = UserDefaults(suiteName: suite)
        guard let defaults else { finish("无法建立隔离测试设置"); return }
        let deepseek = RefreshSettings(key: "deepseek.refreshMinutes", defaults: defaults)
        let minimax = RefreshSettings(key: "minimax.refreshMinutes", defaults: defaults)
        var changes = 0
        deepseek.onChange = { changes += 1 }
        guard deepseek.interval == 3600, minimax.interval == 3600,
              !deepseek.apply("0"), !deepseek.apply("1441"), !deepseek.apply("1.5"),
              deepseek.error != nil, deepseek.interval == 3600, changes == 0,
              deepseek.apply(" 1 "), deepseek.error == nil, deepseek.interval == 60,
              minimax.apply("1440"), minimax.interval == 86400, changes == 1,
              RefreshSettings(key: "deepseek.refreshMinutes", defaults: defaults).interval == 60,
              RefreshSettings(key: "minimax.refreshMinutes", defaults: defaults).interval == 86400 else {
            finish("刷新间隔范围、持久化或平台隔离失败"); return
        }
        print("REFRESH SETTINGS OK: bounds; errors; rescheduling callback; persistence; provider isolation")
        startProvider()
    }

    private func startProvider() {
        guard let defaults else { finish("无法建立隔离测试设置"); return }
        service = "\(suite).\(provider.rawValue)"
        step = 0
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UsageSmokeProtocol.self]
        let store = AccountUsageStore(provider: provider, client: AccountUsageClient(configuration: config),
                                      service: service, defaults: defaults, refreshInterval: 0.1)
        self.store = store
        if store.setAllowance("0") { finish("接受了无效月额度"); return }
        guard store.setAllowance("20000") else { finish("无法保存月额度"); return }
        let window = KeySettingsWindow(store: store, title: provider.title)
        settings = window
        window.present()
        guard let editor = window.input.currentEditor() as? NSTextView else {
            finish("额度 Key 窗口无法编辑"); return
        }
        editor.insertText(provider == .minimax ? "sk-cp-smoke-not-real" : "github-smoke-not-real",
                          replacementRange: editor.selectedRange())
        store.onUpdate = { [weak self] in self?.updated() }
        window.save()
        guard store.configured, !window.window!.isVisible, window.input.stringValue.isEmpty else {
            finish(store.configurationError ?? "额度 Key 窗口保存失败"); return
        }
        store.refresh()
        timeout = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            self?.finish("额度刷新生命周期测试超时")
        }
    }

    private func updated() {
        guard let store, !store.refreshing else { return }
        let host = provider == .minimax ? "api.minimax.cn" : "api.github.com"
        switch step {
        case 0:
            let expected = provider == .minimax ? "MM 80%" : "CP ~90%"
            guard store.menuTitle == expected, store.updatedAt != nil,
                  UsageSmokeProtocol.count(host) == 1 else {
                finish("额度查询、菜单栏值或并发去重失败"); return
            }
            step = 1
        case 1:
            guard UsageSmokeProtocol.count(host) == 2 else {
                finish("额度自动刷新未执行"); return
            }
            step = 2
            guard store.refreshSettings.apply("1") else { finish("额度刷新间隔设置失败"); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.completion != nil else { return }
                guard UsageSmokeProtocol.count(host) == 2 else {
                    self.finish("额度旧定时器没有取消"); return
                }
                store.refresh()
            }
        case 2:
            guard case .stale = store.reading, store.menuTitle.hasSuffix("*") else {
                finish("权限失败未标记过期额度"); return
            }
            step = 3
            store.refresh()
        case 3:
            guard case .value = store.reading, !store.menuTitle.hasSuffix("*") else {
                finish("额度手动刷新未恢复"); return
            }
            step = 4
            store.remove()
        case 4:
            guard !store.configured, store.reading.value == nil else {
                finish("删除 Key 未清空额度"); return
            }
            do {
                guard try BalanceKeychain.load(service: service) == nil else {
                    finish("隔离额度 Key 未删除"); return
                }
            } catch { finish("无法检查额度 Key 删除"); return }
            timeout?.invalidate()
            store.stop()
            print("USAGE \(provider.rawValue) OK: secure input; hourly timer path; manual; dedup; stale/recovery; deletion")
            if provider == .minimax {
                provider = .copilot
                startProvider()
            } else { finish(nil) }
        default: break
        }
    }

    private func finish(_ error: String?) {
        guard let completion else { return }
        self.completion = nil
        timeout?.invalidate()
        settings?.close()
        store?.stop()
        var failure = error
        do { try BalanceKeychain.remove(service: service) }
        catch { failure = "额度测试钥匙串清理失败" }
        defaults?.removePersistentDomain(forName: suite)
        completion(failure)
    }
}
