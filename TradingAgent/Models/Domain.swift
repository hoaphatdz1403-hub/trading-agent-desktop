import Foundation

enum Market: String, Codable, CaseIterable, Identifiable {
    case us
    case moex
    case bonds

    var id: String { rawValue }

    var title: String {
        switch self {
        case .us: return "США"
        case .moex: return "Мосбиржа"
        case .bonds: return "Облигации"
        }
    }
}

enum Analyst: String, Codable, CaseIterable, Identifiable {
    case fundamentals
    case market
    case news
    case social

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fundamentals: return "Фундаментал"
        case .market: return "Техник"
        case .news: return "Новости"
        case .social: return "Сентимент"
        }
    }

    var role: AgentRole {
        switch self {
        case .fundamentals: return .fundamentals
        case .market: return .market
        case .news: return .news
        case .social: return .sentiment
        }
    }
}

enum AgentRole: String, Codable, CaseIterable, Identifiable {
    case fundamentals
    case sentiment
    case news
    case market
    case bull
    case bear
    case researchManager = "research_manager"
    case trader
    case aggressive
    case neutral
    case conservative
    case portfolioManager = "portfolio_manager"
    case conductor

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fundamentals: return "Фундаментал"
        case .sentiment: return "Сентимент"
        case .news: return "Новости"
        case .market: return "Техник"
        case .bull: return "Бык"
        case .bear: return "Медведь"
        case .researchManager: return "Исследовательский менеджер"
        case .trader: return "Трейдер"
        case .aggressive: return "Агрессивный риск"
        case .neutral: return "Нейтральный риск"
        case .conservative: return "Консервативный риск"
        case .portfolioManager: return "Портфельный менеджер"
        case .conductor: return "Дирижёр"
        }
    }

    var group: String {
        switch self {
        case .fundamentals, .sentiment, .news, .market: return "Аналитики"
        case .bull, .bear, .researchManager: return "Исследование"
        case .trader: return "Сделка"
        case .aggressive, .neutral, .conservative: return "Риск"
        case .portfolioManager: return "Решение"
        case .conductor: return "Вопросы"
        }
    }

    static var analysisChain: [AgentRole] {
        [.fundamentals, .sentiment, .news, .market, .bull, .bear, .researchManager, .trader, .aggressive, .neutral, .conservative, .portfolioManager]
    }
}

enum RunMode: String, Codable, CaseIterable {
    case demo
    case quotes
    case live

    var title: String {
        switch self {
        case .demo: return "Учебный"
        case .quotes: return "Котировки"
        case .live: return "Анализ с ИИ"
        }
    }
}

enum RunStatus: String, Codable {
    case queued
    case running
    case completed
    case cancelled
    case failed
}

enum QuestionMode: String, Codable {
    case roles
    case all
    case conductor
}

enum Stance: String, Codable {
    case buy = "Покупать"
    case overweight = "Наращивать"
    case hold = "Держать"
    case underweight = "Сокращать"
    case sell = "Продавать"
    case research = "Исследовательская оценка"
}

struct RoleModelPlan: Codable, Hashable {
    var role: AgentRole
    var primary: String
    var alternatives: [String]
}

struct AnalysisRequest: Codable, Hashable {
    var ticker: String
    var market: Market
    var tradeDate: String?
    var analysts: [Analyst]
    var debateRounds: Int
    var riskRounds: Int
    var webSearch: Bool
    var mode: RunMode
    var selectedSecid: String?
    var selectedBoard: String? = nil
    var selectedIssuer: String? = nil
    var selectedISIN: String? = nil
    var modelLabel: String? = nil
    var budgetUSD: Double? = nil
    var xSearchProfile: ModelProfile? = nil
}

struct ResearchItem: Codable, Hashable, Sendable {
    var analyst: Analyst
    var title: String
    var url: String
    var date: String
    var publisher: String
    var excerpt: String
}

struct InstrumentHit: Codable, Hashable, Identifiable {
    var id: String { secid }
    var secid: String
    var shortName: String
    var name: String
    var isin: String?
    var issuer: String?
    var board: String?
    var traded: Bool
}

