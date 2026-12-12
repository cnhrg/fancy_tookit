import Foundation

public enum Reading<Value> {
    case loading
    case value(Value)
    case unavailable(String)
    case stale(Value, String)

    public var value: Value? {
        switch self {
        case .value(let value), .stale(let value, _): return value
        default: return nil
        }
    }

    public var notice: String? {
        switch self {
        case .loading: return "采样中"
        case .unavailable(let reason): return "不可用：\(reason)"
        case .stale(_, let reason): return "已过期：\(reason)"
        case .value: return nil
        }
    }

    public mutating func fail(_ reason: String) {
        if let value { self = .stale(value, reason) }
        else { self = .unavailable(reason) }
    }
}

public struct MemoryUsage {
    public let used: UInt64
    public let total: UInt64
    public var percent: Double { Double(used) / Double(total) * 100 }
}

public struct SwapRate {
    public let incoming: Double
    public let outgoing: Double
}

public enum MemoryPressure: String {
    case normal = "正常", warning = "偏高", critical = "严重", unknown = "未知"

    public init(systemLevel: Int32) {
        switch systemLevel {
        case 1: self = .normal
        case 2: self = .warning
        case 4: self = .critical
        default: self = .unknown
        }
    }
}

public struct SystemReadings {
    public var cpu: Reading<Double> = .loading
    public var memory: Reading<MemoryUsage> = .loading
    public var swap: Reading<UInt64> = .loading
    public var rates: Reading<SwapRate> = .loading
    public var pressure: Reading<MemoryPressure> = .loading
    public init() {}
}

public struct AppIdentity: Hashable {
    public let path: String
    public let name: String
    public init(path: String, name: String) {
        self.path = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        self.name = name
    }
}

public struct ProcessIdentity: Hashable {
    public let pid: Int32
    public let seconds: UInt64
    public let microseconds: UInt64
    public init(pid: Int32, seconds: UInt64, microseconds: UInt64 = 0) {
        self.pid = pid
        self.seconds = seconds
        self.microseconds = microseconds
    }
}

public struct ProcessSample {
    public let identity: ProcessIdentity
    public let parentPID: Int32
    public let uid: UInt32
    public let path: String
    public let cpuNanoseconds: UInt64
    public let footprint: UInt64
    public let timestamp: Double
    public let resourceError: Int32
    public let pathError: Int32

    public init(identity: ProcessIdentity, parentPID: Int32 = 0, uid: UInt32,
                path: String, cpuNanoseconds: UInt64, footprint: UInt64,
                timestamp: Double, resourceError: Int32 = 0, pathError: Int32 = 0) {
        self.identity = identity
        self.parentPID = parentPID
        self.uid = uid
        self.path = path
        self.cpuNanoseconds = cpuNanoseconds
        self.footprint = footprint
        self.timestamp = timestamp
        self.resourceError = resourceError
        self.pathError = pathError
    }
}

public struct ProcessBatch {
    public var processes: [ProcessSample]
    public var denied: Int
    public var otherErrors: Int
    public var identityDenied: Int
    public var identityErrors: Int
    public init(processes: [ProcessSample], denied: Int = 0, otherErrors: Int = 0,
                identityDenied: Int = 0, identityErrors: Int = 0) {
        self.processes = processes
        self.denied = denied
        self.otherErrors = otherErrors
        self.identityDenied = identityDenied
        self.identityErrors = identityErrors
    }
}

public struct AppUsage: Identifiable {
    public var id: String { app.path }
    public let app: AppIdentity
    public let cpu: Double?
    public let memory: UInt64
    public let partial: Bool
}

public struct Rankings {
    public let cpu: [AppUsage]
    public let memory: [AppUsage]
    public let cpuWarmingUp: Bool
    public let notice: String?
}
