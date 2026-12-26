import Foundation

struct MoexISSClient: Sendable {
    var http: any HTTPPerforming
    var baseURL: URL
    var fallback: PublicMarket?

    init(http: any HTTPPerforming = MoexHTTPClient.shared, baseURL: URL = URL(string: "https://iss.moex.com/iss")!) {
        self.http = http
        self.baseURL = baseURL
        // Injected test/alternate transports must never silently make outbound requests.
        self.fallback = http is MoexHTTPClient ? .shared : nil
    }

    func probe() async -> SourceStatus {
        let started = Date()
        do {
            let data = try await get(path: "index.json", query: ["iss.meta": "off", "iss.only": "engines"])
            guard try !JSONTable.rows(from: data, block: "engines").isEmpty else {
                throw NetworkFailure.decoding("MOEX ISS не вернул справочник рынков.")
            }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            return SourceStatus(
                name: "MOEX ISS",
                connected: true,
                checkedAt: Date(),
                detail: "ISS ответил напрямую. Бесплатные данные идут с задержкой около 15 минут.",
                latencyMs: ms
            )
        } catch {
            let failure = NetworkFailure.classify(error)
            if let fallback, PublicMarket.canRecover(error),
               let sample = try? await fallback.snapshot(code: "SBER", market: .moex, board: "TQBR", asOf: nil),
               let source = sample.stock?.priceSource {
                return SourceStatus(name: "Мосбиржа", connected: true, checkedAt: Date(),
                                    detail: "Прямой доступ к ISS недоступен. Проверена котировка SBER через резервный источник. " + source,
                                    latencyMs: Int(Date().timeIntervalSince(started) * 1000))
            }
            return SourceStatus(
                name: "MOEX ISS",
                connected: false,
                checkedAt: Date(),
                detail: failure.errorDescription ?? "MOEX ISS недоступен",
                latencyMs: Int(Date().timeIntervalSince(started) * 1000)
            )
        }
    }

    func searchBonds(query: String) async throws -> [InstrumentHit] {
        try await search(query: query, market: "bonds")
    }

    func searchShares(query: String) async throws -> [InstrumentHit] {
        try await search(query: query, market: "shares")
    }

    private func search(query: String, market: String) async throws -> [InstrumentHit] {
        do { return try await searchISS(query: query, market: market) }
        catch {
            guard let fallback, PublicMarket.canRecover(error) else { throw error }
            let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return try await fallback.search(query: normalized, market: market == "bonds" ? .bonds : .moex,
                                             issue: market == "bonds" ? ofzNumber(normalized) : nil)
        }
    }

    private func searchISS(query: String, market: String) async throws -> [InstrumentHit] {
        let cleaned = query.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard cleaned.count >= 2 else { return [] }
        let issue = market == "bonds" ? ofzNumber(cleaned) : nil
        let data = try await get(path: "securities.json", query: [
            "q": issue ?? cleaned,
            "engine": "stock",
            "market": market,
            "limit": "50",
            "iss.meta": "off",
            "securities.columns": "secid,shortname,name,isin,type,group,primary_boardid,emitent_title,is_traded"
        ])
        var seen = Set<String>()
        let hits = try JSONTable.rows(from: data, block: "securities").compactMap { row -> InstrumentHit? in
            guard let secid = JSONTable.string(row, "secid") else { return nil }
            // ISS's global search can include derivatives, shares and bonds for the same query.
            if let group = JSONTable.string(row, "group")?.lowercased() {
                guard group.hasPrefix("stock_"), group.contains(market == "bonds" ? "bond" : "share") else { return nil }
            }
            guard seen.insert(secid).inserted else { return nil }
            return InstrumentHit(
                secid: secid,
                shortName: JSONTable.string(row, "shortname") ?? secid,
                name: JSONTable.string(row, "name") ?? secid,
                isin: JSONTable.string(row, "isin"),
                issuer: JSONTable.string(row, "emitent_title"),
                board: JSONTable.string(row, "primary_boardid"),
                traded: JSONTable.int(row, "is_traded") == 1
            )
        }
        let exact = hits.filter { hit in
            hit.secid.uppercased() == cleaned || hit.isin?.uppercased() == cleaned ||
            (issue.map { hit.secid.hasPrefix("SU\($0)") } ?? false)
        }
        return (exact.isEmpty ? hits : exact).sorted { lhs, rhs in
            if lhs.traded != rhs.traded { return lhs.traded }
            return lhs.shortName < rhs.shortName
        }
    }

