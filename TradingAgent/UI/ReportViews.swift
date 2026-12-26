import Charts
import SwiftUI

struct ReportPane: View {
    @EnvironmentObject private var model: AppModel
    var run: AnalysisRun
    @LocalState private var tab = "Обзор"

    private var pages: [String] {
        if run.request.mode == .quotes { return ["Обзор", "Проверка", "Источники"] }
        return ["Обзор", "Проверка", "Агенты"] + (run.status == .completed ? ["Вопросы"] : []) + ["Источники", "Расходы"]
    }

    private var day: String {
        run.request.tradeDate ?? run.stock?.priceDate ?? run.bond?.priceDate ?? DateStamp.day.string(from: run.createdAt)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(run.title).font(.system(size: 22, weight: .bold)).textSelection(.enabled)
                    Text("Дата анализа \(day)" + (run.request.mode == .quotes ? "" :
                        "  ·  дебаты \(run.request.debateRounds), риск \(run.request.riskRounds)") +
                         "  ·  " + run.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.callout).foregroundStyle(TA.muted)
                    Text(run.educational ? DemoCatalog.banner : run.aiStatus)
                        .font(.callout).foregroundStyle(run.educational ? Color.orange : TA.muted)
                        .lineLimit(2).help(run.aiStatus).accessibilityIdentifier("mode-label")
                }
                Spacer(minLength: 0)
                if run.request.mode != .quotes {
                    Button { tab = "Расходы" } label: {
                        costSummary
                    }.buttonStyle(.plain).accessibilityIdentifier("run-cost").help("Журнал вызовов и расходы")
                }
            }.padding(.bottom, 16)
            if run.status == .cancelled || run.status == .failed {
                HStack {
                    Label("Неполный отчёт", systemImage: "pause.circle").foregroundStyle(.orange)
                    Spacer()
                    Button("Изменить параметры") { model.editParameters() }
                        .disabled(model.isRunning || model.exporting)
                }.padding(.bottom, 10)
            }
            HStack(spacing: 15) {
                ForEach(pages, id: \.self) { name in
                    Button { tab = name } label: {
                        HStack(spacing: 5) {
                            Text(name)
                            if name == "Агенты" { Text(String(run.agents.count)).font(.caption).foregroundStyle(TA.muted) }
                            if name == "Вопросы" && !run.questions.isEmpty { Text(String(run.questions.count)).font(.caption) }
                        }.fontWeight(.medium).foregroundStyle(tab == name ? TA.blue : TA.muted)
                            .padding(.bottom, 9)
                            .overlay(alignment: .bottom) { Rectangle().fill(tab == name ? TA.blue : .clear).frame(height: 2) }
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    switch tab {
                    case "Проверка": ReviewPane(run: run)
                    case "Агенты": AgentsPane(run: run, ask: { tab = "Вопросы" })
                    case "Вопросы": QuestionPane(run: run, choose: { tab = "Агенты" })
                    case "Источники": SourcePane(run: run)
                    case "Расходы": CostPane(run: run)
                    default: overview
                    }
                }.padding(.top, 15).padding(.bottom, 20).padding(.trailing, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.id(tab)
        }.padding(.horizontal, 21).padding(.top, 19)
    }

    private var costSummary: some View {
        let cost = model.isRunning ? model.usageUSD : run.estimatedCostUSD
        let subscribed = run.callLog.contains { $0.subscription != nil }
        return VStack(alignment: .trailing, spacing: 4) {
            if subscribed {
                Text("По подписке").font(.headline)
                if cost > 0 {
                    Text("Вне подписки · \(DisplayValue.price(cost))").monospacedDigit()
                }
            } else {
                Text(DisplayValue.price(cost)).font(.system(size: 19, weight: .bold)).monospacedDigit()
                Text(run.request.budgetUSD.map { $0 > 0 ? "ориентир " + DisplayValue.price($0) : "расходы API" } ?? "оценка расхода")
                    .font(.caption).foregroundStyle(TA.muted)
            }
            if run.request.xSearchProfile != nil {
                Text("X отдельно · \(run.xPrice)").font(.caption).foregroundStyle(TA.muted)
            }
            Text("Вызовов · \(model.isRunning ? model.usageCount : run.callLog.count)")
                .font(.caption).foregroundStyle(TA.blue)
        }
    }

    @ViewBuilder private var overview: some View {
        Button { tab = "Проверка" } label: {
            HStack {
                Image(systemName: "list.clipboard")
                Text("Проверка анализа").fontWeight(.semibold)
                Text(run.checkSummary).foregroundStyle(TA.muted).font(.callout)
                Spacer()
                Image(systemName: "chevron.right")
            }.foregroundStyle(TA.blue).panel(11)
        }.buttonStyle(.plain)
        if let bond = run.bond { BondFactsView(bond: bond).panel() }
        if let stock = run.stock { StockFactsView(stock: stock).panel() }
        if let latest = run.latestVerdict {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("Итоговый вердикт").font(.system(size: 17, weight: .bold))
                    Spacer()
                    Text("Версия \(run.versions.count)").foregroundStyle(TA.muted).font(.caption)
                    Button("Пересчитать вердикт") { model.revise() }
                        .accessibilityIdentifier("revise-button").disabled(!model.canDiscuss(run))
                        .help("Расчёт с учётом переписки и сохранённых котировок")
                }
                if run.request.mode == .live {
                    Label(ReportExporter.modelNotice, systemImage: "info.circle")
                        .font(.callout).foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
                }
                Text(latest.text).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                DisclosureGroup("Основания, риски и условия пересмотра") {
                    VerdictView(title: latest.stance.rawValue, version: latest, fullText: false)
                }
                if run.versions.count > 1 {
                    DisclosureGroup("Предыдущие версии · \(run.versions.count - 1)") {
                        ForEach(run.versions.dropLast()) { version in
                            VerdictView(title: version.kind == "original" ? "Первоначальный вывод" : "Пересмотр", version: version)
                        }
                    }
                }
                if run.request.mode == .live {
                    let manager = model.configuration.resolved[.portfolioManager] ?? model.configuration.primary
                    Text("Пересчёт · \(manager.displayName) · \(manager.priceLabel)")
                        .font(.caption).foregroundStyle(TA.muted)
                }
            }.panel()
        }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Динамика торгов").font(.system(size: 16, weight: .semibold))
                Spacer()
                Picker("Период", selection: $model.chartMonths) {
                    Text("3 месяца").tag(3)
                    Text("6 месяцев").tag(6)
                    Text("12 месяцев").tag(12)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 300)
            }
            if let window = run.charts.first(where: { $0.months == model.chartMonths }), !window.points.isEmpty {
                let units = run.bond != nil ? ", % номинала" : run.stock?.currency.map { ", \($0)" } ?? ""
                ChartBlock(title: "Цена\(units)", window: window, metric: \.close, trend: window.priceTrend).equatable()
                if window.points.contains(where: { $0.yield != nil }) {
                    ChartBlock(title: "Доходность, %", window: window, metric: \.yield, trend: window.yieldTrend).equatable()
                }
            } else {
                Text("За этот период нет истории для графика.").foregroundStyle(TA.muted)
            }
        }.panel()
    }
}

