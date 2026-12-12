import MenuVitalsCore
import SystemBridge

struct BatteryTests {
    private func readings(outgoing: UInt64 = 0, incoming: UInt64 = 0) -> SystemReadings {
        var sample = MVSystemSample()
        sample.timestamp = 1
        sample.internal_pages = 75
        sample.page_size = 1024
        sample.physical_bytes = 100 * 1024
        sample.pressure = 1
        var calculator = SystemCalculator()
        _ = calculator.update(sample)
        sample.timestamp = 3
        sample.swapouts = outgoing * 2 / 1024
        sample.swapins = incoming * 2 / 1024
        return calculator.update(sample)
    }

    func testCPUFillAndColorBoundaries() throws {
        var system = readings()
        for (value, fraction, tone) in [
            (0.0, 0.0, BatteryGauge.Tone.green),
            (49.0, 0.49, .green), (50.0, 0.5, .yellow),
            (79.0, 0.79, .yellow), (80.0, 0.8, .red),
            (100.0, 1.0, .red), (120.0, 1.0, .red),
        ] {
            system.cpu = .value(value)
            let gauge = BatteryGauge.indicators(system)[0]
            try expectClose(gauge.fraction, fraction)
            try expectEqual(gauge.tone, tone)
            try expect(gauge.marker == nil)
        }
    }

    func testMemoryColorUsesFreshPressureNotFill() throws {
        var system = readings()
        for (pressure, tone) in [
            (MemoryPressure.normal, BatteryGauge.Tone.green),
            (.warning, .yellow), (.critical, .red), (.unknown, .neutral),
        ] {
            system.pressure = .value(pressure)
            let gauge = BatteryGauge.indicators(system)[1]
            try expectClose(gauge.fraction, 0.75)
            try expectEqual(gauge.tone, tone)
            try expectEqual(gauge.marker, pressure == .unknown ? "?" : nil)
        }
        system.pressure = .stale(.normal, "lost pressure")
        try expectEqual(BatteryGauge.indicators(system)[1].tone, .neutral)
        try expectEqual(BatteryGauge.indicators(system)[1].marker, "?")
    }

    func testSwapUsesOutgoingActivityAndSaturates() throws {
        let megabyte: UInt64 = 1024 * 1024
        for (rate, fraction, tone) in [
            (UInt64(0), 0.0, BatteryGauge.Tone.green),
            (megabyte / 2, 0.05, .green),
            (megabyte, 0.1, .yellow),
            (megabyte * 5, 0.5, .yellow),
            (megabyte * 10, 1.0, .red),
            (megabyte * 20, 1.0, .red),
        ] {
            let system = readings(outgoing: rate, incoming: megabyte * 100)
            let gauge = BatteryGauge.indicators(system)[2]
            try expectClose(gauge.fraction, fraction)
            try expectEqual(gauge.tone, tone)
            try expect(gauge.marker == nil)
        }
    }

    func testMissingAndStaleValuesNeverLookHealthy() throws {
        var system = SystemReadings()
        for gauge in BatteryGauge.indicators(system) {
            try expectEqual(gauge.tone, .neutral)
            try expectEqual(gauge.marker, "…")
            try expectClose(gauge.fraction, 0)
        }
        system.cpu = .unavailable("denied")
        let failed = BatteryGauge.indicators(system)[0]
        try expectEqual(failed.marker, "?")
        try expectEqual(failed.tone, .neutral)
        system.cpu = .stale(80, "denied")
        let stale = BatteryGauge.indicators(system)[0]
        try expectEqual(stale.marker, "*")
        try expectEqual(stale.tone, .neutral)
        try expectClose(stale.fraction, 0.8)
        let description = DisplayFormat.batteryDescription(system)
        try expect(description.contains("已过期：denied"))
        try expect(description.contains("SWAP 换出"))
        try expect(description.contains("10 MB/s 满格"))
    }
}
