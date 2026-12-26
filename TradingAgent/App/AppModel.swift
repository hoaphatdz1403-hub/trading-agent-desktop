import Foundation
import SwiftUI

enum ExportNotice: Equatable {
    case saved(URL)
    case failed(String)
    case cancelled
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var runs: [AnalysisRun] = []
    @Published private(set) var selectedID: UUID? {
        didSet { if selectedID != oldValue { exportNotice = nil } }
    }
    @Published var historyQuery = ""
    @Published var mode: RunMode = .demo {
        didSet { if mode != oldValue { invalidateInstrument() } }
    }
    @Published var market: Market = .bonds {
        didSet {
            guard market != oldValue else { return }
            invalidateInstrument()
            ticker = market == .bonds ? "26238" : (market == .moex ? "SBER" : "AAPL")
            analysts = [.fundamentals, .market, .news]
            if market != .bonds { analysts.insert(.social) }
        }
    }
    @Published var ticker = "26238" {
        didSet { if ticker != oldValue { invalidateInstrument() } }
    }
    @Published var tradeDate = Date() {
        didSet { if useDate && tradeDate != oldValue { selectedID = nil } }
    }
    @Published var useDate = false {
        didSet { if useDate != oldValue { selectedID = nil } }
    }
    @Published var analysts: Set<Analyst> = [.fundamentals, .market, .news]
    @Published var debateRounds = 1
    @Published var riskRounds = 1
    @Published private(set) var hits: [InstrumentHit] = []
    @Published var selectedHit: InstrumentHit? {
        didSet {
            if selectedHit != oldValue {
                selectedID = nil
                if !isRunning { banner = nil }
            }
        }
    }
    @Published var moexStatus: SourceStatus?
    @Published var yahooStatus: SourceStatus?
    @Published private(set) var probing = false
    @Published private(set) var marketRoute: String?
    @Published var configuration = ModelConfiguration() {
        didSet {
            guard let preferences, let data = try? JSONEncoder().encode(configuration) else { return }
            preferences.set(data, forKey: ModelConfiguration.preference)
        }
    }
    @Published var hasKeys: Set<UUID> = []
    @Published var webSearch = true
    @Published var includeConductor = false
    @Published var usageUSD = 0.0
    @Published var usageCount = 0
    @Published var format: ReportFormat?
    @Published private(set) var exporting = false
    @Published var exportNotice: ExportNotice?
    private let downloadDirectory: URL
    @Published var phase = ""
    private let preferences: UserDefaults?
    @Published var budgetUSD = 0.0
    @Published var banner: String?
    @Published private(set) var storageWarning: String?
    @Published private(set) var isRunning = false
    @Published var questionText = ""
    @Published var questionMode: QuestionMode = .roles
    @Published var selectedRoles: Set<AgentRole> = [.fundamentals, .market]
    @Published var chartMonths = 12
    @Published var showSettings = false

    private let engine: AnalysisEngine
    private let store: RunStore?
    private var task: Task<Void, Never>?
    private var operationID: UUID?
    private var partial: AnalysisRun?
    @Published var editingParameters = false

    func editParameters() {
        guard !isRunning, !exporting else { return }
        selectedID = nil
        banner = nil
        format = nil
        editingParameters = true
    }

    init(engine: AnalysisEngine = AnalysisEngine(), store: RunStore? = nil,
         downloadDirectory: URL = ReportExporter.downloads,
         keyIsPresent: () -> Bool = KeychainStore.hasGrokKey) {
        self.downloadDirectory = downloadDirectory
        self.engine = engine
        preferences = store == nil ? .standard : nil
        var opened: RunStore?
        do {
            let database = try store ?? RunStore()
            opened = database
            runs = try database.loadAll()
            storageWarning = database.warnings.isEmpty ? nil : database.warnings.joined(separator: " ")
        } catch {
            storageWarning = "История недоступна. \(error.localizedDescription)"
        }
        self.store = opened
        if let data = preferences?.data(forKey: ModelConfiguration.preference),
           let saved = try? JSONDecoder().decode(ModelConfiguration.self, from: data), saved.valid {
            configuration = saved
            hasKeys = Set(saved.profiles.filter { KeychainStore.hasKey(for: $0) }.map(\.id))
        } else if keyIsPresent() {
            hasKeys.insert(configuration.primary.id)
        }
        if preferences != nil {
            mode = .live
            market = .us
            ticker = ""
            analysts = Set(Analyst.allCases)
        }
        if let first = runs.first { selectRun(first.id) }
    }

