import SwiftUI
import UniformTypeIdentifiers
// Select SwiftUI’s State property wrapper even on CLT SDKs without the State macro plug-in.
typealias LocalState<Value> = SwiftUI.State<Value>


// Palette and hierarchy follow the Trading agents web workspace.
enum TA {
    static let canvas = Color(red: 0.063, green: 0.070, blue: 0.088)
    static let surface = Color(red: 0.094, green: 0.106, blue: 0.135)
    static let edge = Color.white.opacity(0.115)
    static let blue = Color(red: 0.49, green: 0.62, blue: 1)
    static let muted = Color(red: 0.66, green: 0.70, blue: 0.77)
    static let green = Color(red: 0.39, green: 0.83, blue: 0.68)
}

extension View {
    func panel(_ inset: CGFloat = 16) -> some View {
        padding(inset).frame(maxWidth: .infinity, alignment: .leading)
            .background(TA.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(TA.edge))
    }
    func sectionCaption() -> some View {
        font(.system(size: 11, weight: .bold)).tracking(1).foregroundStyle(TA.muted)
    }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.semibold)
            .padding(.horizontal, 13).frame(height: 33)
            .foregroundStyle(TA.canvas).background(TA.blue, in: RoundedRectangle(cornerRadius: 7))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            ControlBar().disabled(model.exporting)
            Divider()
            HStack(spacing: 0) {
                HistorySidebar().frame(width: 225).disabled(model.exporting)
                Divider()
                VStack(spacing: 0) {
                    ExportStatus()
                    if let warning = model.storageWarning { Text(warning).foregroundStyle(.orange).padding(6) }
                    if let banner = model.banner, !model.isRunning || model.selectedRun != nil {
                        HStack {
                            if model.isRunning { ProgressView().controlSize(.small) }
                            Text(banner).textSelection(.enabled)
                            Spacer()
                            if !model.isRunning {
                                Button { model.banner = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
                            }
                        }
                        .padding(10).background(TA.blue.opacity(0.10)).accessibilityIdentifier("banner")
                    }
                    if let run = model.selectedRun {
                        ReportPane(run: run).id(run.id)
                    } else if model.isRunning {
                        RunProgress()
                    } else {
                        EmptyReport()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Label("Бесплатное приложение", systemImage: "checkmark.seal").foregroundStyle(TA.green)
                Spacer()
                Text(ReportExporter.disclaimer)
                Spacer()
                Text("API и подписки оплачиваются отдельно")
            }.font(.caption).foregroundStyle(TA.muted).padding(.horizontal, 16).padding(.vertical, 8)
        }
        .background(TA.canvas).preferredColorScheme(.dark).tint(TA.blue)
        .sheet(isPresented: $model.showSettings) { SettingsSheet().environmentObject(model) }
    }
}

private struct ExportStatus: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if model.exporting {
            HStack {
                ProgressView().controlSize(.small)
                Text("Сохраняю отчёт…")
            }.padding(10)
        } else if let notice = model.exportNotice {
            HStack(spacing: 10) {
                switch notice {
                case .saved(let url):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(TA.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Сохранено · \(url.lastPathComponent)").fontWeight(.medium)
                        Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                            .font(.caption).foregroundStyle(TA.muted).textSelection(.enabled)
                    }.lineLimit(1).truncationMode(.middle).help(url.path)
                    Spacer(minLength: 4)
                    Button("Открыть") {
                        guard checkFile(url) else { return }
                        if !NSWorkspace.shared.open(url) {
                            model.banner = "Файл сохранён. Выберите программу для открытия в Finder."
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }.accessibilityIdentifier("export-open")
                    Button("Показать в Finder") {
                        if checkFile(url) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }.accessibilityIdentifier("export-reveal")
                case .failed(let message):
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    Text(message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                case .cancelled:
                    Text("Сохранение отменено. Файл не создан.").foregroundStyle(TA.muted)
                    Spacer()
                }
                Button { model.exportNotice = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).help("Скрыть сообщение")
            }.padding(.horizontal, 15).padding(.vertical, 10)
                .background(TA.blue.opacity(0.10))
        }
    }

    private func checkFile(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else {
            model.exportNotice = .failed("Файл перемещён или удалён. Скачайте отчёт ещё раз.")
            return false
        }
        return true
    }
}