private struct QuoteMetric: View {
    let name: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3).fontWeight(.semibold).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

struct BondFactsView: View {
    var bond: BondFacts

    private var currencySuffix: String {
        bond.currency.map { " \($0)" } ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                QuoteMetric(name: "Цена от номинала", value: DisplayValue.number(bond.pricePercent, digits: 3, suffix: "%"))
                QuoteMetric(name: "Доходность", value: DisplayValue.number(bond.yieldPercent, digits: 3, suffix: "%"))
                QuoteMetric(name: "Ставка купона", value: DisplayValue.number(bond.couponPercent, suffix: "%"))
            }
            Text("\(bond.secid) · \(DisplayValue.quoteTime(bond.priceDate, bond.tradeTime)) · \(DisplayValue.text(bond.priceSource))")
                .font(.callout)
                .textSelection(.enabled)
            if let note = bond.dataDelayNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Паспорт облигации") {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    row("Эмитент", DisplayValue.text(bond.issuer))
                    row("ISIN", DisplayValue.text(bond.isin))
                    row("Номинал", DisplayValue.number(bond.faceValue, suffix: currencySuffix))
                    row("Валюта номинала", DisplayValue.text(bond.currency))
                    row("НКД", DisplayValue.number(bond.accruedInterest, suffix: currencySuffix))
                    row("Сумма купона", DisplayValue.number(bond.couponValue, suffix: currencySuffix))
                    row("Следующая выплата", DisplayValue.text(bond.nextCoupon))
                    row("Погашение", DisplayValue.text(bond.maturity))
                    row("Оферта", DisplayValue.text(bond.offerDate))
                    row("Событие доходности", DisplayValue.text(bond.yieldEvent))
                    row("Дюрация, дни", DisplayValue.number(bond.durationDays, digits: 0))
                    row("Мод. дюрация, годы", DisplayValue.number(bond.modifiedDuration))
                    row("G-спред, б.п.", DisplayValue.number(bond.gSpread))
                    row("Z-спред, б.п.", DisplayValue.number(bond.zSpread))
                }
                .padding(.top, 6)
                .textSelection(.enabled)
            }
            .accessibilityIdentifier("bond-facts")
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value)
        }
    }
}

