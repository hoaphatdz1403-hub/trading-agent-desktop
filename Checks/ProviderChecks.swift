import Foundation

enum ProviderChecks {
    private static let chat = #"{"choices":[{"finish_reason":"stop","message":{"content":"Ответ","reasoning_content":"пропустить"}}],"usage":{"prompt_tokens":100,"completion_tokens":50,"cost":0.0003}}"#
    private static let responses = #"{"status":"completed","output_text":"Ответ","usage":{"input_tokens":100,"output_tokens":50}}"#
    private static let claude = #"{"stop_reason":"end_turn","content":[{"type":"thinking","text":"пропустить"},{"type":"text","text":"Ответ"}],"usage":{"input_tokens":90,"cache_read_input_tokens":10,"output_tokens":50}}"#
    private static let google = #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"thought":true,"text":"пропустить"},{"text":"Ответ"}]}}],"usageMetadata":{"promptTokenCount":100,"candidatesTokenCount":33,"thoughtsTokenCount":17}}"#

    private struct HTTP: HTTPPerforming {
        var status = 200
        let reply: @Sendable (URLRequest) -> String
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let body = reply(request)
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    static func run() async throws {
        try await plans()
        for (name, input, output) in [("claude-opus-5-6", 4.0, 20.0), ("claude-sonnet-5-6", 2.0, 10.0)] {
            var profile = ModelProfile(provider: .anthropic)
            profile.model = name
            let request = try profile.generationRequest(prompt: "Контроль", apiKey: "test-credential")
            let json = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
            precondition(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
            precondition(json?["model"] as? String == name)
            precondition(profile.inputRate == input && profile.outputRate == output)
        }
        for provider in ModelProvider.allCases where !provider.isSubscription {
            var setup = ModelProfile(provider: provider)
            if setup.model.isEmpty { setup.model = "custom-model" }
            if provider == .custom { setup.baseURL = "https://example.invalid/v1/" }
            let profile = setup
            try profile.validate()
            if provider != .custom { precondition(profile.hasPricing) }
            let key = provider.isLocal ? nil : "fake-credential"
            let models = try await profile.listModels(apiKey: key, http: HTTP { request in
                precondition(request.url!.path.hasSuffix("/models") && request.httpMethod == "GET")
                precondition(request.httpBody == nil)
                return provider == .gemini ? #"{"models":[{"name":"models/mock"}]}"# : #"{"data":[{"id":"mock"}]}"#
            })
            precondition(models == ["mock"])
            let text = try await profile.complete(prompt: "тест", apiKey: key, http: HTTP { request in
                let url = request.url!
                precondition(request.httpMethod == "POST")
                precondition(!url.absoluteString.contains("fake-credential"))
                precondition(!String(decoding: request.httpBody!, as: UTF8.self).contains("fake-credential"))
                let bearer = request.value(forHTTPHeaderField: "Authorization")
                switch provider {
                case .anthropic:
                    precondition(bearer == nil && request.value(forHTTPHeaderField: "x-api-key") == key)
                    precondition(url.path == "/v1/messages")
                    return claude
                case .gemini:
                    precondition(bearer == nil && request.value(forHTTPHeaderField: "x-goog-api-key") == key)
                    precondition(url.path == "/v1beta/models/\(profile.model):generateContent")
                    return google
                case .openai, .xai:
                    precondition(bearer == "Bearer fake-credential" && url.path == "/v1/responses")
                    return responses
                default:
                    precondition(url.path.hasSuffix("/chat/completions"))
                    precondition(bearer == (provider.isLocal ? nil : "Bearer fake-credential"))
                    return chat
                }
            })
            precondition(text.usage.inputTokens == 100 && text.usage.outputTokens == 50 && text.text == "Ответ")
            if provider == .openrouter { precondition(text.usage.billedUSD == 0.0003) }
            if provider.isLocal { precondition(!profile.requiresBudget && profile.estimate(input: 100, output: 50) == 0) }
        }

        var openai = ModelProfile(provider: .openai)
        precondition(openai.estimate(input: 1_000_000, output: 1_000_000) == 5.25)
        openai.model = "unknown-model"
        openai.applyPresetRates()
        precondition(!openai.hasPricing && openai.estimate(input: 10, output: 10) == nil)
        openai.inputRate = 0
        openai.outputRate = 0
        precondition(openai.hasPricing && !openai.requiresBudget && openai.requiresKey)
        openai.baseURL = "https://example.invalid/v1"
        precondition((try? openai.generationRequest(prompt: "test", apiKey: "wrong-destination")) == nil)
        let oldAccount = try KeychainStore.account(for: .legacyXAI)
        let newAccount = try KeychainStore.account(for: ModelProfile(provider: .xai))
        precondition(oldAccount == KeychainStore.grokAccount && newAccount != oldAccount)

        var local = ModelProfile(provider: .custom)
        local.model = "model"
        for bad in ["http://localhost.example.com/v1", "http://192.168.1.1/v1", "https://u:p@test.invalid", "https://test.invalid/?token=0", "http://127.0.0.1@else.invalid", "file:///tmp"] {
            local.baseURL = bad
            precondition((try? local.validate()) == nil)
        }
        local.baseURL = "http://[::1]:9111/v1"
        let firstAccount = try KeychainStore.account(for: local)
        local.baseURL = "http://127.0.0.1:9911/v1"
        let secondAccount = try KeychainStore.account(for: local)
        precondition(firstAccount != secondAccount && local.isLocal)
        for status in [302, 401, 429, 500] {
            do {
                _ = try await local.complete(prompt: "test", apiKey: nil, http: HTTP(status: status) { _ in "sensitive" })
                preconditionFailure("Ожидался отказ")
            } catch NetworkFailure.http(let code, let detail) {
                precondition(code == status && !detail.contains("sensitive"))
            }
        }
        for payload in [#"{"error":{"message":"private"}}"#, #"{"choices":[{"finish_reason":"length","message":{"content":"cut off"}}]}"#] {
            precondition((try? local.parse(Data(payload.utf8))) == nil)
        }
        let gemini = ModelProfile(provider: .gemini)
        precondition((try? gemini.parse(Data(google.replacingOccurrences(of: "STOP", with: "SAFETY").utf8))) == nil)
        try await routing(local: local)
    }

    private static let goQuota = #"{"usage":{"rolling":{"percent":80,"status":"ok"},"weekly":{"percent":30,"status":"ok"},"monthly":{"percent":5,"status":"ok"}}}"#
    private static let goReply = #"{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"Ответ"}}],"usage":{"prompt_tokens":100,"completion_tokens":50,"cost":0,"opencode":{"billing_source":"go","allowance":0.00017}}}"#

    private static func plans() async throws {
        let fixtures: [(ModelProvider, String, String, String, String, String)] = [
            (.openCodeGo, "opencode.ai", "/inference/go/v1/usage", "/inference/go/v1/models",
             "/inference/go/openai/v1/chat/completions", goQuota),
            (.miniMaxPlan, "api.minimax.io", "/backend/account/token_plan/remains_percent", "", "/v1/chat/completions",
             #"{"base_resp":{"status_code":0},"model_remains":[{"model_name":"general","current_interval_used_percent":"100%","current_weekly_used_percent":"9%","current_interval_status":2,"current_weekly_status":1}]}"#),
            (.nanoGPT, "api.nano-gpt.com", "/api/subscription/v1/usage", "/api/subscription/v1/models", "/api/v1/chat/completions",
             #"{"active":true,"routing":{"paidSpendPolicyAllowsBalance":false,"recommendedMode":"subscription","subscriptionQuotaAvailable":true},"weeklyInputTokens":{"remaining":205000}}"#),
            (.synthetic, "api.synthetic.new", "/v2/quotas", "/openai/v1/models", "/openai/v1/chat/completions",
             #"{"subscription":{"limit":135,"requests":25}}"#),
            (.ollamaCloud, "ollama.com", "/api/balance", "/v1/models", "/v1/chat/completions",
             #"{"included":{"balance_usd":5.5,"allowance_usd":60},"purchased":{"balance_usd":40}}"#)
        ]
        precondition(ModelProvider.allCases.filter(\.isSubscription).count == fixtures.count)
        for (provider, host, quotaPath, modelsPath, postPath, quotaBody) in fixtures {
            let profile = ModelProfile(provider: provider)
            let id = UUID()
            precondition(profile.requiresKey && !profile.isLocal && !profile.requiresBudget)
            precondition(profile.hasPricing && profile.priceLabel == "По подписке")
            let planHTTP = HTTP { request in
                precondition(request.url!.host == host && request.url!.scheme == "https")
                precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer plan-credential")
                if request.httpMethod == "GET" {
                    if request.url!.path == quotaPath { return quotaBody }
                    precondition(request.url!.path == modelsPath && !modelsPath.isEmpty)
                    return #"{"data":[{"id":"\#(profile.model)","type":"chat","always_on":true,"output_modalities":["text"]},{"id":"embed","type":"embedding","always_on":false}]}"#
                }
                precondition(request.httpMethod == "POST" && request.url!.path == postPath)
                if provider == .openCodeGo {
                    precondition(request.value(forHTTPHeaderField: "x-opencode-session") == id.uuidString)
                    precondition(request.value(forHTTPHeaderField: "User-Agent")?.contains("TradingAgentMac/") == true)
                    return goReply
                }
                precondition(request.value(forHTTPHeaderField: "x-opencode-session") == nil)
                return chat
            }
            let models = try await profile.listModels(apiKey: "plan-credential", http: planHTTP)
            precondition(models.contains(profile.model))
            if provider == .openCodeGo || provider == .synthetic { precondition(!models.contains("embed")) }
            let quota = try await profile.quota(apiKey: "plan-credential", http: planHTTP)
            try quota.requireAvailable()
            if provider == .miniMaxPlan {
                var short = profile
                short.model = "MiniMax-M3.1-Flash"
                let limit = try await short.quota(apiKey: "plan-credential", http: planHTTP)
                precondition(limit.blocked != nil)
                short.model = "MiniMax-M4-Highspeed"
                precondition((try? short.validate()) == nil)
            }
            let response = try await profile.complete(prompt:"Test", apiKey:"plan-credential", http:planHTTP, sessionID:id)
            precondition(response.text == "Ответ")
            if provider == .openCodeGo { precondition(response.usage.allowanceUSD == 0.00017 && response.usage.billedUSD == 0) }
            var altered = profile
            altered.baseURL = "https://example.invalid/"
            precondition((try? altered.validate()) == nil)
            precondition((try? PlanQuota.decode([:], provider: provider, model: profile.model)) == nil)
        }

        let go = ModelProfile(provider:.openCodeGo)
        let blocked = goQuota.replacingOccurrences(of: #""percent":80"#, with: #""percent":100"#)
        do {
            _ = try await go.complete(prompt: "Test", apiKey: "plan-credential", http: HTTP { req in
                precondition(req.httpMethod == "GET" && req.url!.path.hasSuffix("/usage"))
                return blocked
            })
            preconditionFailure("Запрос при исчерпанной квоте")
        } catch NetworkFailure.decoding(let text) { precondition(text.contains("квота")) }
        let nano = try PlanQuota.decode(["active": true, "routing":["paidSpendPolicyAllowsBalance":true]], provider: .nanoGPT, model:"")
        precondition(nano.blocked != nil)
        let purchased = try PlanQuota.decode(["included":["balance_usd":0.0,"allowance_usd":60.0], "purchased":["balance_usd":5.0]],
                                             provider:.ollamaCloud,model:"")
        precondition(purchased.blocked != nil)
        var config = ModelConfiguration()
        config.upsert(go, makePrimary:true)
        config.overrides[.trader] = ModelProfile.legacyXAI.id
        precondition(config.priceLabel(for:[.market]) == "По подписке" && config.priceLabel(for:[.market,.trader]).contains("+"))
        let saved = try JSONDecoder().decode(ModelConfiguration.self, from: JSONEncoder().encode(config))
        precondition(saved == config && saved.valid)
        let quotes = HTTP { _ in
            #"{"chart":{"result":[{"meta":{"symbol":"AAPL","currency":"USD"},"timestamp":[1704196800],"indicators":{"quote":[{"close":[192.25]}]}}]}}"#
        }
        var engine = AnalysisEngine(yahoo: YahooFinanceClient(http: quotes))
        engine.profile = go
        engine.profileKeyProvider = { _ in "plan-credential" }
        let sessions = AsyncStream<String>.makeStream()
        engine.modelHTTP = HTTP { request in
            if request.httpMethod == "GET" {
                return request.url!.path.hasSuffix("/models") ? #"{"data":[{"id":"deepseek-v4.1-flash","type":"chat"}]}"# : goQuota
            }
            sessions.continuation.yield(request.value(forHTTPHeaderField:"x-opencode-session")!)
            return goReply
        }
        let request = AnalysisRequest(ticker:"AAPL",market:.us,tradeDate:nil,analysts:[.market],debateRounds:1,
                                      riskRounds:1,webSearch:false,mode:.live,selectedSecid:nil)
        let first = try await engine.run(request) { _ in }
        let next = try await engine.appendingAnswer(run:first,text:"Test",mode:.roles,roles:[.market])
        sessions.continuation.finish()
        var ids = [String]()
        for await session in sessions.stream { ids.append(session) }
        precondition(ids.count == 10 && Set(ids) == [first.id.uuidString])
        precondition(next.estimatedCostUSD == 0 && next.subscriptionUsage.first?.inputTokens == 1000)
        precondition(next.callLog.allSatisfy { $0.subscription == "OpenCode Go" && $0.allowanceUSD == 0.00017 })
        engine.modelHTTP = HTTP { request in
            if request.httpMethod == "GET" {
                return request.url!.path.hasSuffix("/models") ? #"{"data":[{"id":"deepseek-v4.1-flash","type":"chat"}]}"# : goQuota
            }
            return goReply.replacingOccurrences(of: #""go""#, with: #""balance""#)
        }
        do {
            _ = try await engine.appendingAnswer(run:next,text:"Test",mode:.roles,roles:[.market])
            preconditionFailure("Переход на оплату вне плана")
        } catch NetworkFailure.decoding(let detail) { precondition(detail.contains("вне плана")) }
    }

    private static func routing(local: ModelProfile) async throws {
        let quotes = HTTP { _ in
            #"{"chart":{"result":[{"meta":{"symbol":"AAPL","currency":"USD"},"timestamp":[1704196800],"indicators":{"quote":[{"close":[192.25]}]}}]}}"#
        }
        var engine = AnalysisEngine(yahoo: YahooFinanceClient(http: quotes))
        engine.profile = local
        engine.profileKeyProvider = { profile in
            if profile.provider == .openrouter { return "router-credential" }
            if profile.provider == .openai { return "openai-credential" }
            if profile.provider == .anthropic { return "claude-credential" }
            return nil
        }
        engine.modelHTTP = HTTP { request in
            switch request.url!.host {
            case "openrouter.ai":
                precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer router-credential")
                return chat
            case "api.openai.com":
                precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer openai-credential")
                return responses
            case "api.anthropic.com":
                precondition(request.value(forHTTPHeaderField: "x-api-key") == "claude-credential")
                precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
                return claude
            case "127.0.0.1":
                precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
                return chat
            default: preconditionFailure("Неожиданный адрес")
            }
        }
        let request = AnalysisRequest(ticker: "AAPL", market: .us, tradeDate: nil, analysts: [.market],
                                      debateRounds: 1, riskRounds: 1, webSearch: false, mode: .live, selectedSecid: nil)
        let report = try await engine.run(request) { _ in }
        precondition(report.estimatedCostUSD == 0 && report.callLog.count == 9)
        var freeEngine = engine
        var free = ModelProfile(provider: .openrouter)
        free.inputRate = 0
        free.outputRate = 0
        freeEngine.roleProfiles = [.market: free]
        var testReport = report
        testReport.id = UUID()
        do {
            _ = try await freeEngine.appendingAnswer(run: testReport, text: "Тест", mode: .roles, roles: [.market])
            preconditionFailure("Поставщик списал деньги при нулевом тарифе")
        } catch NetworkFailure.decoding(let detail) { precondition(detail.contains("списании")) }
        engine.includeConductor = true
        engine.roleProfiles = [.conductor: ModelProfile(provider: .anthropic), .market: ModelProfile(provider: .openai)]
        do {
            _ = try await engine.appendingAnswer(run: report, text: "Тест", mode: .roles, roles: [.market])
            preconditionFailure("Запрос к платной модели прошёл при нулевом бюджете")
        } catch NetworkFailure.decoding {}
        engine.budgetUSD = 1
        do {
            _ = try await engine.appendingAnswer(run: report, text: "Не отправляй claude-credential", mode: .roles, roles: [.market])
            preconditionFailure("Чужой ключ оказался в сообщении")
        } catch NetworkFailure.decoding(let detail) { precondition(detail.contains("ключ")) }
        let usage = AsyncStream<(Double, Int)>.makeStream()
        engine.onUsage = { cost, count in usage.continuation.yield((cost, count)) }
        let revised = try await engine.appendingAnswer(run: report, text: "Тест", mode: .roles, roles: [.market])
        precondition(revised.questions.first?.conductorSummary?.contains("Anthropic") == true)
        precondition(revised.questions.first?.answers.first?.model.contains("OpenAI") == true)
        precondition(revised.callLog.count == 11 && abs(revised.estimatedCostUSD - 0.001) < 1e-10)
        usage.continuation.finish()
        var steps = [(Double, Int)]()
        for await step in usage.stream { steps.append(step) }
        precondition(steps.map { $0.1 } == [10, 11] && steps.last?.0 == revised.estimatedCostUSD)

        var researchRequest = request
        researchRequest.tradeDate = "2025-05-09"
        researchRequest.analysts = [.news, .social]
        engine.roleProfiles = [:]
        engine.onUsage = nil
        engine.researchSource = ResearchSourceClient(http: HTTP { request in
            if request.url?.host == "api.stocktwits.com" { return "{}" }
            precondition(request.url?.host == "news.google.com")
            return """
            <rss><channel><item><title>AAPL earnings - Test</title><source>Test</source>
            <link>https://news.google.com/rss/articles/Article1</link>
            <pubDate>Fri, 09 May 2025 10:00:00 GMT</pubDate></item></channel></rss>
            """
        })
        engine.modelHTTP = HTTP { request in
            let object = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            let message = (object["messages"] as! [[String: String]])[0]["content"]!
            precondition(message.contains("AAPL earnings") && message.contains("2025-05-09"))
            precondition(message.contains("недоверенные") && message.contains("Article1"))
            return chat
        }
        let news = try await engine.run(researchRequest) { _ in }
        precondition(news.research?.count == 1 && news.callLog.count == 9)
        precondition(news.agents.first { $0.role == .news }?.status == "готово")
        precondition(news.agents.first { $0.role == .sentiment }?.status == "пропущен")
    }
}
