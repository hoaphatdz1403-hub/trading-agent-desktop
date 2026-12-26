import Foundation

enum ReportFormat: String, CaseIterable, Identifiable {
    case docx, xlsx
    var id: String { rawValue }
}

/// Builds both Office formats exclusively from the saved snapshot, including follow-ups.
enum ReportExporter {
    static let modelNotice = "Вывод модели может содержать ошибки. Сверяйте числа с котировками и графиками, а утверждения с источниками."
    static let subscriptionNotice = "Расход лимита по этому отчёту учитывается отдельно от оплаты за вызовы вне подписки. Остаток лимита и возможные доплаты проверяйте у провайдера."
    static let partialUsageNotice = "Итоги неполные. Провайдер передал данные только для части вызовов."
    static let disclaimer = "Аналитика данных. Не является индивидуальной инвестиционной рекомендацией."

    static var downloads: URL {
        let fm = FileManager.default
        let home = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        return home.appendingPathComponent("Trading Agent", isDirectory: true)
    }

    static func filename(_ run: AnalysisRun, format: ReportFormat, copy: Int = 1) -> String {
        let code = run.bond?.shortName ?? run.stock?.symbol ?? run.request.ticker
        let day = run.bond?.priceDate ?? run.stock?.priceDate ?? DateStamp.day.string(from: run.createdAt)
        let suffix = copy > 1 ? " (\(copy))" : ""
        let name = "\(code) · \(day)".components(separatedBy: CharacterSet(charactersIn: "/:\\")
            .union(.controlCharacters)).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        // Leave space for the extension, duplicate suffix and atomic-write temp names.
        var base = ""
        for c in name {
            if base.utf8.count + String(c).utf8.count > 180 { break }
            base.append(c)
        }
        return (base.isEmpty ? "Отчёт" : base) + suffix + "." + format.rawValue
    }

