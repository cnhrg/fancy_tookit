import Foundation
import MenuVitalsCore

private final class BalanceProtocol: URLProtocol {
    static var respond: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            guard let respond = Self.respond else { throw CheckFailure(description: "missing responder") }
            let (status, data) = try respond(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                           httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

struct BalanceTests {
    private func payload(currency: String = "CNY", total: String = "123.4567",
                         available: Bool = true) -> Data {
        Data("""
        {"is_available":\(available),"balance_infos":[
        {"currency":"\(currency)","total_balance":"\(total)","granted_balance":"3.4567","topped_up_balance":"120.00"}]}
        """.utf8)
    }

    func testCNYDecimalAndAvailability() throws {
        let balance = try DeepSeekBalance.decode(payload())
        try expectEqual(balance.total, Decimal(string: "123.4567")!)
        try expectEqual(balance.granted, Decimal(string: "3.4567")!)
        try expectEqual(balance.toppedUp, Decimal(120))
        try expect(balance.isAvailable)
        let negative = try DeepSeekBalance.decode(payload(total: "-0.01", available: false))
        try expectEqual(negative.total, Decimal(string: "-0.01")!)
        try expect(!negative.isAvailable)
        try expect(DeepSeekBalance.cny(balance.total).contains("123.4567"))
    }

    func testInvalidCurrencyAndAmounts() throws {
        let invalid = [
            payload(currency: "USD"), payload(total: "NaN"), payload(total: "1e9"),
            payload(total: "1.5abc"), payload(total: ""),
            Data(#"{"is_available":true,"balance_infos":[]}"#.utf8),
            Data(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":1}]}"#.utf8),
            Data("not json".utf8),
        ]
        for data in invalid {
            do {
                _ = try DeepSeekBalance.decode(data)
                throw CheckFailure(description: "invalid balance accepted")
            } catch is BalanceError {}
        }
        let repeated = Data("""
        {"is_available":true,"balance_infos":[
        {"currency":"CNY","total_balance":"1","granted_balance":"0","topped_up_balance":"1"},
        {"currency":"CNY","total_balance":"2","granted_balance":"0","topped_up_balance":"2"}]}
        """.utf8)
        do {
            _ = try DeepSeekBalance.decode(repeated)
            throw CheckFailure(description: "duplicate CNY accepted")
        } catch is BalanceError {}
    }

    func testRequestAndHTTPFailures() throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BalanceProtocol.self]
        let client = DeepSeekBalanceClient(configuration: configuration)
        defer { client.invalidate(); BalanceProtocol.respond = nil }
        for code in [200, 401, 403, 429, 500, 302] {
            BalanceProtocol.respond = { request in
                try expectEqual(request.url?.absoluteString, "https://api.deepseek.com/user/balance")
                try expectEqual(request.httpMethod, "GET")
                try expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-not-a-real-key")
                return (code, payload())
            }
            let result = try fetch(client)
            switch (code, result) {
            case (200, .success(let balance)): try expectEqual(balance.total, Decimal(string: "123.4567")!)
            case (_, .failure(let error)):
                guard case BalanceError.http(let status) = error else {
                    throw CheckFailure(description: "unexpected HTTP error: \(error)")
                }
                try expectEqual(status, code)
            default: throw CheckFailure(description: "HTTP failure returned success")
            }
        }
        BalanceProtocol.respond = { _ in throw URLError(.notConnectedToInternet) }
        switch try fetch(client) {
        case .failure(let error): try expectEqual(error.localizedDescription, BalanceError.network.localizedDescription)
        case .success: throw CheckFailure(description: "network error returned success")
        }
    }

    func testInvalidKeyAndStaleBalance() throws {
        for key in ["", "abc def", "abc\nsecret", "中文", String(repeating: "a", count: 513)] {
            do {
                try DeepSeekBalanceClient.validateKey(key)
                throw CheckFailure(description: "invalid key accepted")
            } catch is BalanceError {}
        }
        var reading: Reading<DeepSeekBalance> = .value(try DeepSeekBalance.decode(payload()))
        reading.fail(BalanceError.http(401).localizedDescription)
        try expectEqual(reading.value?.total, Decimal(string: "123.4567"))
        try expect(reading.notice?.contains("已过期") == true)
        try expect(reading.notice?.contains("认证失败") == true)
    }

    private func fetch(_ client: DeepSeekBalanceClient) throws -> Result<DeepSeekBalance, Error> {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<DeepSeekBalance, Error>?
        client.fetch(key: "test-not-a-real-key") { response in
            result = response
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + 5) == .success else {
            throw CheckFailure(description: "mock balance request timed out")
        }
        return try require(result)
    }
}
