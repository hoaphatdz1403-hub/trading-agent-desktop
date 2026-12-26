import Foundation

/// A single saved public history page. No scripts are run and no resources are fetched.
struct AlmanacSnapshot: Sendable {
    let hit: InstrumentHit
    let bond: BondFacts?
    let stock: StockFacts?
    let points: [PricePoint]

    private struct Profile: Decodable {
        struct Instrument: Decodable {
            let id: Int
            let ticker, secid, isin, shortName, displayName, instrumentType, assetClass: String
            let market, board, primaryMarket, primaryBoard, currency, canonicalPath: String
            let isActive: Bool
            let faceValue, couponRate: Double?
            let maturityDate: String?
        }
        struct Issuer: Decodable { let displayName: String }
        struct Quote: Decodable {
            let quoteId, instrumentId: Int
            let ticker, secid, market, board, currency, source, quality, freshness, quoteTime: String
            let tradeDate: String?
            let lastPrice: Double
            let previousClose: Double?
            let delayMinutes: Int
        }
        struct Asset: Decodable {
            let assetClass, instrumentType: String
            let bond: Terms?
        }
        struct Quality: Decodable { let status: String }
        let instrument: Instrument
        let issuer: Issuer?
        let quote: Quote
        let assetSpecific: Asset
        let quality: Quality
    }

    private struct Terms: Decodable {
        let faceCurrency, source, quality: String
        let faceValue: Double
        let accruedCouponIncome, couponRate, couponValue, yieldToMaturity, modifiedDuration: Double?
        let maturityDate, offerDate, nextCouponDate: String?
    }

    private static let badProfile = NetworkFailure.decoding("Не удалось сверить профиль инструмента TradeAlmanac.")
    private static let badHistory = NetworkFailure.decoding("Не удалось сверить дневные свечи TradeAlmanac.")