    // Stage beside the destination. A failed or repeated download must not
    // replace an earlier document, including one the user has edited.
    static func download(_ run: AnalysisRun, format: ReportFormat, directory: URL = downloads) throws -> URL {
        guard directory.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temp = directory.appendingPathComponent(".\(UUID().uuidString).\(format.rawValue)")
        defer { try? fm.removeItem(at: temp) }
        try write(run, format: format, to: temp)
        for index in 1...10000 {
            let url = directory.appendingPathComponent(filename(run, format: format, copy: index))
            do {
                try fm.moveItem(at: temp, to: url)
                return url
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    static func write(_ run: AnalysisRun, format: ReportFormat, to url: URL) throws {
        guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let report = Report(run: run)
        let files = format == .docx ? report.word() : report.excel()
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: folder) }
        for (name, xml) in files {
            let file = folder.appendingPathComponent(name)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((declaration + xml).utf8).write(to: file)
        }
        // File names are internal constants. Neither report contents nor the destination
        // are passed to a shell. Never replace an existing file with an incomplete ZIP.
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = folder
        zip.environment = ["LC_ALL": "C"]
        zip.arguments = ["-q", "-X", "report.zip"] + files.keys.sorted()
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationReason == .exit, zip.terminationStatus == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try Data(contentsOf: folder.appendingPathComponent("report.zip"))
        try output.write(to: url, options: .atomic)
    }
}

private let declaration = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
private let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
private let wordNS = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
private let sheetNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

private func escaped(_ value: String) -> String {
    let clean = value.unicodeScalars.filter {
        $0 == "\n" || $0 == "\r" || $0 == "\t" || ($0.value >= 32 && $0.value != 0xFFFE && $0.value != 0xFFFF)
    }
    return String(clean).replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

private func webLink(_ text: String) -> String? {
    guard let url = URL(string: text), ["https", "http"].contains(url.scheme?.lowercased()),
          url.host != nil, url.user == nil, url.password == nil else { return nil }
    return url.absoluteString
}

private func relationships(_ links: [(String, String)]) -> String {
    let body = links.enumerated().map { i, link in
        let extra = link.0 == "hyperlink" ? " TargetMode=\"External\"" : ""
        return #"<Relationship Id="rId\#(i + 1)" Type="\#(office)/\#(link.0)" Target="\#(escaped(link.1))"\#(extra)/>"#
    }.joined()
    return #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\#(body)</Relationships>"#
}

private func package(_ main: String, parts: [(String, String)]) -> [String: String] {
    let types = parts.map {
        #"<Override PartName="/\#($0.0)" ContentType="application/vnd.openxmlformats-officedocument.\#($0.1)+xml"/>"#
    }.joined()
    return [
        "[Content_Types].xml": """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>\(types)</Types>
        """,
        "_rels/.rels": relationships([("officeDocument", main)])
    ]
}

private enum Cell: ExpressibleByStringLiteral {
    case text(String), number(Double), day(String), missing
    init(stringLiteral value: String) { self = .text(value) }
    init(_ value: String?) { self = .text(DisplayValue.text(value)) }
    init(_ value: Double?) {
        if let value, value.isFinite { self = .number(value) } else { self = .missing }
    }
    var label: String {
        switch self {
        case let .day(v), let .text(v): return v
        case let .number(n):
            let digits = abs(n) < 0.0001 ? 8 : (abs(n) < 1 ? 6 : 4)
            return n.formatted(.number.locale(Locale(identifier: "ru_RU")).grouping(.never).precision(.fractionLength(0...digits)))
        case .missing: return "нет данных"
        }
    }
}

private struct Report {
    let run: AnalysisRun
    var mode: String { run.educational ? "Учебные данные · без вызова ИИ" : run.request.mode.title }
    var instrument: String { run.bond?.shortName ?? run.stock?.symbol ?? run.request.ticker }
    var priceLabel: String { run.bond != nil ? "Цена, % номинала" : "Цена, \(DisplayValue.text(run.stock?.currency))" }
    var facts: [[Cell]] {
        if let b = run.bond {
            return [
                ["Код выпуска", Cell(b.secid)], ["ISIN", Cell(b.isin ?? run.request.selectedISIN)],
                ["Эмитент", Cell(b.issuer ?? run.request.selectedIssuer)], ["Режим торгов", Cell(b.board ?? run.request.selectedBoard)],
                ["Дата и время цены", Cell(DisplayValue.quoteTime(b.priceDate, b.tradeTime))],
                [Cell(priceLabel), Cell(b.pricePercent)], ["Доходность, %", Cell(b.yieldPercent)],
                ["Событие доходности", Cell(b.yieldEvent)], ["Номинал", Cell(b.faceValue)],
                ["Валюта номинала", Cell(b.currency)], ["НКД", Cell(b.accruedInterest)],
                ["Ставка купона, %", Cell(b.couponPercent)], ["Сумма купона", Cell(b.couponValue)],
                ["Следующая выплата", Cell(b.nextCoupon)], ["Оферта", Cell(b.offerDate)], ["Погашение", Cell(b.maturity)],
                ["Дюрация, дни", Cell(b.durationDays)], ["Модифицированная дюрация, годы", Cell(b.modifiedDuration)],
                ["G-спред, б.п.", Cell(b.gSpread)], ["Z-спред, б.п.", Cell(b.zSpread)]
            ]
        }
        guard let s = run.stock else { return [] }
        var rows: [[Cell]] = [
            ["Тикер", Cell(s.symbol)], ["Название", Cell(s.name)], ["ISIN", Cell(s.isin ?? run.request.selectedISIN)],
            ["Режим торгов", Cell(s.board ?? run.request.selectedBoard)],
            ["Дата и время цены", Cell(DisplayValue.quoteTime(s.priceDate, s.tradeTime))],
            [Cell(priceLabel), Cell(s.price)], ["Предыдущее закрытие", Cell(s.previousClose)]
        ]
        if let price = s.price, let previous = s.previousClose, previous > 0 {
            rows.append(["Изменение, %", Cell((price / previous - 1) * 100)])
        }
        return rows
    }

    func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.timeZone = TimeZone(identifier: "Europe/Moscow")
        formatter.dateFormat = "dd.MM.yyyy HH:mm 'МСК'"
        return formatter.string(from: date)
    }

    var details: [[Cell]] {
        var rows: [[Cell]] = [
            ["Дата отчёта", Cell(stamp(run.createdAt))], ["Рынок", Cell(run.request.market.title)],
            ["Режим", Cell(mode)], ["Запрос", Cell(run.request.ticker)],
            ["Дата запроса данных", Cell(run.request.tradeDate ?? "На момент запуска")],
            ["Источник цены", Cell(run.bond?.priceSource ?? run.stock?.priceSource)],
            ["Условия получения данных", Cell(run.bond?.dataDelayNote ?? run.stock?.dataDelayNote)],
            ["Статус данных", Cell(run.dataStatus)], ["Обработка", Cell(run.aiStatus)]
        ]
        let subscriptions = run.subscriptionUsage
        if subscriptions.isEmpty {
            rows.append(["Оценка расходов, USD", Cell(run.estimatedCostUSD)])
        } else {
            if run.hasUsageOutsidePlan {
                rows.append(["Расходы вне подписки, USD", Cell(run.estimatedCostUSD)])
            }
            for usage in subscriptions {
                rows += [["Подписка", Cell(usage.name)], ["Вызовов по подписке", .number(Double(usage.count))],
                         ["Входные токены", Cell(usage.inputTokens)], ["Выходные токены", Cell(usage.outputTokens)],
                         ["Расход лимита, USD", Cell(usage.allowanceUSD)]]
                if usage.partial { rows.append(["Полнота данных", Cell(ReportExporter.partialUsageNotice)]) }
            }
            rows.append(["Учёт подписки", Cell(ReportExporter.subscriptionNotice)])
        }
        if let label = run.request.modelLabel { rows.append(["Модель", Cell(label)]) }
        if let budget = run.request.budgetUSD {
            if subscriptions.isEmpty { rows.append(["Бюджет, USD", Cell(budget)]) }
            else if budget > 0 { rows.append(["Бюджет вне подписки, USD", Cell(budget)]) }
        }
        if !run.agents.isEmpty {
            rows += [["Аналитики", Cell(run.request.analysts.map(\.title).joined(separator: ", "))],
                     ["Раунды дебатов", .number(Double(run.request.debateRounds))],
                     ["Раунды риска", .number(Double(run.request.riskRounds))]]
        }
        rows.append(["Проверка анализа", Cell(run.checkSummary)])
        if let b = run.bond {
            rows.append(["Цена с НКД", Cell(b.fullPrice)])
            rows.append(["Статус выпуска", Cell(b.defaultDescription)])
        }
        for note in run.checks { rows.append(["Обратите внимание", Cell(note)]) }
        if let profile = run.request.xSearchProfile {
            rows.append(["Поиск в X · вне бюджета", Cell(profile.model + " · " + run.xPrice)])
        }
        return rows
    }

    var trends: [[Cell]] {
        var rows: [[Cell]] = []
        for window in run.charts {
            for (metric, fit) in [("Цена", window.priceTrend), ("Доходность", window.yieldTrend)] {
                guard let fit else { continue }
                rows.append([.number(Double(window.months)), Cell(metric), .day(fit.startDate), .day(fit.endDate),
                             .number(Double(fit.sampleCount)), Cell(fit.slopePerDay), Cell(fit.rSquared), Cell(fit.sigma * 2)])
            }
        }
        return rows
    }
    var trendHeader: [String] { ["Мес.", "Показатель", "Начало", "Конец", "Точек", "Наклон в день", "R²", "±2σ"] }

    var sessions: [[Cell]] {
        // Windows overlap. Emit each session once, preserving separate price and yield gaps.
        var days: [String: PricePoint] = [:]
        for window in run.charts.sorted(by: { $0.months > $1.months }) {
            for p in window.points {
                let old = days[p.date]
                days[p.date] = PricePoint(date: p.date, close: p.close ?? old?.close, yield: p.yield ?? old?.yield)
            }
        }
        return days.values.sorted(by: { $0.date < $1.date }).map { point in
            var cells: [Cell] = [.day(point.date), Cell(point.close)]
            if run.bond != nil { cells.append(Cell(point.yield)) }
            return cells
        }
    }
    var sessionHeader: [String] {
        run.bond == nil ? ["Дата", priceLabel] : ["Дата", "Цена, %", "Доходность, %"]
    }

    var calls: [[Cell]] {
        run.callLog.map { log in
            [Cell(stamp(log.at)), Cell(AgentRole(rawValue: log.role)?.title ?? log.role),
             Cell(log.model), Cell(log.status), Cell(log.detail)]
        }
    }

    func verdict(_ v: VerdictVersion) -> [(String, String)] {
        let items = [("Основания", v.reasons), ("Риски", v.risks), ("Пробелы в данных", v.gaps),
                     ("Условия пересмотра", v.reviewConditions)]
        return [("Вывод", v.text)] + items.filter { !$0.1.isEmpty }.map { ($0.0, $0.1.joined(separator: "\n")) }
    }

    func recipients(_ turn: QuestionTurn) -> String {
        switch turn.mode {
        case .roles: return turn.roles.map(\.title).joined(separator: ", ")
        case .all: return "Все агенты"
        case .conductor: return "По выбору дирижёра"
        }
    }
}

// MARK: - Word

private extension Report {
    func paragraph(_ value: String, _ style: String = "Normal") -> String {
        let lines = value.components(separatedBy: .newlines).map {
            #"<w:t xml:space="preserve">\#(escaped($0))</w:t>"#
        }.joined(separator: "<w:br/>")
        return #"<w:p><w:pPr><w:pStyle w:val="\#(style)"/></w:pPr><w:r>\#(lines)</w:r></w:p>"#
    }

