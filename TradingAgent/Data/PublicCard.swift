import Foundation

/// Snapshot embedded in the public instrument page. No scripts or external resources are loaded.
struct PublicCard: Sendable {
    let hit: InstrumentHit
    let bond: BondFacts?
    let stock: StockFacts?
    let monthly: [PricePoint]

    private struct Page: Decodable {
        struct Stores: Decodable {
            struct Router: Decodable {
                struct Route: Decodable {
                    struct Params: Decodable { let ticker: String }
                    let actualPath: String
                    let params: Params
                }
                let currentRoute: Route
            }
            let router: Router
            let investSecurity: [String: Security]
        }
        let stores: Stores
    }

    private struct Symbol: Decodable {
        struct Issuer: Decodable { let name: String }
        struct Identifiers: Decodable { let instrumentUid, priceInstrumentUid: UUID }
        let ticker, symbolType, classCode, bcsClassCode, isin, currency: String
        let exchange, exchangeShowName, showName: String
        let isOTC, noTrade: Bool
        let issuer: Issuer?
        let securityUids: Identifiers?
    }

    private struct Amount: Decodable { let value: Double; let currency: String? }
    private struct Prices: Decodable { let last: Amount }
    private struct Observation: Decodable {
        let time: String
        let unixtime: Int64
        let amount: Double
        let currency: String?
    }

    private struct Security: Decodable {
        let symbol: Symbol
        let instrumentStatus: String
        let prices: Prices
        let historicalPrices: [Observation]?
        let pricesRelative, pricesNoNkd: Prices?
        let faceValue, faceValueOriginal, nkd, couponValue, couponPercent, yieldToMaturity: Double?
        let faceValueOriginalCurrency, matDate, endDate, offerDate: String?
        let indexedNominalFlag, serial, perpetual, isSubstitutionBond: Bool?
        let couponOriginal: Amount?
    }

