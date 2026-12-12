import AppKit
import Security
import LocalAuthentication
import MenuVitalsCore

private final class BalanceSmokeProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var count = 0
    static var requests: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.count += 1
        let count = Self.count
        Self.lock.unlock()
        let data = Data("""
        {"is_available":true,"balance_infos":[
        {"currency":"CNY","total_balance":"12.3456","granted_balance":"2.3456","topped_up_balance":"10"}]}
        """.utf8)
        let response = HTTPURLResponse(url: request.url!, statusCode: count == 3 ? 401 : 200,
                                       httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class BalanceSmokeCheck {
    private let service = "local.menuvitals.smoke.\(UUID().uuidString)"
    private var store: BalanceStore?
    private var step = 0
    private var completion: ((String?) -> Void)?
    private var timeout: Timer?
    private var settings: KeySettingsWindow?
    private var defaults: UserDefaults?

    func run(testKeyWindow: Bool = false, completion: @escaping (String?) -> Void) {
        var blockedInteraction = false
        do {
            _ = try BalanceKeychain.load(service: service, reader: { query, _ in
                let attributes = query as NSDictionary
                blockedInteraction = (attributes[kSecUseAuthenticationContext] as? LAContext)?
                    .interactionNotAllowed == true
                return errSecInteractionNotAllowed
            })
            completion("钥匙串未授权被当作成功"); return
        } catch {
            guard blockedInteraction,
                  (error as NSError).code == Int(errSecInteractionNotAllowed),
                  error.localizedDescription.contains("查询已暂停") else {
                completion("钥匙串静默读取或未授权提示错误"); return
            }
        }
        self.completion = completion
        guard let defaults = UserDefaults(suiteName: service) else {
            finish("无法建立隔离余额设置"); return
        }
        self.defaults = defaults
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BalanceSmokeProtocol.self]
        let store = BalanceStore(client: DeepSeekBalanceClient(configuration: configuration),
                                 keychainService: service, refreshInterval: 0.1, defaults: defaults)
        self.store = store
        timeout = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            self?.finish("余额定时刷新测试超时")
        }
        store.onUpdate = { [weak self] in self?.updated() }
        if testKeyWindow {
            let settings = KeySettingsWindow(store: store)
            self.settings = settings
            settings.present()
            guard let window = settings.window, window.isVisible, window.canBecomeKey,
                  let editor = settings.input.currentEditor() as? NSTextView else {
                finish("密钥窗口无法获得输入焦点")
                return
            }
            editor.insertText("smoke-not-a-real-key", replacementRange: editor.selectedRange())
            guard settings.input.stringValue == "smoke-not-a-real-key" else {
                finish("安全输入框未接收输入"); return
            }
            guard let selectAll = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                   modifierFlags: .command, timestamp: 0,
                                                   windowNumber: window.windowNumber,
                                                   context: nil, characters: "a",
                                                   charactersIgnoringModifiers: "a", isARepeat: false,
                                                   keyCode: 0),
                  window.performKeyEquivalent(with: selectAll),
                  editor.selectedRange().length == "smoke-not-a-real-key".count else {
                finish("密钥窗口不支持 Command-A 编辑快捷键"); return
            }
            editor.insertText(" smoke-not-a-real-key ", replacementRange: editor.selectedRange())
            window.resignKey()
            guard window.isVisible else { finish("密钥窗口失焦后被关闭"); return }
            settings.save()
            guard !window.isVisible, settings.input.stringValue.isEmpty, store.configured else {
                finish("密钥窗口保存失败或未清除输入"); return
            }
        } else if !store.save("smoke-not-a-real-key") {
            finish(store.configurationError ?? "测试 Key 保存失败")
            return
        }
        store.refresh()
    }

    private func updated() {
        guard let store, !store.refreshing else { return }
        switch step {
        case 0:
            guard store.reading.value?.total == Decimal(string: "12.3456"),
                  store.menuTitle.contains("12.3456"), store.updatedAt != nil else {
                finish("余额首轮自动查询未显示精确 CNY"); return
            }
            do {
                guard try BalanceKeychain.load(service: service) == "smoke-not-a-real-key" else {
                    finish("钥匙串读取不一致"); return
                }
            } catch { finish("钥匙串读取失败"); return }
            guard BalanceSmokeProtocol.requests == 1 else { finish("并发刷新未去重"); return }
            step = 1
        case 1:
            guard BalanceSmokeProtocol.requests == 2 else { finish("定时自动刷新未执行"); return }
            step = 2
            guard store.refreshSettings.apply("1") else { finish("余额刷新间隔设置失败"); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.completion != nil else { return }
                guard BalanceSmokeProtocol.requests == 2 else {
                    self.finish("余额旧定时器没有取消"); return
                }
                store.refresh()
            }
        case 2:
            guard case .stale = store.reading, store.menuTitle.hasSuffix("*") else {
                finish("认证失败没有标记过期余额"); return
            }
            step = 3
            store.refresh()
        case 3:
            guard case .value = store.reading, !store.menuTitle.hasSuffix("*") else {
                finish("手动刷新后余额没有恢复"); return
            }
            step = 4
            store.remove()
        case 4:
            guard !store.configured, store.reading.value == nil, store.updatedAt == nil else {
                finish("移除 Key 后没有清空余额"); return
            }
            do {
                guard try BalanceKeychain.load(service: service) == nil else {
                    finish("测试钥匙串未清除"); return
                }
            } catch { finish("无法检查测试钥匙串删除"); return }
            print("BALANCE SMOKE OK: isolated Keychain; immediate/hourly-timer path; manual refresh; deduplication; stale/recovery; deletion")
            finish(nil)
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
        catch { failure = "清理测试钥匙串失败：\(error.localizedDescription)" }
        defaults?.removePersistentDomain(forName: service)
        completion(failure)
    }
}