    var selectedRun: AnalysisRun? { runs.first { $0.id == selectedID } }

    func selectRun(_ id: UUID?) {
        guard !isRunning, !exporting, id != selectedID else { return }
        guard let run = runs.first(where: { $0.id == id }) else { selectedID = nil; return }
        mode = run.request.mode
        market = run.request.market
        ticker = run.request.selectedSecid ?? run.request.ticker
        hits = []
        selectedHit = nil
        if let date = run.request.tradeDate.flatMap(DateStamp.parse) {
            tradeDate = date
            useDate = true
        } else {
            useDate = false
        }
        if mode != .quotes {
            // Older versions forcibly skipped two analysts. Restore their normal
            // defaults on the next run while preserving the stored report.
            if run.request.mode == .live && run.request.modelLabel == nil {
                analysts = Set(Analyst.allCases)
                if market == .bonds { analysts.remove(.social) }
            } else { analysts = Set(run.request.analysts) }
            webSearch = run.request.modelLabel == nil ? true : run.request.webSearch
            debateRounds = run.request.debateRounds
            riskRounds = run.request.riskRounds
        }
        format = nil
        showReport(run)
        banner = nil
    }

    private func showReport(_ run: AnalysisRun) {
        selectedID = run.id
        let available = Set(run.agents.filter { $0.status == "готово" }.map(\.role))
        selectedRoles = available.intersection([.fundamentals, .market])
        if selectedRoles.isEmpty, let first = AgentRole.analysisChain.first(where: available.contains) {
            selectedRoles = [first]
        }
        questionText = ""
        questionMode = .roles
        includeConductor = false
        exportNotice = nil
    }

    func downloadReport(_ format: ReportFormat, to destination: URL? = nil) {
        guard !isRunning, !exporting, let run = selectedRun else { return }
        export(run, format: format, to: destination)
    }

