import Foundation
import SystemBridge

public struct SystemCalculator {
    private var previousCPU: MVSystemSample?
    private var previousVM: MVSystemSample?
    public private(set) var readings = SystemReadings()
    public init() {}

    public mutating func reset() {
        previousCPU = nil
        previousVM = nil
        readings.cpu = .loading
        readings.rates = .loading
    }

    public mutating func update(_ sample: MVSystemSample) -> SystemReadings {
        if sample.cpu_error != 0 {
            readings.cpu.fail("CPU 采集错误 \(sample.cpu_error)")
            previousCPU = nil
        } else {
            if let old = previousCPU, validInterval(sample.timestamp - old.timestamp),
               sample.user >= old.user, sample.system >= old.system,
               sample.nice >= old.nice, sample.idle >= old.idle {
                let busy = Double(sample.user - old.user) + Double(sample.system - old.system)
                    + Double(sample.nice - old.nice)
                let total = busy + Double(sample.idle - old.idle)
                if total > 0 { readings.cpu = .value(busy / total * 100) }
                else { readings.cpu.fail("CPU ticks 未变化") }
            } else {
                readings.cpu = .loading
            }
            previousCPU = sample
        }
        if sample.vm_error != 0 {
            readings.memory.fail("VM 采集错误 \(sample.vm_error)")
            readings.rates.fail("VM 采集错误 \(sample.vm_error)")
            previousVM = nil
        } else {
            if let memory = Self.memoryUsage(sample) {
                readings.memory = .value(memory)
            } else {
                readings.memory.fail("内存页计数超出有效范围")
            }
            if let old = previousVM, validInterval(sample.timestamp - old.timestamp),
               sample.page_size > 0, old.page_size == sample.page_size,
               sample.swapins >= old.swapins, sample.swapouts >= old.swapouts {
                let scale = Double(sample.page_size) / (sample.timestamp - old.timestamp)
                readings.rates = .value(SwapRate(
                    incoming: Double(sample.swapins - old.swapins) * scale,
                    outgoing: Double(sample.swapouts - old.swapouts) * scale))
            } else {
                readings.rates = .loading
            }
            previousVM = sample
        }
        if sample.swap_error == 0 { readings.swap = .value(sample.swap_used) }
        else { readings.swap.fail("SWAP 采集错误 \(sample.swap_error)") }
        if sample.pressure_error == 0 {
            readings.pressure = .value(MemoryPressure(systemLevel: sample.pressure))
        } else {
            readings.pressure.fail("系统压力状态未知，错误 \(sample.pressure_error)")
        }
        return readings
    }

    public static func memoryUsage(_ sample: MVSystemSample) -> MemoryUsage? {
        guard sample.internal_pages >= sample.purgeable_pages,
              sample.page_size > 0, sample.physical_bytes > 0 else { return nil }
        let (first, overflow1) = (sample.internal_pages - sample.purgeable_pages)
            .addingReportingOverflow(sample.wired_pages)
        let (pages, overflow2) = first.addingReportingOverflow(sample.compressor_pages)
        let (bytes, overflow3) = pages.multipliedReportingOverflow(by: sample.page_size)
        guard !overflow1, !overflow2, !overflow3, bytes <= sample.physical_bytes else { return nil }
        return MemoryUsage(used: bytes, total: sample.physical_bytes)
    }
}

func validInterval(_ interval: Double) -> Bool {
    interval.isFinite && interval > 0 && interval <= 10
}

public enum NativeCollector {
    public static func system() -> MVSystemSample { mv_system_sample() }

    public static func processes() throws -> ProcessBatch {
        let list = mv_copy_processes()
        defer { mv_free_processes(list.items) }
        guard list.error == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(list.error))
        }
        var samples: [ProcessSample] = []
        if let items = list.items {
            samples.reserveCapacity(Int(list.count))
            for index in 0..<Int(list.count) {
                var item = items[index]
                let path = withUnsafePointer(to: &item.path) {
                    $0.withMemoryRebound(to: CChar.self, capacity: 4096) { String(cString: $0) }
                }
                samples.append(ProcessSample(
                    identity: ProcessIdentity(pid: item.pid, seconds: item.start_seconds,
                                              microseconds: item.start_microseconds),
                    parentPID: item.parent_pid, uid: item.uid, path: path,
                    cpuNanoseconds: item.cpu_nanoseconds, footprint: item.footprint,
                    timestamp: item.timestamp, resourceError: item.resource_error,
                    pathError: item.path_error))
            }
        }
        return ProcessBatch(processes: samples, denied: Int(list.denied),
                            otherErrors: Int(list.other_errors),
                            identityDenied: Int(list.identity_denied),
                            identityErrors: Int(list.identity_errors))
    }
}
