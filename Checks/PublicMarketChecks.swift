import Foundation

enum PublicMarketChecks {
    private struct Offline: HTTPPerforming {
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            precondition(request.url?.host == "iss.moex.com")
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            throw URLError(.cannotFindHost)
        }
    }
    private actor Calls {
        var urls = [URL]()
        func get(_ url: URL) throws -> Data {
            precondition(url.scheme == "https" && url.user == nil && url.password == nil && url.query == nil)
            urls.append(url)
            if url.host == "tradealmanac.com" { throw URLError(.timedOut) }
            precondition(url.host == "www.tbank.ru")
            switch url.path {
            case "/invest/stocks/SBER": return PublicCardChecks.sampleStock()
            case "/invest/bonds/SU26238RMFS4": return PublicCardChecks.sampleBond()
            default: preconditionFailure("Unexpected URL")
            }
        }
    }
    static func run() async throws {
        let calls = Calls()
        let client = PublicMarket(fetch: { try await calls.get($0) }, clock: { DateStamp.parse("2025-02-02")! })
        var offline = MoexISSClient(http: Offline())
        offline.fallback = client
        let bondHits = try await offline.searchBonds(query: "ОФЗ 26238")
        let byISIN = try await offline.searchBonds(query: "RU000A1038V6")
        precondition(bondHits == byISIN && bondHits.first?.secid == "SU26238RMFS4")
        let another = try await offline.searchBonds(query: "26240")
        precondition(another.first?.secid == "SU26240RMFS0")
        let before = await calls.urls
        precondition(before.isEmpty)
        let (b, _) = try await offline.bondSnapshot(secid: "SU26238RMFS4", board: "TQOB", tradeDate: nil)
        precondition(b.pricePercent == 49.81 && b.priceSource?.contains("Т-Инвестиции") == true && !b.educational)
        let hits = try await offline.searchShares(query: "sber")
        precondition(hits.first?.secid == "SBER")
        let (s, points) = try await offline.shareSnapshot(secid: "SBER", board: "TQBR", tradeDate: nil)
        precondition(s.price == 250 && s.tradeTime == nil && points.last?.close == 250)
        let requests = await calls.urls
        precondition(requests.filter { $0.host == "www.tbank.ru" }.count == 2)
        precondition(requests.allSatisfy { $0.host == "www.tbank.ru" || $0.host == "tradealmanac.com" })
        do {
            _ = try await offline.shareSnapshot(secid: "SBER", board: "TQOB", tradeDate: nil)
            preconditionFailure("Board mismatch")
        } catch NetworkFailure.decoding { }
        do {
            _ = try await offline.shareSnapshot(secid: "SBER", tradeDate: "2025-01-15")
            preconditionFailure("No current quote for a historical request")
        } catch NetworkFailure.transport { }
        let directory = Data(#"<a href="/q/bonds/SU26238RMFS4/" title="ОФЗ (RU000A1038V6)">ОФЗ 26238</a>"#.utf8)
        precondition(PublicMarket.directory(directory, market: .bonds).first?.isin == "RU000A1038V6")
        for code in ["../../SBER", "SBER?a=1", "XAI-PRIVATE", "SK-INVALID", "SBER%2F", "SBER#fragment"] {
            do {
                _ = try await client.snapshot(code: code, market: .moex, board: nil, asOf: nil)
                preconditionFailure("Unexpectedly accepted \(code)")
            } catch NetworkFailure.decoding { }
        }
        let cancelled = PublicMarket(fetch: { _ in throw CancellationError() })
        do {
            _ = try await cancelled.snapshot(code: "SBER", market: .moex, board: nil, asOf: nil)
            preconditionFailure("Cancelled request fell through")
        } catch is CancellationError { }
        precondition(!PublicMarket.canRecover(NetworkFailure.http(429, "limit")))
        precondition(!PublicMarket.canRecover(NetworkFailure.decoding("mismatch")))
        precondition(!PublicMarket.canRecover(URLError(.cancelled)))
        for item in ["index.json?token=bad", "index.json?api_key=bad", "index.json?q=comment",
                     "securities.json?q=abc%0D%0A", "other.json", "securities.json?q=sk-test-key",
                     "securities.json?q=one&q=two", "x/../index.json", "x%2Findex.json"] {
            let source = URLRequest(url: URL(string: "https://iss.moex.com/iss/" + item)!)
            precondition((try? MoexHTTPClient.validate(source)) == nil)
        }
        var issued = URLRequest(url: URL(string: "https://iss.moex.com/iss/index.json")!)
        issued.setValue("unwanted", forHTTPHeaderField: "Authorization")
        precondition((try? MoexHTTPClient.validate(issued)) == nil)
    }
}