    static func parse(_ data: Data, code: String, market: Market, asOf: String?) throws -> AlmanacSnapshot {
        guard market != .us, code.range(of: #"^[A-Z0-9][A-Z0-9_.-]{0,31}\z"#, options: .regularExpression) != nil,
              let profile = try? decodeProfile(data) else { throw badProfile }
        let i = profile.instrument, q = profile.quote, asset = profile.assetSpecific
        let isBond = market == .bonds
        let path = "/\(isBond ? "bonds" : "stocks")/\(code.lowercased())"
        let boards: [String: [String]] = [
            "TQBR": ["equity_common", "equity_preferred"],
            "TQOB": ["bond_government"],
            "TQCB": ["bond_corporate", "bond_municipal", "bond_regional"]
        ]
        guard i.id > 0, q.quoteId > 0, q.instrumentId == i.id,
              i.ticker == code, i.secid == code, q.ticker == code, q.secid == code,
              validISIN(i.isin), !isBond || !code.hasPrefix("RU") || i.isin == code,
              i.canonicalPath == path, i.isActive, !i.shortName.isEmpty, !i.displayName.isEmpty,
              i.assetClass == (isBond ? "bond" : "stock"), i.assetClass == asset.assetClass,
              i.instrumentType == asset.instrumentType, boards[i.board]?.contains(i.instrumentType) == true,
              i.market == (isBond ? "bonds" : "shares"), i.primaryMarket == i.market, q.market == i.market,
              i.primaryBoard == i.board, q.board == i.board, isBond == (i.board != "TQBR"),
              i.currency == "RUB", q.currency == i.currency, isBond == (asset.bond != nil),
              q.source == "moex", q.quality == "ok", q.lastPrice.isFinite, q.lastPrice > 0,
              q.previousClose.map({ $0.isFinite && $0 > 0 }) ?? true,
              q.delayMinutes >= 0, let timestamp = quoteDate(q.quoteTime) else { throw badProfile }

        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(identifier: "Europe/Moscow")
        clock.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let now = Date()
        let today = String(clock.string(from: now).prefix(10))
        let stamp = clock.string(from: timestamp)
        let quoteDay = String(stamp.prefix(10))
        let request = asOf ?? today
        guard timestamp <= now, q.tradeDate == nil || q.tradeDate == quoteDay,
              validDay(request), request <= today, let earliest = DateStamp.addDays(request, -7) else {
            throw NetworkFailure.decoding("Некорректная дата или время котировки TradeAlmanac.")
        }
        let hit = InstrumentHit(secid: code, shortName: i.shortName, name: i.displayName, isin: i.isin,
                                issuer: profile.issuer?.displayName, board: i.board, traded: i.isActive)
        var points = try candles(data, code: code, unit: isBond ? "%" : "₽", today: today)
        // A bar for the day of the snapshot may still be forming. Even on a later
        // replay of that page it is not evidence of the closing price that day.
        points.removeAll { $0.date > request || $0.date >= quoteDay }
        let historical = request < today
        let source = "MOEX через TradeAlmanac · \(i.board) · " + (historical ? "закрытие дневной свечи" : "last_price")
        var note: String
        var time: String?
        var terms: Terms?
        if historical {
            note = "Закрытие дневной свечи на выбранную дату или за ближайшую предыдущую сессию."
        } else {
            guard quoteDay >= earliest else { throw NetworkFailure.decoding("Котировка TradeAlmanac старше семи дней.") }
            time = String(stamp.suffix(8))
            note = "Указано время обновления котировки по Москве. Время сделки может отличаться. Задержка источника — \(q.delayMinutes) мин."
            if q.freshness != "live" || quoteDay != today || now.timeIntervalSince(timestamp) > 3600 {
                note = "Снимок может быть устаревшим. " + note
            }
            if profile.quality.status != "ok" { note += " Справочные данные профиля требуют проверки." }
            if let b = asset.bond {
                guard b.source == "moex", b.quality == "ok", ["RUB", "SUR"].contains(b.faceCurrency),
                      b.faceValue.isFinite, b.faceValue > 0, b.faceValue == i.faceValue,
                      b.maturityDate == i.maturityDate, b.maturityDate.map({ $0 >= quoteDay }) ?? true,
                      b.couponRate.map({ ($0 * 100).isFinite }) ?? true,
                      [b.maturityDate, b.nextCouponDate, b.offerDate].compactMap({ $0 }).allSatisfy(validDay),
                      [b.accruedCouponIncome, b.couponRate, b.couponValue, b.modifiedDuration].compactMap({ $0 })
                        .allSatisfy({ $0.isFinite && $0 >= 0 }),
                      b.yieldToMaturity.map({ ($0 * 100).isFinite }) ?? true else { throw badProfile }
                if let rate = b.couponRate, let percent = i.couponRate, abs(rate * 100 - percent) > 0.0001 {
                    throw badProfile
                }
                terms = b
            }
            // Replace the open daily bar with the actual quoted observation, once.
            points.append(PricePoint(date: quoteDay, close: q.lastPrice, yield: terms?.yieldToMaturity.map { $0 * 100 }))
        }
        guard let last = points.last, last.date >= earliest else {
            throw NetworkFailure.decoding("В TradeAlmanac нет дневной цены в пределах семи дней до выбранной даты.")
        }
        note += "\nhttps://tradealmanac.com/ru/markets/ru\(path)/history"
        if !isBond {
            let facts = StockFacts(symbol: code, name: hit.name, currency: i.currency, price: last.close,
                                   priceDate: last.date, priceSource: source,
                                   previousClose: historical ? points.dropLast().last?.close : q.previousClose,
                                   dataDelayNote: note, educational: false, tradeTime: time, board: i.board, isin: i.isin)
            return AlmanacSnapshot(hit: hit, bond: nil, stock: facts, points: points)
        }
        let facts = BondFacts(secid: code, shortName: hit.shortName, issuer: hit.issuer, isin: hit.isin,
                              priceDate: last.date, priceSource: source, pricePercent: last.close,
                              accruedInterest: terms?.accruedCouponIncome, couponPercent: terms?.couponRate.map { $0 * 100 },
                              couponValue: terms?.couponValue,
                              nextCoupon: terms?.nextCouponDate.flatMap { $0 >= last.date && $0 <= (terms?.maturityDate ?? $0) ? $0 : nil },
                              maturity: terms?.maturityDate, offerDate: terms?.offerDate,
                              yieldPercent: last.yield, yieldEvent: last.yield == nil ? nil : "Доходность к погашению по данным TradeAlmanac",
                              modifiedDuration: terms?.modifiedDuration, faceValue: terms?.faceValue, currency: i.currency,
                              dataDelayNote: note, educational: false, tradeTime: time, board: i.board)
        return AlmanacSnapshot(hit: hit, bond: facts, stock: nil, points: points)
    }

    // Decode the escaped JSON text, then isolate the first balanced profile object.
    // Braces or escaped quotes in issuer names must not change the object boundary.
    private static func decodeProfile(_ data: Data) throws -> Profile {
        let marker = Data(#"\"v\":{\"instrument\":{\"id\":"#.utf8)
        guard let range = data.range(of: marker),
              data.range(of: marker, in: range.upperBound..<data.endIndex) == nil else { throw badProfile }
        let start = range.lowerBound + #"\"v\":"#.utf8.count
        let limit = min(start + 262_144, data.endIndex)
        guard let end = data.range(of: Data(#""])</script>"#.utf8), in: start..<limit)?.lowerBound else { throw badProfile }
        let decoder = JSONDecoder()
        let text = try decoder.decode(String.self, from: Data([34]) + data[start..<end] + Data([34]))
        let bytes = Data(text.utf8)
        var quoted = false, escaped = false, depth = 0
        for (index, byte) in bytes.enumerated() {
            if escaped { escaped = false; continue }
            if quoted && byte == 92 { escaped = true; continue }
            if byte == 34 { quoted.toggle(); continue }
            if quoted { continue }
            if byte == 123 { depth += 1 }
            if byte == 125 { depth -= 1 }
            if depth == 0 {
                decoder.keyDecodingStrategy = .convertFromSnakeCase
                return try decoder.decode(Profile.self, from: bytes[...index])
            }
        }
        throw badProfile
    }

    private static func candles(_ data: Data, code: String, unit: String, today: String) throws -> [PricePoint] {
        let caption = Data("<caption class=\"dt-caption-hidden\">\(code): цены по свечам графика (1 день)</caption>".utf8)
        guard let start = data.range(of: caption)?.upperBound,
              data.range(of: caption, in: start..<data.endIndex) == nil,
              let end = data.range(of: Data("</table>".utf8), in: start..<data.endIndex)?.lowerBound,
              let table = String(data: data[start..<end], encoding: .utf8),
              let body = table.range(of: #"<tbody class="dt-tbody">"#),
              let finish = table.range(of: "</tbody>", range: body.upperBound..<table.endIndex) else { throw badHistory }
        let rows = table[body.upperBound..<finish.lowerBound].components(separatedBy: "</tr>")
        guard rows.count > 1, rows.last?.trimmingCharacters(in: .whitespacesAndNewlines) == "" else { throw badHistory }
        var points = [PricePoint]()
        for row in rows.dropLast() {
            let cells = row.components(separatedBy: #"class="dt-label">"#)
            guard cells.count == 8 else { throw badHistory }
            func field(_ index: Int, _ label: String) throws -> String {
                let prefix = "\(label)</span><span>"
                let cell = cells[index]
                guard cell.hasPrefix(prefix), let end = cell.range(of: "</span>", options: .backwards) else { throw badHistory }
                return String(cell[..<end.lowerBound].dropFirst(prefix.count))
            }
            let date = try field(1, "Дата").components(separatedBy: ".")
            let day = date.reversed().joined(separator: "-")
            guard date.count == 3, validDay(day), day <= today,
                  points.last.map({ $0.date > day }) ?? true else { throw badHistory }
            func price(_ index: Int, _ label: String) throws -> Double {
                let raw = try field(index, label)
                guard raw.hasSuffix(unit) else { throw badHistory }
                let number = raw.dropLast().trimmingCharacters(in: .whitespaces)
                guard number.range(of: #"^(?:[0-9]+|[0-9]{1,3}(?:[ \u00a0\u202f][0-9]{3})+)(?:,[0-9]+)?\z"#,
                                   options: .regularExpression) != nil,
                      let value = Double(number.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")),
                      value.isFinite, value > 0 else { throw badHistory }
                return value
            }
            let open = try price(2, "Открытие"), high = try price(3, "Максимум")
            let low = try price(4, "Минимум"), close = try price(5, "Закрытие")
            guard low <= min(open, close), high >= max(open, close) else { throw badHistory }
            points.append(PricePoint(date: day, close: close, yield: nil))
        }
        return points.reversed()
    }

    private static func validDay(_ value: String) -> Bool {
        guard value.utf8.count == 10, let date = DateStamp.parse(value) else { return false }
        return DateStamp.day.string(from: date) == value
    }

    private static func quoteDate(_ value: String) -> Date? {
        guard validDay(String(value.prefix(10))),
              value.range(of: #"^\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:0\d|1[0-4]):[0-5]\d)\z"#,
                          options: .regularExpression) != nil else { return nil }
        let parser = ISO8601DateFormatter()
        if value.contains(".") { parser.formatOptions.insert(.withFractionalSeconds) }
        return parser.date(from: value)
    }

    private static func validISIN(_ value: String) -> Bool {
        guard value.range(of: #"^[A-Z]{2}[A-Z0-9]{9}[0-9]\z"#, options: .regularExpression) != nil else { return false }
        // ISO 6166 uses the Luhn check digit after expanding A...Z to 10...35.
        let digits = value.utf8.map { String($0 >= 65 ? $0 - 55 : $0 - 48) }.joined()
        var sum = 0
        for (index, digit) in digits.utf8.reversed().enumerated() {
            let n = Int(digit - 48) * (index.isMultiple(of: 2) ? 1 : 2)
            sum += n / 10 + n % 10
        }
        return sum.isMultiple(of: 10)
    }
}
