import Foundation

public final class AccountUsageClient: NSObject, URLSessionTaskDelegate {
    private let configuration: URLSessionConfiguration
    private lazy var session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        self.configuration = configuration
        super.init()
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    }

    public func fetch(provider: UsageProvider, key: String, now: Date = Date()) async throws -> AccountUsage {
        try DeepSeekBalanceClient.validateKey(key)
        if provider == .minimax {
            guard key.hasPrefix("sk-cp-") else { throw BalanceError.invalidKey }
            let data = try await get(URL(string: "https://api.minimax.cn/v1/token_plan/remains")!, key: key,
                                     github: false)
            return try AccountUsage.decodeMiniMax(data)
        }
        struct User: Decodable { let login: String }
        let identity = try await get(URL(string: "https://api.github.com/user")!, key: key, github: true)
        let user: User
        do { user = try JSONDecoder().decode(User.self, from: identity) }
        catch { throw UsageError.invalidResponse }
        guard user.login.range(of: #"^[A-Za-z0-9][A-Za-z0-9-]{0,38}$"#,
                               options: .regularExpression) != nil else { throw UsageError.invalidResponse }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now)
        var url = URLComponents(string: "https://api.github.com/users/\(user.login)/settings/billing/ai_credit/usage")!
        url.queryItems = [URLQueryItem(name: "year", value: String(year)),
                          URLQueryItem(name: "month", value: String(month))]
        guard let endpoint = url.url else { throw UsageError.invalidResponse }
        let data = try await get(endpoint, key: key, github: true)
        return try AccountUsage.decodeCopilot(data, username: user.login, year: year, month: month)
    }

    private func get(_ url: URL, key: String, github: Bool) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue(github ? "application/vnd.github+json" : "application/json",
                         forHTTPHeaderField: "Accept")
        request.setValue("MenuVitals", forHTTPHeaderField: "User-Agent")
        if github { request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version") }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch {
            if Task.isCancelled { throw CancellationError() }
            throw UsageError.network
        }
        guard let http = response as? HTTPURLResponse else { throw UsageError.invalidResponse }
        guard http.statusCode == 200 else { throw UsageError.http(http.statusCode) }
        guard data.count <= 2 * 1024 * 1024 else { throw UsageError.invalidResponse }
        return data
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest,
                           completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    public func invalidate() { session.invalidateAndCancel() }
}
