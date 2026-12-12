import Darwin
import SystemBridge
import MenuVitalsCore

struct MonitoringTests {
    private func system(_ time: Double = 1) -> MVSystemSample {
        var sample = MVSystemSample()
        sample.timestamp = time
        sample.user = 10
        sample.system = 10
        sample.idle = 80
        sample.internal_pages = 100
        sample.purgeable_pages = 10
        sample.wired_pages = 20
        sample.compressor_pages = 5
        sample.page_size = 16384
        sample.physical_bytes = 16384 * 200
        sample.pressure = 1
        return sample
    }

    func testSystemDeltasAndUnits() throws {
        var calculator = SystemCalculator()
        try expect(calculator.update(system()).cpu.value == nil)
        var next = system(3)
        next.user += 30
        next.system += 10
        next.idle += 60
        next.swapins = 2
        next.swapouts = 4
        let readings = calculator.update(next)
        try expectClose(try require(readings.cpu.value), 40)
        try expectEqual(readings.memory.value?.used, 115 * 16384)
        try expectEqual(readings.swap.value, 0)
        try expectEqual(readings.rates.value?.incoming, 16384)
        try expectEqual(readings.rates.value?.outgoing, 32768)
        try expectEqual(readings.pressure.value, .normal)
    }

    func testCounterRollbackLongGapAndWakeReset() throws {
        var calculator = SystemCalculator()
        _ = calculator.update(system())
        var next = system(3)
        next.user = 9
        try expect(calculator.update(next).cpu.value == nil)
        next.timestamp = 30
        try expect(calculator.update(next).rates.value == nil)
        calculator.reset()
        next.timestamp = 32
        try expect(calculator.update(next).cpu.value == nil)
        try expect(calculator.readings.rates.value == nil)
        next.timestamp = 31
        try expect(calculator.update(next).rates.value == nil)
    }

    func testErrorsPreserveStaleValuesAndRecoverWithBaseline() throws {
        var calculator = SystemCalculator()
        _ = calculator.update(system())
        var next = system(3)
        next.user += 10
        _ = calculator.update(next)
        next.timestamp = 5
        next.vm_error = 5
        next.cpu_error = 5
        next.swap_error = 13
        next.pressure_error = 13
        let failed = calculator.update(next)
        try expect(failed.cpu.value != nil)
        try expect(failed.cpu.notice?.contains("已过期") == true)
        try expect(failed.memory.notice?.contains("已过期") == true)
        try expect(failed.swap.notice?.contains("13") == true)
        next = system(7)
        try expect(calculator.update(next).cpu.value == nil)
        try expect(calculator.readings.rates.value == nil)
        var initial = SystemCalculator()
        next.swap_error = 13
        try expect(initial.update(next).swap.value == nil)
        try expect(initial.readings.swap.notice?.contains("不可用") == true)
    }

    func testInvalidMemoryAndPressureDoNotInventValues() throws {
        var sample = system()
        sample.purgeable_pages = 101
        try expect(SystemCalculator.memoryUsage(sample) == nil)
        sample = system()
        sample.internal_pages = UInt64.max
        try expect(SystemCalculator.memoryUsage(sample) == nil)
        sample = system()
        sample.physical_bytes = 1
        try expect(SystemCalculator.memoryUsage(sample) == nil)
        try expectEqual(MemoryPressure(systemLevel: 3), .unknown)
    }

    func testSwapCounterRollbackAndActualInterval() throws {
        var calculator = SystemCalculator()
        var sample = system()
        sample.swapins = 10
        _ = calculator.update(sample)
        sample.timestamp = 4
        sample.swapins = 13
        try expectEqual(calculator.update(sample).rates.value?.incoming, 16384)
        sample.timestamp = 6
        sample.swapins = 1
        try expect(calculator.update(sample).rates.value == nil)
    }

    func testFormattingAndErrorMarkers() throws {
        try expectEqual(DisplayFormat.bytes(1024), "1.0 KB")
        try expectEqual(DisplayFormat.bytes(1024 * 1024 * 1024, compact: true), "1.0G")
        var readings = SystemReadings()
        readings.cpu = .stale(50, "error")
        readings.memory = .unavailable("error")
        readings.swap = .value(0)
        try expectEqual(DisplayFormat.menu(readings), "C 50%* M ? S 0B")
    }

    func testNativeSelfResources() throws {
        var before = timespec()
        var after = timespec()
        try expectEqual(clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &before), 0)
        let batch = try NativeCollector.processes()
        try expectEqual(clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &after), 0)
        let own = try require(batch.processes.first { $0.identity.pid == getpid() })
        try expectEqual(own.uid, getuid())
        try expectEqual(own.resourceError, 0)
        try expect(own.footprint > 0)
        let lower = UInt64(before.tv_sec) * 1_000_000_000 + UInt64(before.tv_nsec)
        let upper = UInt64(after.tv_sec) * 1_000_000_000 + UInt64(after.tv_nsec)
        guard own.cpuNanoseconds + 1_000_000 >= lower,
              own.cpuNanoseconds <= upper + 1_000_000 else {
            throw CheckFailure(description: "rusage CPU \(own.cpuNanoseconds) ns outside clock range \(lower)...\(upper) ns")
        }
        try expectEqual(Set(batch.processes.map(\.identity.pid)).count, batch.processes.count)
    }
}