    func table(_ titles: [String], _ widths: [Int], _ rows: [[Cell]]) -> String {
        guard !rows.isEmpty else { return "" }
        let border = ["top", "left", "bottom", "right", "insideH", "insideV"].map {
            #"<w:\#($0) w:val="single" w:sz="4" w:color="D9D9D9"/>"#
        }.joined()
        let grid = widths.map { #"<w:gridCol w:w="\#($0)"/>"# }.joined()
        var xml = """
        <w:tbl><w:tblPr><w:tblW w:w="9600" w:type="dxa"/><w:tblBorders>\(border)</w:tblBorders>
        <w:tblLayout w:type="fixed"/><w:tblCellMar><w:top w:w="46" w:type="dxa"/><w:left w:w="85" w:type="dxa"/>
        <w:bottom w:w="46" w:type="dxa"/><w:right w:w="85" w:type="dxa"/></w:tblCellMar></w:tblPr>
        <w:tblGrid>\(grid)</w:tblGrid>
        """
        for (i, row) in ([titles.map { Cell.text($0) }] + rows).enumerated() {
            let color = i == 0 ? "183C5A" : (i.isMultiple(of: 2) ? "F0F5F8" : "FFFFFF")
            xml += "<w:tr><w:trPr><w:cantSplit/>"
            if i == 0 { xml += "<w:tblHeader/>" }
            xml += "</w:trPr>"
            for (j, cell) in row.enumerated() {
                var style = "Value"
                if case .number = cell { style = widths.count > 2 ? "Number" : "Value" }
                if i == 0 { style = "Column" }
                xml += """
                <w:tc><w:tcPr><w:tcW w:w="\(widths[j])" w:type="dxa"/><w:shd w:val="clear" w:fill="\(color)"/>
                <w:vAlign w:val="center"/></w:tcPr>\(paragraph(cell.label, style))</w:tc>
                """
            }
            xml += "</w:tr>"
        }
        return xml + "</w:tbl>"
    }

    var wordStyles: String {
        func style(_ id: String, _ size: Int, _ color: String = "000000", bold: Bool = false,
                   before: Int = 0, after: Int = 0, keep: Bool = false, align: String = "left") -> String {
            let outline = id == "Heading1" ? "<w:outlineLvl w:val=\"0\"/>" : (id == "Heading2" ? "<w:outlineLvl w:val=\"1\"/>" : "")
            return """
            <w:style w:type="paragraph" w:styleId="\(id)" \(id == "Normal" ? "w:default=\"1\"" : "")>
            <w:name w:val="\(id)"/><w:pPr>\(keep ? "<w:keepNext/>" : "")<w:widowControl/>
            <w:spacing w:before="\(before)" w:after="\(after)" w:line="260" w:lineRule="auto"/>
            <w:jc w:val="\(align)"/>\(outline)</w:pPr><w:rPr>
            <w:rFonts w:ascii="Arial" w:hAnsi="Arial"/>\(bold ? "<w:b/>" : "")<w:color w:val="\(color)"/>
            <w:sz w:val="\(size)"/><w:lang w:val="ru-RU"/></w:rPr></w:style>
            """
        }
        return """
        <w:styles xmlns:w="\(wordNS)">
        \(style("Normal", 21, after: 105))
        \(style("Title", 40, bold: true, after: 60, keep: true))
        \(style("Heading1", 28, bold: true, before: 240, after: 100, keep: true))
        \(style("Heading2", 22, bold: true, before: 140, after: 65, keep: true))
        \(style("Details", 19, "405A70", after: 85))
        \(style("Value", 18))\(style("Number", 18, align: "right"))
        \(style("Column", 18, "FFFFFF", bold: true, keep: true))
        \(style("Notice", 18, "183C5A", bold: true, align: "center"))
        </w:styles>
        """
    }

    func word() -> [String: String] {
        var files = package("word/document.xml", parts: [
            ("word/document.xml", "wordprocessingml.document.main"),
            ("word/styles.xml", "wordprocessingml.styles"),
            ("word/footer1.xml", "wordprocessingml.footer")
        ])
        var links = [("styles", "styles.xml"), ("footer", "footer1.xml")]
        files["word/styles.xml"] = wordStyles
        files["word/footer1.xml"] = """
        <w:ftr xmlns:w="\(wordNS)">\(paragraph(ReportExporter.disclaimer, "Notice"))
        <w:p><w:pPr><w:pStyle w:val="Details"/><w:jc w:val="center"/></w:pPr>
        <w:r><w:t xml:space="preserve">Trading Agent · \(escaped(mode)) · </w:t></w:r>
        <w:fldSimple w:instr="PAGE"/><w:r><w:t xml:space="preserve"> / </w:t></w:r><w:fldSimple w:instr="NUMPAGES"/></w:p>
        </w:ftr>
        """
        var body = paragraph("Отчёт по \(instrument)", "Title")
        body += paragraph("\(mode) · \(run.request.market.title) · \(stamp(run.createdAt))", "Details")
        if let latest = run.latestVerdict {
            body += paragraph("Итоговая оценка", "Heading1")
            if run.request.mode == .live { body += paragraph(ReportExporter.modelNotice, "Details") }
            body += paragraph(latest.stance.rawValue, "Heading2") + paragraph(latest.text)
        }
        body += paragraph("Параметры инструмента", "Heading1")
        body += table(["Показатель", "Значение"], [3900, 5700], facts)
        body += paragraph("Источники и расходы", "Heading1")
        body += table(["Параметр", "Данные отчёта"], [3900, 5700], details)
        if !trends.isEmpty {
            body += paragraph("Линейная динамика", "Heading1")
            body += table(trendHeader, [700, 1470, 1430, 1430, 850, 1370, 1150, 1200], trends)
        }
        for (index, v) in run.versions.enumerated() {
            let fields = verdict(v).dropFirst(v.id == run.latestVerdict?.id ? 1 : 0)
            guard !fields.isEmpty else { continue }
            body += paragraph("Версия \(index + 1)", "Heading1")
            body += paragraph("\(stamp(v.createdAt)) · \(v.stance.rawValue)", "Details")
            for (label, text) in fields {
                body += paragraph(label, "Heading2") + paragraph(text)
            }
        }
        if !run.agents.isEmpty { body += paragraph("Позиции агентов", "Heading1") }
        for a in run.agents {
            body += paragraph(a.role.title, "Heading2")
            body += paragraph([a.status, a.model, a.positionLabel, a.horizon].compactMap { $0 }.joined(separator: " · "), "Details")
            body += paragraph(a.body.isEmpty ? a.summary : a.body)
            if !a.arguments.isEmpty { body += paragraph(a.arguments.joined(separator: "\n"), "Details") }
            if !a.sources.isEmpty { body += paragraph("Источники · " + a.sources.joined(separator: ", "), "Details") }
        }
        if !run.questions.isEmpty { body += paragraph("Вопросы и ответы", "Heading1") }
        for turn in run.questions {
            body += paragraph(turn.text, "Heading2")
            body += paragraph("\(stamp(turn.createdAt)) · \(recipients(turn))", "Details")
            for answer in turn.answers {
                body += paragraph(answer.role.title, "Heading2") + paragraph(answer.text)
                body += paragraph(answer.model, "Details")
            }
            if let text = turn.conductorSummary { body += paragraph(text) }
        }
        if !run.publications.isEmpty {
            let research = run.publications
            body += paragraph("Публикации", "Heading1")
            for item in research {
                body += paragraph(item.title, "Heading2")
                body += paragraph("\(item.analyst.title) · \(item.publisher) · \(item.date)", "Details")
                if !item.excerpt.isEmpty { body += paragraph(item.excerpt) }
                if let url = webLink(item.url) {
                    links.append(("hyperlink", url))
                    body += """
                    <w:p><w:pPr><w:pStyle w:val="Details"/></w:pPr><w:hyperlink r:id="rId\(links.count)">
                    <w:r><w:rPr><w:color w:val="1366A3"/><w:u w:val="single"/></w:rPr>
                    <w:t>\(escaped(item.url))</w:t></w:r></w:hyperlink></w:p>
                    """
                } else {
                    body += paragraph(item.url, "Details")
                }
            }
        }
        files["word/_rels/document.xml.rels"] = relationships(links)
        if !calls.isEmpty {
            body += paragraph("Журнал вызовов", "Heading1")
            body += table(["Время", "Роль", "Модель", "Статус", "Сведения"], [2050, 1750, 1800, 1100, 2900], calls)
        }
        let points = sessions
        if !points.isEmpty {
            body += paragraph("Данные графиков", "Heading1")
            if run.bond != nil { body += paragraph("Цена указана в процентах от номинала.", "Details") }
            let widths = run.bond == nil ? [2050, 2750] : [1620, 1380, 1800]
            let rows = stride(from: 0, to: points.count, by: 2).map { i in
                points[i] + (i + 1 < points.count ? points[i + 1] : Array(repeating: Cell.text(""), count: widths.count))
            }
            body += table(sessionHeader + sessionHeader, widths + widths, rows)
        }
        files["word/document.xml"] = """
        <w:document xmlns:w="\(wordNS)" xmlns:r="\(office)"><w:body>\(body)
        <w:sectPr><w:footerReference w:type="default" r:id="rId2"/>
        <w:pgSz w:w="11906" w:h="16838"/>
        <w:pgMar w:top="1080" w:right="1153" w:bottom="1260" w:left="1153" w:header="480" w:footer="480" w:gutter="0"/>
        </w:sectPr></w:body></w:document>
        """
        return files
    }
}

// MARK: - Excel

private extension Report {
    struct Sheet {
        var name: String
        var widths: [Int]
        var headers: [String]
        var rows: [[Cell]]
    }