struct StockFactsView: View {
    var stock: StockFacts

    var body: some View {
        let units = stock.currency.map { " \($0)" } ?? ""
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                QuoteMetric(name: stock.symbol, value: DisplayValue.number(stock.price, suffix: units))
                QuoteMetric(name: "Пред. закрытие", value: DisplayValue.number(stock.previousClose, suffix: units))
                if let price = stock.price, let previous = stock.previousClose, previous > 0 {
                    QuoteMetric(name: "Изменение", value: DisplayValue.number((price / previous - 1) * 100, suffix: "%"))
                }
            }
            Text("\(DisplayValue.quoteTime(stock.priceDate, stock.tradeTime)) · \(DisplayValue.text(stock.priceSource))")
                .font(.callout)
            if let isin = stock.isin {
                Text("ISIN · \(isin)").font(.caption).foregroundStyle(.secondary)
            }
            if let note = stock.dataDelayNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
    }
}

struct ChartBlock: View, Equatable {
    let title: String
    let window: ChartWindow
    let metric: KeyPath<PricePoint, Double?>
    let trend: TrendFit?

    private struct Reading: Identifiable {
        let id: Date
        let value: Double
    }

    var body: some View {
        let readings = window.points.compactMap { point -> Reading? in
            guard let y = point[keyPath: metric], y.isFinite, let day = DateStamp.parse(point.date) else { return nil }
            return Reading(id: day, value: y)
        }
        // A straight line and its parallel bands only require their two endpoints.
        let line = trend.map { trend in
            [trend.startDate, trend.endDate].compactMap { stamp -> Reading? in
                guard let date = DateStamp.parse(stamp), let y = BondMath.fittedValue(trend: trend, date: stamp), y.isFinite else { return nil }
                return Reading(id: date, value: y)
            }
        } ?? []
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            if !readings.isEmpty {
                Plot(title: title, readings: readings, line: line, band: (trend?.sigma ?? 0) * 2)
                    .id(window.months)
                if let trend, line.count == 2 {
                    HStack {
                        Capsule().fill(.orange).frame(width: 16, height: 2)
                        Text(String(format: "Тренд %+.5f в день · R² %.3f · ±2σ = %.3f", trend.slopePerDay, trend.rSquared, 2 * trend.sigma))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Для тренда нужно не менее 8 наблюдений.").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("За этот период нет данных.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private struct Plot: View {
        let title: String
        let readings: [Reading]
        let line: [Reading]
        let band: Double
        private final class Cursor: ObservableObject { @Published var date: Date? }
        @StateObject private var cursor = Cursor()

        var body: some View {
            let bounds = readings.map(\.value) + line.flatMap { [$0.value - band, $0.value + band] }
            let selected = cursor.date.flatMap { day in
                readings.min { abs($0.id.timeIntervalSince(day)) < abs($1.id.timeIntervalSince(day)) }
            }
            if let selected {
                Text("\(DateStamp.day.string(from: selected.id)) · \(DisplayValue.number(selected.value, digits: 3))")
                    .font(.caption.monospacedDigit()).foregroundStyle(TA.blue)
            } else if let first = readings.first, let last = readings.last {
                Text("\(DateStamp.day.string(from: first.id)) — \(DateStamp.day.string(from: last.id)) · Точек \(readings.count)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(line) { point in
                    AreaMark(
                        x: .value("Дата", point.id),
                        yStart: .value("Низ", point.value - band),
                        yEnd: .value("Верх", point.value + band)
                    )
                    .foregroundStyle(.orange.opacity(0.12))
                    LineMark(x: .value("Дата", point.id), y: .value("Тренд", point.value), series: .value("Ряд", "Тренд"))
                        .foregroundStyle(.orange)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                }
                ForEach(readings) { point in
                    if readings.count == 1 {
                        PointMark(x: .value("Дата", point.id), y: .value(title, point.value))
                    } else {
                        LineMark(x: .value("Дата", point.id), y: .value(title, point.value), series: .value("Ряд", title))
                            .foregroundStyle(TA.blue)
                    }
                }
                if let selected {
                    RuleMark(x: .value("Дата", selected.id)).foregroundStyle(.secondary.opacity(0.6))
                    PointMark(x: .value("Дата", selected.id), y: .value(title, selected.value))
                        .foregroundStyle(TA.blue)
                }
            }
            .chartXSelection(value: $cursor.date)
            .chartYScale(domain: ChartBlock.yDomain(bounds))
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
            .environment(\.timeZone, DateStamp.day.timeZone)
            .frame(height: 180)
        }
    }

    private static func yDomain(_ values: [Double]) -> ClosedRange<Double> {
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let pad = high > low ? (high - low) * 0.1 : max(abs(low) * 0.01, 0.001)
        return (low - pad)...(high + pad)
    }
}

struct VerdictView: View {
    var title: String
    var version: VerdictVersion
    var fullText = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(version.createdAt.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
            Text(version.stance.rawValue).fontWeight(.semibold)
            if fullText { Text(version.text) }
            labeled("Основания", version.reasons)
            labeled("Риски", version.risks)
            labeled("Пробелы", version.gaps)
            labeled("Пересмотр", version.reviewConditions)
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private func labeled(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                ForEach(items.indices, id: \.self) { index in Text("• \(items[index])") }
            }
        }
    }
}


struct AgentsPane: View {
    @EnvironmentObject var model: AppModel
    var run: AnalysisRun
    var ask: () -> Void

    var body: some View {
        HStack {
            Text("Отметьте участников для вопроса.").foregroundStyle(TA.muted)
            Spacer()
            Button("Вопрос агентам · \(model.selectedRoles.count)") {
                model.questionMode = .roles
                ask()
            }.disabled(model.isRunning)
        }
        ForEach(["Аналитики", "Исследование", "Сделка", "Риск", "Решение"], id: \.self) { group in
            let agents = run.agents.filter { $0.role.group == group }
            if !agents.isEmpty {
                Text(group.uppercased()).sectionCaption()
                ForEach(agents) { agent in
                    let ready = agent.status == "готово"
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Toggle(agent.role.title, isOn: Binding(get: { ready && model.selectedRoles.contains(agent.role) }, set: { on in
                                if on { model.selectedRoles.insert(agent.role) } else { model.selectedRoles.remove(agent.role) }
                            })).font(.headline).disabled(!ready || model.isRunning)
                            Spacer()
                            Text(agent.model).font(.callout).foregroundStyle(TA.muted).lineLimit(1)
                            Text(agent.status).font(.caption).foregroundStyle(ready ? TA.green : TA.muted)
                        }
                        if ready {
                            if let label = agent.positionLabel { Text(label).font(.callout.bold()).foregroundStyle(TA.blue) }
                            Text(agent.summary).lineLimit(3).foregroundStyle(TA.muted).textSelection(.enabled)
                            DisclosureGroup("Полная аргументация") {
                                Text(agent.body).lineSpacing(3).textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else { Text(agent.body).foregroundStyle(TA.muted) }
                    }.panel()
                }
            }
        }
    }
}

private struct QuestionPane: View {
    @EnvironmentObject var model: AppModel
    let run: AnalysisRun
    var choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Вопрос агентам").font(.title3.bold())
            TextField("Что вы хотите уточнить по этому отчёту?", text: $model.questionText, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(3...7).padding(10).background(TA.canvas, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityIdentifier("question-field")
            HStack {
                Picker("Кому", selection: $model.questionMode) {
                    Text("Выбранным (\(model.selectedRoles.count))").tag(QuestionMode.roles)
                    Text("Всем").tag(QuestionMode.all)
                    Text("Дирижёр выберет").tag(QuestionMode.conductor)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                if model.questionMode != .conductor { Toggle("и Дирижёру", isOn: $model.includeConductor) }
                Spacer()
                Button("Спросить") { model.ask() }.buttonStyle(PrimaryButton())
                    .accessibilityIdentifier("ask-button")
                    .disabled(!model.canDiscuss(run) || model.questionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || (model.questionMode == .roles && model.selectedRoles.isEmpty))
            }
            if model.questionMode == .roles {
                HStack {
                    Button("Выбрать агентов", action: choose)
                    Text(AgentRole.analysisChain.filter(model.selectedRoles.contains).map(\.title).joined(separator: ", "))
                        .foregroundStyle(TA.muted).lineLimit(2)
                }
            }
            if run.request.mode == .live {
                Text("Получатели · " + model.configuration.label(for: model.questionRoles))
                    .font(.callout).foregroundStyle(TA.muted)
                Text("Оценка по выбранным ролям · до \(model.questionRoles.count) вызовов · \(model.configuration.priceLabel(for: model.questionRoles))")
                    .font(.callout).foregroundStyle(TA.muted)
            }
            Text("Ответы сохраняются в этом отчёте. Чтобы учесть их в выводе, нажмите «Пересчитать вердикт» на вкладке «Обзор».")
                .font(.callout).foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
        }.panel().disabled(model.isRunning)
        ForEach(run.questions.reversed()) { turn in
            VStack(alignment: .leading, spacing: 10) {
                Text(turn.text).font(.headline)
                ForEach(turn.answers) { answer in
                    Text("\(answer.role.title) · \(answer.model)").foregroundStyle(TA.blue)
                    Text(answer.text).lineSpacing(3)
                }
                if let summary = turn.conductorSummary { Divider(); Text(summary) }
            }.textSelection(.enabled).panel()
        }
    }
}

private struct SourcePane: View {
    let run: AnalysisRun
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Рыночные данные").font(.headline)
            Text(run.bond?.priceSource ?? run.stock?.priceSource ?? run.dataStatus)
            Text(run.bond?.dataDelayNote ?? run.stock?.dataDelayNote ?? run.dataStatus).foregroundStyle(TA.muted)
        }.textSelection(.enabled).panel()
        if run.request.mode == .live {
            ForEach([Analyst.news, .social]) { analyst in
                let items = run.publications.filter { $0.analyst == analyst }
                VStack(alignment: .leading, spacing: 11) {
                    Text(analyst == .news ? "Новости" : "Обсуждения и сентимент").font(.headline)
                    if items.isEmpty {
                        if !run.request.analysts.contains(analyst) { Text("Аналитик отключён для этого прогона.") }
                        else if analyst == .news && run.request.market == .bonds && !run.request.webSearch {
                            Text("Поиск для облигаций отключён.")
                        } else { Text("Публикаций нет или источник недоступен.") }
                    }
                    ForEach(items.indices, id: \.self) { index in
                        let item = items[index]
                        Divider()
                        Text("[\(index + 1)] \(item.publisher) · \(item.date)").font(.caption).foregroundStyle(TA.muted)
                        if let url = URL(string: item.url), url.scheme == "https", url.host != nil {
                            Link(item.title, destination: url)
                        } else { Text(item.title) }
                        if !item.excerpt.isEmpty && item.excerpt != item.title {
                            Text(item.excerpt).textSelection(.enabled).foregroundStyle(TA.muted)
                        }
                    }
                }.panel()
            }
            Text("Публикации и мнения авторов не проверены. Google News предоставляет заголовок и ссылку на публикацию.")
                .font(.callout).foregroundStyle(TA.muted)
        }
    }
}

private struct CostPane: View {
    let run: AnalysisRun
    var body: some View {
        let subscriptions = run.subscriptionUsage
        if run.request.xSearchProfile != nil {
            VStack(alignment: .leading, spacing: 6) {
                Text("Поиск в X · \(run.xPrice)").font(.headline)
                Text(run.xSearchNote ?? "Отдельно от бюджета анализа.").foregroundStyle(TA.muted)
            }.panel()
        }
        let hasOtherCalls = subscriptions.isEmpty || run.hasUsageOutsidePlan
        if !subscriptions.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(subscriptions, id: \.name) { usage in
                    Text("Подписка · \(usage.name)").font(.headline)
                    HStack(alignment: .top) {
                        QuoteMetric(name: "Вызовов", value: usage.count.formatted())
                        QuoteMetric(name: "Входные токены", value: usage.inputTokens?.formatted() ?? "нет данных")
                        QuoteMetric(name: "Выходные токены", value: usage.outputTokens?.formatted() ?? "нет данных")
                        if let allowance = usage.allowanceUSD {
                            QuoteMetric(name: "Расход лимита, USD", value: allowance.formatted(.number.precision(.fractionLength(0...8))))
                        }
                    }
                    if usage.partial { Text(ReportExporter.partialUsageNotice).foregroundStyle(.orange) }
                }
                Text(ReportExporter.subscriptionNotice).font(.callout).foregroundStyle(TA.muted)
            }.panel().textSelection(.enabled)
        }
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Журнал вызовов").font(.title3.bold())
                Spacer()
                if hasOtherCalls {
                    if !subscriptions.isEmpty { Text("Вне подписки").foregroundStyle(TA.muted) }
                    Text(DisplayValue.price(run.estimatedCostUSD)).font(.title3.bold()).monospacedDigit()
                }
            }
            if run.callLog.isEmpty {
                Text("Модель по API не вызывалась.").foregroundStyle(TA.muted)
            }
            ForEach(run.callLog) { entry in
                Divider()
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(AgentRole(rawValue: entry.role)?.title ?? entry.role).fontWeight(.medium)
                        Text(entry.model).font(.callout).foregroundStyle(TA.muted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(entry.detail).monospacedDigit().multilineTextAlignment(.trailing)
                        Text(entry.at.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(TA.muted)
                    }
                }
            }
        }.panel().textSelection(.enabled)
        if hasOtherCalls {
            Text("API — сумма из ответа провайдера. Оценка рассчитана по токенам и ставкам модели. Если данные об использовании отсутствуют, учитывается резерв. Стоимость в счёте провайдера может отличаться.")
                .font(.callout).foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ReviewPane: View {
    var run: AnalysisRun
    var body: some View {
        let checks = run.checks
        VStack(alignment: .leading, spacing: 12) {
            Text("Проверка анализа").font(.title3.bold())
            Text(run.checkSummary).foregroundStyle(TA.blue)
            if let b = run.bond {
                Text(b.defaultDescription)
                if let full = b.fullPrice {
                    Text("Цена с НКД · \(DisplayValue.number(full)) \(DisplayValue.text(b.currency))")
                    Text("Номинал × цена в процентах / 100 + НКД").font(.caption).foregroundStyle(TA.muted)
                }
            }
            if checks.isEmpty { Text("Автоматическая проверка не выявила расхождений.").foregroundStyle(TA.muted) }
            ForEach(checks.indices, id: \.self) { i in
                Divider()
                HStack(alignment: .top) {
                    Image(systemName: "info.circle").foregroundStyle(.orange)
                    Text(checks[i]).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.textSelection(.enabled).panel()
        if !run.agents.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Позиции участников").font(.headline)
                ForEach(run.agents) { agent in
                    HStack {
                        Text(agent.role.title)
                        Spacer()
                        Text(agent.positionLabel ?? (agent.status == "готово" ? "Нет явной позиции" : agent.status))
                            .foregroundStyle(TA.muted)
                    }
                }
            }.panel()
        }
        if let stages = run.stages, !stages.isEmpty {
            DisclosureGroup("Этапы анализа") {
                ForEach(stages.indices, id: \.self) { i in
                    let event = stages[i]
                    let label = ["started": "Старт", "completed": "Готово", "failed": "Ошибка",
                                 "cancelled": "Остановлено", "skipped": "Пропуск"][event.status] ?? event.status
                    HStack {
                        Text(event.at.formatted(date: .omitted, time: .standard)).monospacedDigit()
                        Text("\(event.role.title) · \(event.round)")
                        Spacer()
                        Text(label).foregroundStyle(TA.muted)
                    }.padding(.top, 4)
                }
            }.panel()
        }
    }
}
