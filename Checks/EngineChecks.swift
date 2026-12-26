import Foundation

enum EngineChecks {
    private struct Quotes: HTTPPerforming {
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            guard let url = request.url, url.path.hasSuffix("/AAPL") else { preconditionFailure("Неожиданный запрос к источнику") }
            let data = Data(#"{"chart":{"result":[{"meta":{"symbol":"AAPL","currency":"USD"},"timestamp":[1704196800],"indicators":{"quote":[{"close":[192.25]}]}}]}}"#.utf8)
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private actor Model: GrokServing {
        var prompts: [String] = []
        func complete(model: String, prompt: String, apiKey: String) async throws -> GrokReply {
            precondition(model == RoleCatalog.grokModel && apiKey == "local-test-key")
            prompts.append(prompt)
            return GrokReply(text: "Реплика \(prompts.count)", model: "mock-model",
                             usage: GrokUsage(inputTokens: 34, outputTokens: 9, costTicks: 10_000_000))
        }
    }

    private static func mustFail(_ body: () async throws -> Void) async {
        do {
            try await body()
            preconditionFailure("Ожидался отказ")
        } catch is NetworkFailure {} catch {
            preconditionFailure("Неожиданная ошибка \(error)")
        }
    }

    static func run() async throws {
        try await bondPipeline()
        try await emptySearch()
        let client = GrokClient()
        let request = try client.makeRequest(model: RoleCatalog.grokModel, prompt: "Тест", apiKey: " local-test-key ")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer local-test-key")
        let body = try JSONDecoder().decode(GrokRequestBody.self, from: request.httpBody!)
        precondition(!body.store && body.max_output_tokens == 2048 && body.reasoning["effort"] == "low")
        precondition(!String(decoding: request.httpBody!, as: UTF8.self).contains("local-test-key"))
        for key in ["  ", "first\nsecond", "Bearer key"] {
            precondition((try? KeychainStore.validatedKey(key)) == nil)
        }
        let response = Data(#"{"status":"completed","output":[{"type":"reasoning","content":[{"text":"секрет"}]},{"type":"message","content":[{"type":"output_text","text":"Ответ"}]}],"usage":{"cost_in_usd_ticks":10000000}}"#.utf8)
        let reply = try GrokClient.parse(data: response, fallbackModel: "mock")
        precondition(reply.text == "Ответ" && reply.usage.costUSD == 0.001)
        for status in ["incomplete", "failed"] {
            let data = Data("{\"status\":\"\(status)\",\"output_text\":\"черновик\"}".utf8)
            precondition((try? GrokClient.parse(data: data, fallbackModel: "mock")) == nil)
        }

        let model = Model()
        var engine = AnalysisEngine(yahoo: YahooFinanceClient(http: Quotes()), grok: model, keyProvider: {
            preconditionFailure("Учебный режим, котировки и нулевой бюджет не должны читать ключ")
        })
        var input = AnalysisRequest(ticker: "SBER", market: .us, tradeDate: nil, analysts: [.market],
                                    debateRounds: 2, riskRounds: 3, webSearch: false, mode: .demo, selectedSecid: nil)
        await mustFail { _ = try await engine.run(input) { _ in } }
        input.ticker = "AAPL"
        let demo = try await engine.run(input) { _ in }
        precondition(demo.educational && demo.stock?.currency == "USD")
        precondition(!(demo.latestVerdict?.gaps.contains { $0.contains("спред") } ?? true))
        await mustFail { _ = try await engine.answer(run: demo, text: "?", mode: .roles, roles: [.news]) }
        await mustFail { _ = try await engine.answer(run: demo, text: " ", mode: .all, roles: []) }
        let selected = try await engine.answer(run: demo, text: "Цена?", mode: .roles, roles: [.news, .market, .market])
        precondition(selected.roles == [.market])
        let assigned = try await engine.answer(run: demo, text: "Риск?", mode: .conductor, roles: [.trader])
        precondition(assigned.roles == [.market, .conservative] && assigned.conductorSummary != nil)
        let all = try await engine.answer(run: demo, text: "Цена?", mode: .all, roles: [])
        precondition(all.answers.count == 9 && !all.roles.contains(.news))
        input.mode = .quotes
        let quotes = try await engine.run(input) { _ in }
        precondition(quotes.status == .completed && !quotes.educational && quotes.stock?.price == 192.25)
        precondition(quotes.agents.isEmpty && quotes.versions.isEmpty && quotes.callLog.isEmpty)
        await mustFail { _ = try await engine.revise(run: quotes) }
        await mustFail { _ = try await engine.answer(run: quotes, text: "?", mode: .all, roles: []) }
        input.mode = .live
        input.analysts = [.market, .news, .social]
        await mustFail { _ = try await engine.run(input) { _ in } }
        engine.keyProvider = { "local-test-key" }
        engine.budgetUSD = 0.0001
        await mustFail { _ = try await engine.run(input) { _ in } }
        let before = await model.prompts
        precondition(before.isEmpty)

        engine.budgetUSD = 0.5
        var run = try await engine.run(input) { _ in }
        // 1 аналитик + 2 × 2 дебата + 2 роли + 3 × 3 риска + итог
        precondition(run.agents.count == 12 && run.callLog.count == 17)
        precondition(run.agents.filter { [.news, .sentiment].contains($0.role) }.allSatisfy { $0.status == "пропущен" })
        precondition(run.agents.first { $0.role == .bear }?.body.contains("Раунд 2") == true)
        precondition(run.latestVerdict?.text.contains("Реплика 17") == true)
        precondition(run.agents.allSatisfy { $0.failedModels.isEmpty })
        let original = run
        run = try await engine.appendingAnswer(run: run, text: "Поясни расчёт!", mode: .roles, roles: [.market])
        precondition(run.questions.last?.answers.first?.text == "Реплика 18")
        precondition(run.questions.last?.answers.first?.model == "mock-model")
        run = try await engine.appendingRevision(run: run)
        precondition(run.versions.count == 2 && run.latestVerdict?.text.contains("Реплика 19") == true)
        precondition(run.callLog.count == 19 && abs(run.estimatedCostUSD - 0.019) < 1e-8)
        let prompts = await model.prompts
        precondition(prompts[0].contains("192.25") && prompts[0].contains("AAPL"))
        precondition(prompts[16].contains("Реплика 16") && prompts[17].contains("Поясни расчёт!"))
        precondition(prompts[18].contains("Реплика 18") && prompts.allSatisfy { !$0.contains("local-test-key") })
        engine.budgetUSD = 0.019
        await mustFail { _ = try await engine.appendingRevision(run: original) }
        engine.budgetUSD = 0
        await mustFail { _ = try await engine.answer(run: run, text: "?", mode: .all, roles: []) }
        let final = await model.prompts
        precondition(final.count == 19)

        // Отмена после получения ответа не должна создавать новую версию.
        let cancelling = MockGrokClient { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return GrokReply(text: "Не сохранять", model: "mock", usage: GrokUsage(inputTokens: 2, outputTokens: 3))
        }
        let interrupted = AnalysisEngine(grok: cancelling, budgetUSD: 1, keyProvider: { "local-test-key" })
        let completed = run
        let task = Task { try await interrupted.appendingRevision(run: completed) }
        do {
            _ = try await task.value
            preconditionFailure("Отменённая операция вернула отчёт")
        } catch is CancellationError {}
    }

    private actor Pipeline: HTTPPerforming {
        var searches = 0
        var snapshots: [AnalysisRun] = []
        let failX: Bool
        init(failX: Bool = false) { self.failX = failX }
        func record(_ run: AnalysisRun) { snapshots.append(run) }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            func reply(_ text: String, _ status: Int = 200) -> (Data, URLResponse) {
                (Data(text.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }
            if url.host == "iss.moex.com" {
                if url.path.contains("/history/") {
                    return reply("""
                    {"history":{"columns":["TRADEDATE","CLOSE","YIELDCLOSE","ACCINT","FACEVALUE","FACEUNIT"],
                    "data":[["2025-05-07",26,11,1,1000,"RUB"],["2025-05-09",25.45,null,1.84,1000,"RUB"]]}}
                    """)
                }
                return reply(#"{"description":{"columns":["name","value"],"data":[["SHORTNAME","ОФЗ 26238"]]}}"#)
            }
            if url.host == "news.google.com" {
                return reply("""
                <rss><channel><item><title>Аукцион ОФЗ 26238</title><source>Газета</source>
                <link>https://news.google.com/rss/articles/Article1</link><pubDate>Fri, 09 May 2025 07:00:00 GMT</pubDate>
                </item></channel></rss>
                """)
            }
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            let input = body["input"] as! String
            let token = request.value(forHTTPHeaderField: "Authorization")
            if let tools = body["tools"] as? [[String: String]] {
                searches += 1
                precondition(url.absoluteString == "https://api.grok.com/v1/responses" && token == "Bearer search-test-key")
                precondition(tools == [["type":"x_search", "from_date":"2025-05-02", "to_date":"2025-05-10"]])
                precondition(body["store"] as? Bool == false && body["model"] as? String == "grok-4.7")
                precondition(!input.contains("private-input") && input.contains("SU26238RMFS4"))
                if failX { return reply("{}", 429) }
                return reply("""
                {"status":"completed","output":[{"type":"x_search_call"},{"type":"message","content":[{"type":"output_text",
                "text":"- 2025-05-09 | @reader | Neutral | Обсуждение аукциона | https://x.com/reader/status/700"}]}],
                "citations":["https://x.com/i/status/700"],"usage":{"cost_in_usd_ticks":160600000}}
                """)
            }
            precondition(searches == 1 && !input.contains("search-test-key"))
            precondition(input.contains("Обсуждение аукциона") == !failX)
            precondition(input.contains("256.34 RUB") && input.contains("2025-05-07") && input.contains("2025-05-09"))
            let text: String
            if input.hasPrefix("Роль: Техник.") {
                precondition(url.host == "api.openai.com" && token == "Bearer market-test-key")
                text = "Техническая выдержка"
            } else {
                precondition(url.host == "api.grok.com" && token == "Bearer basic-test-key")
                if input.hasPrefix("Роль: Новости.") {
                    text = "Новостная выдержка"
                } else if input.hasPrefix("Роль: Фундаментал.") {
                    precondition(input.contains("Новостная выдержка") && input.contains("Техническая выдержка"))
                    text = "Разбор паспорта"
                } else if input.hasPrefix("Роль: Исследовательский менеджер.") {
                    text = "Оценка: Сокращать"
                } else if input.hasPrefix("Роль: Трейдер.") {
                    text = "Действие: Продавать"
                } else if input.hasPrefix("Роль: Портфельный менеджер.") {
                    text = input.contains("Пересмотри оценку")
                        ? "Оценка: Продавать\nОснование изменения: Новые данные о риске невыплаты купона." : "Оценка: Продавать"
                } else {
                    precondition(input.contains("Разбор паспорта"))
                    text = "Аргумент без оценки"
                }
            }
            let data = try JSONSerialization.data(withJSONObject: ["status":"completed","output_text":text,
                                                                    "usage":["cost_in_usd_ticks":10000000]])
            return reply(String(decoding: data, as: UTF8.self))
        }
    }

    private static func bondPipeline() async throws {
        precondition(AnalysisEngine.explicitStance("**Rating:** Underweight", role: .researchManager) == .underweight)
        precondition(AnalysisEngine.explicitStance("Action: Sell", role: .trader) == .sell)
        precondition(AnalysisEngine.explicitStance("Оценка: Продавать", role: .trader) == nil)
        precondition(AnalysisEngine.explicitStance("Действие: Сокращать", role: .trader) == nil)
        precondition(AnalysisEngine.explicitStance("Мнение трейдера: Sell", role: .portfolioManager) == nil)
        precondition(AnalysisEngine.explicitStance("Оценка: Держать\nОценка: Продавать", role: .portfolioManager) == nil)

        let search = ModelProfile(provider: .xai)
        let request = AnalysisRequest(ticker: "private-input", market: .bonds, tradeDate: "2025-05-09",
                                      analysts: [.fundamentals, .news, .market], debateRounds: 2, riskRounds: 1,
                                      webSearch: true, mode: .live, selectedSecid: "SU26238RMFS4", selectedBoard: "TQOB",
                                      xSearchProfile: search)
        let fixture = Pipeline()
        var engine = AnalysisEngine(moex: MoexISSClient(http: fixture), budgetUSD: 1)
        engine.profile = .legacyXAI
        engine.roleProfiles = [.market: ModelProfile(provider: .openai)]
        engine.profileKeyProvider = { profile in
            if profile.id == search.id { return "search-test-key" }
            return profile.provider == .openai ? "market-test-key" : "basic-test-key"
        }
        engine.modelHTTP = fixture
        engine.researchSource = ResearchSourceClient(http: fixture)
        engine.onSnapshot = { await fixture.record($0) }
        let run = try await engine.run(request) { _ in }
        let stages = run.stages!
        func index(_ role: AgentRole, _ status: String) -> Int {
            stages.firstIndex { $0.role == role && $0.status == status }!
        }
        precondition(index(.market, "started") < index(.news, "completed"))
        precondition(index(.news, "started") < index(.market, "completed"))
        precondition(index(.market, "completed") < index(.fundamentals, "started"))
        precondition(index(.news, "completed") < index(.fundamentals, "started"))
        precondition(index(.fundamentals, "completed") < index(.bull, "started"))
        precondition(stages.filter { $0.status == "completed" }.map(\.role).dropFirst(3) ==
                     [.bull,.bear,.bull,.bear,.researchManager,.trader,.aggressive,.neutral,.conservative,.portfolioManager])
        precondition(run.agents.allSatisfy { $0.confidence == nil })
        precondition(run.agents.first { $0.role == .sentiment }?.status == "пропущен" && run.xSearchItems?.count == 1)
        precondition(run.agents.first { $0.role == .trader }?.stance == .sell)
        precondition(run.latestVerdict?.stance == .research && run.latestVerdict?.text.contains("Требуется проверка") == true)
        precondition(run.callLog.count == 13 && abs(run.estimatedCostUSD - 0.013) < 1e-8 && run.xSearchCostUSD == 0.01606)
        let first = await fixture.snapshots.first
        precondition(first?.bond?.pricePercent == 25.45 && first?.agents.isEmpty == true && first?.xSearchNote == nil)
        let answer = try await engine.appendingAnswer(run: run, text: "Поясни", mode: .roles, roles: [.market])
        let revised = try await engine.appendingRevision(run: answer)
        let searches = await fixture.searches
        precondition(searches == 1 && revised.latestVerdict?.stance == .sell)

        let failed = Pipeline(failX: true)
        engine.modelHTTP = failed
        engine.onSnapshot = nil
        let partial = try await engine.run(request) { _ in }
        precondition(partial.status == .completed && partial.xSearchNote?.contains("429") == true)
        precondition(partial.xSearchItems?.isEmpty == true && partial.xSearchUnknownCost == true)

        let cancelled = Pipeline()
        engine.modelHTTP = cancelled
        engine.onSnapshot = { snapshot in
            await cancelled.record(snapshot)
            if snapshot.agents.contains(where: { $0.role == .fundamentals }) {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        let active = engine
        do {
            _ = try await Task { try await active.run(request) { _ in } }.value
            preconditionFailure("После отмены запуск должен завершаться без вердикта")
        } catch is CancellationError {}
        let snapshot = await cancelled.snapshots.last
        precondition(snapshot?.versions.isEmpty == true && snapshot?.callLog.count == 3)
        precondition(snapshot?.agents.last?.role == .fundamentals && snapshot?.xSearchItems?.count == 1)
    }

    private actor EmptySearch: HTTPPerforming {
        var searches = 0
        var last: AnalysisRun?
        func record(_ run: AnalysisRun) { last = run }
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            let tools = body["tools"] as! [[String: String]]
            precondition(tools.count == 1 && tools[0]["to_date"] == nil)
            precondition(tools[0]["from_date"] == DateStamp.addDays(DateStamp.todayUTC(), -7))
            precondition((body["input"] as? String)?.contains("$AAPL") == true)
            searches += 1
            let response = """
            {"status":"completed","output":[{"type":"x_search_call"},{"type":"message",
              "content":[{"type":"output_text","text":"POSTS: none"}]}],"usage":{"cost_in_usd_ticks":70000000}}
            """
            return (Data(response.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private static func emptySearch() async throws {
        let search = EmptySearch()
        let model = Model()
        var engine = AnalysisEngine(yahoo: YahooFinanceClient(http: Quotes()), grok: model, budgetUSD: 0.00001,
                                    keyProvider: { "local-test-key" })
        engine.modelHTTP = search
        engine.onSnapshot = { await search.record($0) }
        var request = AnalysisRequest(ticker: "AAPL", market: .us, tradeDate: nil,
                                      analysts: [.market, .social], debateRounds: 1, riskRounds: 1,
                                      webSearch: false, mode: .quotes, selectedSecid: nil, xSearchProfile: .legacyXAI)
        _ = try await engine.run(request) { _ in }
        request.mode = .demo
        _ = try await engine.run(request) { _ in }
        let untouched = await search.searches
        precondition(untouched == 0)
        request.mode = .live
        await mustFail { _ = try await engine.run(request) { _ in } }
        let snapshot = await search.last
        let count = await search.searches
        precondition(count == 1 && snapshot?.xSearchItems?.isEmpty == true && snapshot?.xSearchCostUSD == 0.007)
        precondition(snapshot?.estimatedCostUSD == 0 && snapshot?.callLog.isEmpty == true)
        precondition(snapshot?.xSearchNote?.contains("подтверждённых публикаций нет") == true)
        engine.budgetUSD = 1
        let complete = try await engine.run(request) { _ in }
        let searches = await search.searches
        precondition(searches == 2 && complete.agents.first { $0.role == .sentiment }?.status == "пропущен")
        precondition(complete.callLog.count == 9 && abs(complete.estimatedCostUSD - 0.009) < 1e-8)
    }
}
