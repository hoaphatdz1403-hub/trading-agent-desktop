import Foundation

enum ModelProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case xai, openai, anthropic, gemini, deepseek, openrouter, groq, mistral, together, fireworks
    case openCodeGo, miniMaxPlan, nanoGPT, synthetic, ollamaCloud
    case ollama, lmstudio, custom

    var id: String { rawValue }
    var isLocal: Bool { self == .ollama || self == .lmstudio }
    var title: String { defaults.name }
    var supportsCustomAddress: Bool { isLocal || self == .custom }

    // A built-in profile may only send a key to the official endpoint.
    fileprivate var defaults: (name: String, base: String, model: String) {
        switch self {
        case .xai: return ("xAI · Grok", "https://api.grok.com/v1", "grok-4.7")
        case .openai: return ("OpenAI", "https://api.openai.com/v1", "gpt-5.4-mini")
        case .anthropic: return ("Anthropic", "https://api.anthropic.com/v1", "claude-sonnet-5-6")
        case .gemini: return ("Google Gemini", "https://generativelanguage.googleapis.com/v1beta", "gemini-3.1-flash-lite")
        case .deepseek: return ("DeepSeek", "https://api.deepseek.com", "deepseek-flash")
        case .openrouter: return ("OpenRouter", "https://openrouter.ai/api/v1", "openai/gpt-5.4-mini")
        case .groq: return ("Groq", "https://api.groq.com/openai/v1", "openai/gpt-oss-20b")
        case .mistral: return ("Mistral", "https://api.mistral.ai/v1", "mistral-small-latest")
        case .together: return ("Together AI", "https://api.together.ai/v1", "Qwen/Qwen3.5-9B")
        case .fireworks: return ("Fireworks AI", "https://api.fireworks.ai/inference/v1", "accounts/fireworks/models/minimax-m3p1-flash")
        case .openCodeGo: return ("OpenCode Go", "https://opencode.ai/inference/go", "deepseek-v4.1-flash")
        case .miniMaxPlan: return ("MiniMax M Plan", "https://api.minimax.io", "MiniMax-M4")
        case .nanoGPT: return ("NanoGPT Pro", "https://api.nano-gpt.com/api", "z-ai/glm-5.3")
        case .synthetic: return ("Synthetic", "https://api.synthetic.new", "syn:large:text")
        case .ollamaCloud: return ("Ollama Cloud", "https://ollama.com", "gpt-oss:20b")
        case .ollama: return ("Ollama", "http://127.0.0.1:11434/v1", "")
        case .lmstudio: return ("LM Studio", "http://127.0.0.1:1234/v1", "")
        case .custom: return ("Совместимый с OpenAI", "", "")
        }
    }
}

