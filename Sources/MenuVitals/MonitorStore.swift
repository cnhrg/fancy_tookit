import AppKit
import MenuVitalsCore
import OSLog

private final class SamplingWorker {
    var system = SystemCalculator()
    var apps = AppAggregator()
}

final class MonitorStore: ObservableObject {
    @Published private(set) var system = SystemReadings()
    @Published private(set) var rankings: Reading<Rankings> = .loading
    @Published private(set) var icons: [String: NSImage] = [:]
    var onSystemUpdate: ((SystemReadings) -> Void)?
    private(set) var processScanCount = 0
    private let queue = DispatchQueue(label: "local.menuvitals.sampling", qos: .utility)
    private let worker = SamplingWorker()
    private let logger = Logger(subsystem: "local.menuvitals.app", category: "sampling")
    private var lastProblems = ""
    private var lastLogTime = Date.distantPast
    private var timer: Timer?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var eventPressure: MemoryPressure?
    private var observers: [NSObjectProtocol] = []
    private var visible = false
    private var sleeping = false
    private var stopped = false
    private var inFlight = false
    private var generation = 0
    private var panelRevision = 0
    private var pendingTick = false

    func start() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let flags = source?.data else { return }
            if flags.contains(.critical) { self.eventPressure = .critical }
            else if flags.contains(.warning) { self.eventPressure = .warning }
            else if flags.contains(.normal) { self.eventPressure = .normal }
        }
        source.resume()
        pressureSource = source
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            self?.setSleeping(true)
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            self?.setSleeping(false)
        })
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func setPanelVisible(_ value: Bool) {
        guard visible != value else { return }
        visible = value
        panelRevision += 1
        rankings = .loading
        icons.removeAll()
        queue.async { self.worker.apps.reset() }
        if value { tick() }
    }

    private func setSleeping(_ value: Bool) {
        sleeping = value
        generation += 1
        panelRevision += 1
        eventPressure = nil
        system.cpu = .loading
        system.rates = .loading
        rankings = .loading
        onSystemUpdate?(system)
        queue.async {
            self.worker.system.reset()
            self.worker.apps.reset()
        }
        if !value { tick() }
    }

    func stop() {
        stopped = true
        generation += 1
        timer?.invalidate()
        pressureSource?.cancel()
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
    }

    private func tick() {
        guard !sleeping, !stopped else { return }
        guard !inFlight else { pendingTick = true; return }
        inFlight = true
        pendingTick = false
        let generation = self.generation
        let revision = panelRevision
        let collectApps = visible
        let catalog = collectApps ? AppCatalog.running() : []
        let uid = getuid()
        let pressure = eventPressure
        if collectApps { processScanCount += 1 }
        queue.async {
            var system = self.worker.system.update(NativeCollector.system())
            if let pressure, case .unavailable = system.pressure {
                system.pressure = .value(pressure)
            } else if let pressure, case .stale = system.pressure {
                system.pressure = .value(pressure)
            }
            var result: Result<Rankings, Error>?
            if collectApps {
                do {
                    let batch = try NativeCollector.processes()
                    result = .success(self.worker.apps.update(batch, apps: catalog, uid: uid))
                } catch {
                    self.worker.apps.reset()
                    result = .failure(error)
                }
            }
            let readings = system
            let appResult = result
            DispatchQueue.main.async {
                self.inFlight = false
                guard !self.stopped else { return }
                if self.generation == generation {
                    self.system = readings
                    self.onSystemUpdate?(readings)
                    if self.visible && self.panelRevision == revision, let appResult {
                        switch appResult {
                        case .success(let ranks):
                            self.rankings = .value(ranks)
                            let paths = Set((ranks.cpu + ranks.memory).map { $0.app.path })
                            self.icons = self.icons.filter { paths.contains($0.key) }
                            for path in paths where self.icons[path] == nil {
                                self.icons[path] = NSWorkspace.shared.icon(forFile: path)
                            }
                        case .failure(let error):
                            self.rankings.fail("进程扫描失败：\(error.localizedDescription)")
                        }
                    }
                    self.logProblems()
                }
                if self.pendingTick { self.tick() }
            }
        }
    }

    private func logProblems() {
        let problems = [
            system.cpu.notice, system.memory.notice, system.swap.notice,
            system.rates.notice, system.pressure.notice, rankings.notice, rankings.value?.notice,
        ].compactMap { $0 }.filter { $0 != "采样中" }.joined(separator: "; ")
        if problems != lastProblems {
            if problems.isEmpty {
                lastProblems = ""
            } else if lastProblems.isEmpty || Date().timeIntervalSince(lastLogTime) >= 30 {
                logger.error("\(problems, privacy: .public)")
                lastProblems = problems
                lastLogTime = Date()
            }
        }
    }
}