private struct ControlBar: View {
    @EnvironmentObject private var model: AppModel
    @LocalState private var options = false
    @LocalState private var calendar = false
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text("Trading agents").font(.system(size: 16, weight: .bold)).fixedSize()
                HStack(spacing: 0) {
                    ForEach(Market.allCases) { market in
                        Button(market.title) { model.market = market }
                            .buttonStyle(.plain).padding(.horizontal, 11).frame(height: 33)
                            .foregroundStyle(model.market == market ? TA.canvas : Color.primary)
                            .background(model.market == market ? TA.blue : Color.clear)
                            .accessibilityAddTraits(model.market == market ? .isSelected : [])
                    }
                }.fixedSize().clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(TA.edge))
                HStack {
                    TextField(model.market == .bonds ? "Номер, код или ISIN" : "Тикер, например SBER", text: $model.ticker)
                        .textFieldStyle(.plain).accessibilityIdentifier("ticker-field")
                        .onSubmit { model.searchInstrument() }
                    Button { model.searchInstrument() } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.plain).help("Найти инструмент").accessibilityIdentifier("search-button")
                }.padding(.horizontal, 10).frame(minWidth: 117, maxWidth: 360, minHeight: 33)
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(TA.edge))
                Button {
                    calendar = true
                } label: {
                    HStack {
                        Text(model.useDate ? DateStamp.day.string(from: model.tradeDate) : "Сегодня")
                        Image(systemName: "calendar")
                    }.padding(.horizontal, 10).frame(height: 33)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(TA.edge))
                }.buttonStyle(.plain).fixedSize()
                    .popover(isPresented: $calendar) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Дата анализа").font(.headline)
                            DatePicker("На дату", selection: Binding(get: { model.tradeDate }, set: {
                                model.tradeDate = $0
                                model.useDate = true
                            }), in: ...Date(), displayedComponents: .date)
                            .labelsHidden().datePickerStyle(.graphical).environment(\.timeZone, DateStamp.day.timeZone)
                            HStack {
                                Button("Сегодня") { model.useDate = false; model.tradeDate = Date(); calendar = false }
                                Spacer()
                                Button("Выбрать") { model.useDate = true; calendar = false }
                            }
                        }.padding()
                    }
                Button { options = true } label: {
                    HStack(spacing: 5) { Text("Настройки"); Image(systemName: "chevron.down").font(.caption) }
                }.buttonStyle(.plain).fixedSize().accessibilityIdentifier("settings-button")
                    .onChange(of: model.editingParameters) { _, edit in
                        if edit { options = true; model.editingParameters = false }
                    }
                    .popover(isPresented: $options) {
                        RunSettings { options = false; model.showSettings = true }
                    }
                Spacer(minLength: 0)
            }
            .disabled(model.isRunning)
            .padding(.trailing, 183)
            .overlay(alignment: .trailing) {
                if model.isRunning {
                    Button(model.selectedRun == nil ? "Остановить анализ" : "Отменить") { model.cancel() }.buttonStyle(PrimaryButton()).accessibilityIdentifier("cancel-button")
                } else {
                    Button(model.mode == .quotes ? "Показать котировки" : "Запустить анализ") { model.startAnalysis() }
                        .buttonStyle(PrimaryButton()).accessibilityIdentifier("run-button")
                        .help("⌘↩").disabled(model.exporting)
                }
            }
            if !model.hits.isEmpty && model.selectedRun == nil {
                Picker(model.market == .bonds ? "Выпуск" : "Акция", selection: $model.selectedHit) {
                    Text("Выберите инструмент").tag(Optional<InstrumentHit>.none)
                    ForEach(model.hits) { hit in
                        Text([hit.shortName, hit.secid, hit.isin, hit.board].compactMap { $0 }.joined(separator: " · "))
                            .tag(Optional(hit))
                    }
                }.disabled(model.isRunning).accessibilityIdentifier("issue-picker")
            }
        }.padding(.horizontal, 16).padding(.vertical, 12).background(TA.surface)
    }
}

private struct RunSettings: View {
    @EnvironmentObject var model: AppModel
    var configure: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Аналитики").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]) {
                ForEach(model.availableAnalysts) { analyst in
                    Toggle(analyst.title, isOn: Binding(get: { model.analysts.contains(analyst) }, set: { on in
                        if on { model.analysts.insert(analyst) } else { model.analysts.remove(analyst) }
                    }))
                }
            }
            rounds("Раунды дебатов Быка и Медведя", $model.debateRounds)
            rounds("Раунды обсуждения риска", $model.riskRounds)
            Toggle("Поиск новостей и Reddit по облигациям", isOn: $model.webSearch)
                .fixedSize(horizontal: false, vertical: true)
            Text("По облигациям поиск можно отключить. Роли без доступных источников пропускаются.")
                .font(.caption).foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
            Divider()
            if model.configuration.selected(for: model.plannedRoles).contains(where: { $0.provider.isSubscription }) {
                Text("Лимиты плана доступны в «Модели и API». Бюджет относится к вызовам с оплатой по расходу.")
                    .font(.caption).foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
            }
            BudgetField()
            Button("Модели, ключи API и источники…", action: configure)
                .frame(maxWidth: .infinity)
        }.padding(18).frame(width: 330)
    }

    private func rounds(_ label: String, _ count: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
            Picker(label, selection: count) {
                ForEach(1...3, id: \.self) { Text(String($0)).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
        }
    }
}

