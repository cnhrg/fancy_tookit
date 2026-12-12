import Foundation

public struct DeepSeekBalance {
    public let total: Decimal
    public let granted: Decimal
    public let toppedUp: Decimal
    public let isAvailable: Bool

    public static func decode(_ data: Data) throws -> DeepSeekBalance {
        struct Response: Decodable {
            struct Info: Decodable {
                let currency: String
                let total_balance: String
                let granted_balance: String
                let topped_up_balance: String
            }
            let is_available: Bool
            let balance_infos: [Info]
        }
        let response: Response
        do { response = try JSONDecoder().decode(Response.self, from: data) }
        catch { throw BalanceError.invalidResponse }
        let entries = response.balance_infos.filter { $0.currency == "CNY" }
        guard entries.count == 1, let info = entries.first else { throw BalanceError.missingCNY }
        func amount(_ text: String) throws -> Decimal {
            guard text.range(of: #"^-?[0-9]{1,20}(\.[0-9]{1,10})?$"#,
                             options: .regularExpression) != nil,
                  let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
                  !value.isNaN else { throw BalanceError.invalidResponse }
            return value
        }
        return try DeepSeekBalance(total: amount(info.total_balance),
                                  granted: amount(info.granted_balance),
                                  toppedUp: amount(info.topped_up_balance),
                                  isAvailable: response.is_available)
    }

    public static func cny(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .currency
        formatter.currencyCode = "CNY"
        formatter.currencySymbol = "¥"
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 4
        return formatter.string(from: NSDecimalNumber(decimal: value))
            ?? "CNY \(NSDecimalNumber(decimal: value).stringValue)"
    }
}

public enum BalanceError: LocalizedError {
    case invalidKey, invalidResponse, missingCNY, http(Int), network

    public var errorDescription: String? {
        switch self {
        case .invalidKey: return "Key 不能为空或包含空白字符"
        case .invalidResponse: return "余额响应格式无效"
        case .missingCNY: return "响应未提供唯一的 CNY 余额，不进行汇率换算"
        case .http(401), .http(403): return "认证失败，请检查或更换 API Key"
        case .http(429): return "请求过于频繁，请稍后手动刷新或等待下次自动刷新"
        case .http(let code): return "余额服务返回 HTTP \(code)"
        case .network: return "余额请求失败，请检查网络后重试"
        }
    }
}

public final class DeepSeekBalanceClient: NSObject, URLSessionTaskDelegate {
    private let configuration: URLSessionConfiguration
    private lazy var session = URLSession(configuration: configuration, delegate: self,
                                          delegateQueue: nil)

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

    public static func validateKey(_ key: String) throws {
        guard !key.isEmpty, key.utf8.count <= 512,
              key.unicodeScalars.allSatisfy({ $0.value >= 33 && $0.value <= 126 }) else {
            throw BalanceError.invalidKey
        }
    }

    @discardableResult
    public func fetch(key: String, completion: @escaping (Result<DeepSeekBalance, Error>) -> Void)
        -> URLSessionDataTask? {
        do { try Self.validateKey(key) }
        catch { completion(.failure(error)); return nil }
        var request = URLRequest(url: URL(string: "https://api.deepseek.com/user/balance")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let task = session.dataTask(with: request) { data, response, error in
            guard error == nil else { completion(.failure(BalanceError.network)); return }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(BalanceError.invalidResponse)); return
            }
            guard http.statusCode == 200 else {
                completion(.failure(BalanceError.http(http.statusCode))); return
            }
            guard let data, data.count <= 64 * 1024 else {
                completion(.failure(BalanceError.invalidResponse)); return
            }
            completion(Result { try DeepSeekBalance.decode(data) })
        }
        task.resume()
        return task
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest,
                           completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    public func invalidate() { session.invalidateAndCancel() }
}
