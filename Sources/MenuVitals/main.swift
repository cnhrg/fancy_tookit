import AppKit
import SwiftUI
import MenuVitalsCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = MonitorStore()
    private let balance = BalanceStore()
    private let minimax = AccountUsageStore(provider: .minimax)
    private let batteries = BatteryStatusView()
    private lazy var keySettings = KeySettingsWindow(store: balance)
    private lazy var miniMaxSettings = KeySettingsWindow(
        store: minimax, title: "MiniMax 订阅 Key",
        help: "请输入国内 M Plan / Token Plan 的 sk-cp- 订阅 Key，保存到本机钥匙串。")
    private var statusItem: NSStatusItem!
    private let settingsMenu = NSMenu()
    private let popover = NSPopover()
    private let smokeTest = CommandLine.arguments.contains("--smoke-test")
    private var smokeFailure: String?
    private(set) var exitCode: Int32 = 0
    private var openResources: (time: Double, cpu: Double)?
    private let balanceSmoke = BalanceSmokeCheck()
    private let usageSmoke = UsageSmokeCheck()
    private var balanceSmokeFinished = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--balance-smoke-test") {
            balanceSmoke.run { failure in
                if let failure { fputs("BALANCE SMOKE FAILED: \(failure)\n", stderr) }
                exit(failure == nil ? 0 : 1)
            }
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: BatteryStatusView.width)
        if let button = statusItem.button {
            button.title = ""
            batteries.frame = NSRect(x: 0, y: 0, width: BatteryStatusView.width, height: button.bounds.height)
            batteries.autoresizingMask = [.width, .height]
            button.addSubview(batteries)
            updateStatus(store.system)
            button.target = self
            button.action = #selector(togglePopover)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("MenuVitals：CPU、内存与 SWAP 监控")
        }
        for (title, action, provider) in [
            ("设置 MiniMax Key…", #selector(configureMiniMax), ProviderIcon.minimax),
            ("设置 DeepSeek Key…", #selector(configureDeepSeek), ProviderIcon.deepseek),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            guard let icon = provider.image.copy() as? NSImage else {
                preconditionFailure("Unable to copy provider icon: \(provider.name)")
            }
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            settingsMenu.addItem(item)
        }
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: DashboardView(
            store: store, balance: balance, minimax: minimax,
            configureKey: { [weak self] in
                self?.popover.close()
                self?.keySettings.present()
            }, configureMiniMax: { [weak self] in
                self?.popover.close()
                self?.miniMaxSettings.present()
            }))
        store.onSystemUpdate = { [weak self] readings in
            self?.updateStatus(readings)
        }
        if CommandLine.arguments.contains("--ui-fix-smoke-test") {
            verifyBatteryDrawing()
            balanceSmoke.run(testKeyWindow: true) { [weak self] failure in
                let problem = failure ?? self?.smokeFailure
                if let problem { fputs("UI FIX FAILED: \(problem)\n", stderr) }
                else { print("UI FIX OK: non-overlapping balance layout; editable secure window; save and clear") }
                exit(problem == nil ? 0 : 1)
            }
            return
        }
        if CommandLine.arguments.contains("--usage-smoke-test") {
            verifyBatteryDrawing()
            usageSmoke.run { [weak self] failure in
                let problem = failure ?? self?.smokeFailure
                if let problem { fputs("USAGE SMOKE FAILED: \(problem)\n", stderr) }
                else { print("USAGE SMOKE OK: both providers; layout; credentials isolated") }
                exit(problem == nil ? 0 : 1)
            }
            return
        }
        store.start()
        balance.onUpdate = { [weak self] in
            guard let self else { return }
            self.updateStatus(self.store.system)
        }
        minimax.onUpdate = balance.onUpdate
        if !smokeTest {
            balance.start()
            minimax.start()
        }
        if smokeTest {
            verifyBatteryDrawing()
            balanceSmoke.run { [weak self] failure in
                self?.balanceSmokeFinished = true
                if let failure { self?.smokeFailure = failure }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self?.runSmokeTest()
                }
            }
        }
    }

    private func updateStatus(_ readings: SystemReadings) {
        batteries.readings = readings
        batteries.accounts = [
            (.deepseek, balance.menuTitle.replacingOccurrences(of: "CNY ", with: "")),
            (.minimax, String(minimax.menuTitle.dropFirst(3))),
        ]
        let width = batteries.requiredWidth
        if abs(statusItem.length - width) > 0.5 { statusItem.length = width }
        let description = DisplayFormat.batteryDescription(readings) + "\n" + balance.summary
            + "\nMiniMax：\(minimax.menuTitle)"
        statusItem.button?.toolTip = description
        statusItem.button?.setAccessibilityValue(description)
    }

    @objc private func togglePopover() {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp,
           let button = statusItem.button {
            popover.close()
            NSMenu.popUpContextMenu(settingsMenu, with: event, for: button)
            return
        }
        if popover.isShown { popover.close() }
        else if let button = statusItem.button {
            store.setPanelVisible(true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    @objc private func configureMiniMax() {
        popover.close()
        miniMaxSettings.present()
    }

    @objc private func configureDeepSeek() {
        popover.close()
        keySettings.present()
    }

    func popoverWillClose(_ notification: Notification) {
        store.setPanelVisible(false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
        balance.stop()
        minimax.stop()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private func verifyBatteryDrawing() {
        if settingsMenu.items.count != 2
            || settingsMenu.items.first?.action != #selector(configureMiniMax)
            || settingsMenu.items.contains(where: { $0.target !== self || $0.action == nil
                || $0.image?.isValid != true }) {
            smokeFailure = "菜单栏密钥设置入口缺失"
        }
        let preview = BatteryStatusView(frame: NSRect(x: 0, y: 0,
                                                      width: BatteryStatusView.width, height: 24))
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            preview.appearance = NSAppearance(named: appearance)
            for value in [25.0, 60.0, 90.0] {
                preview.accounts = value == 25
                    ? [(.deepseek, "?"), (.minimax, "?")]
                    : [(.deepseek, "¥123,456.7890*"), (.minimax, "80%")]
                if batteries.accounts.map(\.provider) != [.deepseek, .minimax] {
                    smokeFailure = "菜单栏供应商显示范围错误"
                }
                for provider in ProviderIcon.allCases {
                    if !provider.image.isValid {
                        smokeFailure = "供应商图标无法解码：\(provider.name)"
                    }
                }
                preview.setFrameSize(NSSize(width: preview.requiredWidth, height: 24))
                if preview.balanceRect.minX < BatteryStatusView.width
                    || preview.balanceRect.maxX > preview.bounds.maxX {
                    smokeFailure = "余额文字与电池重叠或被裁切"
                }
                if statusItem.button?.title.isEmpty != true {
                    smokeFailure = "原生按钮标题与自绘内容重复"
                }
                var readings = SystemReadings()
                readings.cpu = .value(value)
                preview.readings = readings
                guard let bitmap = preview.bitmapImageRepForCachingDisplay(in: preview.bounds) else {
                    smokeFailure = "电池绘图缓存不可用"
                    return
                }
                preview.cacheDisplay(in: preview.bounds, to: bitmap)
                var coloredPixels = 0
                for x in 0..<bitmap.pixelsWide {
                    for y in 0..<bitmap.pixelsHigh {
                        if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                           color.alphaComponent > 0.5,
                           max(color.redComponent, color.greenComponent, color.blueComponent)
                            - min(color.redComponent, color.greenComponent, color.blueComponent) > 0.2 {
                            coloredPixels += 1
                        }
                    }
                }
                if coloredPixels == 0 { smokeFailure = "电池在 \(appearance.rawValue) 下没有彩色像素" }
            }
        }
    }

    private func runSmokeTest() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.togglePopover()
            if !self.popover.isShown { self.smokeFailure = "popover 未展开" }
            self.openResources = self.resources()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            if self.store.rankings.value == nil { self.smokeFailure = "排行未生成" }
            if self.store.rankings.value?.cpuWarmingUp != false { self.smokeFailure = "CPU 排行未完成差分" }
            if self.store.system.cpu.value == nil { self.smokeFailure = "CPU 未生成" }
            if self.batteries.superview !== self.statusItem.button {
                self.smokeFailure = "电池视图未安装"
            }
            if self.batteries.hitTest(.zero) != nil { self.smokeFailure = "电池拦截菜单栏点击" }
            if self.statusItem.button?.toolTip?.contains("SWAP 换出") != true {
                self.smokeFailure = "电池说明未更新"
            }
            print("Panel open; scans=\(self.store.processScanCount); \(DisplayFormat.menu(self.store.system))")
            let closedResources = self.resources()
            self.printCPU("Panel open", from: self.openResources, to: closedResources)
            self.popover.close()
            if !self.balanceSmokeFinished { self.smokeFailure = "余额集成测试未完成" }
            let count = self.store.processScanCount
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                self.printCPU("Panel closed", from: closedResources, to: self.resources())
                if self.store.processScanCount != count {
                    self.smokeFailure = "关闭后仍扫描进程：\(count) -> \(self.store.processScanCount)，popover=\(self.popover.isShown)"
                }
                if NSApp.activationPolicy() != .accessory { self.smokeFailure = "Dock 策略不正确" }
                let center = NSWorkspace.shared.notificationCenter
                center.post(name: NSWorkspace.willSleepNotification, object: nil)
                if self.store.system.cpu.value != nil { self.smokeFailure = "睡眠未重置基线" }
                center.post(name: NSWorkspace.didWakeNotification, object: nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    if self.store.system.cpu.value == nil { self.smokeFailure = "模拟唤醒后未恢复 CPU" }
                    self.togglePopover()
                    if self.store.rankings.value != nil { self.smokeFailure = "重新展开复用了旧排行" }
                    self.popover.close()
                    if let failure = self.smokeFailure {
                        self.exitCode = 1
                        fputs("SMOKE FAILED: \(failure)\n", stderr)
                    } else {
                        print("SMOKE OK: popover open/close/reopen; scans stop when closed; simulated sleep/wake; accessory app")
                    }
                    self.store.stop()
                    self.balance.stop()
                    NSStatusBar.system.removeStatusItem(self.statusItem)
                    exit(self.exitCode)
                }
            }
        }
    }

    private func resources() -> (time: Double, cpu: Double)? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else {
            smokeFailure = "getrusage 失败：\(errno)"
            return nil
        }
        let cpu = Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        print("Peak RSS: \(DisplayFormat.bytes(Double(usage.ru_maxrss)))")
        return (ProcessInfo.processInfo.systemUptime, cpu)
    }

    private func printCPU(_ label: String, from: (time: Double, cpu: Double)?,
                          to: (time: Double, cpu: Double)?) {
        guard let from, let to, to.time > from.time else { return }
        print(String(format: "%@: self CPU %.2f%% (one core)", label,
                     (to.cpu - from.cpu) / (to.time - from.time) * 100))
    }
}

