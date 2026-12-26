import Foundation

// Opt-in test. Exercise the same search, transport, parsing, chart and report
// paths as the app, without touching saved reports or using a model API.
@main
struct MoexSmoke {
    @MainActor static func main() async {
        do {
            try await checkQuotes()
        } catch {
            FileHandle.standardError.write(Data("MOEX ISS: \(error.localizedDescription)\n".utf8))
            exit(EXIT_FAILURE)
        }
    }

    @MainActor static func checkQuotes() async throws {
        _ = try MoexHTTPClient.checkedRoot(Bundle.main.url(forResource: "MoexRoot", withExtension: "crt"))
        print("MOEX ISS · автоматическое подключение · SHA-256 CA OK")
        let engine = AnalysisEngine(keyProvider: { nil })
        let model = AppModel(engine: engine, store: try RunStore(inMemory: true), keyIsPresent: { false })
        model.mode = .quotes
        let instruments: [(Market, String, String, String)] = [
            (.bonds, "SU26238RMFS4", "TQOB", "RU000A1038V6"),
            (.moex, "SBER", "TQBR", "RU0009029540")
        ]
        var failures: [String] = []
        for (market, secid, board, isin) in instruments {
            model.market = market
            model.startAnalysis()
            let deadline = ContinuousClock.now + .seconds(150)
            while model.isRunning {
                if ContinuousClock.now >= deadline {
                    throw NetworkFailure.transport("Нет ответа для \(secid) за 150 с.")
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard let run = model.selectedRun, run.request.market == market, run.request.mode == .quotes,
                  run.status == .completed, !run.educational, run.callLog.isEmpty, run.estimatedCostUSD == 0,
                  (run.bond?.secid ?? run.stock?.symbol) == secid, (run.bond?.board ?? run.stock?.board) == board,
                  (run.bond?.isin ?? run.stock?.isin) == isin,
                  let price = run.bond?.pricePercent ?? run.stock?.price, price > 0,
                  let day = run.bond?.priceDate ?? run.stock?.priceDate,
                  let source = run.bond?.priceSource ?? run.stock?.priceSource, (source.hasPrefix("MOEX ISS") || source.contains("TradeAlmanac") || source.contains("Т-Инвестиции")),
                  run.charts.map(\.months).sorted() == [3, 6, 12],
                  run.charts.allSatisfy({ $0.points.last?.close == price && $0.points.last?.date == day }) else {
                failures.append("\(secid) · \(model.banner ?? "Проверьте данные инструмента и графики.")")
                continue
            }
            let timestamp = DisplayValue.quoteTime(day, run.bond?.tradeTime ?? run.stock?.tradeTime)
            let unit = market == .bonds ? "% номинала" : "₽"
            print("Источник · " + source)
            if let directory = ProcessInfo.processInfo.environment["TRADING_AGENT_TEST_EXPORTS"] {
                for format in [ReportFormat.docx, .xlsx] {
                    let file = URL(fileURLWithPath: directory).appendingPathComponent(secid + "." + format.rawValue)
                    guard !FileManager.default.fileExists(atPath: file.path) else {
                        throw NetworkFailure.transport("Для теста укажите пустую папку.")
                    }
                    try ReportExporter.write(run, format: format, to: file)
                }
            }
            print("OK \(secid) · \(isin) · \(source) · \(timestamp) · \(price) \(unit) · \(run.charts.map { $0.points.count })")
        }
        if !failures.isEmpty { throw NetworkFailure.decoding(failures.joined(separator: "\n")) }
    }
}