struct ModelProfile: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var provider: ModelProvider
    var model: String {
        didSet { if model != oldValue { applyPresetRates() } }
    }
    var baseURL: String
    var inputRate: Double?
    var outputRate: Double?

    init(provider: ModelProvider) {
        self.provider = provider
        model = provider.defaults.model
        baseURL = provider.defaults.base
        applyPresetRates()
    }

    // The sole profile allowed to read the original xAI Keychain account.
    static let legacyXAI: ModelProfile = {
        var first = ModelProfile(provider: .xai)
        first.id = UUID(uuidString: "BCBA5492-3D2B-4CF4-B36A-0E99B550F362")!
        return first
    }()

    var supportsCustomURL: Bool { provider.supportsCustomAddress }
    var isLocal: Bool {
        provider.isLocal || (provider == .custom && Self.loopback(URLComponents(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host))
    }
    var requiresKey: Bool { !isLocal }
    var hasPricing: Bool { estimate(input: 1, output: 1) != nil }
    var requiresBudget: Bool { !provider.isSubscription && !isLocal && (inputRate != 0 || outputRate != 0) }

    // Standard text prices in USD / 1M tokens, 2026-12-21. Excludes cache discounts.
    // Changing an ID must never silently reuse another model's price.
    mutating func applyPresetRates() {
        let preset: (Double, Double)?
        switch (provider, model) {
        case (.xai, "grok-4.7"): preset = (2, 6)
        case (.openai, "gpt-5.4-mini"), (.openrouter, "openai/gpt-5.4-mini"): preset = (0.75, 4.5)
        case (.openai, "gpt-5.4-nano"): preset = (0.2, 1.25)
        case (.openai, "gpt-5-mini"): preset = (0.25, 2)
        case (.openai, "gpt-6.3-astra"), (.anthropic, "claude-fable-5-2"): preset = (8, 40)
        case (.anthropic, "claude-sonnet-5-5"), (.anthropic, "claude-sonnet-5-6"): preset = (2, 10)
        case (.anthropic, "claude-opus-5-5"), (.anthropic, "claude-opus-5-6"): preset = (4, 20)
        case (.anthropic, "claude-sonnet-4-6"): preset = (3, 15)
        case (.gemini, "gemini-3.1-flash-lite"): preset = (0.25, 1.5)
        case (.gemini, "gemini-4-neon"): preset = (3, 15)
        case (.gemini, "gemini-4-carbon"): preset = (4, 20)
        // Use peak, uncached DeepSeek rates for a conservative estimate.
        case (.deepseek, "deepseek-flash"): preset = (0.30, 1.20)
        case (.deepseek, "deepseek-v4-pro"): preset = (1.32, 3.96)
        case (.groq, "openai/gpt-oss-20b"): preset = (0.17, 0.36)
        case (.groq, "openai/gpt-oss-120b"): preset = (0.33, 0.71)
        case (.mistral, "mistral-small-latest"), (.mistral, "mistral-small-2603"),
             (.mistral, "mistral-small-4-0-26-03"): preset = (0.15, 0.60)
        case (.together, "Qwen/Qwen3.5-9B"): preset = (0.17, 0.25)
        case (.fireworks, "accounts/fireworks/models/minimax-m3p1-flash"): preset = (0.15, 0.60)
        default: preset = nil
        }
        inputRate = preset?.0
        outputRate = preset?.1
    }

    func estimate(input: Int, output: Int) -> Double? {
        guard input >= 0, output >= 0 else { return nil }
        if isLocal || provider.isSubscription { return 0 }
        guard let inputRate, let outputRate, inputRate >= 0, outputRate >= 0 else { return nil }
        let cost = (Double(input) * inputRate + Double(output) * outputRate) / 1_000_000
        return cost.isFinite ? cost : nil
    }

    private static func loopback(_ host: String?) -> Bool {
        ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host?.lowercased() ?? "")
    }

    func validatedBase() throws -> URL {
        var base = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.last == "/" { base.removeLast() }
        guard supportsCustomURL || base == provider.defaults.base,
              let parts = URLComponents(string: base, encodingInvalidCharacters: false),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, !base.contains("%"), !base.contains("\\"),
              !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              let url = parts.url else {
            throw NetworkFailure.decoding("Проверьте базовый адрес API. Логин, пароль, параметры и фрагменты в адресе недопустимы.")
        }
        let local = Self.loopback(host)
        let scheme = parts.scheme?.lowercased()
        guard !provider.isLocal || local, scheme == "https" || (local && scheme == "http"),
              (1...65535).contains(parts.port ?? 443) else {
            throw NetworkFailure.decoding("Для внешнего API нужен HTTPS. Локальный сервер должен работать на 127.0.0.1, localhost или ::1.")
        }
        return url
    }

    func validate() throws {
        _ = try validatedBase()
        guard !model.isEmpty, model.utf8.count <= 512,
              !model.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              model == model.trimmingCharacters(in: .whitespacesAndNewlines),
              provider != .gemini || model.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil else {
            throw NetworkFailure.decoding("Введите идентификатор модели для \(provider.title).")
        }
        if provider == .miniMaxPlan && !ModelProvider.miniMaxPlanModels.contains(model) {
            throw NetworkFailure.decoding("Выберите модель из списка M Plan.")
        }
        if provider == .ollama && model.lowercased().hasSuffix("cloud") {
            throw NetworkFailure.decoding("Выберите локальную модель Ollama. Облачные модели требуют отдельного профиля.")
        }
        for rate in [inputRate, outputRate].compactMap({ $0 }) {
            guard rate.isFinite, rate >= 0 else { throw NetworkFailure.decoding("Проверьте ставки за миллион токенов.") }
        }
    }
}

// Redirects could send credentials or prompt contents to a different service.
// Keep the policy local to model traffic. No URL cache or shared credentials.
struct ModelHTTP: HTTPPerforming {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
    private let session: URLSession
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 600
        session = URLSession(configuration: config)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request, delegate: NoRedirect())
    }
}

