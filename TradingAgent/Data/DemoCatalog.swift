import Foundation

enum DemoCatalog {
    static let banner = "Учебные данные · без вызова ИИ"

    static func searchBonds(_ query: String) -> [InstrumentHit] {
        func normalized(_ value: String) -> String {
            value.lowercased()
                .replacingOccurrences(of: "ofz", with: "офз")
                .replacingOccurrences(of: "pd", with: "пд")
                .filter { !$0.isWhitespace && $0 != "-" }
        }
        let q = normalized(query)
        let all = [
            InstrumentHit(secid: "SU26238RMFS4", shortName: "ОФЗ 26238", name: "ОФЗ-ПД 26238 учебный выпуск", isin: "RU000A1038V6", issuer: "Минфин России", board: "TQOB", traded: true),
            InstrumentHit(secid: "SU26240RMFS0", shortName: "ОФЗ 26240", name: "ОФЗ-ПД 26240 учебный выпуск", isin: "RU000A103BR0", issuer: "Минфин России", board: "TQOB", traded: true)
        ]
        guard q.count >= 2 else { return [] }
        return all.filter { hit in
            [hit.secid, hit.shortName, hit.name, hit.isin ?? "", hit.issuer ?? ""]
                .contains { normalized($0).contains(q) }
        }
    }

    static func bond(secid: String, tradeDate: String, debateRounds: Int, riskRounds: Int) -> (BondFacts, [PricePoint]) {
        let is26240 = secid == "SU26240RMFS0"
        let history = syntheticHistory(end: tradeDate, days: 366, startPrice: is26240 ? 92.4 : 68.5, drift: -0.012, yieldStart: 14.8, yieldDrift: 0.004)
        let last = history.last
        let duration = is26240 ? 6.2 : 5.0
        let maturity = is26240 ? "2036-07-30" : "2041-05-15"
        let coupon = is26240 ? 34.9 : 35.4
        // Учебный календарь ОФЗ-ПД с купонным периодом 182 дня, без переносов.
        var nextCoupon: String?
        var accrued: Double?
        if let end = DateStamp.parse(maturity), let date = DateStamp.parse(tradeDate), end > date {
            let daysLeft = (Int(end.timeIntervalSince(date) / 86_400) - 1) % 182 + 1
            nextCoupon = DateStamp.addDays(tradeDate, daysLeft)
            accrued = coupon * Double(182 - daysLeft) / 182
        }
        let facts = BondFacts(
            secid: secid,
            shortName: is26240 ? "ОФЗ 26240" : "ОФЗ 26238",
            issuer: "Минфин России",
            isin: is26240 ? "RU000A103BR0" : "RU000A1038V6",
            priceDate: last?.date,
            priceSource: "Учебный набор · без вызова ИИ",
            pricePercent: last?.close,
            accruedInterest: accrued,
            couponPercent: is26240 ? 7 : 7.1,
            couponValue: coupon,
            nextCoupon: nextCoupon,
            maturity: maturity,
            offerDate: nil,
            yieldPercent: last?.yield,
            yieldEvent: "учебная доходность к погашению",
            durationDays: last?.yield.map { duration * (1 + $0 / 200) * 365 },
            modifiedDuration: duration,
            gSpread: nil,
            zSpread: nil,
            faceValue: 1000,
            currency: "RUB",
            dataDelayNote: "Это учебный ряд. Он не является котировкой Мосбиржи. Раунды дебатов: \(debateRounds), раунды риска: \(riskRounds).",
            educational: true
        )
        return (facts, history)
    }

    static func stock(symbol: String, market: Market, tradeDate: String) -> (StockFacts, [PricePoint]) {
        let upper = symbol.uppercased()
        let start = upper == "SBER" ? 280.0 : 180.0
        let history = syntheticHistory(end: tradeDate, days: 366, startPrice: start, drift: 0.04, yieldStart: nil, yieldDrift: 0)
        let last = history.last
        let facts = StockFacts(
            symbol: upper,
            name: upper == "SBER" ? "Сбербанк учебный" : (upper == "AAPL" ? "Apple учебный" : "\(upper) учебный"),
            currency: market == .moex ? "RUB" : "USD",
            price: last?.close,
            priceDate: last?.date,
            priceSource: "Учебный набор · без вызова ИИ",
            previousClose: history.dropLast().last?.close,
            dataDelayNote: "Учебный ряд для \(upper). Это не биржевая котировка.",
            educational: true
        )
        return (facts, history)
    }

    static func syntheticHistory(end: String, days: Int, startPrice: Double, drift: Double, yieldStart: Double?, yieldDrift: Double) -> [PricePoint] {
        guard let endDate = DateStamp.parse(end) else { return [] }
        var points: [PricePoint] = []
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for offset in stride(from: days, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: endDate) else { continue }
            let weekday = calendar.component(.weekday, from: date)
            if weekday == 1 || weekday == 7 { continue }
            // The same synthetic session must have the same value in overlapping reports.
            let day = date.timeIntervalSinceReferenceDate / 86_400
            let step = 220 * (1 + sin(day / 220))
            let wave = sin(day / 11) * 0.35
            let close = startPrice + drift * step + wave
            let yield = yieldStart.map { $0 + yieldDrift * step + wave * 0.05 }
            points.append(PricePoint(date: DateStamp.day.string(from: date), close: (close * 100).rounded() / 100, yield: yield.map { ($0 * 100).rounded() / 100 }))
        }
        return points
    }
}