    static func parse(_ data: Data, code: String, market: Market) throws -> PublicCard {
        // Other stores contain adverts, other issues and recommendations indexed by the same ticker.
        let opening = Data(#"<script id="__TRAMVAI_STATE__" type="application/json">"#.utf8)
        guard market != .us, code.range(of: #"^[A-Z0-9][A-Z0-9_.-]{0,31}\z"#, options: .regularExpression) != nil,
              let start = data.range(of: opening)?.upperBound,
              data.range(of: opening, in: start..<data.endIndex) == nil,
              let end = data.range(of: Data("</script>".utf8), in: start..<data.endIndex)?.lowerBound,
              let stores = try? JSONDecoder().decode(Page.self, from: data[start..<end]).stores,
              let security = stores.investSecurity[code] else {
            throw NetworkFailure.decoding("В публичной карточке Т-Инвестиций нет проверяемых данных инструмента.")
        }

        let route = stores.router.currentRoute
        let symbol = security.symbol
        let isBond = market == .bonds
        let section = isBond ? "bonds" : "stocks"
        let boards = isBond ? ["TQOB", "TQCB"] : ["TQBR"]
        guard route.actualPath == "/invest/\(section)/\(code)/", route.params.ticker == code,
              symbol.ticker == code, symbol.symbolType == (isBond ? "Bond" : "Stock"),
              symbol.isin.range(of: #"^[A-Z]{2}[A-Z0-9]{9}[0-9]\z"#, options: .regularExpression) != nil,
              !isBond || !code.hasPrefix("RU") || symbol.isin == code,
              symbol.securityUids?.instrumentUid == symbol.securityUids?.priceInstrumentUid,
              boards.contains(symbol.classCode), symbol.bcsClassCode == symbol.classCode,
              !symbol.isOTC, !symbol.noTrade, symbol.exchangeShowName == "Московская биржа",
              symbol.exchange == "moex" || symbol.exchange.hasPrefix("moex_"),
              !symbol.exchange.lowercased().contains("otc"),
              !symbol.showName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NetworkFailure.decoding("Т-Инвестиции не подтвердили код, тип бумаги или режим торгов Мосбиржи.")
        }

        let last = security.prices.last
        guard symbol.currency == "RUB", last.currency == symbol.currency, last.value.isFinite, last.value > 0 else {
            throw NetworkFailure.decoding("В карточке Т-Инвестиций не подтверждена цена в рублях.")
        }
        let hit = InstrumentHit(secid: code, shortName: symbol.showName, name: symbol.showName, isin: symbol.isin,
                                issuer: symbol.issuer?.name, board: symbol.classCode, traded: !symbol.noTrade)
        let source = "Т-Инвестиции · публичная карточка · \(symbol.classCode)"
        var note = "Нет связи с MOEX ISS. Цена брокера может отличаться от биржевой."
        if security.instrumentStatus == "DealerTrading" {
            note += " Дилерская котировка (DealerTrading)."
        }
        let points = observations(security.historicalPrices, last: last.value)
        let date = points.last?.date
        note += date == nil ? " Дата и время сделки не подтверждены." :
            " Указана дата последней совпавшей точки графика. Точное время сделки неизвестно."

        if !isBond {
            let facts = StockFacts(symbol: code, name: hit.name, currency: symbol.currency, price: last.value,
                                   priceDate: date, priceSource: source + " · prices.last", previousClose: nil,
                                   dataDelayNote: note, educational: false, board: hit.board, isin: hit.isin)
            return PublicCard(hit: hit, bond: nil, stock: facts, monthly: points)
        }

        // pricesRelative.last is already a clean percentage. Use the clean ruble price only to
        // check the units and identify the chart's last observation, never add accrued interest.
        guard let percent = security.pricesRelative?.last, percent.currency == nil,
              percent.value.isFinite, percent.value > 0,
              let face = security.faceValue, face.isFinite, face > 0,
              security.faceValueOriginalCurrency == symbol.currency,
              let clean = security.pricesNoNkd?.last, clean.currency == symbol.currency,
              clean.value == last.value, abs(face * percent.value / 100 - clean.value) <= 0.0050001,
              security.couponOriginal.map({ $0.currency == symbol.currency && $0.value == security.couponValue }) ?? true,
              [security.nkd, security.couponValue, security.couponPercent].compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 >= 0 }) else {
            throw NetworkFailure.decoding("Не удалось сверить процент номинала и рублёвые параметры облигации.")
        }
        let maturity = security.perpetual == true ? nil : calendarDay(security.matDate)
        let coupon = calendarDay(security.endDate).flatMap { day in
            day >= (date ?? "") && day <= (maturity ?? day) ? day : nil
        }
        let yield = maturity == nil ? nil : security.yieldToMaturity
        let facts = BondFacts(secid: code, shortName: hit.shortName, issuer: hit.issuer, isin: hit.isin,
                              priceDate: date, priceSource: source + " · pricesRelative.last", pricePercent: percent.value,
                              accruedInterest: security.nkd, couponPercent: security.couponPercent, couponValue: security.couponValue,
                              nextCoupon: coupon, maturity: maturity, offerDate: calendarDay(security.offerDate),
                              yieldPercent: yield, yieldEvent: yield == nil ? nil : "Доходность к погашению по данным Т-Инвестиций",
                              faceValue: face, currency: symbol.currency, dataDelayNote: note, educational: false, board: hit.board)
        var monthly = [PricePoint]()
        if security.serial == false, security.indexedNominalFlag == false, security.isSubstitutionBond != true,
           security.faceValueOriginal == face {
            monthly = points.map { PricePoint(date: $0.date, close: $0.close.map { $0 / face * 100 }, yield: nil) }
            if monthly.contains(where: { $0.close?.isFinite != true || ($0.close ?? 0) <= 0 }) { monthly = [] }
        }
        return PublicCard(hit: hit, bond: facts, stock: nil, monthly: monthly)
    }

    // These are calendar dates in the supplied offset. Converting a Moscow midnight to UTC
    // and then extracting the day would move maturity to the preceding date.
    private static func calendarDay(_ value: String?) -> String? {
        guard let value, value.count >= 10 else { return nil }
        let day = String(value.prefix(10))
        guard !day.hasPrefix("0000"), let parsed = DateStamp.parse(day), DateStamp.day.string(from: parsed) == day,
              value == day || ISO8601DateFormatter().date(from: value) != nil else { return nil }
        return day
    }

    private static func observations(_ history: [Observation]?, last: Double) -> [PricePoint] {
        guard let history, history.last?.amount == last else { return [] }
        let clock = ISO8601DateFormatter()
        let now = Date()
        var points = [PricePoint]()
        var previousMonth = ""
        for row in history {
            guard row.amount.isFinite, row.amount > 0, row.currency == nil || row.currency == "RUB",
                  let timestamp = clock.date(from: row.time), timestamp <= now,
                  timestamp.timeIntervalSince1970 == Double(row.unixtime),
                  let day = calendarDay(row.time), String(day.prefix(7)) > previousMonth else { return [] }
            previousMonth = String(day.prefix(7))
            points.append(PricePoint(date: day, close: row.amount, yield: nil))
        }
        return points
    }
}