    private typealias CurrentFields = ([String: Any], [String: Any], [String: Any], String?)

    private struct SupportingData {
        let currentFields: CurrentFields?
        let missingCurrent: Bool
        let board: String
        let description: [String: String]
        let sessions: [Session]
        let passportFailure: NetworkFailure?
        let historyFailure: NetworkFailure?

        var failure: NetworkFailure? { historyFailure ?? passportFailure }
        var note: String {
            var notes: [String] = []
            if missingCurrent { notes.append("Текущая котировка недоступна. Показаны итоги торгов за указанную дату.") }
            if passportFailure != nil { notes.append("Паспорт ISS недоступен. Часть параметров не проверена.") }
            if historyFailure != nil { notes.append("История ISS недоступна. График и тренды не построены.") }
            return notes.isEmpty ? "" : "\nНеполные данные. " + notes.joined(separator: " ")
        }
    }

    // A transient outage of a supporting endpoint is not evidence about a
    // security. Keep its error until the independent quote is verified.
    private func supportingData(secid: String, market: String, board: String?, asOf: String) async throws -> SupportingData {
        func mayRecover(_ failure: NetworkFailure) -> Bool {
            guard asOf == DateStamp.todayUTC(), !Task.isCancelled else { return false }
            switch failure {
            case .transport: return true
            case .http(let code, _): return (500...599).contains(code)
            case .tls, .decoding, .cancelled: return false
            }
        }
        var passportFailure: NetworkFailure?
        var historyFailure: NetworkFailure?
        let selected: String
        let description: [String: String]
        do {
            (selected, description) = try await security(secid: secid, market: market, board: board)
        } catch let failure as NetworkFailure where mayRecover(failure) {
            guard let board, board.range(of: #"^[A-Za-z0-9_]{1,16}\z"#, options: .regularExpression) != nil else { throw failure }
            selected = board
            description = [:]
            passportFailure = failure
        }
        let sessions: [Session]
        do {
            sessions = try await history(secid: secid, market: market, board: selected, till: asOf)
        } catch let failure as NetworkFailure where mayRecover(failure) {
            // Discard all pages, including any older pages fetched before the failure.
            sessions = []
            historyFailure = failure
        }
        var fields: CurrentFields?
        var missingCurrent = false
        if asOf == DateStamp.todayUTC() {
            do {
                fields = try await current(secid: secid, market: market, board: selected,
                                           requireIdentity: passportFailure != nil || historyFailure != nil)
            } catch let failure as NetworkFailure where mayRecover(failure) {
                // Only use a recent, complete and explicitly identified closing
                // record. Do not infer that a trade occurred today.
                guard passportFailure == nil, historyFailure == nil,
                      let last = sessions.last, last.identified, last.point.date < asOf,
                      let earliest = DateStamp.addDays(asOf, -7), last.point.date >= earliest else { throw failure }
                missingCurrent = true
            }
        }
        return SupportingData(currentFields: fields, missingCurrent: missingCurrent,
                              board: selected, description: description, sessions: sessions,
                              passportFailure: passportFailure, historyFailure: historyFailure)
    }

    func bondSnapshot(secid: String, board: String? = nil, tradeDate: String?) async throws -> (BondFacts, [PricePoint]) {
        do { return try await bondISS(secid: secid, board: board, tradeDate: tradeDate) }
        catch {
            guard let fallback, PublicMarket.canRecover(error) else { throw error }
            let page = try await fallback.snapshot(code: secid, market: .bonds, board: board, asOf: tradeDate)
            guard let facts = page.bond else { throw NetworkFailure.decoding("Резервный источник не подтвердил тип бумаги.") }
            return (facts, page.points)
        }
    }

    private func bondISS(secid: String, board: String? = nil, tradeDate: String?) async throws -> (BondFacts, [PricePoint]) {
        let asOf = tradeDate ?? DateStamp.todayUTC()
        let historical = asOf < DateStamp.todayUTC()
        let support = try await supportingData(secid: secid, market: "bonds", board: board, asOf: asOf)
        let (board, description, history) = (support.board, support.description, support.sessions)
        let last = history.last
        var points = history.map(\.point)
        // Terms that can change after the requested date (nominal, coupon, offer etc.)
        // must come from the historical record, never today's security description.
        var facts = BondFacts(
            secid: secid,
            shortName: description["SHORTNAME"] ?? last?.shortName,
            issuer: description["EMITENT_TITLE"] ?? description["EMITENT"],
            isin: description["ISIN"],
            priceDate: last?.point.date,
            priceSource: last.map { "MOEX ISS · \(board) · history.\($0.priceField)" },
            pricePercent: last?.point.close,
            accruedInterest: last?.accrued,
            couponPercent: last?.couponPercent,
            couponValue: last?.couponValue,
            maturity: last?.maturity,
            offerDate: last?.offerDate,
            yieldPercent: last?.point.yield,
            yieldEvent: last?.point.yield == nil ? nil : "Доходность последней сделки дня",
            durationDays: last?.duration,
            faceValue: last?.faceValue,
            currency: currencyCode(last?.currency ?? description["FACEUNIT"]),
            dataDelayNote: historical ? "Итоги торгов на выбранную дату или ближайший предыдущий торговый день." : "Данные MOEX ISS могут поступать с задержкой.",
            educational: false,
            board: board
        )
        if let (terms, market, yields, marketDay) = support.currentFields {
            // The security description reflects today's flags, even for a historical query.
            // Missing and unrecognized values must not imply an absence of defaults.
            facts.technicalDefault = defaultFlag(description["HASTECHNICALDEFAULT"])
            facts.defaulted = defaultFlag(description["HASDEFAULT"])
            let isin = JSONTable.string(terms, "ISIN")
            if let isin, let original = facts.isin, isin != original {
                throw NetworkFailure.decoding("ISIN в котировке \(secid) не совпадает с паспортом выпуска.")
            }
            facts.isin = isin ?? facts.isin
            facts.shortName = JSONTable.string(terms, "SHORTNAME") ?? facts.shortName
            facts.nextCoupon = cleanDate(JSONTable.string(terms, "NEXTCOUPON")) ?? cleanDate(description["COUPONDATE"]) ?? cleanDate(description["NEXTCOUPON"])
            facts.couponValue = JSONTable.double(terms, "COUPONVALUE") ?? JSONTable.double(description, "COUPONVALUE") ?? facts.couponValue
            facts.couponPercent = JSONTable.double(terms, "COUPONPERCENT") ?? JSONTable.double(description, "COUPONPERCENT") ?? facts.couponPercent
            facts.faceValue = JSONTable.double(terms, "FACEVALUE") ?? JSONTable.double(description, "FACEVALUE") ?? facts.faceValue
            facts.currency = currencyCode(JSONTable.string(terms, "FACEUNIT")) ?? facts.currency
            facts.maturity = cleanDate(JSONTable.string(terms, "MATDATE") ?? description["MATDATE"]) ?? facts.maturity
            facts.offerDate = cleanDate(JSONTable.string(terms, "OFFERDATE") ?? description["OFFERDATE"])

            // The two blocks update independently. Even the same price may recur later.
            let trade = lastTrade(market, date: marketDay, since: support.failure == nil ? facts.priceDate : asOf, through: asOf)
            let moment = JSONTable.string(yields, "TRADEMOMENT")
            let calculation = Quote(price: JSONTable.double(yields, "PRICE"), date: cleanDate(moment),
                                    time: tradeTime(moment), since: facts.priceDate, through: asOf)
            if let quote = trade ?? calculation {
                let useCalculation = trade == nil || (calculation == trade && quote.time != nil)
                let effective = useCalculation ? JSONTable.double(yields, "EFFECTIVEYIELD") : nil
                let field = trade == nil ? "marketdata_yields.PRICE" : "marketdata.LAST"
                facts.pricePercent = quote.price
                facts.priceDate = quote.date
                facts.tradeTime = quote.time
                facts.priceSource = "MOEX ISS · \(board) · \(field)"
                facts.accruedInterest = JSONTable.double(terms, "ACCRUEDINT")
                facts.yieldPercent = effective ?? trade.flatMap { _ in JSONTable.double(market, "YIELD") }
                facts.yieldEvent = effective != nil ? yieldLabel(yields) : facts.yieldPercent.map { _ in "Доходность последней сделки" }
                facts.durationDays = (useCalculation ? JSONTable.double(yields, "DURATION") : nil)
                    ?? trade.flatMap { _ in JSONTable.double(market, "DURATION") }
                if useCalculation {
                    facts.gSpread = JSONTable.double(yields, "GSPREADBP")
                    facts.zSpread = JSONTable.double(yields, "ZSPREADBP")
                } else if let calculation {
                    facts.dataDelayNote = "Данные MOEX ISS могут поступать с задержкой.\n" + yieldNote(yields, quote: calculation)
                }
                if points.last?.date == quote.date { points.removeLast() }
                points.append(PricePoint(date: quote.date, close: quote.price, yield: facts.yieldPercent))
            } else if let failure = support.failure {
                throw failure
            } else {
                facts.dataDelayNote = "Свежей сделки нет. Цена взята из итогов торгов, условия выпуска — из текущего справочника."
            }
            let frequency = JSONTable.double(description, "COUPONFREQUENCY")
            let period = JSONTable.double(terms, "COUPONPERIOD")
            if let duration = facts.durationDays, let yield = facts.yieldPercent,
               let payments = frequency ?? period.map({ (365.0 / $0).rounded() }) {
                facts.modifiedDuration = BondMath.modifiedDuration(macaulayYears: duration / 365, yieldPercent: yield, paymentsPerYear: payments)
            }
        }
        guard facts.pricePercent != nil else {
            throw NetworkFailure.decoding("ISS не вернул цену \(secid) на \(asOf) или раньше в режиме \(board).")
        }
        if support.missingCurrent { facts.dataDelayNote = "Цена закрытия из истории ISS." }
        if !support.note.isEmpty { facts.dataDelayNote = (facts.dataDelayNote ?? "") + support.note }
        return (facts, support.historyFailure == nil ? points : [])
    }

    private struct Quote: Equatable {
        let price: Double
        let date: String
        let time: String?

        init?(price: Double?, date: String?, time: String?, since: String?, through: String) {
            guard let price, price > 0, let date, date >= (since ?? ""), date <= through else { return nil }
            self.price = price
            self.date = date
            self.time = time
        }
    }

    private func defaultFlag(_ value: String?) -> Bool? {
        switch value {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    private func lastTrade(_ market: [String: Any], date: String?, since: String?, through: String) -> Quote? {
        guard JSONTable.int(market, "NUMTRADES") != 0 else { return nil }
        return Quote(price: JSONTable.double(market, "LAST"), date: date,
                     time: tradeTime(JSONTable.string(market, "TIME")), since: since, through: through)
    }

    private func yieldLabel(_ row: [String: Any]) -> String {
        let label: String
        switch JSONTable.string(row, "YIELDDATETYPE") {
        case "MATDATE": label = "Эффективная доходность к погашению"
        case "OFFERDATE": label = "Эффективная доходность к оферте"
        default: label = "Эффективная доходность ISS"
        }
        return label + (cleanDate(JSONTable.string(row, "YIELDDATE")).map { " (\($0))" } ?? "")
    }

    private func yieldNote(_ row: [String: Any], quote: Quote) -> String {
        let timestamp = quote.date + (quote.time.map { " \($0) МСК" } ?? "")
        var parts = ["Отдельный расчёт ISS (marketdata_yields) за \(timestamp)",
                     "цена \(quote.price)% номинала"]
        if let yield = JSONTable.double(row, "EFFECTIVEYIELD") {
            parts.append("\(yieldLabel(row).lowercased()) \(yield)%")
        }
        if let duration = JSONTable.int(row, "DURATION") { parts.append("дюрация \(duration) дн.") }
        if let g = JSONTable.int(row, "GSPREADBP") { parts.append("G-спред \(g) б.п.") }
        if let z = JSONTable.int(row, "ZSPREADBP") { parts.append("Z-спред \(z) б.п.") }
        return parts.joined(separator: " · ")
    }

    func shareSnapshot(secid: String, board: String? = nil, tradeDate: String?) async throws -> (StockFacts, [PricePoint]) {
        do { return try await shareISS(secid: secid, board: board, tradeDate: tradeDate) }
        catch {
            guard let fallback, PublicMarket.canRecover(error) else { throw error }
            let page = try await fallback.snapshot(code: secid, market: .moex, board: board, asOf: tradeDate)
            guard let facts = page.stock else { throw NetworkFailure.decoding("Резервный источник не подтвердил тип бумаги.") }
            return (facts, page.points)
        }
    }

    private func shareISS(secid: String, board: String? = nil, tradeDate: String?) async throws -> (StockFacts, [PricePoint]) {
        let asOf = tradeDate ?? DateStamp.todayUTC()
        let support = try await supportingData(secid: secid, market: "shares", board: board, asOf: asOf)
        let (board, description, history) = (support.board, support.description, support.sessions)
        var points = history.map(\.point)
        var name = history.last?.shortName ?? description["SHORTNAME"] ?? secid
        var currency = history.last?.currency ?? (board == "TQBR" && support.failure == nil ? "RUB" : nil)
        var isin = description["ISIN"]
        var time: String?
        var field = "history." + (history.last?.priceField ?? "LEGALCLOSEPRICE")
        var previous = points.dropLast().last?.close
        var note = "Итоги торгов Мосбиржи за последний доступный день."
        if let (terms, market, _, date) = support.currentFields {
            name = JSONTable.string(terms, "SHORTNAME") ?? name
            currency = JSONTable.string(terms, "CURRENCYID") ?? currency
            if let reported = JSONTable.string(terms, "ISIN"), let original = isin, reported != original {
                throw NetworkFailure.decoding("ISIN в котировке \(secid) не совпадает с паспортом акции.")
            }
            isin = JSONTable.string(terms, "ISIN") ?? isin
            let previousDate = cleanDate(JSONTable.string(terms, "PREVDATE"))
            let previousPrice = JSONTable.double(terms, "PREVLEGALCLOSEPRICE")
            if let trade = lastTrade(market, date: date, since: support.failure == nil ? points.last?.date : asOf, through: asOf) {
                field = "marketdata.LAST"
                time = trade.time
                note = "Последняя сделка Мосбиржи. Данные могут поступать с задержкой."
                if points.last?.date == trade.date { points.removeLast() }
                previous = points.last?.close
                if let previousDate, previousDate < trade.date, previousDate >= (points.last?.date ?? ""),
                   let previousPrice, previousPrice > 0 {
                    previous = previousPrice
                }
                points.append(PricePoint(date: trade.date, close: trade.price, yield: nil))
            } else if let failure = support.failure {
                throw failure
            }
        }
        guard let last = points.last else {
            throw NetworkFailure.decoding("ISS не вернул цену \(secid) на \(asOf) или раньше в режиме \(board).")
        }
        let facts = StockFacts(
            symbol: secid,
            name: name,
            currency: currencyCode(currency),
            price: last.close,
            priceDate: last.date,
            priceSource: "MOEX ISS · \(board) · \(field)",
            previousClose: previous,
            dataDelayNote: note + support.note,
            educational: false,
            tradeTime: time,
            board: board,
            isin: isin
        )
        return (facts, support.historyFailure == nil ? points : [])
    }

    private func current(secid: String, market: String, board: String, requireIdentity: Bool) async throws -> CurrentFields {
        let data = try await get(path: "engines/stock/markets/\(market)/boards/\(board)/securities/\(secid).json", query: [
            "iss.meta": "off", "iss.only": "securities,marketdata,marketdata_yields,dataversion"
        ])
        let terms = try JSONTable.rows(from: data, block: "securities").first ?? [:]
        let prices = try JSONTable.rows(from: data, block: "marketdata").first ?? [:]
        let yields = try JSONTable.rows(from: data, block: "marketdata_yields").first ?? [:]
        let version = try JSONTable.rows(from: data, block: "dataversion").first ?? [:]
        for row in [terms, prices, yields] {
            try validateIdentity(row, secid: secid, board: board)
            if requireIdentity && !row.isEmpty && (JSONTable.string(row, "SECID") != secid || JSONTable.string(row, "BOARDID") != board) {
                throw NetworkFailure.decoding("ISS не подтвердил код инструмента или режим торгов.")
            }
        }
        // A weekend trade can belong to the next working day's session.
        // Neither the server clock nor a separate yield calculation dates LAST.
        let date = cleanDate(JSONTable.string(prices, "LASTTRADEDATE"))
            ?? cleanDate(JSONTable.string(prices, "TRADEDATE"))
            ?? cleanDate(JSONTable.string(version, "trade_date"))
            ?? cleanDate(JSONTable.string(version, "trade_session_date"))
        return (terms, prices, yields, date)
    }

    private struct Session {
        let identified: Bool
        let point: PricePoint
        let priceField: String
        let shortName: String?
        let currency: String?
        let faceValue: Double?
        let accrued: Double?
        let couponPercent: Double?
        let couponValue: Double?
        let offerDate: String?
        let duration: Double?
        let maturity: String?
    }

    private func history(secid: String, market: String, board: String, till: String) async throws -> [Session] {
        guard let from = DateStamp.addDays(till, -400), till <= DateStamp.todayUTC() else {
            throw NetworkFailure.decoding("Проверьте дату анализа. Она не должна быть в будущем.")
        }
        let bonds = market == "bonds"
        let path = "history/engines/stock/markets/\(market)/boards/\(board)/securities/\(secid).json"
        var sessions = [String: Session]()
        var start = 0
        while true {
            try Task.checkCancellation()
            let data = try await get(path: path, query: [
                "from": from, "till": till, "start": String(start), "iss.meta": "off"
            ])
            let rows = try JSONTable.rows(from: data, block: "history")
            let cursor = try JSONTable.rows(from: data, block: "history.cursor").first ?? [:]
            let total = JSONTable.int(cursor, "TOTAL")
            let index = JSONTable.int(cursor, "INDEX") ?? start
            // A stale first page must never be published as the latest quote.
            guard index == start, !rows.isEmpty || (total ?? start) <= start else {
                throw NetworkFailure.decoding("ISS вернул неполную историю \(secid).")
            }
            for row in rows {
                try validateIdentity(row, secid: secid, board: board)
                guard let date = cleanDate(JSONTable.string(row, "TRADEDATE")), date >= from, date <= till else { continue }
                // YIELDCLOSE is paired with the bond's last trade, not with an
                // independently calculated official closing price.
                let official = JSONTable.double(row, "LEGALCLOSEPRICE")
                let priceField = !bonds && (official ?? 0) > 0 ? "LEGALCLOSEPRICE" : "CLOSE"
                guard let close = JSONTable.double(row, priceField), close > 0 else { continue }
                let currency = JSONTable.string(row, bonds ? "FACEUNIT" : "CURRENCYID")
                sessions[date] = Session(
                    identified: JSONTable.string(row, "SECID") == secid && JSONTable.string(row, "BOARDID") == board,
                    point: PricePoint(date: date, close: close, yield: bonds ? JSONTable.double(row, "YIELDCLOSE") : nil),
                    priceField: priceField,
                    shortName: JSONTable.string(row, "SHORTNAME"),
                    currency: currencyCode(currency),
                    faceValue: JSONTable.double(row, "FACEVALUE"),
                    accrued: JSONTable.double(row, "ACCINT"),
                    couponPercent: JSONTable.double(row, "COUPONPERCENT"),
                    couponValue: JSONTable.double(row, "COUPONVALUE"),
                    offerDate: cleanDate(JSONTable.string(row, "OFFERDATE")),
                    duration: JSONTable.double(row, "DURATION"),
                    maturity: cleanDate(JSONTable.string(row, "MATDATE"))
                )
            }
            start += rows.count
            if let total {
                if start >= total { break }
            } else if rows.count < 100 {
                break
            }
            guard start < 2_000 else { throw NetworkFailure.decoding("ISS не завершил выдачу истории \(secid).") }
        }
        return sessions.values.sorted { $0.point.date < $1.point.date }
    }

    private func security(secid: String, market: String, board: String?) async throws -> (String, [String: String]) {
        guard secid.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]{0,31}$"#, options: .regularExpression) != nil else {
            throw NetworkFailure.decoding("Укажите код инструмента Мосбиржи или выберите результат поиска.")
        }
        var description = [String: String]()
        var selected = board
        if selected == nil || market == "bonds" {
            let data = try await get(path: "securities/\(secid).json", query: ["iss.meta": "off", "iss.only": "description,boards"])
            for row in try JSONTable.rows(from: data, block: "description") {
                if let name = JSONTable.string(row, "name"), let value = JSONTable.string(row, "value") {
                    description[name] = value
                }
            }
            if let code = description["SECID"], code != secid {
                throw NetworkFailure.decoding("ISS вернул паспорт другого инструмента.")
            }
            if selected == nil {
                let boards = try JSONTable.rows(from: data, block: "boards").filter {
                    JSONTable.string($0, "market") == market && JSONTable.string($0, "engine") == "stock"
                }
                let primary = boards.first { JSONTable.int($0, "is_primary") == 1 }
                selected = JSONTable.string(primary ?? (boards.count == 1 ? boards[0] : [:]), "boardid")
            }
        }
        guard let selected, selected.range(of: #"^[A-Za-z0-9_]{1,16}$"#, options: .regularExpression) != nil else {
            throw NetworkFailure.decoding("Основной режим торгов \(secid) не найден. Проверьте рынок и выбранный инструмент.")
        }
        return (selected, description)
    }

    private func validateIdentity(_ row: [String: Any], secid: String, board: String) throws {
        guard (JSONTable.string(row, "SECID") ?? secid) == secid, (JSONTable.string(row, "BOARDID") ?? board) == board else {
            throw NetworkFailure.decoding("ISS вернул данные другой бумаги или режима торгов.")
        }
    }

    private func get(path: String, query: [String: String]) async throws -> Data {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: components.url!)
        request.setValue(MoexHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await http.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (500...599).contains(code) {
                throw NetworkFailure.http(code, "Шлюз или сервер MOEX ISS не вернул данные. Проверьте подключение к сети и повторите запрос позже.")
            }
            guard (200..<300).contains(code) else {
                throw NetworkFailure.http(code, "MOEX ISS не вернул данные")
            }
            return data
        } catch let failure as NetworkFailure {
            throw failure
        } catch {
            throw NetworkFailure.classify(error)
        }
    }

    private func ofzNumber(_ query: String) -> String? {
        let pattern = #"^(?:ОФЗ|OFZ)?\s*-?\s*(?:П[ДК]|ИН|PD|PK|IN)?\s*(\d{5})$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(query.startIndex..<query.endIndex, in: query)
        guard let match = regex.firstMatch(in: query, range: range), let number = Range(match.range(at: 1), in: query) else { return nil }
        return String(query[number])
    }

    private func currencyCode(_ value: String?) -> String? {
        value == "SUR" ? "RUB" : value
    }

    private func tradeTime(_ value: String?) -> String? {
        guard let value else { return nil }
        let time = value.count >= 19 ? String(value.dropFirst(11).prefix(8)) : value
        guard time.range(of: #"^(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]$"#, options: .regularExpression) != nil else { return nil }
        return time
    }

    private func cleanDate(_ value: String?) -> String? {
        guard let value, value.count >= 10, !value.hasPrefix("0000") else { return nil }
        let day = String(value.prefix(10))
        guard let parsed = DateStamp.parse(day), DateStamp.day.string(from: parsed) == day else { return nil }
        return day
    }
}
