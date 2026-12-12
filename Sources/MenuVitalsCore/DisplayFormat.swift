import Foundation

public enum DisplayFormat {
    public static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value)
    }

    public static func bytes(_ value: Double, compact: Bool = false) -> String {
        let units = compact ? ["B", "K", "M", "G", "T", "P"] : ["B", "KB", "MB", "GB", "TB", "PB"]
        var amount = value
        var index = 0
        while amount >= 1024 && index < units.count - 1 {
            amount /= 1024
            index += 1
        }
        let separator = compact ? "" : " "
        return String(format: index == 0 ? "%.0f%@%@" : "%.1f%@%@", amount, separator, units[index])
    }

    public static func text<T>(_ reading: Reading<T>, format: (T) -> String) -> String {
        switch reading {
        case .value(let value): return format(value)
        case .stale(let value, _): return format(value) + " *"
        case .loading: return "采样中"
        case .unavailable: return "不可用"
        }
    }

    public static func menu(_ readings: SystemReadings) -> String {
        func compact<T>(_ reading: Reading<T>, _ format: (T) -> String) -> String {
            switch reading {
            case .value(let value): return format(value)
            case .stale(let value, _): return format(value) + "*"
            case .loading: return "…"
            case .unavailable: return "?"
            }
        }
        return "C \(compact(readings.cpu, percent)) M \(compact(readings.memory) { percent($0.percent) }) S \(compact(readings.swap) { bytes(Double($0), compact: true) })"
    }

    public static func batteryDescription(_ readings: SystemReadings) -> String {
        func describe<T>(_ reading: Reading<T>, _ format: (T) -> String) -> String {
            let result = text(reading, format: format)
            if let notice = reading.notice, notice != "采样中" { return result + "（\(notice)）" }
            return result
        }
        return [
            "C CPU：\(describe(readings.cpu, percent))",
            "M 内存：\(describe(readings.memory) { percent($0.percent) })，压力：\(describe(readings.pressure) { $0.rawValue })",
            "S SWAP 换出：\(describe(readings.rates) { bytes($0.outgoing) + "/s" })（10 MB/s 满格）",
            "SWAP 已用：\(describe(readings.swap) { bytes(Double($0)) })",
            "填充越满表示占用或活动越高，点击查看详情",
        ].joined(separator: "\n")
    }
}