struct PricePoint: Codable, Hashable, Identifiable {
    var id: String { date }
    var date: String
    var close: Double?
    var yield: Double?
}

struct TrendFit: Codable, Hashable {
    var slopePerDay: Double
    var intercept: Double
    var rSquared: Double
    var sigma: Double
    var sampleCount: Int
    var startDate: String
    var endDate: String
}

struct ChartWindow: Codable, Hashable, Identifiable {
    var id: Int { months }
    var months: Int
    var points: [PricePoint]
    var priceTrend: TrendFit?
    var yieldTrend: TrendFit?
}

struct BondFacts: Codable, Hashable {
    var secid: String
    var shortName: String?
    var issuer: String?
    var isin: String?
    var priceDate: String?
    var priceSource: String?
    var pricePercent: Double?
    var accruedInterest: Double?
    var couponPercent: Double?
    var couponValue: Double?
    var nextCoupon: String?
    var maturity: String?
    var offerDate: String?
    var yieldPercent: Double?
    var yieldEvent: String?
    var durationDays: Double?
    var modifiedDuration: Double?
    var gSpread: Double?
    var zSpread: Double?
    var faceValue: Double?
    var currency: String?
    var dataDelayNote: String?
    var educational: Bool
    var tradeTime: String? = nil
    var board: String? = nil
    var technicalDefault: Bool? = nil
    var defaulted: Bool? = nil
}

struct StockFacts: Codable, Hashable {
    var symbol: String
    var name: String?
    var currency: String?
    var price: Double?
    var priceDate: String?
    var priceSource: String?
    var previousClose: Double?
    var dataDelayNote: String?
    var educational: Bool
    var tradeTime: String? = nil
    var board: String? = nil
    var isin: String? = nil
}

struct SourceStatus: Codable, Hashable {
    var name: String
    var connected: Bool
    var checkedAt: Date
    var detail: String
    var latencyMs: Int?
}

struct AgentOutput: Codable, Hashable, Identifiable {
    var id: String { role.rawValue }
    var role: AgentRole
    var status: String
    var model: String
    var sources: [String]
    var stance: Stance?
    var confidence: Int?
    var horizon: String?
    var summary: String
    var arguments: [String]
    var body: String
    var failedModels: [String]
}

struct VerdictVersion: Codable, Hashable, Identifiable {
    var id: UUID
    var createdAt: Date
    var kind: String
    var stance: Stance
    var text: String
    var reasons: [String]
    var risks: [String]
    var gaps: [String]
    var reviewConditions: [String]
}

struct AgentAnswer: Codable, Hashable, Identifiable {
    var id: UUID
    var role: AgentRole
    var text: String
    var model: String
}

struct QuestionTurn: Codable, Hashable, Identifiable {
    var id: UUID
    var createdAt: Date
    var text: String
    var mode: QuestionMode
    var roles: [AgentRole]
    var answers: [AgentAnswer]
    var conductorSummary: String?
}

struct CallLogEntry: Codable, Hashable, Identifiable {
    var id: UUID
    var at: Date
    var role: String
    var model: String
    var status: String
    var detail: String
    var subscription: String? = nil
    var inputTokens: Int? = nil
    var outputTokens: Int? = nil
    var allowanceUSD: Double? = nil
}

struct StageEvent: Codable, Hashable {
    var role: AgentRole
    var round: Int
    var status: String
    var at: Date
}

struct AnalysisRun: Codable, Hashable, Identifiable {
    var id: UUID
    var createdAt: Date
    var request: AnalysisRequest
    var status: RunStatus
    var progress: String
    var error: String?
    var educational: Bool
    var dataStatus: String
    var aiStatus: String
    var bond: BondFacts?
    var stock: StockFacts?
    var charts: [ChartWindow]
    var agents: [AgentOutput]
    var versions: [VerdictVersion]
    var questions: [QuestionTurn]
    var callLog: [CallLogEntry]
    var estimatedCostUSD: Double
    var research: [ResearchItem]? = nil
    var sourceNotes: [String]? = nil
    var stages: [StageEvent]? = nil
    var xSearchItems: [ResearchItem]? = nil
    var xSearchCostUSD: Double? = nil
    var xSearchNote: String? = nil
    var xSearchUnknownCost: Bool? = nil

