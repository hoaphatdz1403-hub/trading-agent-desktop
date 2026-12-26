import Foundation

enum MarketChecks {
    private struct Fixture: HTTPPerforming {
        let respond: @Sendable (URL) throws -> String

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            precondition(url.scheme == "https" && request.value(forHTTPHeaderField: "Authorization") == nil)
            let json = try respond(url)
            return (Data(json.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    static func run() async throws {
        try await checkMoexTransport()
        try await PublicMarketChecks.run()
        try PublicCardChecks.run()
        try AlmanacChecks.run()
        try await checkYahoo()
        try await checkSearchAndHistory()
        try await checkBonds()
        try await checkBondQuotes()
        try await checkIncompleteSnapshots()
        let dns = NetworkFailure.classify(URLError(.cannotFindHost))
        precondition(dns.localizedDescription.contains("DNS"))
        let untrusted = NetworkFailure.classify(URLError(.serverCertificateUntrusted))
        guard case .tls = untrusted else { preconditionFailure("Untrusted TLS must fail") }
        let invalid = await MoexISSClient(http: Fixture { _ in "{}" }).probe()
        precondition(!invalid.connected)
    }

    private static func checkMoexTransport() async throws {
        let url = URL(string: "https://iss.moex.com/iss/index.json")!
        func reply(_ code: Int) -> (Data, URLResponse) {
            (Data(), HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!)
        }
        for code in [200, 301, 401, 404, 429, 502, 503, 504, 526] {
            var attempts = 0
            let result = try await MoexHTTPClient.automatic(system: { reply(code) }, direct: {
                attempts += 1
                return reply(200)
            })
            precondition(attempts == (code >= 500 ? 1 : 0))
            precondition((result.1 as? HTTPURLResponse)?.statusCode == (code >= 500 ? 200 : code))
        }
        for reason in [URLError.Code.cannotFindHost, .timedOut, .serverCertificateUntrusted, .secureConnectionFailed] {
            let result = try await MoexHTTPClient.automatic(system: { throw URLError(reason) }, direct: { reply(200) })
            precondition((result.1 as? HTTPURLResponse)?.statusCode == 200)
        }
        do {
            _ = try await MoexHTTPClient.automatic(system: { throw URLError(.cancelled) },
                                                   direct: { preconditionFailure("Never retry cancellation") })
            preconditionFailure("Cancellation must propagate")
        } catch let error as URLError where error.code == .cancelled { }
        do {
            _ = try await MoexHTTPClient.automatic(system: { reply(502) }, direct: { throw NetworkFailure.tls("TLS") })
            preconditionFailure("Unverified certificates must fail")
        } catch NetworkFailure.tls { }
        // Reproduce two interrupted TLS handshakes and a successful third
        // connection. None of the partial response bodies may be combined.
        var count = 0
        let recovered = try await MoexHTTPClient.retryDirect(pause: { _ in }) { i, remaining in
            precondition(i == count && (1...25).contains(remaining))
            count += 1
            return .init(url: url, bytes: Data((i < 2 ? "truncated000" : "{}200").utf8), status: i < 2 ? 35 : 0)
        }
        precondition(count == 3 && recovered.0 == Data("{}".utf8))
        for (status, limit): (Int32, Int) in [(60, 1), (77, 1), (6, 1), (63, 1), (35, 6), (28, 6)] {
            count = 0
            do {
                _ = try await MoexHTTPClient.retryDirect(pause: { _ in }) { _, _ in
                    count += 1
                    return .init(url: url, bytes: Data("000".utf8), status: status)
                }
                preconditionFailure("curl failure must propagate")
            } catch is NetworkFailure { precondition(count == limit) }
        }
        for (code, limit) in [(429, 1), (302, 1), (502, 3), (504, 3)] {
            count = 0
            let result = try await MoexHTTPClient.retryDirect(pause: { _ in }) { _, _ in
                count += 1
                return .init(url: url, bytes: Data(String(code).utf8), status: 0)
            }
            precondition(count == limit && (result.1 as? HTTPURLResponse)?.statusCode == code)
        }
        count = 0
        do {
            _ = try await MoexHTTPClient.retryDirect(pause: { _ in throw CancellationError() }) { _, _ in
                count += 1
                return .init(url: url, bytes: Data("000".utf8), status: 35)
            }
            preconditionFailure("Cancellation during backoff must propagate")
        } catch is CancellationError { precondition(count == 1) }
        precondition((try? MoexHTTPClient.checkedRoot(nil)) == nil)
        precondition((try? MoexHTTPClient.checkedRoot(URL(fileURLWithPath: "/dev/null"))) == nil)
        for path in ["../index.json", "%2e%2e/index.json", "x%2F../index.json"] {
            let invalid = URLRequest(url: URL(string: "https://iss.moex.com/iss/" + path)!)
            precondition((try? MoexHTTPClient.validate(invalid)) == nil)
        }
    }

    private static func checkYahoo() async throws {
        let yahoo = YahooFinanceClient(http: Fixture { url in
            precondition(url.path.hasSuffix("/AAPL"))
            // Two quotes per US trading day, no timestamp for the latest metadata price.
            return """
            {"chart":{"result":[{"meta":{"symbol":"AAPL","longName":"Apple","exchangeTimezoneName":"America/New_York","regularMarketPrice":999},
            "timestamp":[1609344000,1609423200,1609461000],
            "indicators":{"quote":[{"close":[100,101,102]}]}}],"error":null}}
            """
        })
        let hits = try await yahoo.searchShares(query: " aapl ")
        precondition(hits.first?.name == "Apple")
        let (stock, days) = try await yahoo.chart(symbol: "AAPL", tradeDate: nil)
        precondition(days.count == 2 && stock.priceDate == "2020-12-31")
        precondition(stock.price == 102 && stock.previousClose == 100)
        let historical = YahooFinanceClient(http: Fixture { url in
            precondition(url.query?.contains("period2=1609459200") == true)
            precondition(url.query?.contains("range=") == false)
            return """
            {"chart":{"result":[{"meta":{"symbol":"AAPL","regularMarketPrice":900,"regularMarketTime":1609513200},
            "timestamp":[1609423200,1609513200],"indicators":{"quote":[{"close":[101,901]}]}}]}}
            """
        })
        let (past, points) = try await historical.chart(symbol: "AAPL", tradeDate: "2020-12-31")
        precondition(past.price == 101 && past.priceDate == "2020-12-31" && points.count == 1)
    }

    private static func checkSearchAndHistory() async throws {
        let moex = MoexISSClient(http: Fixture { url in
            if url.path == "/iss/securities.json" {
                return """
                {"securities":{"columns":["secid","group","primary_boardid","is_traded","isin","emitent_title"],
                "data":[["FIXSBER","stock_index","INPF",1,null,null],["SU26238RMFS4","stock_bonds","TQOB",1,"RU000A1038V6","Минфин"],
                ["SBERP","stock_shares","TQBR",1,null,null],["SBER","stock_shares","TQBR",1,"RU0009029540","Сбербанк"]]}}
                """
            }
            if url.path == "/iss/securities/SBER.json" {
                return """
                {"description":{"columns":["name","value"],"data":[["ISIN","RU0009029540"]]},
                "boards":{"columns":["market","engine","boardid","is_primary"],
                "data":[["shares","stock","SMAL",0],["shares","stock","TQBR",1]]}}
                """
            }
            precondition(url.path.contains("/shares/boards/TQBR/securities/SBER.json"))
            precondition(url.query?.contains("till=2022-01-07") == true)
            let second = url.query?.contains("start=2") == true
            let rows = second ? #"["2022-01-07",null,120],["2022-01-08",900,null]"# :
                                #"["2022-01-05",100,null],["2022-01-06",111,110]"#
            return """
            {"history":{"columns":["TRADEDATE","CLOSE","LEGALCLOSEPRICE"],"data":[\(rows)]},
            "history.cursor":{"columns":["INDEX","TOTAL","PAGESIZE"],"data":[[\(second ? 2 : 0),4,2]]}}
            """
        })
        let shares = try await moex.searchShares(query: "sber")
        let bonds = try await moex.searchBonds(query: "ОФЗ 26238")
        precondition(shares.map(\.secid) == ["SBER"] && bonds.map(\.secid) == ["SU26238RMFS4"])
        let byISIN = try await moex.searchBonds(query: "ru000a1038v6")
        precondition(byISIN == bonds && bonds[0].board == "TQOB" && bonds[0].issuer == "Минфин")
        precondition(shares[0].isin == "RU0009029540" && shares[0].board == "TQBR")
        let (stock, points) = try await moex.shareSnapshot(secid: "SBER", tradeDate: "2022-01-07")
        precondition(stock.price == 120 && stock.previousClose == 110 && points.count == 3)
        precondition(stock.priceDate == "2022-01-07")
        precondition(stock.isin == "RU0009029540" && stock.board == "TQBR" && stock.tradeTime == nil)
        precondition(stock.priceSource?.contains("history.LEGALCLOSEPRICE") == true)

        let today = DateStamp.todayUTC()
        let yesterday = DateStamp.addDays(today, -1)!
        let intraday = MoexISSClient(http: Fixture { url in
            precondition(url.path.contains("/shares/boards/TQBR/securities/SBER.json"))
            if url.path.contains("/history/") {
                return """
                {"history":{"columns":["TRADEDATE","CLOSE"],"data":[["\(yesterday)",120]]}}
                """
            }
            return """
            {"securities":{"columns":["SECID","BOARDID","ISIN","CURRENCYID","PREVDATE","PREVLEGALCLOSEPRICE","PREVPRICE"],
            "data":[["SBER","TQBR","RU0009029540","SUR","\(yesterday)",270.02,270.04]]},
            "marketdata":{"columns":["LAST","SECID","BOARDID","TIME","UPDATETIME","SYSTIME"],
            "data":[[267.52,"SBER","TQBR","18:59:28","18:59:51","\(today) 19:14:51"]]},
            "dataversion":{"columns":["trade_date","trade_session_date"],"data":[["\(today)","\(DateStamp.addDays(today, 1)!)"]]}}
            """
        })
        let (current, series) = try await intraday.shareSnapshot(secid: "SBER", board: "TQBR", tradeDate: nil)
        precondition(current.price == 267.52 && current.priceDate == today && current.previousClose == 270.02)
        precondition(current.currency == "RUB" && current.board == "TQBR" && current.isin == "RU0009029540")
        precondition(current.tradeTime == "18:59:28" && current.priceSource?.contains("marketdata.LAST") == true)
        precondition(series.last?.close == current.price)

        // A fresh system timestamp does not make a stale or undated trade current.
        for (count, date) in [(0, today), (1, ""), (1, DateStamp.addDays(yesterday, -1)!)] {
            let stale = MoexISSClient(http: Fixture { url in
                if url.path.contains("/history/") {
                    return """
                    {"history":{"columns":["TRADEDATE","CLOSE","LEGALCLOSEPRICE"],"data":[["\(yesterday)",270.04,270.02]]}}
                    """
                }
                return """
                {"marketdata":{"columns":["LAST","NUMTRADES","TIME","SYSTIME","TRADEDATE"],
                "data":[[999,\(count),"10:00:00","\(today) 12:00:00","\(date)"]]}}
                """
            })
            let (snapshot, history) = try await stale.shareSnapshot(secid: "SBER", board: "TQBR", tradeDate: nil)
            precondition(snapshot.price == 270.02 && snapshot.priceDate == yesterday && snapshot.tradeTime == nil)
            precondition(snapshot.priceSource?.contains("history.LEGALCLOSEPRICE") == true && history.count == 1)
        }

        let repeated = MoexISSClient(http: Fixture { _ in
            """
            {"history":{"columns":["TRADEDATE","CLOSE"],"data":[["2022-01-01",120]]},
            "history.cursor":{"columns":["INDEX","TOTAL"],"data":[[0,2]]}}
            """
        })
        do {
            _ = try await repeated.shareSnapshot(secid: "SBER", board: "TQBR", tradeDate: "2022-01-07")
            preconditionFailure("Repeated ISS page must not yield a stale price")
        } catch NetworkFailure.decoding { }
    }

    private static func checkBonds() async throws {
        let today = DateStamp.todayUTC()
        let yesterday = DateStamp.addDays(today, -1)!
        for hasTrade in [false, true] {
            let moex = MoexISSClient(http: Fixture { url in
                if url.path.hasPrefix("/iss/securities/") {
                    return """
                    {"description":{"columns":["name","value"],"data":[["FACEVALUE","777"],["COUPONPERCENT","15"],["OFFERDATE","2040-01-01"],
                    ["HASTECHNICALDEFAULT","\(hasTrade ? "0" : "1")"],["HASDEFAULT",\(hasTrade ? "1" : "0")]]}}
                    """
                }
                precondition(url.path.contains("/bonds/boards/TQCB/securities/RU123.json"))
                if url.path.contains("/history/") {
                    return """
                    {"history":{"columns":["TRADEDATE","CLOSE","YIELDCLOSE","ACCINT","FACEVALUE","COUPONPERCENT","COUPONVALUE","OFFERDATE"],
                    "data":[["\(yesterday)",98,11,9,1000,7,35,"2030-02-01"],["\(today)",null,22,null,null,null,null,null]]}}
                    """
                }
                return """
                {"securities":{"columns":["PREVPRICE","COUPONPERIOD","ACCRUEDINT"],"data":[[91,91,10]]},
                "marketdata":{"columns":["LAST","SYSTIME","TIME"],"data":[[\(hasTrade ? "99" : "null"),"\(today) 12:00:00","11:45:00"]]},
                "dataversion":{"columns":["trade_session_date"],"data":[["\(today)"]]},
                "marketdata_yields":{"columns":["EFFECTIVEYIELD","DURATION","GSPREADBP","ZSPREADBP","YIELDDATETYPE","PRICE","TRADEMOMENT"],
                "data":[[12,730,123,92,"OFFERDATE",\(hasTrade ? "99" : "null"),"\(today) 11:45:00"]]}}
                """
            })
            let (historical, _) = try await moex.bondSnapshot(secid: "RU123", board: "TQCB", tradeDate: yesterday)
            precondition(historical.technicalDefault == nil && historical.defaulted == nil)
            precondition(historical.faceValue == 1000 && historical.couponPercent == 7 && historical.offerDate == "2030-02-01")
            precondition(historical.couponValue == 35 && historical.tradeTime == nil)
            precondition(historical.accruedInterest == 9 && historical.yieldPercent == 11)
            let (current, chart) = try await moex.bondSnapshot(secid: "RU123", board: "TQCB", tradeDate: nil)
            precondition(current.technicalDefault == !hasTrade && current.defaulted == hasTrade)
            precondition(chart.last?.date == current.priceDate && chart.last?.close == current.pricePercent)
            if hasTrade {
                precondition(current.pricePercent == 99 && current.accruedInterest == 10 && current.priceDate == today)
                precondition(current.gSpread == 123 && current.zSpread == 92 && current.yieldPercent == 12)
                precondition(current.modifiedDuration == 2.0 / 1.03)
                precondition(current.tradeTime == "11:45:00" && current.yieldEvent?.contains("к оферте") == true)
            } else {
                precondition(current.pricePercent == 98 && current.priceDate == yesterday && current.yieldPercent == 11)
            }
        }
    }

    private static func checkIncompleteSnapshots() async throws {
        let today = DateStamp.todayUTC()
        let yesterday = DateStamp.addDays(today, -1)!
        let bond = """
        {"securities":{"columns":["SECID","BOARDID","ISIN","FACEVALUE"],"data":[["RU123","TQCB","RU000123",1000]]},
         "marketdata_yields":{"columns":["SECID","BOARDID","PRICE","TRADEMOMENT","EFFECTIVEYIELD"],
                              "data":[["RU123","TQCB",94.2,"\(yesterday) 18:45:00",12.2]]}}
        """
        let share = """
        {"marketdata":{"columns":["SECID","BOARDID","LAST","TRADEDATE","NUMTRADES"],
                       "data":[["SBER","TQBR",253.1,"\(today)",8]]}}
        """
        for day in [yesterday, today, DateStamp.addDays(today,-9)!] {
            let missingCurrent = MoexISSClient(http: Fixture { url in
                if url.path.contains("/history/") {
                    return """
                    {"history":{"columns":["SECID","BOARDID","TRADEDATE","LEGALCLOSEPRICE"],
                    "data":[["SBER","TQBR","\(day)",219.37]]}}
                    """
                }
                throw NetworkFailure.transport("TLS 35")
            })
            do {
                let (stock, series) = try await missingCurrent.shareSnapshot(secid:"SBER", board:"TQBR", tradeDate:nil)
                precondition(day == yesterday && stock.price == 219.37 && stock.priceDate == yesterday)
                precondition(series.count == 1 && stock.dataDelayNote?.contains("Текущая котировка недоступна") == true)
            } catch NetworkFailure.transport { precondition(day != yesterday) }
        }
        let degraded = MoexISSClient(http: Fixture { url in
            if url.path.hasPrefix("/iss/securities/") { throw NetworkFailure.transport("TLS 35") }
            if url.path.contains("/history/") {
                if url.query?.contains("start=1") == true { throw NetworkFailure.http(502, "Gateway") }
                return """
                {"history":{"columns":["TRADEDATE","CLOSE"],"data":[["\(yesterday)",99]]},
                 "history.cursor":{"columns":["INDEX","TOTAL"],"data":[[0,2]]}}
                """
            }
            return url.path.contains("/bonds/") ? bond : share
        })
        let (issue, bondPoints) = try await degraded.bondSnapshot(secid: "RU123", board: "TQCB", tradeDate: nil)
        precondition(issue.pricePercent == 94.2 && issue.priceDate == yesterday && issue.tradeTime == "18:45:00")
        precondition(issue.yieldPercent == 12.2 && issue.technicalDefault == nil && issue.defaulted == nil)
        precondition(issue.priceSource?.contains("marketdata_yields.PRICE") == true && bondPoints.isEmpty)
        precondition(issue.dataDelayNote?.contains("Паспорт") == true && issue.dataDelayNote?.contains("История") == true)
        let (stock, stockPoints) = try await degraded.shareSnapshot(secid: "SBER", board: "TQBR", tradeDate: today)
        precondition(stock.price == 253.1 && stock.priceDate == today && stock.currency == nil && stock.previousClose == nil)
        precondition(stockPoints.isEmpty && stock.dataDelayNote?.contains("История") == true)
        do {
            _ = try await degraded.bondSnapshot(secid: "RU123", tradeDate: nil)
            preconditionFailure("A missing board must not be guessed")
        } catch NetworkFailure.transport { }
        do {
            _ = try await degraded.shareSnapshot(secid: "SBER", board: "TQBR", tradeDate: yesterday)
            preconditionFailure("Never replace historical data with a current quote")
        } catch NetworkFailure.http(502, _) { }
        for invalid in [share.replacingOccurrences(of: today, with: yesterday),
                        share.replacingOccurrences(of: "SBER", with: "SBERP"),
                        share.replacingOccurrences(of: "TQBR", with: "SMAL"),
                        share.replacingOccurrences(of: "BOARDID", with: "missing"),
                        share.replacingOccurrences(of: "TRADEDATE", with: "SYSTIME"),
                        share.replacingOccurrences(of: ",8]", with: ",0]")] {
            let client = MoexISSClient(http: Fixture { url in
                if url.path.contains("/history/") { throw URLError(.timedOut) }
                return invalid
            })
            do {
                _ = try await client.shareSnapshot(secid: "SBER", board: "TQBR", tradeDate: nil)
                preconditionFailure("Unconfirmed quote accepted")
            } catch is NetworkFailure { }
        }
        let mismatch = MoexISSClient(http: Fixture { url in
            if url.path.hasPrefix("/iss/securities/") {
                return #"{"description":{"columns":["name","value"],"data":[["ISIN","OTHER"]]}}"#
            }
            if url.path.contains("/history/") { throw NetworkFailure.transport("TLS 35") }
            return bond
        })
        do {
            _ = try await mismatch.bondSnapshot(secid: "RU123", board: "TQCB", tradeDate: nil)
            preconditionFailure("ISIN mismatch must propagate")
        } catch NetworkFailure.decoding(let message) { precondition(message.contains("ISIN")) }
        for failure in [NetworkFailure.tls("Сертификат"), .cancelled, .http(404, ""), .decoding("История")] {
            let client = MoexISSClient(http: Fixture { url in
                precondition(url.path.contains("/history/"))
                throw failure
            })
            do {
                _ = try await client.shareSnapshot(secid: "SBER", board: "TQBR", tradeDate: nil)
                preconditionFailure("Invalid data, cancellation and security errors must propagate")
            } catch let error as NetworkFailure { precondition(error.errorDescription == failure.errorDescription) }
        }
    }

    // Reduced TQOB response. LAST and marketdata_yields update independently.
    private static func checkBondQuotes() async throws {
        let today = DateStamp.todayUTC()
        let yesterday = DateStamp.addDays(today, -1)!
        func makeClient(last: String, moment: String, board: String = "TQOB") -> MoexISSClient {
            MoexISSClient(http: Fixture { url in
                if url.path.hasPrefix("/iss/securities/") {
                    return """
                    {"description":{"columns":["name","value"],"data":[["SECID","SU26238RMFS4"],
                    ["COUPONFREQUENCY","2"],["COUPONDATE","2027-06-02"],["ISIN","RU000A1038V6"]]},
                    "boards":{"columns":["market","engine","boardid","is_primary"],"data":[["bonds","stock","TQOB",1]]}}
                    """
                }
                precondition(url.path.hasSuffix("/bonds/boards/TQOB/securities/SU26238RMFS4.json"))
                if url.path.contains("/history/") {
                    return """
                    {"history":{"columns":["TRADEDATE","CLOSE","LEGALCLOSEPRICE","YIELDCLOSE","ACCINT","DURATION"],
                    "data":[["\(yesterday)",49.263,49.176,17.03,3.11,2517]]}}
                    """
                }
                return """
                {"securities":{"columns":["SECID","BOARDID","ISIN","FACEVALUE","FACEUNIT","ACCRUEDINT","COUPONVALUE","COUPONPERCENT","MATDATE"],
                "data":[["SU26238RMFS4","TQOB","RU000A1038V6",1000,"SUR",3.89,35.4,7.1,"2041-05-15"]]},
                "marketdata":{"columns":["SECID","BOARDID","LAST","TIME","YIELD","DURATION","ZSPREAD"],
                "data":[["SU26238RMFS4","TQOB",\(last),"18:59:08",17.3,2492,0.7]]},
                "dataversion":{"columns":["trade_date"],"data":[["\(today)"]]},
                "marketdata_yields":{"columns":["SECID","BOARDID","TRADEMOMENT","PRICE","YIELDDATETYPE","YIELDDATE","EFFECTIVEYIELD","DURATION","GSPREADBP","ZSPREADBP"],
                "data":[["SU26238RMFS4","\(board)","\(moment)",48.495,"MATDATE","2041-05-15",17.295,2491,-35,-31]]}}
                """
            })
        }
        for last in ["48.494", "48.495"] {
            let client = makeClient(last: last, moment: "\(today) 19:00:54")
            let (bond, chart) = try await client.bondSnapshot(secid: "SU26238RMFS4", tradeDate: nil)
            precondition(bond.technicalDefault == nil && bond.defaulted == nil)
            precondition(bond.board == "TQOB" && bond.isin == "RU000A1038V6" && bond.currency == "RUB")
            precondition(bond.priceDate == today && bond.tradeTime == "18:59:08" && bond.pricePercent == Double(last))
            precondition(bond.yieldPercent == 17.3 && bond.durationDays == 2492 && bond.modifiedDuration != nil)
            precondition(bond.couponValue == 35.4 && bond.nextCoupon == "2027-06-02" && bond.accruedInterest == 3.89)
            precondition(bond.gSpread == nil && bond.zSpread == nil)
            let note = bond.dataDelayNote ?? ""
            precondition(["48.495", "17.295", "19:00:54", today, "2041-05-15", "-35", "-31"].allSatisfy { note.contains($0) })
            precondition(chart.first?.close == 49.263 && chart.first?.yield == 17.03 && chart.last?.yield == 17.3)
        }
        let fallback = makeClient(last: "null", moment: "\(today) 19:00:54")
        let (calculation, _) = try await fallback.bondSnapshot(secid: "SU26238RMFS4", tradeDate: nil)
        precondition(calculation.priceSource?.contains("marketdata_yields.PRICE") == true && calculation.tradeTime == "19:00:54")
        precondition(calculation.pricePercent == 48.495 && calculation.yieldPercent == 17.295 && calculation.durationDays == 2491)
        precondition(calculation.gSpread == -35 && calculation.zSpread == -31)
        let future = makeClient(last: "null", moment: "\(DateStamp.addDays(today, 1)!) 12:00:00")
        let (safe, _) = try await future.bondSnapshot(secid: "SU26238RMFS4", tradeDate: nil)
        precondition(safe.priceDate == yesterday && safe.pricePercent == 49.263 && safe.yieldPercent == 17.03)
        precondition(safe.tradeTime == nil && safe.gSpread == nil && safe.zSpread == nil)
        let other = makeClient(last: "48.495", moment: "\(today) 18:59:08", board: "EQWP")
        do {
            _ = try await other.bondSnapshot(secid: "SU26238RMFS4", tradeDate: nil)
            preconditionFailure("A different BOARDID must be rejected")
        } catch NetworkFailure.decoding { }
    }
}
