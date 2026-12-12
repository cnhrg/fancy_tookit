import Foundation

public enum UsageProvider: String {
    case minimax, copilot
    public var title: String { self == .minimax ? "MiniMax 订阅额度" : "Copilot Max · AI Credits" }
    public var service: String { "local.menuvitals.\(rawValue)" }
}

public enum UsageError: LocalizedError {
    case invalidResponse, service(Int), http(Int), network, unsupportedUnit, invalidAllowance
    public var errorDescription: String? {
        switch self {
        case .invalidResponse: return "额度响应无效或缺少必要字段"
        case .service(let code): return "额度接口业务错误 \(code)"
        case .http(401): return "认证失败，请更换 Key / Token"
        case .http(403): return "无权限或被限流，请检查令牌权限和账户计费资格"
        case .http(404): return "接口或个人账单不可用；组织提供的 Copilot 不计入个人账单"
        case .http(429): return "请求限流，请稍后刷新"
        case .http(let code): return "额度接口返回 HTTP \(code)"
        case .network: return "额度请求失败，请检查网络"
        case .unsupportedUnit: return "返回的不是 AI Credits，不能与 Max 月额度比较"
        case .invalidAllowance: return "月额度必须是大于零的有效数值"
        }
    }
}

public struct UsageWindow {
    public let remainingPercent: Double?
    public let status: Int?
    public let resetAt: Date?
    public var unlimited: Bool { status == 3 }
    public var description: String {
        if unlimited { return "无上限" }
        if let remainingPercent { return "剩余 \(DisplayFormat.percent(remainingPercent))" }
        return "未知"
    }
}

public struct MiniMaxQuota: Identifiable {
    public var id: String { name }
    public let name: String
    public let interval: UsageWindow
    public let weekly: UsageWindow
}

public struct CopilotCredits {
    public let username: String
    public let used: Decimal
    public let paid: Decimal
    public let year: Int
    public let month: Int
    public let resetAt: Date

    public func remaining(allowance: Decimal) -> Decimal { max(0, allowance - used) }
    public func usedPercent(allowance: Decimal) -> Double {
        NSDecimalNumber(decimal: used / allowance * 100).doubleValue
    }
}

public enum AccountUsage {
    case minimax([MiniMaxQuota])
    case copilot(CopilotCredits)

    public func menu(allowance: Decimal) -> String {
        switch self {
        case .minimax(let quotas):
            guard let general = quotas.first(where: { $0.name == "general" })
                ?? quotas.first(where: { $0.name.hasPrefix("MiniMax-M") }) else { return "MM ?" }
            if general.interval.unlimited { return "MM ∞" }
            return general.interval.remainingPercent.map { "MM \(DisplayFormat.percent($0))" } ?? "MM ?"
        case .copilot(let credits):
            return "CP ~\(DisplayFormat.percent(max(0, 100 - credits.usedPercent(allowance: allowance))))"
        }
    }

    public static func decodeMiniMax(_ data: Data) throws -> AccountUsage {
        struct Response: Decodable {
            struct Base: Decodable { let status_code: Int }
            struct Model: Decodable {
                let model_name: String
                let current_interval_remaining_percent: Double?
                let current_weekly_remaining_percent: Double?
                let current_interval_status: Int?
                let current_weekly_status: Int?
                let end_time: Double?
                let weekly_end_time: Double?
            }
            let base_resp: Base
            let model_remains: [Model]?
        }
        let response = try decode(Response.self, data)
        guard response.base_resp.status_code == 0 else {
            throw UsageError.service(response.base_resp.status_code)
        }
        guard let models = response.model_remains, !models.isEmpty,
              Set(models.map(\.model_name)).count == models.count else { throw UsageError.invalidResponse }
        func window(_ percent: Double?, _ status: Int?, _ time: Double?) throws -> UsageWindow {
            if let status, ![1, 2, 3].contains(status) { throw UsageError.invalidResponse }
            if let percent, !percent.isFinite || percent < 0 || percent > 100 {
                throw UsageError.invalidResponse
            }
            if let time, !time.isFinite || time < 0 { throw UsageError.invalidResponse }
            return UsageWindow(remainingPercent: status == 2 ? 0 : percent, status: status,
                               resetAt: time.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil })
        }
        return .minimax(try models.map {
            guard !$0.model_name.isEmpty else { throw UsageError.invalidResponse }
            return try MiniMaxQuota(name: $0.model_name,
                                    interval: window($0.current_interval_remaining_percent,
                                                     $0.current_interval_status, $0.end_time),
                                    weekly: window($0.current_weekly_remaining_percent,
                                                   $0.current_weekly_status, $0.weekly_end_time))
        })
    }

    public static func decodeCopilot(_ data: Data, username: String, year: Int, month: Int) throws -> AccountUsage {
        struct Response: Decodable {
            struct Period: Decodable { let year: Int; let month: Int? }
            struct Item: Decodable {
                let product: String
                let unitType: String
                let grossQuantity: Decimal
                let netQuantity: Decimal
            }
            let user: String
            let timePeriod: Period
            let usageItems: [Item]
        }
        let response = try decode(Response.self, data)
        guard response.user.lowercased() == username.lowercased(),
              response.timePeriod.year == year, response.timePeriod.month == month else {
            throw UsageError.invalidResponse
        }
        var used = Decimal(0), paid = Decimal(0)
        for item in response.usageItems where item.product.lowercased().contains("copilot") {
            guard ["credits", "ai-credits"].contains(item.unitType.lowercased()) else {
                throw UsageError.unsupportedUnit
            }
            guard !item.grossQuantity.isNaN, !item.netQuantity.isNaN,
                  item.grossQuantity >= 0, item.netQuantity >= 0 else { throw UsageError.invalidResponse }
            used += item.grossQuantity
            paid += item.netQuantity
            guard !used.isNaN, !paid.isNaN else { throw UsageError.invalidResponse }
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let reset = calendar.date(byAdding: .month, value: 1, to: date) else {
            throw UsageError.invalidResponse
        }
        return .copilot(CopilotCredits(username: response.user, used: used, paid: paid,
                                       year: year, month: month, resetAt: reset))
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw UsageError.invalidResponse }
    }
}
