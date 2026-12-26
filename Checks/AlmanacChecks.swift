import Foundation

enum AlmanacChecks {
    // Synthetic securities only. The UTC timestamp is midnight of the next day in Moscow.
    private static func sample(bond: Bool, day: String) throws -> Data {
        let code = bond ? "SU00000TEST0" : "TEST"
        let isin = bond ? "RU0000000029" : "RU0000000011"
        let kind = bond ? "bond_government" : "equity_common"
        let asset = bond ? "bond" : "stock"
        let board = bond ? "TQOB" : "TQBR"
        let market = bond ? "bonds" : "shares"
        let section = bond ? "bonds" : "stocks"
        let unit = bond ? "%" : "₽"
        let prior = DateStamp.addDays(day, -1)!
        let terms = bond ? """
        ,"bond":{"source":"moex","quality":"ok","face_currency":"SUR","face_value":2000,
        "coupon_rate":0.0875,"coupon_value":87.50,"accrued_coupon_income":9.75,"yield_to_maturity":0.125,
        "modified_duration":4.2,"next_coupon_date":"\(DateStamp.addDays(day, 90)!)","maturity_date":"2099-01-01"}
        """ : ""
        let profile = """
        {"v":{"instrument":{"id":17,"ticker":"\(code)","secid":"\(code)","isin":"\(isin)",
        "short_name":"Тест","display_name":"Тестовая бумага","instrument_type":"\(kind)","asset_class":"\(asset)",
        "market":"\(market)","primary_market":"\(market)","board":"\(board)","primary_board":"\(board)","currency":"RUB",
        "canonical_path":"/\(section)/\(code.lowercased())","is_active":true,"face_value":2000,"coupon_rate":8.75,
        "maturity_date":"2099-01-01"},"issuer":{"display_name":"АО \\"Тест } \\""},
        "quote":{"quote_id":1,"instrument_id":17,"ticker":"\(code)","secid":"\(code)","market":"\(market)",
        "board":"\(board)","currency":"RUB","last_price":94.75,"previous_close":93.25,
        "quote_time":"\(prior)T21:00:00Z","source":"moex","quality":"ok","freshness":"live","delay_minutes":15},
        "asset_specific":{"asset_class":"\(asset)","instrument_type":"\(kind)"\(terms)},
        "quality":{"status":"stale"}},"unrelated":{"last_price":999}}
        """
        let payload = String(decoding: try JSONEncoder().encode(profile), as: UTF8.self)
        func row(_ iso: String, _ price: String) -> String {
            let date = iso.split(separator: "-").reversed().joined(separator: ".")
            let cells = [("Дата", date), ("Открытие", "93 \(unit)"), ("Максимум", "95 \(unit)"),
                         ("Минимум", "90 \(unit)"), ("Закрытие", "\(price)\u{00a0}\(unit)"),
                         ("Изменение", "—"), ("Объём", "10")]
            return "<tr>" + cells.map { name, value in
                let tag = name == "Дата" ? "th" : "td"
                return "<\(tag)><span class=\"dt-label\">\(name)</span><span>\(value)</span></\(tag)>"
            }.joined() + "</tr>"
        }
        return Data("""
        <script>self.__next_f.push([1,\(payload)])</script>
        <table><caption class="dt-caption-hidden">\(code): цены по свечам графика (1 день)</caption>
        <tbody class="dt-tbody">\(row(day, "94,00"))\(row(prior, "93,25"))\(row(DateStamp.addDays(day, -3)!, "91,50"))\(row(DateStamp.addDays(day, -16)!, "90,75"))</tbody></table>
        """.utf8)
    }

