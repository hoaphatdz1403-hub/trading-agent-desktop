import Foundation

struct YahooFinanceClient: Sendable {
    var http: any HTTPPerforming

    init(http: any HTTPPerforming = URLSessionHTTPClient()) {
        self.http = http
    }

    func probe() async -> SourceStatus {
        let started = Date()
        do {
            guard try await !searchShares(query: "AAPL").isEmpty else {
                throw NetworkFailure.decoding("Yahoo Finance не вернул контрольный тикер AAPL.")
            }
            return SourceStatus(
                name: "Yahoo Finance",
                connected: true,
                checkedAt: Date(),
                detail: "Источник акций США ответил.",
                latencyMs: Int(Date().timeIntervalSince(started) * 1000)
            )
        } catch {
            let failure = NetworkFailure.classify(error)
            return SourceStatus(
                name: "Yahoo Finance",
                connected: false,
                checkedAt: Date(),
                detail: failure.errorDescription ?? "Yahoo Finance недоступен",
                latencyMs: Int(Date().timeIntervalSince(started) * 1000)
            )
        }
    }

    func searchShares(query: String) async throws -> [InstrumentHit] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        do {
            let result = try await fetch(symbol: query, period: [URLQueryItem(name: "range", value: "5d")])
            guard let symbol = result.meta.symbol else { return [] }
            return [InstrumentHit(
                secid: symbol,
                shortName: result.meta.shortName ?? symbol,
                name: result.meta.longName ?? result.meta.shortName ?? symbol,
                isin: nil,
                issuer: result.meta.longName,
                board: result.meta.fullExchangeName,
                traded: result.meta.regularMarketPrice != nil
            )]
        } catch NetworkFailure.http(404, _) {
            return []
        }
    }

    func chart(symbol: String, tradeDate: String?) async throws -> (StockFacts, [PricePoint]) {
        let today = DateStamp.todayUTC()
        let asOf = tradeDate ?? today
        guard let day = DateStamp.parse(asOf), DateStamp.day.string(from: day) == asOf, asOf <= today else {
            throw NetworkFailure.decoding("Проверьте дату анализа. Она не должна быть в будущем.")
        }
        // Yahoo excludes period2. Request a full year before the selected date,
        // even for a historical analysis older than the default chart window.
        let period = asOf == today ? [URLQueryItem(name: "range", value: "2y")] : [
            URLQueryItem(name: "period1", value: String(Int(day.timeIntervalSince1970) - 400 * 86_400)),
            URLQueryItem(name: "period2", value: String(Int(day.timeIntervalSince1970) + 86_400))
        ]
        let result = try await fetch(symbol: symbol, period: period)
        let timestamps = result.timestamp ?? []
        let closes = result.indicators.quote.first?.close ?? []
        let exchangeDay = DateStamp.day.copy() as! DateFormatter
        if let zone = result.meta.exchangeTimezoneName, let timeZone = TimeZone(identifier: zone) {
            exchangeDay.timeZone = timeZone
        }
        var byDay = [String: PricePoint]()
        for (stamp, price) in zip(timestamps, closes) {
            guard let close = price, stamp > 0 else { continue }
            let date = exchangeDay.string(from: Date(timeIntervalSince1970: TimeInterval(stamp)))
            guard date <= asOf else { continue }
            byDay[date] = PricePoint(date: date, close: close, yield: nil)
        }
        // A missing or stale live timestamp must not turn a close into a quote
        // dated 1970, nor replace a more recent closing price.
        if asOf == today, let price = result.meta.regularMarketPrice,
           let stamp = result.meta.regularMarketTime, stamp > 0 {
            let date = exchangeDay.string(from: Date(timeIntervalSince1970: TimeInterval(stamp)))
            if date <= asOf && date >= (byDay.keys.max() ?? "") {
                byDay[date] = PricePoint(date: date, close: price, yield: nil)
            }
        }
        let usable = byDay.values.sorted { $0.date < $1.date }
        guard let last = usable.last else {
            throw NetworkFailure.decoding("Нет цены \(symbol) на дату \(asOf) или раньше")
        }
        let facts = StockFacts(
            symbol: result.meta.symbol ?? symbol,
            name: result.meta.longName ?? result.meta.shortName ?? symbol,
            currency: result.meta.currency,
            price: last.close,
            priceDate: last.date,
            priceSource: "Yahoo Finance chart",
            previousClose: usable.dropLast().last?.close,
            dataDelayNote: "Котировка Yahoo Finance. Для прошедшей даты берётся закрытие этого дня или ближайшего предыдущего.",
            educational: false
        )
        return (facts, usable)
    }

    private func fetch(symbol: String, period: [URLQueryItem]) async throws -> YahooResult {
        let cleaned = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard cleaned.range(of: #"^[A-Z0-9][A-Z0-9.\-]{0,14}$"#, options: .regularExpression) != nil else {
            throw NetworkFailure.decoding("Тикер США: латинские буквы и цифры, например AAPL")
        }
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(cleaned)")!
        components.queryItems = period + [
            URLQueryItem(name: "interval", value: "1d"),
            URLQueryItem(name: "events", value: "div")
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Mozilla/5.0 TradingAgentMac/0.2", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await http.data(for: request)
        } catch {
            throw NetworkFailure.classify(error)
        }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw NetworkFailure.http(code, code == 429 ? "Yahoo Finance ограничил частоту запросов" : "Yahoo Finance не вернул котировки")
        }
        guard let decoded = try? JSONDecoder().decode(YahooChartResponse.self, from: data) else {
            throw NetworkFailure.decoding("Yahoo Finance вернул данные неизвестного формата.")
        }
        if let error = decoded.chart.error?.description, !error.isEmpty {
            throw NetworkFailure.decoding(error)
        }
        guard let result = decoded.chart.result?.first else {
            throw NetworkFailure.decoding("Тикер \(cleaned) не найден у Yahoo Finance")
        }
        if let returned = result.meta.symbol, returned.uppercased() != cleaned {
            throw NetworkFailure.decoding("Yahoo Finance вернул другой тикер вместо \(cleaned).")
        }
        return result
    }
}

private struct YahooChartResponse: Decodable {
    var chart: YahooChart
}

private struct YahooChart: Decodable {
    var result: [YahooResult]?
    var error: YahooError?
}

private struct YahooError: Decodable {
    var description: String?
}

private struct YahooResult: Decodable {
    var meta: YahooMeta
    var timestamp: [Int]?
    var indicators: YahooIndicators
}

private struct YahooMeta: Decodable {
    var symbol: String?
    var currency: String?
    var longName: String?
    var shortName: String?
    var regularMarketPrice: Double?
    var regularMarketTime: Int?
    var exchangeTimezoneName: String?
    var fullExchangeName: String?
}

private struct YahooIndicators: Decodable {
    var quote: [YahooQuote]
}

private struct YahooQuote: Decodable {
    var close: [Double?]?
}
