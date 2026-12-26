import Foundation

enum PublicCardChecks {
    static func sampleStock() -> Data {
        sample(code: "SBER", isin: "RU0009029540", name: "Тестовая акция", board: "TQBR", cash: 250, extra: "")
    }

    static func sampleBond() -> Data {
        sample(code: "SU26238RMFS4", isin: "RU000A1038V6", name: "Тестовый выпуск", board: "TQOB", cash: 498.1, extra: """
        "pricesRelative":{"last":{"value":49.81}},
        "pricesNoNkd":{"last":{"currency":"RUB","value":498.1}},
        "faceValue":1000,"faceValueOriginal":1000,"faceValueOriginalCurrency":"RUB",
        "serial":false,"indexedNominalFlag":false,"nkd":5.25,"couponValue":35.4,"couponPercent":7.1,
        "couponOriginal":{"currency":"RUB","value":35.4},"endDate":"2025-06-02T00:00:00Z",
        "matDate":"2041-05-15T00:00:00+03:00","yieldToMaturity":16.85,"totalYield":14.25,
        "dateToClient":"2041-05-15T00:00:00+03:00",
        """)
    }

    private static func sample(code: String, isin: String, name: String, board: String, cash: Double, extra: String) -> Data {
        let kind = board == "TQBR" ? "Stock" : "Bond"
        let section = kind == "Stock" ? "stocks" : "bonds"
        return Data("""
        <html><script id="__TRAMVAI_STATE__" type="application/json">
        {"stores":{
          "router":{"currentRoute":{"params":{"ticker":"\(code)"},"actualPath":"/invest/\(section)/\(code)/"}},
          "investSecurityRecommendations":{"\(code)":[{"prices":{"last":{"currency":"RUB","value":999}}}]},
          "investSecurity":{"\(code)":{
            "symbol":{"ticker":"\(code)","symbolType":"\(kind)","classCode":"\(board)","bcsClassCode":"\(board)",
                      "isin":"\(isin)","currency":"RUB","exchange":"moex_weekend_plus","exchangeShowName":"Московская биржа",
                      "showName":"\(name)","isOTC":false,"noTrade":false,"issuer":{"name":"Эмитент"}},
            "instrumentStatus":"DealerTrading","prices":{"last":{"currency":"RUB","value":\(cash)}},
            "price":{"currency":"RUB","value":777},
            \(extra)
            "historicalPrices":[
              {"amount":300,"time":"2025-01-01T00:00:00+03:00","unixtime":1735678800},
              {"amount":\(cash),"time":"2025-02-01T00:00:00+03:00","unixtime":1738357200}]
          }}
        }}</script></html>
        """.utf8)
    }

    static func run() throws {
        func replacing(_ data: Data, _ from: String, _ to: String) -> Data {
            let text = String(decoding: data, as: UTF8.self)
            precondition(text.contains(from))
            return Data(text.replacingOccurrences(of: from, with: to).utf8)
        }
        func reject(_ data: Data, _ code: String = "SBER", _ market: Market = .moex) throws {
            do {
                _ = try PublicCard.parse(data, code: code, market: market)
                preconditionFailure("Invalid card accepted")
            } catch NetworkFailure.decoding { }
        }

        let stock = sampleStock()
        let share = try PublicCard.parse(stock, code: "SBER", market: .moex)
        precondition(share.hit.secid == "SBER" && share.hit.isin == "RU0009029540" && share.hit.board == "TQBR")
        precondition(share.stock?.price == 250 && share.bond == nil && share.stock?.currency == "RUB")
        precondition(share.stock?.priceDate == "2025-02-01" && share.stock?.tradeTime == nil)
        precondition(share.stock?.priceSource?.contains("Т-Инвестиции · публичная карточка") == true)
        precondition(share.stock?.dataDelayNote?.contains("DealerTrading") == true)
        precondition(share.monthly.compactMap(\.close) == [300, 250])
        try reject(stock, "SBERP")
        try reject(stock, "SBER", .bonds)
        try reject(stock, "SBER", .us)
        try reject(stock + stock)
        for (from, to) in [
            ("__TRAMVAI_STATE__", "__TRAMVAI_CHILD_STATE__"),
            (#""investSecurity":"#, #""tradingIssues":"#),
            ("/stocks/SBER/", "/stocks/SBERP/"),
            (#""symbol":{"ticker":"SBER""#, #""symbol":{"ticker":"SBERP""#),
            (#""Stock""#, #""Bond""#), ("TQBR", "TQOB"), ("moex_weekend_plus", "spb"),
            (#""isOTC":false"#, #""isOTC":true"#), (#""isOTC":false"#, #""isOTC":0"#),
            ("RUB", "USD"), (#""value":250.0"#, #""value":true"#),
            (#""value":250.0"#, #""value":"250""#), (#""value":250.0"#, #""value":1e999"#)
        ] {
            try reject(replacing(stock, from, to))
        }
        for (from, to) in [("1738357200", "1738357201"), (#""amount":250.0"#, #""amount":249"#),
                           ("historicalPrices", "noHistory"), ("2025-02-01", "2025-02-31")] {
            let result = try PublicCard.parse(replacing(stock, from, to), code: "SBER", market: .moex)
            precondition(result.stock?.price == 250 && result.stock?.priceDate == nil && result.monthly.isEmpty)
        }

        let bond = sampleBond()
        let code = "SU26238RMFS4"
        let issue = try PublicCard.parse(bond, code: code, market: .bonds)
        guard let facts = issue.bond else { preconditionFailure("Missing bond") }
        precondition(issue.stock == nil && facts.pricePercent == 49.81 && facts.accruedInterest == 5.25)
        precondition(facts.faceValue == 1000 && facts.couponValue == 35.4 && facts.couponPercent == 7.1)
        precondition(facts.maturity == "2041-05-15" && facts.nextCoupon == "2025-06-02" && facts.offerDate == nil)
        precondition(facts.yieldPercent == 16.85 && facts.priceDate == "2025-02-01" && facts.tradeTime == nil)
        precondition(issue.monthly.first?.close == 30 && abs((issue.monthly.last?.close ?? 0) - 49.81) < 1e-10)
        precondition(issue.monthly.allSatisfy { $0.yield == nil })
        for (from, to) in [(#""serial":false"#, #""serial":true"#),
                           (#""indexedNominalFlag":false"#, #""indexedNominalFlag":true"#),
                           (#""faceValueOriginal":1000"#, #""faceValueOriginal":2000"#)] {
            let variable = try PublicCard.parse(replacing(bond, from, to), code: code, market: .bonds)
            precondition(variable.monthly.isEmpty && variable.bond?.pricePercent == 49.81)
        }
        try reject(replacing(bond, "49.81", "50.335"), code, .bonds)
        try reject(replacing(bond, "pricesRelative", "other"), code, .bonds)
        try reject(replacing(bond, #""faceValueOriginalCurrency":"RUB""#, #""faceValueOriginalCurrency":"CNY""#), code, .bonds)
    }
}