extension ModelProfile {
    private func request(route: String, apiKey: String?, body: [String: Any]? = nil, sessionID: UUID? = nil) throws -> URLRequest {
        let base = try validatedBase()
        var request = URLRequest(url: base.appendingPathComponent(route))
        if provider.isSubscription { request.setValue("TradingAgentMac/0.4.4", forHTTPHeaderField: "User-Agent") }
        if provider == .openCodeGo, let sessionID {
            request.setValue(sessionID.uuidString, forHTTPHeaderField: "x-opencode-session")
        }
        let key = try apiKey.flatMap { $0.isEmpty && !requiresKey ? nil : try KeychainStore.validatedKey($0) }
        if requiresKey && key == nil { throw NetworkFailure.decoding("Укажите ключ API для \(provider.title).") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        } else {
            request.httpMethod = "GET"
            request.timeoutInterval = 20
        }
        switch provider {
        case .anthropic:
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            request.setValue(key, forHTTPHeaderField: "x-api-key")
        case .gemini:
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        default:
            if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        }
        return request
    }

    func generationRequest(prompt: String, apiKey: String?, sessionID: UUID = UUID()) throws -> URLRequest {
        try validate()
        let maxTokens = provider.isSubscription ? 4096 : GrokClient.maxOutputTokens
        let messages = [["role": "user", "content": prompt]]
        switch provider {
        case .xai, .openai:
            var body: [String: Any] = ["model": model, "input": prompt, "max_output_tokens": maxTokens, "store": false]
            if provider == .xai && model == "grok-4.7" { body["reasoning"] = ["effort": "low"] }
            return try request(route: "responses", apiKey: apiKey, body: body)
        case .anthropic:
            return try request(route: "messages", apiKey: apiKey, body: [
                "model": model, "messages": messages, "max_tokens": maxTokens
            ])
        case .gemini:
            return try request(route: "models/\(model):generateContent", apiKey: apiKey, body: [
                "contents": [["role": "user", "parts": [["text": prompt]]]],
                "generationConfig": ["maxOutputTokens": maxTokens]
            ])
        default:
            var body: [String: Any] = ["model": model, "messages": messages, "stream": false]
            if provider == .ollama { body["temperature"] = 0.25 }
            body[provider == .groq ? "max_completion_tokens" : "max_tokens"] = maxTokens
            if provider == .openCodeGo && model == "deepseek-v4.1-flash" { body["reasoning_effort"] = "low" }
            return try request(route: provider.chatRoute, apiKey: apiKey, body: body, sessionID: sessionID)
        }
    }