    static func run() throws {
        let today = DateStamp.day.string(from: Date().addingTimeInterval(3 * 3600))
        let prior = DateStamp.addDays(today, -1)!
        let stock = try sample(bond: false, day: today)
        let bond = try sample(bond: true, day: today)
        let code = "SU00000TEST0"
        func parse(_ data: Data, _ market: Market = .moex, _ date: String? = nil) throws -> AlmanacSnapshot {
            try AlmanacSnapshot.parse(data, code: market == .bonds ? code : "TEST", market: market, asOf: date)
        }
        func reject(_ data: Data, _ market: Market = .moex, _ date: String? = nil) throws {
            do {
                _ = try parse(data, market, date)
                preconditionFailure("Accepted invalid TradeAlmanac page")
            } catch NetworkFailure.decoding { }
        }
        func replacing(_ data: Data, _ from: String, _ to: String) -> Data {
            let text = String(decoding: data, as: UTF8.self)
            precondition(text.contains(from), "Unknown fixture token: \(from)")
            return Data(text.replacingOccurrences(of: from, with: to).utf8)
        }

        let s = try parse(stock)
        precondition(s.hit.secid == "TEST" && s.hit.board == "TQBR" && s.hit.issuer == "АО \"Тест } \"")
        precondition(s.stock?.priceDate == today && s.stock?.tradeTime == "00:00:00" && s.bond == nil)
        precondition(s.stock?.price == 94.75 && s.stock?.previousClose == 93.25)
        precondition(s.stock?.dataDelayNote?.contains("https://tradealmanac.com/ru/markets/ru/stocks/test/history") == true)
        precondition(s.points.compactMap(\.close) == [90.75, 91.50, 93.25, 94.75])
        let old = try parse(stock, .moex, prior)
        precondition(old.points.last?.date == prior && old.points.count == 3 && old.stock?.tradeTime == nil)
        precondition(old.stock?.price == 93.25 && old.stock?.previousClose == 91.50)
        let gap = try parse(stock, .moex, DateStamp.addDays(today, -2))
        precondition(gap.stock?.priceDate == DateStamp.addDays(today, -3) && gap.points.count == 2)
        let stale = try parse(replacing(stock, "live", "stale"))
        precondition(stale.stock?.dataDelayNote?.contains("устаревшим") == true)

        let b = try parse(bond, .bonds)
        guard let facts = b.bond else { preconditionFailure("Missing OFZ") }
        precondition(b.stock == nil && facts.board == "TQOB" && facts.currency == "RUB" && facts.pricePercent == 94.75)
        precondition(facts.yieldPercent == 12.5 && facts.couponPercent == 8.75 && facts.couponValue == 87.5)
        precondition(facts.faceValue == 2000 && facts.accruedInterest == 9.75 && facts.modifiedDuration == 4.2)
        precondition(b.points.last?.yield == facts.yieldPercent && b.points.last?.close == facts.pricePercent)
        precondition(b.points.dropLast().allSatisfy { $0.yield == nil && $0.date < today })
        let historical = try parse(bond, .bonds, prior)
        guard let past = historical.bond else { preconditionFailure("Missing historical OFZ") }
        precondition(past.pricePercent == 93.25 && past.priceDate == prior && past.tradeTime == nil)
        precondition([past.yieldPercent, past.faceValue, past.modifiedDuration, past.couponValue,
                      past.couponPercent, past.accruedInterest].allSatisfy { $0 == nil })
        precondition(past.maturity == nil && past.nextCoupon == nil && past.offerDate == nil)
        precondition(historical.points.allSatisfy { $0.date <= prior && $0.yield == nil })

        try reject(stock, .us)
        try reject(stock, .bonds)
        try reject(stock + stock)
        let newest = today.split(separator: "-").reversed().joined(separator: ".")
        let before = prior.split(separator: "-").reversed().joined(separator: ".")
        try reject(replacing(stock, newest, before))
        try reject(replacing(stock, newest, "31.02.2024"))
        try reject(stock, .moex, "2025-02-29")
        try reject(stock, .moex, DateStamp.addDays(today, 1))
        try reject(stock, .moex, DateStamp.addDays(today, -4))
        try reject(stock, .moex, DateStamp.addDays(today, -17))
        try reject(sample(bond: false, day: DateStamp.addDays(today, -8)!))
        for (from, to) in [
            ("TEST: цены", "OTHER: цены"), ("1 день", "1 час"), ("TQBR", "TQOB"), ("RUB", "USD"), ("₽", "%"),
            ("RU0000000011", "RU0000000012"), ("equity_common", "etf"), ("moex", "broker"),
            (#"\"instrument_id\":17"#, #"\"instrument_id\":18"#), (#"\"secid\":\"TEST"#, #"\"secid\":\"OTHER"#),
            (#"\"quality\":\"ok"#, #"\"quality\":\"bad"#), ("94.75", "true"), ("94.75", "-1"), ("94.75", "1e999"),
            ("93,25", "0"), ("93,25", "99,75"), ("93,25", "9e1"), ("21:00:00Z", "25:00:00Z"),
            ("\(prior)T", "2025-02-29T"), ("\(prior)T", "\(DateStamp.addDays(today, 1)!)T"),
            ("Закрытие", "Оборот"), ("</tbody>", "")
        ] { try reject(replacing(stock, from, to)) }
        for (from, to) in [("SUR", "CNY"), ("0.0875", "8.75"), ("2099-01-01", "2099-02-31"),
                           ("9.75", "-9.75"), ("TQOB", "TQCB")] {
            try reject(replacing(bond, from, to), .bonds)
        }
    }
}
