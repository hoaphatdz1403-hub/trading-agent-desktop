import SwiftUI

struct BudgetField: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Бюджет на прогон").fontWeight(.medium)
                Spacer()
                Text(DisplayValue.price(model.budgetUSD)).monospacedDigit()
                Stepper("Бюджет в долларах", value: $model.budgetUSD, in: 0...8, step: 0.5).labelsHidden()
            }
            HStack {
                ForEach([0.0, 0.5, 1, 2, 4, 8], id: \.self) { limit in
                    Button(limit == 0 ? "Выкл." : "$" + limit.formatted(.number)) { model.budgetUSD = limit }
                        .foregroundStyle(model.budgetUSD == limit ? TA.blue : Color.primary)
                }
            }.controlSize(.small)
            Text("Ориентир расходов на API. При выходе сбрасывается. Строгий лимит задаётся у провайдера.")
                .font(.caption).foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct SettingsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @LocalState private var tab = "Подключения"
    @LocalState private var draft = ModelProfile.legacyXAI
    @LocalState private var key = ""
    @LocalState private var input = ""
    @LocalState private var output = ""
    @LocalState private var status: String?
    @LocalState private var models: [String] = []
    @LocalState private var listing = false
    @LocalState private var quota: PlanQuota?
    @LocalState private var deleteKey = false
    @LocalState private var removeProfile = false
    @LocalState private var confirmZero = false
    @LocalState private var useAfterSave = true

    private var existing: ModelProfile? { model.configuration.profiles.first(where: { $0.id == draft.id }) }
    private var hasKey: Bool { model.hasKeys.contains(draft.id) && existing?.baseURL == draft.baseURL }
    private var newProfile: Bool { existing == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Настройки").font(.title2.bold())
                Spacer()
                Picker("Раздел", selection: $tab) {
                    ForEach(["Подключения", "Модели по ролям", "Источники"], id: \.self) { Text($0).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 410).disabled(listing)
            }
            Divider()
            Group {
                switch tab {
                case "Подключения": connections
                case "Модели по ролям": routing
                default: sources
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack {
                if tab == "Подключения" {
                    Text(status ?? "Ключи хранятся в Связке ключей macOS.")
                        .foregroundStyle(status == nil ? TA.muted : TA.blue).font(.callout)
                        .textSelection(.enabled).lineLimit(3)
                    Spacer()
                    Button("Закрыть") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Сохранить") { save() }.buttonStyle(PrimaryButton()).disabled(listing).accessibilityIdentifier("save-connection")
                } else {
                    Text("Изменения применяются сразу.").font(.callout).foregroundStyle(TA.muted)
                    Spacer()
                    Button("Готово") { dismiss() }.buttonStyle(PrimaryButton()).keyboardShortcut(.cancelAction)
                }
            }.frame(minHeight: 40)
        }
        .frame(width: 775, height: 555).padding(21).background(TA.canvas)
        .onAppear { choose(model.configuration.primary) }
        .onDisappear { key = "" }
        .alert("Удалить ключ этого подключения?", isPresented: $deleteKey) {
            Button("Удалить", role: .destructive) {
                do { try model.deleteKey(draft); key = ""; status = "Ключ удалён." }
                catch { status = error.localizedDescription }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Удалить подключение и его ключ?", isPresented: $removeProfile) {
            Button("Удалить", role: .destructive) {
                do {
                    if let existing, model.hasKeys.contains(existing.id) { try model.deleteKey(existing) }
                    model.configuration.remove(draft.id)
                    choose(model.configuration.primary)
                } catch { status = error.localizedDescription }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Назначенные роли вернутся к основной модели. Сохранённые отчёты останутся на Mac.") }
        .alert("Подтвердите бесплатный тариф", isPresented: $confirmZero) {
            Button("Подтвердить") { save(zeroConfirmed: true) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("При нулевых ставках приложение не сможет оценить списания. Убедитесь, что провайдер действительно обслуживает эту модель бесплатно.")
        }
    }

    private var connections: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("МОИ МОДЕЛИ").sectionCaption()
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(model.configuration.profiles) { profile in
                            Button { choose(profile) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(profile.provider.title).fontWeight(.medium)
                                        Spacer()
                                        if model.configuration.primaryID == profile.id {
                                            Image(systemName: "star.fill").foregroundStyle(TA.blue).help("Основная модель")
                                        }
                                    }
                                    Text(profile.model).foregroundStyle(TA.muted).font(.caption).lineLimit(2)
                                }.panel(10).overlay(RoundedRectangle(cornerRadius: 10).stroke(profile.id == draft.id ? TA.blue : .clear))
                            }.buttonStyle(.plain)
                        }
                    }.padding(1)
                }
                Button { choose(ModelProfile(provider: .openai)) } label: {
                    Label("Добавить модель", systemImage: "plus")
                }
                if !newProfile && model.configuration.profiles.count > 1 {
                    Button("Удалить подключение…", role: .destructive) { removeProfile = true }
                }
            }.frame(width: 185)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(newProfile ? "Новое подключение" : "Подключение").font(.headline)
                        Spacer()
                        Picker("Провайдер", selection: Binding(get: { draft.provider }, set: {
                            if $0 != draft.provider { choose(ModelProfile(provider: $0)) }
                        })) {
                            Section("Токен-планы") {
                                ForEach(ModelProvider.allCases.filter(\.isSubscription)) { Text($0.title).tag($0) }
                            }
                            Section("Оплата по расходу") {
                                ForEach(ModelProvider.allCases.filter { !$0.isSubscription && !$0.supportsCustomAddress }) {
                                    Text($0.title).tag($0)
                                }
                            }
                            Section("Локальные и другие API") {
                                ForEach(ModelProvider.allCases.filter(\.supportsCustomAddress)) { Text($0.title).tag($0) }
                            }
                        }.frame(width: 305).accessibilityIdentifier("provider-picker")
                    }
                    if draft.supportsCustomURL {
                        HStack {
                            Text("Адрес API")
                            TextField("https://…/v1", text: Binding(get: { draft.baseURL }, set: {
                                draft.baseURL = $0
                                key = ""
                                models = []
                                status = nil
                            })).disabled(existing != nil && model.hasKeys.contains(draft.id)).accessibilityIdentifier("api-base")
                        }
                        if existing != nil && model.hasKeys.contains(draft.id) {
                            Text("Для другого адреса добавьте новое подключение. Ключ привязан к текущему адресу.")
                                .font(.caption).foregroundStyle(TA.muted)
                        }
                    }
                    HStack {
                        Text(draft.provider.isSubscription ? "Ключ плана" : "Ключ API")
                        SecureField(hasKey ? "Сохранён · введите новый для замены" : draft.isLocal ? "Необязательно" : "Вставьте ключ провайдера", text: $key)
                            .accessibilityIdentifier("provider-api-key")
                            .onChange(of: key) { _, _ in quota = nil; status = nil }
                        if hasKey {
                            Button("Удалить…", role: .destructive) { deleteKey = true }
                        }
                    }
                    HStack {
                        Text("Модель")
                        TextField("Точный идентификатор модели", text: Binding(get: { draft.model }, set: { changeModel($0) }))
                            .accessibilityIdentifier("model-id")
                        if !models.isEmpty {
                            Menu("Выбрать") {
                                ForEach(models, id: \.self) { name in Button(name) { changeModel(name) } }
                            }.frame(width: 95)
                        }
                        Button(listing ? "Загрузка…" : "Список моделей") { listModels() }
                            .accessibilityIdentifier("list-models")
                    }
                    if draft.provider.isSubscription {
                        planInfo
                    } else if draft.isLocal {
                        Text("Запустите локальный сервер и нажмите «Список моделей» или укажите имя загруженной модели. Данные о бумаге и запросы к источникам по-прежнему проходят через интернет.")
                            .foregroundStyle(TA.muted).font(.callout).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Тариф в USD за 1 млн токенов").font(.callout).foregroundStyle(TA.muted)
                        HStack {
                            Text("Вход")
                            TextField("USD", text: $input)
                            Text("Выход")
                            TextField("USD", text: $output)
                            Button("По умолчанию") { draft.applyPresetRates(); rates() }
                        }
                    }
                    if !draft.provider.isSubscription {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Цена запроса").fontWeight(.semibold)
                                Text("Пример для 3 000 входных и 1 000 выходных токенов")
                                    .font(.caption).foregroundStyle(TA.muted)
                            }
                            Spacer()
                            Text(DisplayValue.price(priced.estimate(input: 3000, output: 1000))).font(.headline).monospacedDigit()
                        }.panel(11)
                    }
                    Toggle("Использовать как основную модель", isOn: $useAfterSave)
                        .disabled(draft.id == model.configuration.primaryID)
                    if !draft.isLocal && !draft.provider.isSubscription { BudgetField().panel(12) }
                }.padding(.trailing, 5).padding(.vertical, 3)
            }
        }.disabled(listing)
    }

    private var planInfo: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Токен-план", systemImage: "ticket").fontWeight(.semibold)
                Spacer()
                Button("Проверить лимиты") { checkQuota() }
                    .accessibilityIdentifier("check-quota")
            }
            if let quota {
                Text(quota.summary).fontWeight(.medium).foregroundStyle(quota.blocked == nil ? TA.green : .orange)
                    .monospacedDigit().textSelection(.enabled)
            }
            Text(draft.provider.planNote).foregroundStyle(TA.muted).font(.callout)
            Text("Расход токенов виден в отчёте. Абонентская плата в стоимость прогона не входит.")
                .font(.caption).foregroundStyle(TA.muted)
        }.fixedSize(horizontal: false, vertical: true).panel(12)
    }

    private func checkQuota() {
        listing = true
        quota = nil
        status = "Проверяю подписку…"
        let profile = draft, entered = key, saved = hasKey
        Task {
            defer { listing = false }
            do {
                let token = entered.isEmpty ? (saved ? KeychainStore.loadKey(for: profile) : nil) : entered
                let result = try await profile.quota(apiKey: token)
                guard draft == profile, entered == key else { return }
                quota = result
                status = result.blocked ?? "Квота доступна. Проверка не вызывает модель."
            } catch { status = error.localizedDescription }
        }
    }

    private var routing: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Основная модель", selection: $model.configuration.primaryID) {
                ForEach(model.configuration.profiles) { Text($0.displayName).tag($0.id) }
            }
            HStack {
                Text("Назначения действуют и для вопросов по сохранённым отчётам.").foregroundStyle(TA.muted)
                Spacer()
                Button("Сбросить назначения") { model.configuration.overrides = [:] }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(AgentRole.allCases) { role in
                        HStack {
                            Text(role.group).font(.caption).foregroundStyle(TA.muted).frame(width: 105, alignment: .leading)
                            Text(role.title).frame(width: 210, alignment: .leading)
                            Picker(role.title, selection: Binding<UUID?>(get: { model.configuration.overrides[role] },
                                set: { model.configuration.overrides[role] = $0 })) {
                                Text("Основная · \(model.configuration.primary.model)").tag(Optional<UUID>.none)
                                ForEach(model.configuration.profiles) { Text($0.displayName).tag(Optional($0.id)) }
                            }.labelsHidden().frame(maxWidth: .infinity)
                        }
                    }
                }.padding(12)
            }.background(TA.surface, in: RoundedRectangle(cornerRadius: 10))
            Text("Модели получают котировки, выдержки из ответов других агентов и вопросы. Не отправляйте секреты в текстовых полях.")
                .font(.callout).foregroundStyle(TA.muted)
        }
    }

    private var sources: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Источники котировок").font(.headline)
                Spacer()
                Button(model.probing ? "Проверка…" : "Проверить источники") {
                    Task { await model.refreshSources() }
                }.disabled(model.probing)
            }
            Label("Мосбиржа · автоматическое подключение", systemImage: "network")
                .font(.subheadline.weight(.semibold))
            Text("Сначала приложение запрашивает MOEX ISS напрямую. Если соединения нет, по вашему запросу оно ищет публичные данные в TradeAlmanac и Т-Инвестициях. Для поиска по названию может использоваться каталог Smart-Lab. Ключ и личный сервер не требуются.")
                .foregroundStyle(TA.muted)
            if let route = model.marketRoute {
                Text("Последняя проверка · " + route).font(.callout).foregroundStyle(TA.muted)
            }
            source(model.moexStatus, name: "Мосбиржа")
            source(model.yahooStatus, name: "Yahoo Finance")
            Divider()
            Text("Автоматический поиск в X").font(.headline)
            Picker("Модель поиска", selection: $model.configuration.xSearchID) {
                Text("Выключен").tag(UUID?.none)
                ForEach(model.configuration.profiles.filter { $0.provider == .xai }) { profile in
                    Text(profile.displayName).tag(Optional(profile.id))
                }
            }.accessibilityIdentifier("x-search-profile")
            Text("Выберите сохранённое подключение xAI для одного запроса перед каждым новым анализом с ИИ. В xAI передаются тикер, период, название и данные выпуска даже при выключенном «Сентименте». Поиск оплачивается отдельно, сверх бюджета моделей. Вопросы и пересчёт его не повторяют.")
                .foregroundStyle(model.configuration.xProfile == nil ? TA.muted : Color.orange)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Новости и сентимент").font(.headline)
            Text("Для выбранных ролей приложение запрашивает открытые публикации через Google News, Smart-Lab, Reddit и Stocktwits. При отсутствии материалов роль пропускается. В отчёте доступны заголовки и ссылки на источники.")
                .foregroundStyle(TA.muted).fixedSize(horizontal: false, vertical: true)
            Text("Сайт Trading agents и брокерские счета для работы не требуются.")
        }.panel()
        }
    }

    private func source(_ status: SourceStatus?, name: String) -> some View {
        HStack(alignment: .top) {
            Image(systemName: status == nil ? "circle" : status?.connected == true ? "checkmark.circle.fill" : "exclamationmark.triangle")
                .foregroundStyle(status == nil ? TA.muted : status?.connected == true ? TA.green : .orange)
            Text(name).frame(width: 102, alignment: .leading)
            Text(status?.detail ?? "Не проверен").foregroundStyle(TA.muted).textSelection(.enabled)
        }
    }

    private var priced: ModelProfile {
        var profile = draft
        profile.inputRate = Double(input.replacingOccurrences(of: ",", with: "."))
        profile.outputRate = Double(output.replacingOccurrences(of: ",", with: "."))
        return profile
    }

    private func choose(_ profile: ModelProfile) {
        draft = profile
        quota = nil
        models = []
        key = ""
        status = nil
        useAfterSave = profile.id == model.configuration.primaryID || newProfile
        rates()
    }

    private func rates() {
        input = draft.inputRate.map { String($0) } ?? ""
        output = draft.outputRate.map { String($0) } ?? ""
    }

    private func changeModel(_ name: String) {
        guard draft.model != name else { return }
        draft.model = name
        quota = nil
        draft.applyPresetRates()
        status = nil
        rates()
    }

    private func save(zeroConfirmed: Bool = false) {
        let profile = priced
        do {
            try profile.validate()
            if !profile.isLocal && !profile.hasPricing {
                status = "Укажите обе ставки тарифа провайдера в долларах."
                return
            }
            if !profile.isLocal && !profile.provider.isSubscription && !profile.requiresBudget && !zeroConfirmed { confirmZero = true; return }
            if profile.requiresKey && !hasKey && key.isEmpty {
                status = "Введите ключ API, чтобы сохранить облачное подключение."
                return
            }
            try model.save(profile, key: key, makePrimary: useAfterSave)
            key = ""
            if model.selectedRun == nil { model.mode = .live }
            model.banner = nil
            dismiss()
        } catch { status = error.localizedDescription }
    }

    private func listModels() {
        listing = true
        status = nil
        models = []
        let profile = draft, entered = key, saved = hasKey
        Task {
            defer { listing = false }
            do {
                let token = entered.isEmpty ? (saved ? KeychainStore.loadKey(for: profile) : nil) : entered
                let names = try await profile.listModels(apiKey: token)
                guard draft.id == profile.id, draft.baseURL == profile.baseURL else { return }
                models = Array(Set(names)).sorted()
                if let first = models.first, draft.model.isEmpty { changeModel(first) }
                if profile.provider.isSubscription, !models.contains(draft.model) {
                    status = "Указанной модели нет в плане. Выберите доступную модель."
                    return
                }
                status = models.isEmpty ? "Список пуст. Укажите модель вручную." : "В списке \(models.count). Доступ к генерации проверяется при запуске."
            } catch { status = error.localizedDescription }
        }
    }
}