    var sheets: [Sheet] {
        var summary: [[Cell]] = []
        if let v = run.latestVerdict {
            summary = [["Оценка", Cell(v.stance.rawValue)]]
            if run.request.mode == .live { summary.append(["Проверка вывода", .text(ReportExporter.modelNotice)]) }
            summary.append(["Итог", .text(v.text)])
        }
        var result = [
            Sheet(name: "Сводка", widths: [38, 82], headers: ["Показатель", "Значение"], rows: summary + facts + details),
            Sheet(name: "История", widths: run.bond == nil ? [36, 58] : [28, 34, 34], headers: sessionHeader, rows: sessions),
            Sheet(name: "Тренды", widths: [10, 23, 19, 19, 12, 22, 18, 18], headers: trendHeader, rows: trends)
        ]
        var versions: [[Cell]] = []
        for (i, v) in run.versions.enumerated() {
            for (label, text) in verdict(v) {
                versions.append([.number(Double(i + 1)), Cell(stamp(v.createdAt)), Cell(v.stance.rawValue), Cell(label), .text(text)])
            }
        }
        result.append(Sheet(name: "Выводы", widths: [12, 26, 24, 21, 78],
                            headers: ["Версия", "Время", "Оценка", "Раздел", "Текст"], rows: versions))
        let agents: [[Cell]] = run.agents.map { a in
            [Cell(a.role.title), Cell(a.status), Cell(a.model), Cell(a.positionLabel), .text(a.body.isEmpty ? a.summary : a.body),
             Cell(a.sources.joined(separator: "\n")), Cell(a.arguments.joined(separator: "\n"))]
        }
        result.append(Sheet(name: "Агенты", widths: [24, 16, 23, 20, 82, 36, 44],
                            headers: ["Роль", "Статус", "Модель", "Позиция", "Текст", "Источники", "Аргументы"], rows: agents))
        var discussion: [[Cell]] = []
        for (i, turn) in run.questions.enumerated() {
            let prefix: [Cell] = [.number(Double(i + 1)), Cell(stamp(turn.createdAt))]
            discussion.append(prefix + ["Вопрос", Cell(recipients(turn)), .text(turn.text)])
            for a in turn.answers {
                discussion.append(prefix + [Cell(a.role.title), Cell(a.model), .text(a.text)])
            }
            if let summary = turn.conductorSummary {
                discussion.append(prefix + ["Дирижёр", "Сводка", .text(summary)])
            }
        }
        result.append(Sheet(name: "Вопросы", widths: [12, 25, 25, 32, 77],
                            headers: ["Номер", "Время", "Участник", "Адресаты или модель", "Текст"], rows: discussion))
        if !run.publications.isEmpty {
            let items = run.publications
            let publications: [[Cell]] = items.map {
                [Cell($0.analyst.title), Cell($0.date), Cell($0.publisher), Cell($0.title), Cell($0.excerpt), Cell($0.url)]
            }
            result.append(Sheet(name: "Публикации", widths: [18, 20, 22, 42, 55, 42],
                                headers: ["Аналитик", "Дата", "Источник", "Заголовок", "Фрагмент", "Ссылка"],
                                rows: publications))
        }
        var log = Sheet(name: "Вызовы", widths: [26, 28, 23, 19, 70],
                        headers: ["Время", "Роль", "Модель", "Статус", "Сведения"], rows: calls)
        if run.callLog.contains(where: { $0.subscription != nil || $0.inputTokens != nil || $0.outputTokens != nil }) {
            log.widths += [21, 19, 19, 22]
            log.headers += ["Подписка", "Входные токены", "Выходные токены", "Расход лимита, USD"]
            for (index, entry) in run.callLog.enumerated() {
                log.rows[index] += [.text(entry.subscription ?? ""), Cell(entry.inputTokens.map(Double.init)),
                                    Cell(entry.outputTokens.map(Double.init)), entry.subscription == nil ? .text("") : Cell(entry.allowanceUSD)]
            }
        }
        result.append(log)
        return result.filter { !$0.rows.isEmpty }
    }

