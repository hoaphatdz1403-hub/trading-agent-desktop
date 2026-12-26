import XCTest
@testable import TradingAgent

final class AdapterTests: XCTestCase {
    func testRemoteRunRequestShape() throws {
        let adapter = RemoteServerAdapter(http: URLSessionHTTPClient(), config: RemoteServerConfig(baseURL: URL(string: "https://example.invalid")!, archiveMode: false))
        let request = AnalysisRequest(ticker: "26238", market: .bonds, tradeDate: "2026-12-21", analysts: [.fundamentals, .market], debateRounds: 2, riskRounds: 1, webSearch: false, mode: .live, selectedSecid: "SU26238RMFS4")
        let body = try RemoteServerAdapter.encodeRun(request)
        let urlRequest = try adapter.makeRequest(route: .startRun, body: body)
        XCTAssertEqual(urlRequest.httpMethod, "POST")
        XCTAssertEqual(urlRequest.url?.path, "/api/runs")
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(json?["ticker"] as? String, "26238")
        XCTAssertEqual(json?["market"] as? String, "bonds")
        XCTAssertEqual(json?["trade_date"] as? String, "2026-12-21")
        XCTAssertEqual(json?["debate_rounds"] as? Int, 2)
        XCTAssertEqual(json?["risk_rounds"] as? Int, 1)
        XCTAssertEqual(json?["web_search"] as? Bool, false)
    }

    func testArchiveModeBlocksWritesAndReadsHeaders() throws {
        let adapter = RemoteServerAdapter(http: URLSessionHTTPClient(), config: RemoteServerConfig(baseURL: URL(string: "https://example.invalid")!, archiveMode: true))
        XCTAssertThrowsError(try adapter.makeRequest(route: .revise("abc"), body: Data()))
        let read = try adapter.makeRequest(route: .runs)
        XCTAssertEqual(read.httpMethod, "GET")
        XCTAssertEqual(read.url?.path, "/api/runs")

        let response = HTTPURLResponse(url: URL(string: "https://example.invalid/api/runs")!, statusCode: 200, httpVersion: nil, headerFields: [
            "X-Trading-Mode": "archive",
            "X-Trading-Captured-At": "2026-12-21T12:00:00Z"
        ])!
        let meta = RemoteServerAdapter.meta(from: response)
        XCTAssertEqual(meta.mode, "archive")
        XCTAssertEqual(meta.capturedAt, "2026-12-21T12:00:00Z")
        XCTAssertTrue(meta.readOnly)
    }

    func testQuestionRoute() throws {
        let adapter = RemoteServerAdapter(http: URLSessionHTTPClient(), config: RemoteServerConfig(baseURL: URL(string: "https://example.invalid")!, archiveMode: false))
        let body = try RemoteServerAdapter.encodeQuestion(text: "Как изменится цена?", mode: .roles, roles: [.fundamentals, .market])
        let request = try adapter.makeRequest(route: .question("run-1"), body: body)
        XCTAssertEqual(request.url?.path, "/api/runs/run-1/questions")
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(json?["mode"] as? String, "roles")
        XCTAssertEqual(json?["roles"] as? [String], ["fundamentals", "market"])
    }

    func testGrokRequestDoesNotPutKeyInBody() throws {
        let client = GrokClient()
        let request = try client.makeRequest(model: "grok-4.7", prompt: "тест", apiKey: "secret-key")
        XCTAssertEqual(request.url?.absoluteString, "https://api.grok.com/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret-key")
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertFalse(body.contains("secret-key"))
        XCTAssertTrue(body.contains("grok-4.7"))
    }

    func testGrokParserReadsOutputText() throws {
        let payload = """
        {"model":"grok-4.7","output":[{"content":[{"type":"output_text","text":"Готово"}]}],"usage":{"input_tokens":11,"output_tokens":3}}
        """.data(using: .utf8)!
        let reply = try GrokClient.parse(data: payload, fallbackModel: "grok-4.7")
        XCTAssertEqual(reply.text, "Готово")
        XCTAssertEqual(reply.usage.inputTokens, 11)
    }

    func testKnownRoutes() throws {
        let adapter = RemoteServerAdapter(http: URLSessionHTTPClient(), config: RemoteServerConfig(baseURL: URL(string: "https://example.invalid")!, archiveMode: false))
        let routes: [(RemoteRoute, String)] = [
            (.config, "/api/config"),
            (.sources, "/api/sources"),
            (.bondSearch("26238"), "/api/bonds/search"),
            (.runs, "/api/runs"),
            (.run("id"), "/api/runs/id"),
            (.chart("id"), "/api/runs/id/chart"),
            (.revise("id"), "/api/runs/id/revise")
        ]
        for (route, path) in routes {
            let request = try adapter.makeRequest(route: route, body: route.isWrite ? Data("{}".utf8) : nil)
            XCTAssertEqual(request.url?.path, path)
        }
        let search = try adapter.makeRequest(route: .bondSearch("26238"))
        XCTAssertEqual(search.url?.query, "q=26238")
    }
}