    var title: String {
        let name = bond?.shortName ?? stock?.name ?? request.ticker
        return "\(name) · \(request.market.title)"
    }

    var latestVerdict: VerdictVersion? { versions.last }
    var originalVerdict: VerdictVersion? { versions.first }
    var hasUsageOutsidePlan: Bool { estimatedCostUSD > 0 || callLog.contains { $0.subscription == nil } }

    // Group the saved calls, including follow-ups, independently of today's model profiles.
    var subscriptionUsage: [SubscriptionUsage] {
        Dictionary(grouping: callLog, by: \.subscription).compactMap { name, calls in
            name.map { SubscriptionUsage(name: $0, calls: calls) }
        }.sorted { $0.name < $1.name }
    }
}

struct SubscriptionUsage {
    let name: String
    let count: Int
    let inputTokens: Double?
    let outputTokens: Double?
    let allowanceUSD: Double?
    let partial: Bool

    init(name: String, calls: [CallLogEntry]) {
        self.name = name
        count = calls.count
        var incomplete = false
        func total(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            if values.count < calls.count { incomplete = true }
            return values.reduce(0, +)
        }
        inputTokens = total(calls.compactMap(\.inputTokens).map(Double.init))
        outputTokens = total(calls.compactMap(\.outputTokens).map(Double.init))
        allowanceUSD = total(calls.compactMap(\.allowanceUSD))
        partial = incomplete
    }
}

enum DisplayValue {
    static func quoteTime(_ day: String?, _ time: String?) -> String {
        guard let day, let time else { return text(day) }
        return "\(day) · \(time) МСК"
    }

    static func text(_ value: String?) -> String {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "нет данных" : trimmed
    }

    static func number(_ value: Double?, digits: Int = 2, suffix: String = "") -> String {
        guard let value, value.isFinite else { return "нет данных" }
        return String(format: "%.\(digits)f", value) + suffix
    }
}

enum DateStamp {
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    static func todayUTC() -> String {
        day.string(from: Date())
    }

    static func parse(_ value: String) -> Date? {
        day.date(from: value)
    }

    static func addDays(_ value: String, _ days: Int) -> String? {
        guard let date = parse(value) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = day.timeZone
        guard let next = calendar.date(byAdding: .day, value: days, to: date) else { return nil }
        return day.string(from: next)
    }
}

extension AgentOutput {
    // Old reports may have a label in the response, but no structured vote.
    var reportedStance: Stance? {
        guard status == "готово" else { return nil }
        return stance ?? AnalysisEngine.explicitStance(body, role: role)
    }
    var positionLabel: String? {
        guard let rating = reportedStance else { return nil }
        let kind = role == .trader ? "Действие" : "Оценка"
        let qualifier = stance == nil || confidence == nil ? " в тексте" : ""
        return "\(kind)\(qualifier) · \(rating.rawValue)"
    }
}

extension BondFacts {
    var fullPrice: Double? {
        guard let nominal = faceValue, nominal > 0, let clean = pricePercent, let accrued = accruedInterest else { return nil }
        return nominal * clean / 100 + accrued
    }
    var defaultDescription: String {
        func flag(_ value: Bool?) -> String { value.map { $0 ? "да" : "нет" } ?? "нет данных" }
        return "Технический дефолт — \(flag(technicalDefault)). Дефолт — \(flag(defaulted))."
    }
}

