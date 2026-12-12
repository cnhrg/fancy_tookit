import Foundation

public struct BatteryGauge {
    public enum Tone { case green, yellow, red, neutral }
    public let label: String
    public let fraction: Double
    public let tone: Tone
    public let marker: String?

    private init<T>(label: String, reading: Reading<T>,
                    fraction: (T) -> Double, tone: (T) -> Tone) {
        self.label = label
        let value = reading.value.map(fraction)
        self.fraction = value.map { $0.isFinite ? min(1, max(0, $0)) : 0 } ?? 0
        switch reading {
        case .loading:
            self.tone = .neutral
            marker = "…"
        case .unavailable:
            self.tone = .neutral
            marker = "?"
        case .stale:
            self.tone = .neutral
            marker = "*"
        case .value(let value):
            self.tone = tone(value)
            marker = self.tone == .neutral ? "?" : nil
        }
    }

    public static func indicators(_ readings: SystemReadings) -> [BatteryGauge] {
        let cpu = BatteryGauge(label: "C", reading: readings.cpu,
                               fraction: { $0 / 100 },
                               tone: { $0 >= 80 ? .red : $0 >= 50 ? .yellow : .green })
        let memory = BatteryGauge(label: "M", reading: readings.memory,
                                  fraction: { $0.percent / 100 }) { _ in
            guard case .value(let pressure) = readings.pressure else { return .neutral }
            switch pressure {
            case .normal: return .green
            case .warning: return .yellow
            case .critical: return .red
            case .unknown: return .neutral
            }
        }
        let megabyte = 1024.0 * 1024
        let swap = BatteryGauge(label: "S", reading: readings.rates,
                                fraction: { $0.outgoing / (10 * megabyte) },
                                tone: { $0.outgoing >= 10 * megabyte ? .red
                                    : $0.outgoing >= megabyte ? .yellow : .green })
        return [cpu, memory, swap]
    }
}