    var excelStyles: String {
        let fonts = [("213748", 11), ("FFFFFF", 14), ("183C5A", 11), ("843610", 11)].enumerated().map { i, f in
            #"<font>\#(i == 0 ? "" : "<b/>")<sz val="\#(f.1)"/><color rgb="FF\#(f.0)"/><name val="Arial"/></font>"#
        }.joined()
        let fills = ["183C5A", "D6E8F2", "EFF5F8", "FFF1D9"].map {
            #"<fill><patternFill patternType="solid"><fgColor rgb="FF\#($0)"/><bgColor indexed="64"/></patternFill></fill>"#
        }.joined()
        let formats = [(0, 0, 0), (1, 2, 0), (2, 3, 0), (3, 5, 0), (0, 0, 164), (0, 0, 165),
                       (0, 4, 0), (0, 4, 164), (0, 4, 165)]
        let styles = formats.map { font, fill, format in
            """
            <xf numFmtId="\(format)" fontId="\(font)" fillId="\(fill)" borderId="0" xfId="0" applyFill="1"
                applyFont="1" applyAlignment="1" applyNumberFormat="1"><alignment vertical="center" wrapText="1" indent="1"/></xf>
            """
        }.joined()
        return """
        <styleSheet xmlns="\(sheetNS)">
        <numFmts count="2"><numFmt numFmtId="164" formatCode="0.00######"/><numFmt numFmtId="165" formatCode="dd.mm.yyyy"/></numFmts>
        <fonts count="4">\(fonts)</fonts><fills count="6"><fill><patternFill patternType="none"/></fill>
        <fill><patternFill patternType="gray125"/></fill>\(fills)</fills>
        <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="\(formats.count)">\(styles)</cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>
        """
    }