extension AnalysisRun {
    var publications: [ResearchItem] { (research ?? []) + (xSearchItems ?? []) }
    var xPrice: String {
        if xSearchUnknownCost == true || xSearchCostUSD == nil { return "стоимость не подтверждена" }
        return DisplayValue.price(xSearchCostUSD)
    }
    var checkSummary: String {
        if request.mode == .quotes { return "Котировки · без вызовов ИИ" }
        let ready = agents.filter { $0.status == "готово" && !$0.body.isEmpty }
        let positions = ready.filter { $0.reportedStance != nil }.count
        let skipped = agents.filter { $0.status == "пропущен" }.count
        return "Текстов · \(ready.count)     Оценок и действий · \(positions)     Пропущено · \(skipped)"
    }
    var checks: [String] {
        var notes = [String]()
        if status == .cancelled || status == .failed {
            notes.append(error ?? "Прогон не завершён. Сохранена только часть материалов.")
        }
        let points = charts.max(by: { $0.months < $1.months })?.points ?? []
        let close = points.filter { $0.close != nil }.max(by: { $0.date < $1.date })
        if close == nil { notes.append("Нет ряда цен для графика.") }
        if let b = bond {
            if b.technicalDefault == true && b.defaulted != true {
                notes.append("Есть отметка технического дефолта. Она сама по себе не подтверждает окончательный дефолт.")
            }
            if b.fullPrice == nil { notes.append("Для расчёта полной цены нужны номинал, цена в процентах и НКД.") }
            if let p = close, let day = b.priceDate, let price = b.pricePercent, let end = p.close {
                if p.date != day {
                    notes.append("Дата цены в карточке \(day), последнее закрытие на графике \(p.date).")
                } else if abs(end-price) > 0.0001 {
                    notes.append("В карточке \(DisplayValue.number(price))%, на графике \(DisplayValue.number(end))%. Сверьте вид цены и время сделки.")
                }
            }
            if let y = points.filter({ $0.yield != nil }).map(\.date).max() {
                if let day = close?.date, day != y { notes.append("Последние точки цены (\(day)) и доходности (\(y)) относятся к разным датам.") }
            } else { notes.append("Нет истории доходности.") }
            let missing = [("купон", b.couponValue == nil && b.couponPercent == nil),
                           ("доходность", b.yieldPercent == nil), ("дюрация", b.durationDays == nil && b.modifiedDuration == nil)]
                .filter { $0.1 }.map { $0.0 }
            if !missing.isEmpty { notes.append("В карточке отсутствуют данные — " + missing.joined(separator: ", ") + ".") }
        }
        if let cap = request.budgetUSD, cap > 0, estimatedCostUSD >= cap {
            notes.append("Бюджет моделей исчерпан. Сверьте журнал вызовов и фактические списания.")
        }
        if let events = stages, !events.isEmpty {
            var active = Set<AgentRole>()
            for event in events {
                if event.status == "started" {
                    if event.role == .fundamentals && request.market == .bonds && !active.isDisjoint(with: [.market,.news]) {
                        notes.append("Фундаментальный анализ начался до завершения технического или новостного отчёта.")
                    }
                    active.insert(event.role)
                } else {
                    active.remove(event.role)
                    if event.status == "failed" { notes.append("Ошибка на этапе «\(event.role.title)», раунд \(event.round).") }
                }
            }
            if !active.isEmpty && status == .completed { notes.append("Для части этапов нет отметки о завершении.") }
        }
        if request.mode == .live {
            let done = agents.filter { $0.status == "готово" }
            let absent = done.filter { $0.reportedStance == nil }.map { $0.role.title }
            if !absent.isEmpty { notes.append("Нет явной оценки или действия — " + absent.joined(separator: ", ") + ". Баллы не присваивались.") }
            if done.contains(where: { $0.role == .sentiment }) && !publications.contains(where: { $0.analyst == .social }) {
                notes.append("Нет подтверждённых публикаций для оценки настроений.")
            }
            if done.contains(where: { $0.role == .trader }) {
                notes.append("У трейдера три действия, у руководителя исследования пять оценок. Их нельзя сравнивать напрямую.")
            }
            let research = done.first { $0.role == .researchManager }?.reportedStance
            let manager = done.first { $0.role == .portfolioManager }
            if let first = research, let final = manager?.reportedStance, first != final {
                notes.append("Исследование — \(first.rawValue). Портфельный менеджер — \(final.rawValue). Проверьте обоснование изменения оценки.")
            }
            for agent in agents where agent.status == "пропущен" && request.analysts.contains(where: { $0.role == agent.role }) {
                notes.append("\(agent.role.title) · \(agent.body)")
            }
        }
        notes += sourceNotes ?? []
        if let note = xSearchNote { notes.append("Поиск в X · " + note) }
        return notes
    }
}
