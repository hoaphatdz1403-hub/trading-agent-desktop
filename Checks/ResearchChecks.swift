import Foundation

enum ResearchChecks {
    private struct Fixture: HTTPPerforming {
        let reply: @Sendable (URL) throws -> String

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            precondition(request.httpMethod == "GET" && url.scheme == "https")
            precondition(request.httpBody == nil && request.value(forHTTPHeaderField: "Authorization") == nil)
            precondition(!url.absoluteString.contains("private-input"))
            let data = Data(try reply(url).utf8)
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    static func run() async throws {
        var request = AnalysisRequest(ticker: "private-input", market: .bonds, tradeDate: "2025-05-09",
                                      analysts: [.news], debateRounds: 1, riskRounds: 1, webSearch: false,
                                      mode: .live, selectedSecid: "SU26238RMFS4")
        let bond = BondFacts(secid: "SU26238RMFS4", shortName: "ОФЗ 26238", educational: false)
        let offline = ResearchSourceClient(http: Fixture { _ in preconditionFailure("Unrequested network access") })
        let disabled = try await offline.fetch(request: request, bond: bond, stock: nil)
        precondition(disabled.isEmpty)
        request.webSearch = true
        request.analysts = [.market]
        _ = try await offline.fetch(request: request, bond: bond, stock: nil)
        request.analysts = [.news, .social]
        request.mode = .demo
        _ = try await offline.fetch(request: request, bond: bond, stock: nil)
        request.mode = .live
        let client = ResearchSourceClient(http: Fixture { url in
            switch url.host {
            case "www.reddit.com":
                precondition(url.path == "/search.json" && url.absoluteString.contains("SU26238RMFS4"))
                return """
                {"data":{"children":[
                  {"kind":"t3","data":{"title":"Доходность ОФЗ 26238","selftext":"Что значит НКД?","created_utc":1746792000,"permalink":"/r/bonds/comments/a3f4/offers/"}},
                  {"kind":"t3","data":{"title":"ОФЗ 26238","created_utc":1746964800,"permalink":"/r/bonds/comments/b4f4/new/"}},
                  {"kind":"t3","data":{"title":"ОФЗ 26238","created_utc":1746792000,"permalink":"//example.com/promo"}},
                  {"kind":"t3","data":{"title":"Другие ОФЗ 26240","created_utc":1746792000,"permalink":"/r/bonds/comments/b4f4/other/"}}
                ]}}
                """
            case "news.google.com":
                let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
                precondition(query?.contains("26238") == true && query?.contains("before:2025-05-10") == true)
                return """
                <rss><channel>
                <item><title>Аукцион ОФЗ 26238 - Газета</title><source>Газета</source><link>https://news.google.com/rss/articles/Article1?oc=5</link><pubDate>Fri, 09 May 2025 07:00:00 GMT</pubDate></item>
                <item><title>Аукцион ОФЗ 26238 - Газета</title><source>Газета</source><link>https://news.google.com/rss/articles/Copy</link><pubDate>Fri, 09 May 2025 06:00:00 GMT</pubDate></item>
                <item><title>Аукцион ОФЗ 26240</title><source>Газета</source><link>https://news.google.com/rss/articles/Other</link><pubDate>Fri, 09 May 2025 07:00:00 GMT</pubDate></item>
                <item><title>Будущая ОФЗ 26238</title><source>Газета</source><link>https://news.google.com/rss/articles/Future</link><pubDate>Fri, 09 May 2025 21:01:00 GMT</pubDate></item>
                <item><title>ОФЗ 26238</title><source>Газета</source><link>https://news.google.com@elsewhere.invalid/</link><pubDate>Fri, 09 May 2025 08:00:00 GMT</pubDate></item>
                </channel></rss>
                """
            case "smart-lab.ru":
                precondition(url.path.contains("ОФЗ 26238"))
                return """
                <rss><channel>
                <item><title>Риск ОФЗ 26238</title><description><![CDATA[<b>Купон</b> и ставка.]]></description>
                <link>/blog/256.php</link><pubDate>Fri, 09 May 2025 22:00:00 +0300</pubDate></item>
                <item><title>ОФЗ 26238</title><link>javascript:alert(1)</link><pubDate>Fri, 09 May 2025 21:30:00 +0300</pubDate></item>
                <item><title>Облигации 262380</title><link>/blog/100.php</link><pubDate>Fri, 09 May 2025 21:30:00 +0300</pubDate></item>
                </channel></rss>
                """
            default: preconditionFailure("Unexpected research host")
            }
        })
        let result = try await client.fetch(request: request, bond: bond, stock: nil)
        precondition(result.count == 3 && result[0].title == "Аукцион ОФЗ 26238")
        precondition(result[0].analyst == .news && result[0].publisher == "Газета")
        precondition(result[0].url.contains("Article1") && result[1].url == "https://smart-lab.ru/blog/256.php")
        precondition(result[1].analyst == .social && result[1].excerpt == "Купон и ставка.")
        precondition(result[2].publisher == "Reddit" && result[2].url == "https://www.reddit.com/r/bonds/comments/a3f4/offers/")
        precondition(result.allSatisfy { $0.date == "2025-05-09" })

        let market = ResearchSourceClient(http: Fixture { url in
            if url.host == "news.google.com" { throw URLError(.timedOut) }
            precondition(url.host == "api.stocktwits.com" && url.path.hasSuffix("AAPL.json"))
            return """
            {"symbol":{"symbol":"AAPL"},"messages":[
            {"body":"$AAPL earnings ahead","created_at":"2025-05-10T01:30:00Z","id":7,"user":{"username":"reader"},"symbols":[{"symbol":"AAPL"}],"entities":{"sentiment":{"basic":"Bullish"}}},
            {"body":"$AAPL future","created_at":"2025-05-10T05:30:00Z","id":8,"user":{"username":"reader"},"symbols":[{"symbol":"AAPL"}]},
            {"body":"$AAPLX heading higher","created_at":"2025-05-09T01:30:00Z","id":9,"user":{"username":"reader"},"symbols":[{"symbol":"AAPL"}]},
            {"body":"$AAPL invalid link","created_at":"2025-05-09T05:30:00Z","id":10,"user":{"username":"../bad"},"symbols":[{"symbol":"AAPL"}]}
            ]}
            """
        })
        let stock = StockFacts(symbol: "AAPL", name: "Apple Inc.", educational: false)
        request.market = .us
        request.selectedSecid = stock.symbol
        request.webSearch = false
        let selection = try await market.collect(request: request, bond: nil, stock: stock)
        let posts = selection.items
        precondition(selection.notes.count == 1 && selection.notes[0].contains("Google News RSS"))
        precondition(posts.count == 1 && posts[0].analyst == .social && posts[0].date == "2025-05-09")
        precondition(posts[0].title.contains("роста") && posts[0].url == "https://stocktwits.com/reader/message/7")

        request.market = .moex
        request.selectedSecid = "SBER"
        request.analysts = [.social]
        let shares = ResearchSourceClient(http: Fixture { url in
            precondition(url.host == "smart-lab.ru" && url.path.contains("Сбербанк"))
            return """
            <rss><channel>
            <item><title>Дивиденды Сбербанка</title><link>/blog/1.php</link><pubDate>Fri, 09 May 2025 09:00:00 +0300</pubDate></item>
            <item><title>Дивиденды SBERP</title><link>/blog/2.php</link><pubDate>Fri, 09 May 2025 10:00:00 +0300</pubDate></item>
            <item><title>Сбербанк и школьный конкурс</title><link>/blog/3.php</link><pubDate>Fri, 09 May 2025 11:00:00 +0300</pubDate></item>
            </channel></rss>
            """
        })
        let sber = StockFacts(symbol: "SBER", name: "Сбербанк", educational: false)
        let filtered = try await shares.fetch(request: request, bond: nil, stock: sber)
        precondition(filtered.count == 1 && filtered[0].title == "Дивиденды Сбербанка")
        try checkX()
    }

