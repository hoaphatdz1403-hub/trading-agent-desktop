import Foundation
import SQLite3

@main
struct ApplicationChecks {
    @MainActor
    static func main() async throws {
        try checkTransportScope()
        try await MarketChecks.run()
        print("OK  Market data, pagination and dates")
        try await ReportChecks.run()
        print("OK  Demo instruments, graphs and trends")
        try await EngineChecks.run()
        print("OK  Analysis, simulated API, budget and revisions")
        try await ProviderChecks.run()
        print("OK  Model APIs, local inference, accounting and credential isolation")
        try await ResearchChecks.run()
        print("OK  Dated public research sources and offline parsing")
        try ExportChecks.run()
        print("OK  Word and Excel exports")
        try await downloadChecks()
        print("OK  One-click downloads, repeat, automatic export, save as and error recovery")
        try checkConfiguration()
        print("OK  Profile selection, routing, price calculation and persistence")
        try await interfaceChecks()
        print("OK  Selection, cancellation, questions and history")
    }

    @MainActor
    private static func downloadChecks() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("Downloads/Trading Agent", isDirectory: true)
        let engine = AnalysisEngine(moex: MoexISSClient(http: Offline()), yahoo: YahooFinanceClient(http: Offline()),
                                    keyProvider: { preconditionFailure("Unexpected key access") })
        let store = try RunStore(inMemory: true)
        let model = AppModel(engine: engine, store: store, downloadDirectory: folder, keyIsPresent: { false })
        func finished() async throws -> URL {
            for _ in 0..<500 where model.isRunning || model.exporting { try await Task.sleep(nanoseconds: 10_000_000) }
            guard case .saved(let url) = model.exportNotice, !model.exporting, !model.isRunning else {
                preconditionFailure("No download: \(String(describing: model.exportNotice))")
            }
            let data = try Data(contentsOf: url)
            precondition(data.starts(with: [80, 75]) && data.count > 512)
            return url
        }
        model.format = .xlsx
        model.openDemoOFZ()
        let first = try await finished()
        precondition(first.deletingLastPathComponent().path == folder.path && first.pathExtension == "xlsx")
        precondition(model.format == nil && model.runs.count == 1)
        let marker = Data("Existing document".utf8)
        try marker.write(to: first)
        model.downloadReport(.xlsx)
        model.startAnalysis()
        let again = try await finished()
        let previous = try Data(contentsOf: first)
        precondition(again != first && again.lastPathComponent.hasSuffix(" (2).xlsx") && previous == marker)
        precondition(model.runs.count == 1)
        model.downloadReport(.docx)
        let word = try await finished()
        precondition(word.pathExtension == "docx")
        let target = root.appendingPathComponent("Своё имя.docx")
        model.downloadReport(.docx, to: target)
        let custom = try await finished()
        precondition(custom == target)
        model.downloadReport(.xlsx, to: target.appendingPathComponent("impossible.xlsx"))
        for _ in 0..<500 where model.exporting { try await Task.sleep(nanoseconds: 10_000_000) }
        guard case .failed(let message) = model.exportNotice, message.contains("Сохранить как") else {
            preconditionFailure("Write failure was not shown")
        }
        model.downloadReport(.docx)
        _ = try await finished()
        model.newRun()
        precondition(model.exportNotice == nil && model.selectedRun == nil)
        let files = try fm.contentsOfDirectory(atPath: folder.path)
        precondition(files.count == 4 && files.allSatisfy { !$0.hasPrefix(".") })
    }

    private static func checkConfiguration() throws {
        var plan = ModelConfiguration()
        var local = ModelProfile(provider: .ollama)
        local.model = "example-local"
        plan.upsert(local, makePrimary: false)
        plan.overrides[.bull] = local.id
        precondition(plan.valid && plan.primary == .legacyXAI)
        let cost = plan.estimate(for: [.bull, .bear, .neutral])
        precondition(cost == 0.024)
        let data = try JSONEncoder().encode(plan)
        let decoded = try JSONDecoder().decode(ModelConfiguration.self, from: data)
        precondition(decoded == plan && decoded.resolved[.bull] == local)
        plan.primaryID = local.id
        precondition(plan.estimate(for: AgentRole.analysisChain) == 0)
        plan.remove(local.id)
        precondition(plan.valid && plan.overrides.isEmpty && plan.primary == .legacyXAI)
    }

    private static func checkTransportScope() throws {
        var req = URLRequest(url: URL(string: "https://iss.moex.com/iss/index.json")!)
        let url = try MoexHTTPClient.validate(req)
        precondition(url == req.url)
        for address in ["https://api.grok.com/v1/responses", "http://iss.moex.com/iss/index.json",
                        "https://iss.moex.com.invalid/iss/index.json", "https://iss.moex.com:444/iss/index.json"] {
            let other = URLRequest(url: URL(string: address)!)
            precondition((try? MoexHTTPClient.validate(other)) == nil)
        }
        req.setValue("Bearer fake", forHTTPHeaderField: "Authorization")
        precondition((try? MoexHTTPClient.validate(req)) == nil)
        req.setValue(nil, forHTTPHeaderField: "Authorization")
        req.httpMethod = "POST"
        precondition((try? MoexHTTPClient.validate(req)) == nil)
    }

    @MainActor
    private static func idle(_ model: AppModel) async throws {
        for _ in 0..<500 where model.isRunning { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(!model.isRunning, "Operation took over five seconds")
    }

    private struct Offline: HTTPPerforming {
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            preconditionFailure("Unexpected network call")
        }
    }

    @MainActor
    private static func interfaceChecks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = AnalysisEngine(moex: MoexISSClient(http: Offline()), yahoo: YahooFinanceClient(http: Offline()),
                                    keyProvider: { preconditionFailure("Unexpected key access") })
        let store = try RunStore(directory: root)
        let model = AppModel(engine: engine, store: store, keyIsPresent: { false })
        model.searchInstrument()
        try await idle(model)
        precondition(model.selectedHit?.secid == "SU26238RMFS4")
        model.ticker = "ОФЗ"
        precondition(model.selectedHit == nil && model.hits.isEmpty)
        model.startAnalysis()
        try await idle(model)
        precondition(model.selectedRun == nil && model.hits.count == 2 && model.banner != nil)
        model.selectedHit = model.hits.first
        model.mode = .quotes
        precondition(model.selectedHit == nil && model.hits.isEmpty && model.selectedID == nil)
        model.mode = .live
        model.startAnalysis()
        precondition(model.showSettings && !model.isRunning && !model.liveReady)
        model.showSettings = false
        model.openDemoOFZ()
        // The first role's checkpoint has been delivered by the time the next role
        // starts. Cancelling before that checkpoint may legitimately save nothing.
        let firstRole = "Роль: \(AgentRole.market.title)"
        for _ in 0..<500 {
            if !model.isRunning || (model.phase.hasPrefix("Роль: ") && model.phase != firstRole) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(model.isRunning && model.phase.hasPrefix("Роль: ") && model.phase != firstRole,
                     "Expected a demo checkpoint before cancellation")
        model.cancel()
        guard let partial = model.selectedRun else { preconditionFailure("Lost cancelled report") }
        precondition(partial.status == .cancelled && !partial.agents.isEmpty && partial.versions.isEmpty)
        precondition(!model.canDiscuss(partial))
        model.editParameters()
        precondition(model.selectedRun == nil && model.ticker == "26238" && model.editingParameters)
        model.editingParameters = false
        model.ticker = "26240"
        model.startAnalysis()
        model.startAnalysis()
        try await idle(model)
        precondition(model.runs.count == 2 && model.selectedRun?.bond?.secid == "SU26240RMFS0")
        precondition(model.banner == nil)
        model.questionText = "Что будет при росте доходности?"
        model.ask()
        model.revise()
        try await idle(model)
        precondition(model.selectedRun?.questions.count == 1)
        precondition(model.selectedRun?.questions[0].answers.count == 2)
        precondition(model.selectedRun?.versions.count == 1)
        model.revise()
        try await idle(model)
        guard let run = model.selectedRun else { preconditionFailure("Missing report") }
        precondition(run.versions.count == 2)
        var audit = run
        audit.bond?.technicalDefault = true
        audit.bond?.defaulted = false
        audit.bond?.faceValue = 1000
        audit.bond?.pricePercent = 25.45
        audit.bond?.accruedInterest = 1.84
        precondition(abs((audit.bond?.fullPrice ?? 0) - 256.34) < 0.00001)
        precondition(audit.checks.contains { $0.contains("технического дефолта") })
        audit.stages = [StageEvent(role: .news, round: 1, status: "started", at: Date()),
                        StageEvent(role: .fundamentals, round: 1, status: "started", at: Date())]
        precondition(audit.checks.contains { $0.contains("раньше") || $0.contains("до завершения") })
        model.ticker = "262400"
        model.startAnalysis()
        try await idle(model)
        precondition(model.selectedRun == nil && model.banner != nil && model.runs.count == 2)
        model.market = .us
        model.ticker = "SBER"
        model.startAnalysis()
        try await idle(model)
        precondition(model.selectedRun == nil && model.runs.count == 2)
        model.market = .moex
        model.startAnalysis()
        try await idle(model)
        precondition(model.selectedRun?.stock?.symbol == "SBER" && model.selectedRun?.stock?.currency == "RUB")
        let reopened = AppModel(engine: engine, store: try RunStore(directory: root), keyIsPresent: { false })
        precondition(reopened.runs.count == 3 && reopened.selectedRun?.stock?.symbol == "SBER")
        reopened.historyQuery = "RU000A103BR0"
        precondition(reopened.filteredRuns.map(\.id) == [run.id])
        reopened.selectRun(run.id)
        precondition(reopened.selectedRun == run && reopened.market == .bonds)
        precondition(reopened.selectedRun?.versions.last?.text.contains("переписка") == true)
        precondition(reopened.questionText.isEmpty)
        let invalid = root.appendingPathComponent("Reports/bad.json")
        try Data("invalid".utf8).write(to: invalid)
        let intact = try store.loadAll()
        precondition(intact.count == 3 && !store.warnings.isEmpty)
        try checkLegacy(root: root, run: run)
    }

    @MainActor
    private static func checkLegacy(root: URL, run: AnalysisRun) throws {
        let folder = root.appendingPathComponent("legacy")
        let store = try RunStore(directory: folder)
        let url = folder.appendingPathComponent("runs.store")
        var payload = try JSONSerialization.jsonObject(with: JSONEncoder().encode(run)) as! [String: Any]
        var request = payload["request"] as! [String: Any]
        request.removeValue(forKey: "selectedBoard")
        payload["request"] = request
        let bytes = try JSONSerialization.data(withJSONObject: payload)
        let blob = bytes.map { String(format: "%02x", $0) }.joined()
        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        let sql = "CREATE TABLE ZSTOREDRUN(ZPAYLOAD BLOB); INSERT INTO ZSTOREDRUN VALUES(X'\(blob)');"
        precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let before = try Data(contentsOf: url)
        let imported = try store.loadAll()
        precondition(imported.count == 1 && imported.first?.id == run.id && imported.first?.request.selectedBoard == nil)
        try store.save(run)
        let merged = try store.loadAll()
        let after = try Data(contentsOf: url)
        precondition(merged == [run] && before == after)
    }
}