func diagnose() {
    var system = SystemCalculator()
    var aggregator = AppAggregator()
    _ = system.update(NativeCollector.system())
    do {
        let first = try NativeCollector.processes()
        _ = aggregator.update(first, apps: AppCatalog.running(), uid: getuid())
        Thread.sleep(forTimeInterval: 2)
        let readings = system.update(NativeCollector.system())
        let batch = try NativeCollector.processes()
        let ranks = aggregator.update(batch, apps: AppCatalog.running(), uid: getuid())
        print(DisplayFormat.menu(readings))
        print("Memory pressure: \(readings.pressure.value?.rawValue ?? "未知")")
        if let rate = readings.rates.value {
            print("SWAP in/out: \(DisplayFormat.bytes(rate.incoming))/s, \(DisplayFormat.bytes(rate.outgoing))/s")
        }
        print("Current-user processes: \(batch.processes.count); readable resources: \(batch.processes.filter { $0.resourceError == 0 }.count)")
        for usage in ranks.cpu {
            print("CPU \(usage.app.name): \(DisplayFormat.percent(usage.cpu ?? 0))\(usage.partial ? " (partial)" : "")")
        }
        for usage in ranks.memory {
            print("MEM \(usage.app.name): \(DisplayFormat.bytes(Double(usage.memory)))\(usage.partial ? " (partial)" : "")")
        }
        if let own = batch.processes.first(where: { $0.identity.pid == getpid() }) {
            print("Self footprint: \(DisplayFormat.bytes(Double(own.footprint)))")
        }
        if let notice = ranks.notice { print("Notice: \(notice)") }
        let errors = [readings.cpu.notice, readings.memory.notice, readings.swap.notice,
                      readings.rates.notice, readings.pressure.notice].compactMap { $0 }
        if !errors.isEmpty {
            fputs(errors.joined(separator: "\n") + "\n", stderr)
            exit(1)
        }
    } catch {
        fputs("Diagnostics failed: \(error)\n", stderr)
        exit(1)
    }
}

if CommandLine.arguments.contains("--diagnose") {
    diagnose()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
    exit(delegate.exitCode)
}