    func excel() -> [String: String] {
        let tabs = sheets
        let paths = tabs.indices.map { "worksheets/sheet\($0 + 1).xml" }
        var files = package("xl/workbook.xml", parts: [
            ("xl/workbook.xml", "spreadsheetml.sheet.main"), ("xl/styles.xml", "spreadsheetml.styles")
        ] + paths.map { ("xl/" + $0, "spreadsheetml.worksheet") })
        files["xl/_rels/workbook.xml.rels"] = relationships(paths.map { ("worksheet", $0) } + [("styles", "styles.xml")])
        files["xl/styles.xml"] = excelStyles
        var names = ""
        for (i, tab) in tabs.enumerated() {
            names += #"<sheet name="\#(escaped(tab.name))" sheetId="\#(i+1)" r:id="rId\#(i+1)"/>"#
            var links: [(String, String)] = []
            files["xl/" + paths[i]] = tab.xml(links: &links, title: "\(instrument) · \(mode) · \(tab.name)")
            if !links.isEmpty { files["xl/worksheets/_rels/sheet\(i + 1).xml.rels"] = relationships(links) }
        }
        let printTitles = tabs.enumerated().map { i, tab in
            #"<definedName name="_xlnm.Print_Titles" localSheetId="\#(i)">'\#(tab.name)'!$1:$2</definedName>"#
        }.joined()
        files["xl/workbook.xml"] = #"<workbook xmlns="\#(sheetNS)" xmlns:r="\#(office)"><sheets>\#(names)</sheets><definedNames>\#(printTitles)</definedNames></workbook>"#
        return files
    }
}

private extension Report.Sheet {
    func column(_ index: Int) -> String { String(UnicodeScalar(65 + index)!) }

