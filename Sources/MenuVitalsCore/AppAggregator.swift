import Foundation

public struct AppAggregator {
    private var previous: [ProcessIdentity: ProcessSample] = [:]
    private var hasBaseline = false
    public init() {}

    public mutating func reset() {
        previous.removeAll()
        hasBaseline = false
    }

    public mutating func update(_ batch: ProcessBatch, apps: [AppIdentity], uid: UInt32) -> Rankings {
        let processes = batch.processes.filter { $0.uid == uid }
        let byPID = Dictionary(uniqueKeysWithValues: processes.map { ($0.identity.pid, $0) })
        let paths = apps.sorted { $0.path.count < $1.path.count }
        var owners: [Int32: AppIdentity] = [:]
        for process in processes where !process.path.isEmpty {
            let path = URL(fileURLWithPath: process.path)
                .standardizedFileURL.resolvingSymlinksInPath().path
            if let app = paths.first(where: { path.hasPrefix($0.path + "/") }) {
                owners[process.identity.pid] = app
            }
        }
        for process in processes where owners[process.identity.pid] == nil {
            var visited: Set<Int32> = [process.identity.pid]
            var current = process
            while let parent = byPID[current.parentPID],
                  visited.insert(parent.identity.pid).inserted {
                let childStart = (current.identity.seconds, current.identity.microseconds)
                let parentStart = (parent.identity.seconds, parent.identity.microseconds)
                guard parentStart <= childStart else { break }
                if let app = owners[parent.identity.pid] {
                    owners[process.identity.pid] = app
                    break
                }
                current = parent
            }
        }
        struct Total {
            var cpu: Double = 0
            var cpuCount = 0
            var memory: UInt64 = 0
            var validCount = 0
            var partial = false
        }
        var totals: [AppIdentity: Total] = [:]
        var unmappedPathFailures = 0
        for process in processes {
            guard let app = owners[process.identity.pid] else {
                if process.pathError != 0 { unmappedPathFailures += 1 }
                continue
            }
            var total = totals[app, default: Total()]
            if process.resourceError != 0 {
                total.partial = true
            } else {
                total.validCount += 1
                let (memory, overflow) = total.memory.addingReportingOverflow(process.footprint)
                if overflow {
                    total.partial = true
                } else {
                    total.memory = memory
                }
                if let old = previous[process.identity], old.resourceError == 0,
                   validInterval(process.timestamp - old.timestamp),
                   process.cpuNanoseconds >= old.cpuNanoseconds {
                    total.cpu += Double(process.cpuNanoseconds - old.cpuNanoseconds)
                        / 1e9 / (process.timestamp - old.timestamp) * 100
                    total.cpuCount += 1
                } else {
                    total.partial = total.partial || hasBaseline
                }
            }
            totals[app] = total
        }
        let usages = totals.compactMap { app, total -> AppUsage? in
            guard total.validCount > 0 else { return nil }
            return AppUsage(app: app, cpu: total.cpuCount > 0 ? total.cpu : nil,
                            memory: total.memory, partial: total.partial)
        }
        let cpu = usages.filter { $0.cpu != nil }.sorted {
            if $0.cpu != $1.cpu { return ($0.cpu ?? 0) > ($1.cpu ?? 0) }
            return ordered($0, $1)
        }
        let memory = usages.sorted {
            if $0.memory != $1.memory { return $0.memory > $1.memory }
            return ordered($0, $1)
        }
        var notices: [String] = []
        if batch.denied > 0 { notices.append("\(batch.denied) 个进程权限不足") }
        if batch.otherErrors > 0 { notices.append("\(batch.otherErrors) 个进程采集失败") }
        if batch.identityDenied > 0 || batch.identityErrors > 0 {
            notices.append("\(batch.identityDenied + batch.identityErrors) 个进程身份不可读（可能含其他用户），已跳过")
        }
        if unmappedPathFailures > 0 { notices.append("\(unmappedPathFailures) 个进程路径不可读") }
        if totals.values.contains(where: { $0.partial || $0.validCount == 0 }) {
            notices.append("部分应用数据不完整，排行可能低估")
        }
        let warmingUp = !hasBaseline || (!usages.isEmpty && cpu.isEmpty)
        previous = Dictionary(uniqueKeysWithValues: processes.map { ($0.identity, $0) })
        hasBaseline = true
        return Rankings(cpu: Array(cpu.prefix(3)), memory: Array(memory.prefix(3)),
                        cpuWarmingUp: warmingUp,
                        notice: notices.isEmpty ? nil : notices.joined(separator: "；"))
    }
}

private func ordered(_ lhs: AppUsage, _ rhs: AppUsage) -> Bool {
    if lhs.app.name != rhs.app.name { return lhs.app.name < rhs.app.name }
    return lhs.app.path < rhs.app.path
}