    private func send(_ request: URLRequest, http: any HTTPPerforming) async throws -> Data {
        try Task.checkCancellation()
        let data: Data
        let response: URLResponse
        do { (data, response) = try await http.data(for: request) }
        catch {
            try Task.checkCancellation()
            if isLocal {
                throw NetworkFailure.transport("Нет ответа от \(provider.title). Проверьте адрес и запустите локальный сервер модели.")
            }
            throw NetworkFailure.classify(error)
        }
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let detail: String
            switch status {
            case 300..<400: detail = "Перенаправление запрещено. Укажите конечный адрес API."
            case 403 where provider == .openCodeGo: detail = "Проверьте подписку Go и доступ к модели в настройках Privacy рабочей области."
            case 401, 403: detail = "Проверьте ключ и права доступа к модели."
            case 402: detail = "Недостаточно средств или исчерпан лимит."
            case 404: detail = "Проверьте адрес API и название модели."
            case 429: detail = "Исчерпан лимит запросов или квота."
            default: detail = "Сервер отклонил запрос."
            }
            throw NetworkFailure.http(status, "\(provider.title). \(detail)")
        }
        return data
    }

    func quota(apiKey: String?, http: any HTTPPerforming = ModelHTTP()) async throws -> PlanQuota {
        guard let route = provider.quotaRoute else { throw NetworkFailure.decoding("У подключения нет токен-плана.") }
        let data = try await send(request(route: route, apiKey: apiKey), http: http)
        return try PlanQuota.decode(Self.json(data), provider: provider, model: model)
    }

    func listModels(apiKey: String?, http: any HTTPPerforming = ModelHTTP()) async throws -> [String] {
        if provider == .miniMaxPlan { return ModelProvider.miniMaxPlanModels }
        let request = try request(route: provider.modelsRoute, apiKey: apiKey)
        let data = try await send(request, http: http)
        let json = try Self.json(data)
        guard let rows = json[provider == .gemini ? "models" : "data"] as? [[String: Any]] else {
            throw NetworkFailure.decoding("Не удалось прочитать список моделей \(provider.title). Идентификатор можно ввести вручную.")
        }
        let ids = rows.compactMap { row -> String? in
            guard provider.includesChatModel(row) else { return nil }
            if provider == .gemini, let methods = row["supportedGenerationMethods"] as? [String],
               !methods.contains("generateContent") { return nil }
            guard var name = row[provider == .gemini ? "name" : "id"] as? String, !name.isEmpty else { return nil }
            if provider == .gemini && name.hasPrefix("models/") { name.removeFirst("models/".count) }
            if provider == .ollama && name.lowercased().hasSuffix("cloud") { return nil }
            if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), key.count >= 8, name.contains(key) { return nil }
            guard name.utf8.count <= 512 && name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return name
        }
        return Array(Set(ids)).sorted()
    }

    func complete(prompt: String, apiKey: String?, http: any HTTPPerforming, sessionID: UUID = UUID()) async throws -> GrokReply {
        let request = try generationRequest(prompt: prompt, apiKey: apiKey, sessionID: sessionID)
        if provider == .openCodeGo {
            try await quota(apiKey: apiKey, http: http).requireAvailable()
        }
        let data = try await send(request, http: http)
        let reply = try parse(data)
        // Do not let a misconfigured proxy echo a credential into history.
        if let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), key.count >= 8,
           reply.text.contains(key) || reply.model.contains(key) {
            throw NetworkFailure.decoding("Сервер вернул конфиденциальные данные. Ответ не сохранён.")
        }
        return reply
    }

    private static func json(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["error"] == nil || object["error"] is NSNull else {
            throw NetworkFailure.decoding("Сервер вернул ошибку или неподдерживаемый формат данных.")
        }
        return object
    }

    func parse(_ data: Data) throws -> GrokReply {
        if provider == .xai || provider == .openai {
            return try GrokClient.parse(data: data, fallbackModel: model, providerName: provider.title)
        }
        let object = try Self.json(data)
        let usage = object["usage"] as? [String: Any] ?? [:]
        let failure = NetworkFailure.decoding("\(provider.title) вернул пустой или незавершённый ответ. Попробуйте другую модель.")
        func tokenCount(_ value: Any?) -> Int {
            guard let count = value as? Int, (0...Int.max / 4).contains(count) else { return 0 }
            return count
        }
        let text: String
        var input: Int
        var output: Int
        var reported: Double?
        var allowance: Double?
        var billingSource: String?
        switch provider {
        case .anthropic:
            guard let parts = object["content"] as? [[String: Any]],
                  ["end_turn", "stop_sequence"].contains(object["stop_reason"] as? String ?? "") else { throw failure }
            text = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            input = tokenCount(usage["input_tokens"]) + tokenCount(usage["cache_read_input_tokens"]) + tokenCount(usage["cache_creation_input_tokens"])
            output = tokenCount(usage["output_tokens"])
        case .gemini:
            guard let answer = (object["candidates"] as? [[String: Any]])?.first,
                  answer["finishReason"] as? String == "STOP", let content = answer["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { throw failure }
            text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            let counts = object["usageMetadata"] as? [String: Any] ?? [:]
            input = tokenCount(counts["promptTokenCount"])
            output = tokenCount(counts["candidatesTokenCount"]) + tokenCount(counts["thoughtsTokenCount"])
        default:
            guard let choice = (object["choices"] as? [[String: Any]])?.first,
                  (choice["finish_reason"] as? String ?? "stop") == "stop",
                  let message = choice["message"] as? [String: Any],
                  (message["role"] as? String ?? "assistant") == "assistant" else { throw failure }
            if let content = message["content"] as? String {
                text = content
            } else if let parts = message["content"] as? [[String: Any]] {
                text = parts.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
            } else { throw failure }
            input = tokenCount(usage["prompt_tokens"])
            output = tokenCount(usage["completion_tokens"])
            if provider == .openrouter || provider == .openCodeGo,
               let cost = usage["cost"] as? Double, cost.isFinite, cost >= 0 { reported = cost }
            if provider == .openCodeGo {
                guard let meta = usage["opencode"] as? [String: Any], let source = meta["billing_source"] as? String,
                      ["go", "go-plus", "go-teams", "free", "balance", "byok"].contains(source) else {
                    throw NetworkFailure.decoding("OpenCode не подтвердил источник оплаты. Проверьте расход в кабинете Go.")
                }
                billingSource = source
                if let value = meta["allowance"] as? Double, value >= 0, value.isFinite { allowance = value }
            }
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw failure }
        let name = object["model"] as? String ?? object["modelVersion"] as? String ?? model
        return GrokReply(text: text, model: name, usage: GrokUsage(inputTokens: input, outputTokens: output, reportedUSD: reported, allowanceUSD: allowance, billingSource: billingSource))
    }
}