private struct HistorySidebar: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ПРОГОНЫ").sectionCaption()
                Spacer()
                Button { model.newRun() } label: { Image(systemName: "plus").frame(width: 22, height: 20) }
                    .buttonStyle(.plain).help("Новый анализ").keyboardShortcut("n")
            }
            TextField("Поиск по истории", text: $model.historyQuery)
                .textFieldStyle(.plain).padding(8).background(TA.surface, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityIdentifier("history-search")
            ScrollView {
                LazyVStack(spacing: 5) {
                    if model.filteredRuns.isEmpty {
                        Text(model.runs.isEmpty ? "Здесь появятся отчёты" : "Совпадений нет")
                            .font(.callout).foregroundStyle(TA.muted).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(model.filteredRuns) { run in
                        let chosen = model.selectedID == run.id
                        Button { model.selectRun(run.id) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(run.bond?.shortName ?? run.stock?.symbol ?? run.request.ticker)
                                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text("\(DateStamp.day.string(from: run.createdAt)) · \(run.request.mode.title)")
                                    .font(.caption).foregroundStyle(TA.muted).lineLimit(1)
                            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(chosen ? TA.surface : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(chosen ? TA.blue : Color.clear))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(run.createdAt.formatted(date: .long, time: .standard))
                    }
                }.padding(1)
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                Picker("Режим", selection: $model.mode) {
                    ForEach([RunMode.live, .quotes, .demo], id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(maxWidth: .infinity)
                if model.mode == .live {
                    Button { model.showSettings = true } label: {
                        HStack {
                            Image(systemName: "slider.horizontal.3").foregroundStyle(TA.blue)
                            Text("Модели и API").fontWeight(.medium)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("models-button")
                    Text(model.configuration.primary.displayName).lineLimit(1).font(.caption).foregroundStyle(TA.muted)
                        .help(model.configuration.label(for: model.plannedRoles))
                    if !model.configuration.overrides.isEmpty {
                        Text("Назначения по ролям · \(model.configuration.overrides.count)").font(.caption).foregroundStyle(TA.blue)
                    }
                    CostPreview()
                } else {
                    Text(model.mode == .demo ? "Синтетические данные" : "Биржевые данные без ИИ")
                        .font(.caption).foregroundStyle(TA.muted)
                    Button("Модели и API…") { model.showSettings = true }
                }
            }
            Divider()
            ExportControls()
        }.padding(15).disabled(model.isRunning || model.exporting)
    }
}

private struct ExportControls: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        if let run = model.selectedRun {
            Text("Скачать отчёт").fontWeight(.semibold)
            HStack(spacing: 8) {
                ForEach(ReportFormat.allCases) { format in
                    Button { model.downloadReport(format) } label: {
                        Label(format.rawValue.uppercased(), systemImage: "arrow.down.to.line")
                            .frame(maxWidth: .infinity)
                    }.controlSize(.large)
                        .help("Скачать в «Загрузки/Trading Agent»")
                        .accessibilityIdentifier("export-" + format.rawValue)
                }
            }
            Text("Загрузки › Trading Agent").font(.caption).foregroundStyle(TA.muted)
            Menu("Сохранить как…") {
                ForEach(ReportFormat.allCases) { format in
                    Button(format == .docx ? "Word (.docx)…" : "Excel (.xlsx)…") {
                        saveAs(run, format)
                    }
                }
            }.accessibilityIdentifier("export-save-as")
        } else {
            Text("После анализа").fontWeight(.medium)
            Picker("Вывести в формате", selection: $model.format) {
                Text("На экране").tag(Optional<ReportFormat>.none)
                ForEach(ReportFormat.allCases) { Text($0.rawValue.uppercased()).tag(Optional($0)) }
            }.labelsHidden().pickerStyle(.segmented).accessibilityIdentifier("export-format")
            Text(model.format == nil ? "Откройте готовый отчёт слева, чтобы скачать его." :
                    "После расчёта файл сохранится в «Загрузки/Trading Agent».")
                .font(.caption).foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func saveAs(_ run: AnalysisRun, _ format: ReportFormat) {
        guard !model.exporting, !model.isRunning, let window = NSApp.mainWindow ?? NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        let folder = ReportExporter.downloads
        panel.directoryURL = FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        panel.nameFieldStringValue = ReportExporter.filename(run, format: format)
        if let type = UTType(filenameExtension: format.rawValue) { panel.allowedContentTypes = [type] }
        panel.canCreateDirectories = true
        panel.title = "Сохранить отчёт"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url, model.selectedID == run.id else {
                model.exportNotice = .cancelled
                return
            }
            model.downloadReport(format, to: url)
        }
    }
}

struct CostPreview: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        let plan = model.configuration
        let roles = model.plannedRoles
        let subscribed = plan.selected(for: roles).contains { $0.provider.isSubscription }
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Цена запроса")
                Spacer()
                Text(plan.primary.priceLabel).monospacedDigit().fontWeight(.semibold)
            }
            Text("До \(roles.count) вызовов · прогон \(plan.priceLabel(for: roles))")
                .foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
            if model.usageCount > 0 && model.selectedRun == nil && !model.isRunning {
                Text(subscribed && model.usageUSD == 0 ? "Вызовов до остановки · \(model.usageCount)" :
                    "Учтено до остановки · \(DisplayValue.price(model.usageUSD))").foregroundStyle(.orange)
            }
            if model.configuration.xProfile != nil {
                Text("+ 1 поиск в X вне бюджета API").foregroundStyle(.orange)
            }
            if let issue = model.launchIssue {
                Button(issue) { model.showSettings = true }
                    .buttonStyle(.plain).foregroundStyle(TA.blue).fixedSize(horizontal: false, vertical: true)
            }
        }.font(.caption)
            .help(subscribed ? "Вызовы расходуют квоту подписки. При совмещении с платными API указана оценка дополнительных расходов." : "Примерная стоимость одного вызова основной модели при 3 000 входных и 1 000 выходных токенов. Для прогона учитываются назначения по ролям и раунды.")
    }
}

