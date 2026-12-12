import Foundation
import MenuVitalsCore

private final class UsageResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<AccountUsage, Error>?
    func set(_ value: Result<AccountUsage, Error>) {
        lock.lock()
        defer { lock.unlock() }
        stored = value
    }
    func get() -> Result<AccountUsage, Error>? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

private final class UsageProtocol: URLProtocol {
    static var responder: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let responder = Self.responder else { throw UsageError.invalidResponse }
            let (code, data) = try responder(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

struct AccountUsageTests {
    private let miniMax = Data("""
    {"base_resp":{"status_code":0},"model_remains":[
    {"model_name":"general","current_interval_total_count":0,"current_interval_usage_count":0,
    "current_interval_remaining_percent":80,"current_interval_status":1,"end_time":1796713200000,
    "current_weekly_remaining_percent":100,"current_weekly_status":3,"weekly_end_time":1797177600000},
    {"model_name":"video","current_interval_remaining_percent":100,"current_interval_status":1,
    "current_weekly_remaining_percent":100,"current_weekly_status":1}]}
    """.utf8)

    private func credits(unit: String = "ai-credits", username: String = "octocat",
                         month: Int = 12, amount: String = "1234.5678") -> Data {
        Data("""
        {"user":"\(username)","timePeriod":{"year":2026,"month":\(month)},"usageItems":[
        {"product":"Copilot AI Credits","unitType":"\(unit)","grossQuantity":\(amount),"netQuantity":12.5},
        {"product":"Copilot AI Credits","unitType":"credits","grossQuantity":765.4322,"netQuantity":0},
        {"product":"Actions","unitType":"minutes","grossQuantity":9999,"netQuantity":9999}]}
        """.utf8)
    }

    func testMiniMaxPercentAndUnlimited() throws {
        let usage = try AccountUsage.decodeMiniMax(miniMax)
        guard case .minimax(let quotas) = usage else { throw UsageError.invalidResponse }
        try expectEqual(usage.menu(allowance: 20_000), "MM 80%")
        try expectEqual(quotas.count, 2)
        try expectEqual(quotas[0].interval.remainingPercent, 80)
        try expect(quotas[0].weekly.unlimited)
        try expectEqual(quotas[0].weekly.description, "无上限")
        try expectEqual(quotas[0].interval.resetAt?.timeIntervalSince1970, 1796713200)
        let unknown = try AccountUsage.decodeMiniMax(Data("""
        {"base_resp":{"status_code":0},"model_remains":[{"model_name":"general"}]}
        """.utf8))
        try expectEqual(unknown.menu(allowance: 20_000), "MM ?")
        let exhausted = try AccountUsage.decodeMiniMax(Data("""
        {"base_resp":{"status_code":0},"model_remains":[
        {"model_name":"general","current_interval_status":2}]}
        """.utf8))
        try expectEqual(exhausted.menu(allowance: 20_000), "MM 0%")
    }

    func testMiniMaxInvalidAndBusinessError() throws {
        for payload in [
            #"{"base_resp":{"status_code":1004}}"#,
            #"{"base_resp":{"status_code":0},"model_remains":[]}"#,
            #"{"base_resp":{"status_code":0},"model_remains":[{"model_name":"general","current_interval_remaining_percent":-1}]}"#,
            #"{"base_resp":{"status_code":0},"model_remains":[{"model_name":"general","current_interval_status":9}]}"#,
            #"{"base_resp":{"status_code":0},"model_remains":[{"model_name":"general"},{"model_name":"general"}]}"#,
        ] {
            do {
                _ = try AccountUsage.decodeMiniMax(Data(payload.utf8))
                throw CheckFailure(description: "invalid MiniMax response accepted")
            } catch is UsageError {}
        }
    }

    func testCopilotCreditsPrecisionAndPeriod() throws {
        let usage = try AccountUsage.decodeCopilot(credits(), username: "octocat", year: 2026, month: 12)
        guard case .copilot(let credit) = usage else { throw UsageError.invalidResponse }
        try expectEqual(credit.used, Decimal(2000))
        try expectEqual(credit.paid, Decimal(string: "12.5")!)
        try expectClose(credit.usedPercent(allowance: 20_000), 10)
        try expectEqual(credit.remaining(allowance: 20_000), Decimal(18000))
        try expectEqual(credit.remaining(allowance: 1000), Decimal(0))
        try expectEqual(usage.menu(allowance: 20_000), "CP ~90%")
        try expectEqual(credit.resetAt.timeIntervalSince1970, 1798761600)
        for data in [credits(unit: "requests"), credits(username: "other"),
                     credits(month: 11), credits(amount: "-1")] {
            do {
                _ = try AccountUsage.decodeCopilot(data, username: "octocat", year: 2026, month: 12)
                throw CheckFailure(description: "invalid Copilot response accepted")
            } catch is UsageError {}
        }
    }

    func testCopilotEmptyAndMissingMonth() throws {
        let empty = Data(#"{"user":"octocat","timePeriod":{"year":2026,"month":12},"usageItems":[]}"#.utf8)
        let usage = try AccountUsage.decodeCopilot(empty, username: "octocat", year: 2026, month: 12)
        try expectEqual(usage.menu(allowance: 20_000), "CP ~100%")
        do {
            _ = try AccountUsage.decodeCopilot(
                Data(#"{"user":"octocat","timePeriod":{"year":2026},"usageItems":[]}"#.utf8),
                username: "octocat", year: 2026, month: 12)
            throw CheckFailure(description: "year-wide usage treated as monthly")
        } catch is UsageError {}
    }

    func testAuthenticatedEndpointsAndHTTPFailures() throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UsageProtocol.self]
        let client = AccountUsageClient(configuration: config)
        defer { client.invalidate(); UsageProtocol.responder = nil }
        UsageProtocol.responder = { request in
            try expectEqual(request.httpMethod, "GET")
            if request.url?.host == "api.minimax.cn" {
                try expectEqual(request.url?.path, "/v1/token_plan/remains")
                try expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-cp-not-real")
                return (200, miniMax)
            }
            try expectEqual(request.url?.host, "api.github.com")
            try expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer github-not-real")
            try expectEqual(request.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2026-03-10")
            if request.url?.path == "/user" { return (200, Data(#"{"login":"octocat"}"#.utf8)) }
            try expectEqual(request.url?.path, "/users/octocat/settings/billing/ai_credit/usage")
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems
            try expectEqual(items?.first(where: { $0.name == "year" })?.value, "2026")
            try expectEqual(items?.first(where: { $0.name == "month" })?.value, "12")
            return (200, credits())
        }
        let now = Date(timeIntervalSince1970: 1796695200)
        try expectEqual(try result(client, provider: .minimax, now: now).get().menu(allowance: 20_000), "MM 80%")
        try expectEqual(try result(client, provider: .copilot, now: now).get().menu(allowance: 20_000), "CP ~90%")
        for status in [401, 403, 404, 429, 500, 302] {
            UsageProtocol.responder = { _ in (status, Data("private error not displayed".utf8)) }
            switch try result(client, provider: .copilot, now: now) {
            case .success: throw CheckFailure(description: "HTTP failure returned success")
            case .failure(let error):
                guard case UsageError.http(let code) = error else { throw error }
                try expectEqual(code, status)
            }
        }
    }

    private func result(_ client: AccountUsageClient, provider: UsageProvider,
                        now: Date) throws -> Result<AccountUsage, Error> {
        let semaphore = DispatchSemaphore(value: 0)
        let response = UsageResultBox()
        Task.detached {
            do {
                response.set(.success(try await client.fetch(provider: provider,
                                                          key: provider == .minimax ? "sk-cp-not-real" : "github-not-real",
                                                          now: now)))
            } catch { response.set(.failure(error)) }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + 5) == .success else {
            throw CheckFailure(description: "usage mock timeout")
        }
        return try require(response.get())
    }
}
