import XCTest
@testable import TradingAgent

final class EngineTests: XCTestCase {
    func testDemoBondRunAnswersAndRevision() async throws {
        let engine = AnalysisEngine(budgetUSD: 0, keyProvider: { nil })
        let request = AnalysisRequest(
            ticker: "26238",
            market: .bonds,
            tradeDate: "2026-12-21",
            analysts: [.fundamentals, .market, .news],
            debateRounds: 2,
            riskRounds: 3,
            webSearch: true,
            mode: .demo,
            selectedSecid: "SU26238RMFS4"
        )
        var run = try await engine.run(request) { _ in }
        XCTAssertEqual(run.status, .completed)
        XCTAssertTrue(run.educational)
        XCTAssertEqual(run.agents.count, 12)
        XCTAssertEqual(run.bond?.shortName, "ОФЗ 26238")
        XCTAssertEqual(run.charts.count, 3)
        XCTAssertEqual(run.versions.count, 1)

        let turn = try await engine.answer(
            run: run,
            text: "Как изменится цена при росте доходности на один процентный пункт?",
            mode: .roles,
            roles: [.fundamentals, .market]
        )
        XCTAssertEqual(turn.answers.count, 2)
        XCTAssertTrue(turn.answers.allSatisfy { $0.text.contains("-5.00%") })
        XCTAssertFalse(turn.answers.contains { $0.text.hasPrefix("Фундаментал:") || $0.text.hasPrefix("Техник:") })
        run.questions.append(turn)
        let revised = try await engine.revise(run: run)
        XCTAssertEqual(revised.kind, "revised")
        XCTAssertTrue(revised.text.contains("переписка") || revised.text.contains("Фундаментал"))
    }

    func testLiveRunStopsWithoutKeyBeforeSpending() async {
        let engine = AnalysisEngine(budgetUSD: 1, keyProvider: { nil })
        let request = AnalysisRequest(ticker: "AAPL", market: .us, tradeDate: "2026-12-18", analysts: [.market], debateRounds: 1, riskRounds: 1, webSearch: false, mode: .live, selectedSecid: nil)
        do {
            _ = try await engine.run(request) { _ in }
            XCTFail("Живой прогон без ключа должен остановиться")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("ключ") || error.localizedDescription.contains("Yahoo") || error.localizedDescription.contains("источник") || error.localizedDescription.contains("бюджет") || error.localizedDescription.contains("ИИ"))
        }
    }

    func testUnknownDemoTickerFails() async {
        let engine = AnalysisEngine()
        let request = AnalysisRequest(ticker: "ZZZZ", market: .us, tradeDate: nil, analysts: [.market], debateRounds: 1, riskRounds: 1, webSearch: false, mode: .demo, selectedSecid: nil)
        do {
            _ = try await engine.run(request) { _ in }
            XCTFail("Неизвестный учебный тикер должен быть отклонён")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("SBER") || error.localizedDescription.contains("учебн"))
        }
    }

    @MainActor
    func testStoreRoundTripKeepsBothVersions() throws {
        let store = try RunStore(inMemory: true)
        var run = AnalysisRun(
            id: UUID(),
            createdAt: Date(),
            request: AnalysisRequest(ticker: "26238", market: .bonds, tradeDate: "2026-12-21", analysts: [.fundamentals], debateRounds: 1, riskRounds: 1, webSearch: false, mode: .demo, selectedSecid: "SU26238RMFS4"),
            status: .completed,
            progress: "Готово",
            error: nil,
            educational: true,
            dataStatus: DemoCatalog.banner,
            aiStatus: DemoCatalog.banner,
            bond: nil,
            stock: nil,
            charts: [],
            agents: [],
            versions: [
                VerdictVersion(id: UUID(), createdAt: Date(), kind: "original", stance: .research, text: "Первый", reasons: [], risks: [], gaps: [], reviewConditions: []),
                VerdictVersion(id: UUID(), createdAt: Date(), kind: "revised", stance: .research, text: "Второй", reasons: [], risks: [], gaps: [], reviewConditions: [])
            ],
            questions: [],
            callLog: [],
            estimatedCostUSD: 0
        )
        try store.save(run)
        let loaded = try store.loadAll()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded[0].versions.map(\.text), ["Первый", "Второй"])
        run.versions[1].text = "Второй"
    }
}