    // Split lengthy model answers into manageable rows, preserving all characters.
    func pieces(_ cell: Cell, width: Int) -> [Cell] {
        guard case let .text(value) = cell else { return [cell] }
        let capacity = max(6, width * 3 / 4 - 3)
        var chunks: [Cell] = []
        var current = ""
        var lines = 1, chars = 0
        for ch in value {
            if lines >= 16 {
                chunks.append(.text(current))
                current = ""
                chars = 0
                lines = 1
            }
            current.append(ch)
            chars += 1
            if ch.isNewline || chars >= capacity { lines += 1; chars = 0 }
        }
        chunks.append(.text(current))
        return chunks
    }

    func xml(links: inout [(String, String)], title: String) -> String {
        var hyperlinks = ""
        let columns = widths.enumerated().map { index, width in
            #"<col min="\#(index+1)" max="\#(index+1)" width="\#(width)" customWidth="1"/>"#
        }.joined()
        var xml = """
        <worksheet xmlns="\(sheetNS)" xmlns:r="\(office)"><sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>
        <sheetViews><sheetView workbookViewId="0" showGridLines="0"><pane ySplit="2" topLeftCell="A3" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
        <cols>\(columns)</cols><sheetData>
        """
        var i = 0
        func appendRow(_ cells: [Cell], style: Int? = nil) {
            i += 1
            var contents = ""
            var lines = 1
            for (j, value) in cells.enumerated() {
                let address = "\(column(j))\(i)"
                let odd = !i.isMultiple(of: 2)
                if case let .number(n) = value {
                    let s = n.rounded() == n ? (odd ? 0 : 6) : (odd ? 4 : 7)
                    contents += #"<c r="\#(address)" s="\#(s)"><v>\#(n)</v></c>"#
                } else if case let .day(stamp) = value, let d = DateStamp.parse(stamp) {
                    let serial = Int(d.timeIntervalSince1970 / 86400) + 25569
                    contents += #"<c r="\#(address)" s="\#(odd ? 5 : 8)"><v>\#(serial)</v></c>"#
                } else {
                    let s = style ?? (odd ? 0 : 6)
                    let text = value.label
                    let width = style == 1 || style == 3 ? widths.reduce(0, +) : widths[j]
                    let capacity = max(6, width * 3 / 4 - 3)
                    let required = text.components(separatedBy: .newlines).reduce(0) { $0 + max(1, ($1.count + capacity - 1) / capacity) }
                    lines = max(lines, required)
                    // Explicit inline strings keep user/API text literal even if it starts with "=".
                    contents += #"<c r="\#(address)" s="\#(s)" t="inlineStr"><is><t xml:space="preserve">\#(escaped(text))</t></is></c>"#
                }
            }
            let height = min(405, lines * 16 + (style != nil ? 16 : 8))
            xml += #"<row r="\#(i)" ht="\#(height)" customHeight="1">\#(contents)</row>"#
        }
        appendRow([.text(title)], style: 1)
        appendRow(headers.map { .text($0) }, style: 2)
        for row in rows {
            if let j = headers.firstIndex(of: "Ссылка"), let link = webLink(row[j].label) {
                links.append(("hyperlink", link))
                hyperlinks += #"<hyperlink ref="\#(column(j))\#(i + 1)" r:id="rId\#(links.count)"/>"#
            }
            let columns = zip(row, widths).map { pieces($0, width: $1) }
            for part in 0..<(columns.map(\.count).max() ?? 0) {
                let split = columns.map { column -> Cell in
                    if part < column.count { return column[part] }
                    // A wrapped call description must not duplicate billable usage in Excel sums.
                    if case .number = column[0], name == "Вызовы" { return .text("") }
                    return column.count == 1 && column[0].label.count <= 40 ? column[0] : .text("")
                }
                appendRow(split)
            }
        }
        let last = column(widths.count - 1)
        let end = i
        appendRow([.text(ReportExporter.disclaimer)], style: 3)
        xml += """
        </sheetData><autoFilter ref="A2:\(last)\(end)"/>
        <mergeCells count="2"><mergeCell ref="A1:\(last)1"/><mergeCell ref="A\(i):\(last)\(i)"/></mergeCells>
        \(hyperlinks.isEmpty ? "" : "<hyperlinks>\(hyperlinks)</hyperlinks>")
        <pageMargins left="0.35" right="0.35" top="0.4" bottom="0.75" header="0.2" footer="0.3"/>
        <pageSetup paperSize="9" orientation="landscape" fitToWidth="1" fitToHeight="0"/>
        <headerFooter><oddFooter>&amp;C&amp;B\(ReportExporter.disclaimer)&amp;R&amp;P / &amp;N</oddFooter></headerFooter>
        </worksheet>
        """
        return xml
    }
}