private struct EmptyReport: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(model.mode == .quotes ? "Котировки и графики" : "Анализ акции или облигации командой агентов")
                .font(.system(size: 23, weight: .bold))
            Text(model.mode == .demo ? "Учебный режим использует синтетические данные. Выберите пример для разбора без сетевых запросов." :
                    "Выберите рынок и введите тикер, номер ОФЗ или ISIN. Чтобы найти бумагу по названию, нажмите на лупу. Если дату оставить пустой, приложение запросит последние доступные данные.")
                .foregroundStyle(TA.muted).lineSpacing(4)
            HStack(spacing: 10) {
                example("ОФЗ 26238", .bonds, "26238")
                example("Сбербанк · SBER", .moex, "SBER")
                example("Apple · AAPL", .us, "AAPL")
            }
            if model.mode == .live {
                Text("Настройте свою модель в разделе «Модели и API». По умолчанию все роли используют основную модель. Для отдельных аналитиков можно выбрать другие подключения.")
                    .lineSpacing(4)
                Button("Модели и API…") { model.showSettings = true }.buttonStyle(PrimaryButton())
            }
            Text("Россия · Мосбиржа с задержкой     /     США · Yahoo Finance")
                .font(.callout).foregroundStyle(TA.muted)
            Spacer()
        }.frame(maxWidth: 820, alignment: .leading).padding(.horizontal, 30).padding(.top, 46)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func example(_ name: String, _ market: Market, _ ticker: String) -> some View {
        Button(name) {
            model.market = market
            model.ticker = ticker
            model.useDate = false
            if model.mode == .demo { model.startAnalysis() }
        }.controlSize(.large)
    }
}

private struct RunProgress: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("\(model.ticker) · \(model.market.title)").font(.title.bold())
                Spacer()
                if model.configuration.selected(for: model.plannedRoles).contains(where: { $0.provider.isSubscription }) {
                    Text(model.usageUSD > 0 ? "Подписка + " + DisplayValue.price(model.usageUSD) : "По подписке").font(.headline)
                } else {
                    Text(DisplayValue.price(model.usageUSD)).font(.title2.bold()).monospacedDigit()
                }
            }
            HStack {
                ProgressView().controlSize(.small)
                Text(model.phase).font(.headline).accessibilityIdentifier("banner")
                Spacer()
                if model.mode == .live { Text("Вызовов API · \(model.usageCount)").foregroundStyle(TA.muted) }
            }.panel()
            if model.mode == .live {
                Text("МОДЕЛИ ПРОГОНА").sectionCaption()
                Text(model.configuration.label(for: model.plannedRoles)).foregroundStyle(TA.muted)
                ProgressView(value: Double(model.usageCount), total: Double(max(1, model.usageCount, model.plannedRoles.count)))
            }
            Spacer()
        }.padding(24)
    }
}
