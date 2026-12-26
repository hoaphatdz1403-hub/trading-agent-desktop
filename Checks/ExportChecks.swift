import Foundation

enum ExportChecks {
    static func sample() -> AnalysisRun {
        let date = DateStamp.parse("2026-12-21")!
        let request = AnalysisRequest(ticker: "26238", market: .bonds, tradeDate: "2026-12-21",
                                      analysts: [.market], debateRounds: 1, riskRounds: 1, webSearch: false,
                                      mode: .demo, selectedSecid: "SU26238RMFS4", modelLabel: "Учебная логика", budgetUSD: 0)
        let (bond, history) = DemoCatalog.bond(secid: "SU26238RMFS4", tradeDate: "2026-12-21", debateRounds: 1, riskRounds: 1)
        let agent = AgentOutput(role: .market, status: "готово", model: "Учебная логика", sources: ["Источник A & B"],
                                stance: .research, confidence: nil, horizon: nil, summary: "Динамика", arguments: [],
                                body: "Разобрана динамика цены за год.\nПроверка границ < 100 и > 0.", failedModels: [])
        let versions = ["Оценка до уточнения", "После уточнения учитывается срок погашения."].map {
            VerdictVersion(id: UUID(), createdAt: date, kind: "test", stance: .research, text: $0,
                           reasons: ["Данные учебного ряда"], risks: ["Изменение ставок"], gaps: [], reviewConditions: [])
        }
        let turn = QuestionTurn(id: UUID(), createdAt: date, text: "=1+2\nУчитывался ли срок погашения?", mode: .roles,
                                roles: [.market], answers: [AgentAnswer(id: UUID(), role: .market,
                                text: "Ответ на вопрос\u{1} с символами XML & < >.", model: agent.model)], conductorSummary: nil)
        let log = CallLogEntry(id: UUID(), at: date, role: "market", model: agent.model, status: "ok", detail: "Без расходов")
        let item = ResearchItem(analyst: .news, title: "Учебный обзор", url: "https://example.org/?a=1&b=2",
                                date: "2026-12-20", publisher: "Учебное издание", excerpt: "Пример публикации")
        return AnalysisRun(id: UUID(), createdAt: date, request: request, status: .completed, progress: "Готово",
                           error: nil, educational: true, dataStatus: "Учебные данные", aiStatus: "Без вызова ИИ",
                           bond: bond, stock: nil, charts: BondMath.chartWindows(history: history, tradeDate: "2026-12-21"),
                           agents: [agent], versions: versions, questions: [turn], callLog: [log], estimatedCostUSD: 0,
                           research: [item])
    }

    static func run() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let report = sample()
        for format in ReportFormat.allCases {
            let file = dir.appendingPathComponent("Отчёт 26238.\(format.rawValue)")
            try ReportExporter.write(report, format: format, to: file)
            // Unzip each member and verify it independently. Missing parts, invalid CRC,
            // unescaped markup and dropping follow-ups are all regressions.
            let paths = try unpack(file, ["-Z1"]).split(separator: "\n")
            precondition(paths.contains("[Content_Types].xml") && paths.contains("_rels/.rels"))
            precondition(paths.contains(format == .docx ? "word/document.xml" : "xl/workbook.xml"))
            var xml = ""
            for path in paths {
                let pattern = path == "[Content_Types].xml" ? #"\[Content_Types\].xml"# : String(path)
                let part = try unpack(file, ["-p"], member: pattern)
                let parser = XMLParser(data: Data(part.utf8))
                precondition(parser.parse(), "Invalid export member \(path)")
                xml += part
            }
            for marker in ["SU26238RMFS4", "Оценка до уточнения", "После уточнения", "Ответ на вопрос",
                           "Учебный обзор", "https://example.org/?a=1&amp;b=2", "Без расходов",
                           "Источник A &amp; B", "=1+2", ReportExporter.disclaimer] {
                precondition(xml.contains(marker), "Missing \(marker) in \(format.rawValue)")
            }
            precondition(!xml.contains("<f>"))
            precondition(xml.contains("Оценка расходов, USD") && !xml.contains("Расход лимита, USD"))
            try checkSubscriptions(format: format, file: file)
        }
    }

    private static func checkSubscriptions(format: ReportFormat, file: URL) throws {
        var report = sample()
        report.educational = false
        report.request.mode = .live
        report.charts = []
        let first = CallLogEntry(id: UUID(), at: report.createdAt, role: "market", model: "Demo",
                                 status: "ok", detail: "По подписке", subscription: "OpenCode Go",
                                 inputTokens: 12340, outputTokens: 5400, allowanceUSD: 0.125)
        let second = CallLogEntry(id: UUID(), at: report.createdAt, role: "trader", model: "Demo",
                                  status: "ok", detail: "По подписке", subscription: "OpenCode Go",
                                  inputTokens: 5, outputTokens: 32, allowanceUSD: 0.0625)
        report.callLog = [first, second]
        let summary = format == .docx ? "word/document.xml" : "xl/worksheets/sheet1.xml"
        try ReportExporter.write(report, format: format, to: file)
        let plan = try unpack(file, ["-p"], member: summary)
        precondition(plan.contains("Проверка анализа"))
        if format == .docx { precondition(plan.contains("<w:shd w:val=\"clear\"")) }
        precondition(plan.contains("OpenCode Go") && plan.contains("Расход лимита, USD"))
        precondition(plan.contains("12345") && plan.contains("5432"))
        precondition(plan.contains(format == .docx ? "0,1875" : "<v>0.1875</v>"))
        precondition(!plan.contains("Оценка расходов, USD") && !plan.contains("Расходы вне подписки, USD"))
        precondition(!plan.contains(ReportExporter.partialUsageNotice))

        report.callLog.append(CallLogEntry(id: UUID(), at: report.createdAt, role: "market", model: "Demo",
                                           status: "ok", detail: "По подписке", subscription: "OpenCode Go"))
        report.callLog.append(CallLogEntry(id: UUID(), at: report.createdAt, role: "market", model: "Demo",
                                           status: "ok", detail: "По подписке", subscription: "NanoGPT",
                                           inputTokens: 2233, outputTokens: 51))
        report.callLog.append(CallLogEntry(id: UUID(), at: report.createdAt, role: "trader", model: "Demo",
                                           status: "ok", detail: String(repeating: "Ответ API ", count: 120),
                                           inputTokens: 76543, outputTokens: 4321))
        report.estimatedCostUSD = 0.4375
        try ReportExporter.write(report, format: format, to: file)
        let mixed = try unpack(file, ["-p"], member: summary)
        precondition(mixed.contains(ReportExporter.partialUsageNotice) && mixed.contains("Расходы вне подписки, USD"))
        precondition(mixed.contains("12345") && mixed.contains("5432") && mixed.contains("NanoGPT") && mixed.contains("2233"))
        precondition(mixed.contains(format == .docx ? "0,4375" : "<v>0.4375</v>"))
        if format == .xlsx {
            let sheets = try unpack(file, ["-p"], member: "xl/worksheets/sheet*.xml")
            precondition(sheets.contains("<v>12340.0</v>") && sheets.contains("<v>0.0625</v>"))
            precondition(sheets.components(separatedBy: "<v>76543.0</v>").count == 2)
        }
    }

    private static func unpack(_ file: URL, _ flags: [String], member: String? = nil) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = flags + [file.path] + [member].compactMap { $0 }
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)
        return String(decoding: data, as: UTF8.self)
    }
}