    private static func checkX() throws {
        let rows = """
        POSTS:
        - 2025-05-09 | @test | Bullish | Пересказ сообщения | https://x.com/test/status/300
        - 2025-05-09 | @test | Bullish | Дубликат | https://twitter.com/test/status/300
        - 2025-05-10 | @test | Bullish | Позже даты | https://x.com/test/status/301
        - 2025-05-01 | @test | Bearish | До начала | https://x.com/test/status/302
        - 2025-05-09 | @test | Neutral | Подложная ссылка | https://x.com/test/status/303
        - 2025-05-09 | @test | Neutral | Без цитаты | https://x.com/test/status/304
        - 2025-05-09 | @test | Neutral | Опасная ссылка | https://x.com@example.com/test/status/305
        - 2025-05-09 | @test | Neutral | См. https://example.org | https://x.com/test/status/306
        NOTES: произвольный текст модели вне публикаций
        """
        func parse(status: String = "completed", read: Int = 7, called: Int = 1) throws -> XSearchClient.Result {
            let response: [String: Any] = [
                "status": status,
                "citations": ["https://x.com/i/status/301", "https://x.com/i/status/302", "https://other.test/status/303",
                              "https://x.com/i/status/305", "https://x.com/i/status/306"],
                "output": [["type": "message", "content": [["type": "output_text", "text": rows,
                                                            "annotations": [["url":"https://x.com/i/status/300"]]]]]],
                "usage": ["cost_in_usd_ticks": "160600000",
                          "server_side_tool_usage_details": ["x_search_calls": called, "x_posts_fetched": read]]
            ]
            return try XSearchClient.parse(JSONSerialization.data(withJSONObject: response), from: "2025-05-02", through: "2025-05-09")
        }
        let result = try parse()
        precondition(result.items.count == 1 && result.items[0].url == "https://x.com/i/status/300")
        precondition(result.items[0].excerpt == "Пересказ сообщения" && result.cost == 0.01606)
        for rejected in try [parse(status: "incomplete"), parse(read: 0), parse(called: 0)] {
            precondition(rejected.items.isEmpty && rejected.cost == result.cost)
        }
    }
}