    // Export belongs to the model so a window being closed/reopened or the
    // same report being downloaded twice cannot swallow a view change event.
    private func export(_ run: AnalysisRun, format: ReportFormat, to destination: URL? = nil) {
        exportNotice = nil
        exporting = true
        let folder = downloadDirectory
        Task {
            defer { exporting = false }
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    if let destination {
                        try ReportExporter.write(run, format: format, to: destination)
                        return destination
                    }
                    return try ReportExporter.download(run, format: format, directory: folder)
                }.value
                exportNotice = .saved(file)
            } catch {
                let location = destination?.deletingLastPathComponent() ?? folder
                exportNotice = .failed("Не удалось сохранить \(format.rawValue.uppercased()) в \(location.path). \(error.localizedDescription) Выберите другую папку через «Сохранить как…».")
            }
        }
    }

    var filteredRuns: [AnalysisRun] {
        let q = historyQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return runs }
        return runs.filter {
            [$0.title, $0.request.ticker, $0.request.selectedSecid, $0.bond?.isin, $0.stock?.symbol]
                .compactMap { $0 }.contains { $0.lowercased().contains(q) }
        }
    }

    private func invalidateInstrument() {
        if isRunning { cancel() }
        hits = []
        selectedHit = nil
        selectedID = nil
        questionText = ""
        banner = nil
        exportNotice = nil
        usageUSD = 0
        usageCount = 0
    }

    func newRun() {
        guard !isRunning, !exporting else { return }
        format = nil
        invalidateInstrument()
        useDate = false
        ticker = ""
        analysts = Set(Analyst.allCases)
        if market == .bonds { analysts.remove(.social) }
        webSearch = true
        debateRounds = 1
        riskRounds = 1
    }

    func refreshSources() async {
        guard !probing else { return }
        probing = true
        defer { probing = false }
        async let moex = engine.moex.probe()
        async let yahoo = engine.yahoo.probe()
        (moexStatus, yahooStatus) = await (moex, yahoo)
        if moexStatus?.connected == true {
            marketRoute = moexStatus?.name == "MOEX ISS" ? "напрямую" : "публичные данные"
        } else {
            marketRoute = nil
        }
    }

    private var query: String { ticker.trimmingCharacters(in: .whitespacesAndNewlines) }

    func searchInstrument() {
        guard !isRunning, !exporting else { return }
        selectedID = nil
        hits = []
        selectedHit = nil
        perform("Поиск инструмента…") { _ in
            try await self.resolveInstrument()
            self.banner = self.selectedHit == nil ? "Выберите инструмент из списка" : nil
        }
    }

    private func resolveInstrument() async throws {
        guard !query.isEmpty else { throw NetworkFailure.decoding("Введите название, тикер или код инструмента.") }
        let symbol = normalizedSymbol
        let result: [InstrumentHit]
        switch (mode, market) {
        case (.demo, .bonds):
            result = DemoCatalog.searchBonds(query)
        case (.demo, _):
            let expected = market == .moex ? "SBER" : "AAPL"
            result = symbol == expected ? [
                InstrumentHit(secid: symbol, shortName: market == .moex ? "Сбербанк" : "Apple",
                              name: symbol, isin: nil, issuer: nil, board: nil, traded: true)
            ] : []
        case (_, .bonds): result = try await engine.moex.searchBonds(query: query)
        case (_, .moex): result = try await engine.moex.searchShares(query: symbol)
        case (_, .us): result = try await engine.yahoo.searchShares(query: query)
        }
        try Task.checkCancellation()
        hits = result
        guard !result.isEmpty else {
            throw NetworkFailure.decoding(mode == .demo ? "В учебном наборе такого инструмента нет. \(examples)" :
                "Инструмент не найден. Проверьте код и выбранный рынок.")
        }
        let exact = result.filter { $0.secid.uppercased() == symbol || $0.isin?.uppercased() == symbol }
        selectedHit = result.count == 1 ? result[0] : (exact.count == 1 ? exact[0] : nil)
    }

    var examples: String {
        switch market {
        case .us: return "США — AAPL"
        case .moex: return "Мосбиржа — SBER"
        case .bonds: return "ОФЗ 26238 или 26240"
        }
    }

    var availableAnalysts: [Analyst] { [.market, .social, .news, .fundamentals] }
    private var normalizedSymbol: String {
        let upper = query.uppercased()
        return market == .moex && upper.hasSuffix(".ME") ? String(upper.dropLast(3)) : upper
    }

    var plannedRoles: [AgentRole] {
        guard mode == .live else { return [] }
        let selected = availableAnalysts.filter {
            analysts.contains($0) && !($0 == .news && market == .bonds && !webSearch)
        }
        var roles = selected.map(\.role)
        for _ in 0..<max(1, min(3, debateRounds)) { roles += [.bull, .bear] }
        roles += [.researchManager, .trader]
        for _ in 0..<max(1, min(3, riskRounds)) { roles += [.aggressive, .neutral, .conservative] }
        return roles + [.portfolioManager]
    }

    var questionRoles: [AgentRole] {
        guard let run = selectedRun else { return [] }
        let active = run.agents.filter { $0.status == "готово" }.map(\.role)
        var roles = questionMode == .roles ? active.filter(selectedRoles.contains) : active
        if questionMode == .conductor || includeConductor { roles.append(.conductor) }
        return roles
    }

    func configurationIssue(_ roles: [AgentRole]) -> String? {
        for profile in configuration.selected(for: roles) {
            do { try profile.validate() } catch { return error.localizedDescription }
            if profile.requiresKey && !hasKeys.contains(profile.id) {
                return "Добавьте ключ API для " + profile.provider.title + "."
            }
            if !profile.hasPricing { return "Укажите тариф модели " + profile.model + "." }
            if profile.requiresBudget && !(budgetUSD.isFinite && budgetUSD > 0) {
                return "Задайте бюджет API для облачных моделей."
            }
        }
        return nil
    }

    var launchIssue: String? {
        if let issue = configurationIssue(plannedRoles) { return issue }
        if let x = configuration.xProfile {
            guard hasKeys.contains(x.id) else { return "Для поиска в X добавьте ключ xAI или отключите поиск в «Источниках»." }
            do { try x.validate() } catch { return error.localizedDescription }
        }
        return nil
    }
    var liveReady: Bool { launchIssue == nil }

    func save(_ profile: ModelProfile, key: String?, makePrimary: Bool) throws {
        try profile.validate()
        if let key, !key.isEmpty { try KeychainStore.saveKey(key, for: profile) }
        if KeychainStore.hasKey(for: profile) { hasKeys.insert(profile.id) }
        else { hasKeys.remove(profile.id) }
        configuration.upsert(profile, makePrimary: makePrimary)
    }

    func deleteKey(_ profile: ModelProfile) throws {
        try KeychainStore.deleteKey(for: profile)
        hasKeys.remove(profile.id)
    }

    func startAnalysis() {
        guard !isRunning, !exporting, !showSettings else { return }
        if mode == .live, let issue = launchIssue {
            banner = issue
            showSettings = true
            return
        }
        selectedID = nil
        perform("Загрузка данных…") { [self] token in
            guard !self.query.isEmpty else { throw NetworkFailure.decoding("Введите тикер или код инструмента.") }
            // Yahoo accepts an exact symbol directly, no second quote request is needed.
            if self.market != .us || self.mode == .demo {
                if self.hits.isEmpty { try await self.resolveInstrument() }
                guard self.selectedHit != nil else { throw NetworkFailure.decoding("Выберите инструмент из списка.") }
            }
            let quoted = self.mode == .quotes
            let request = AnalysisRequest(
                ticker: self.market == .moex ? self.normalizedSymbol : self.query, market: self.market,
                tradeDate: self.useDate ? DateStamp.day.string(from: self.tradeDate) : nil,
                analysts: quoted ? [] : self.availableAnalysts.filter(self.analysts.contains),
                debateRounds: self.debateRounds, riskRounds: self.riskRounds,
                webSearch: self.mode == .live && self.webSearch, mode: self.mode,
                selectedSecid: self.selectedHit?.secid, selectedBoard: self.selectedHit?.board,
                selectedIssuer: self.selectedHit?.issuer, selectedISIN: self.selectedHit?.isin,
                modelLabel: self.mode == .live ? self.configuration.label(for: self.plannedRoles) : nil,
                budgetUSD: self.mode == .live ? self.budgetUSD : nil,
                xSearchProfile: self.mode == .live ? self.configuration.xProfile : nil
            )
            var activeEngine = self.configuredEngine
            activeEngine.onSnapshot = { [weak self] snapshot in
                await self?.receive(snapshot, token: token)
            }
            let finished = try await activeEngine.run(request) { [weak self] text in
                Task { @MainActor in
                    guard let self, self.operationID == token else { return }
                    self.banner = text
                    self.phase = text
                }
            }
            try Task.checkCancellation()
            self.persist(finished)
            self.historyQuery = ""
            self.showReport(finished)
            if let format = self.format {
                self.format = nil
                self.export(finished, format: format)
            }
        }
    }

    private var configuredEngine: AnalysisEngine {
        var configured = engine
        configured.budgetUSD = budgetUSD
        configured.profile = configuration.primary
        configured.roleProfiles = configuration.resolved
        configured.includeConductor = includeConductor
        let token = operationID
        configured.onUsage = { [weak self] amount, count in
            Task { @MainActor in
                guard let self, self.operationID == token else { return }
                self.usageUSD = amount
                self.usageCount = count
            }
        }
        return configured
    }

    // One active operation, including search, questions and revisions. A cancelled
    // request can finish after its replacement even if the transport ignores cancellation.
    private func perform(_ message: String, action: @escaping @MainActor (UUID) async throws -> Void) {
        guard !isRunning else { return }
        let token = UUID()
        operationID = token
        partial = nil
        exportNotice = nil
        isRunning = true
        banner = message
        phase = message
        usageUSD = selectedRun?.estimatedCostUSD ?? 0
        usageCount = selectedRun?.callLog.count ?? 0
        task = Task {
            defer {
                if operationID == token {
                    partial = nil
                    operationID = nil
                    isRunning = false
                    task = nil
                }
            }
            do {
                try Task.checkCancellation()
                try await action(token)
            } catch {
                if operationID == token {
                    preservePartial(.failed, reason: error.localizedDescription)
                    banner = error.localizedDescription
                }
            }
        }
    }

    private func receive(_ snapshot: AnalysisRun, token: UUID) {
        // Only the active analysis can update this checkpoint. Follow-ups never replace the original.
        guard operationID == token else { return }
        partial = snapshot
    }

    private func preservePartial(_ status: RunStatus, reason: String) {
        guard var run = partial, run.stock != nil || run.bond != nil || !run.agents.isEmpty else { return }
        partial = nil
        run.status = status
        run.progress = reason
        run.aiStatus = reason
        run.error = reason
        run.versions = []
        persist(run)
        historyQuery = ""
        showReport(run)
        format = nil
    }

    func cancel() {
        guard isRunning else { return }
        operationID = nil
        task?.cancel()
        task = nil
        isRunning = false
        let saved = partial != nil
        preservePartial(.cancelled, reason: "Анализ остановлен. Сохранены полученные материалы без итогового решения.")
        banner = saved ? "Анализ остановлен. Провайдер может учесть уже отправленные запросы." : "Запрос отменён"
    }

    func canDiscuss(_ run: AnalysisRun) -> Bool {
        !isRunning && !exporting && run.status == .completed && !run.agents.isEmpty && mode == run.request.mode
            && mode != .quotes
    }

    func ask() {
        guard let run = selectedRun, canDiscuss(run) else { return }
        let text = questionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let roles = AgentRole.analysisChain.filter(selectedRoles.contains)
        let target = questionMode
        guard target != .roles || !roles.isEmpty else { banner = "Выберите хотя бы одного агента."; return }
        if mode == .live, let issue = configurationIssue(questionRoles) {
            banner = issue
            showSettings = true
            return
        }
        perform("Готовим ответ…") { _ in
            let updated = try await self.configuredEngine.appendingAnswer(run: run, text: text, mode: target, roles: roles)
            try Task.checkCancellation()
            self.persist(updated)
            if self.questionText.trimmingCharacters(in: .whitespacesAndNewlines) == text { self.questionText = "" }
        }
    }

    func revise() {
        guard let run = selectedRun, canDiscuss(run) else { return }
        if mode == .live, let issue = configurationIssue([.portfolioManager]) {
            banner = issue
            showSettings = true
            return
        }
        perform("Пересчёт оценки…") { _ in
            let updated = try await self.configuredEngine.appendingRevision(run: run)
            try Task.checkCancellation()
            self.persist(updated)
        }
    }

    private func persist(_ run: AnalysisRun) {
        if let index = runs.firstIndex(where: { $0.id == run.id }) {
            runs[index] = run
        } else {
            runs.insert(run, at: 0)
        }
        banner = nil
        do {
            guard let store else { throw CocoaError(.fileWriteUnknown) }
            try store.save(run)
        } catch {
            storageWarning = "Не удалось записать отчёт на диск. Он доступен до закрытия приложения. \(error.localizedDescription)"
        }
    }

    func openDemoOFZ() {
        guard !isRunning, !exporting, !showSettings else { return }
        mode = .demo
        market = .bonds
        ticker = "26238"
        useDate = false
        analysts = [.fundamentals, .market, .news]
        hits = []
        selectedHit = nil
        startAnalysis()
    }
}
