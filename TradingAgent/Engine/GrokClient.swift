import Foundation

struct GrokRequestBody: Codable, Equatable {
    var model: String
    var input: String
    var store: Bool
    var max_output_tokens = GrokClient.maxOutputTokens
    var reasoning = ["effort": "low"]
}

struct GrokUsage: Equatable {
    var inputTokens: Int
    var outputTokens: Int
    var costTicks: Int64? = nil
    var reportedUSD: Double? = nil
    var allowanceUSD: Double? = nil
    var billingSource: String? = nil

    var billedUSD: Double? {
        if let costTicks, costTicks >= 0 { return Double(costTicks) / 1e10 }
        return reportedUSD
    }

    var costUSD: Double? {
        // https://docs.grok.com/developers/cost-tracking
        if let billedUSD { return billedUSD }
        guard inputTokens > 0, outputTokens > 0 else { return nil }
        return Self.estimate(input: inputTokens, output: outputTokens)
    }

    static func estimate(input: Int, output: Int) -> Double {
        // Тариф grok-4.7 без инструментов, https://docs.grok.com/overview.
        (Double(input) * 2 + Double(output) * 6) / 1_000_000
    }
}

struct GrokReply: Equatable {
    var text: String
    var model: String
    var usage: GrokUsage
}

protocol GrokServing: Sendable {
    func complete(model: String, prompt: String, apiKey: String) async throws -> GrokReply
}

struct GrokClient: GrokServing {
    static let maxOutputTokens = 2048
    var http: any HTTPPerforming
    var endpoint: URL

    init(http: any HTTPPerforming = ModelHTTP(), endpoint: URL = URL(string: "https://api.grok.com/v1/responses")!) {
        self.http = http
        self.endpoint = endpoint
    }

    private func profile(for model: String) throws -> ModelProfile {
        guard endpoint.absoluteString == "https://api.grok.com/v1/responses" else {
            throw NetworkFailure.decoding("Для другого адреса требуется отдельный профиль API.")
        }
        var profile = ModelProfile.legacyXAI
        profile.model = model
        return profile
    }

    func makeRequest(model: String, prompt: String, apiKey: String) throws -> URLRequest {
        try profile(for: model).generationRequest(prompt: prompt, apiKey: apiKey)
    }

    func complete(model: String, prompt: String, apiKey: String) async throws -> GrokReply {
        try await profile(for: model).complete(prompt: prompt, apiKey: apiKey, http: http)
    }

    static func parse(data: Data, fallbackModel: String, providerName: String = "Grok") throws -> GrokReply {
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let object else { throw NetworkFailure.decoding("Ответ \(providerName) не JSON") }
        guard object["error"] == nil || object["error"] is NSNull else {
            throw NetworkFailure.decoding("\(providerName) сообщил об ошибке генерации.")
        }
        if let status = object["status"] as? String, status != "completed" {
            throw NetworkFailure.decoding("\(providerName) не завершил генерацию. Частичный ответ исключён из отчёта.")
        }
        let model = object["model"] as? String ?? fallbackModel
        var text = ""
        if let output = object["output"] as? [[String: Any]] {
            for item in output where (item["type"] as? String ?? "message") == "message" {
                guard (item["role"] as? String ?? "assistant") == "assistant" else { continue }
                if let content = item["content"] as? [[String: Any]] {
                    for part in content where (part["type"] as? String ?? "output_text") == "output_text" {
                        if let piece = part["text"] as? String { text += piece }
                    }
                }
            }
        }
        if text.isEmpty, let direct = object["output_text"] as? String {
            text = direct
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NetworkFailure.decoding("\(providerName) вернул пустой ответ")
        }
        let usage = object["usage"] as? [String: Any]
        return GrokReply(
            text: text,
            model: model,
            usage: GrokUsage(
                inputTokens: usage?["input_tokens"] as? Int ?? 0,
                outputTokens: usage?["output_tokens"] as? Int ?? 0,
                costTicks: usage?["cost_in_usd_ticks"] as? Int64
            )
        )
    }
}

struct MockGrokClient: GrokServing {
    var handler: @Sendable (String, String) async throws -> GrokReply

    func complete(model: String, prompt: String, apiKey: String) async throws -> GrokReply {
        if apiKey.isEmpty { throw NetworkFailure.decoding("Нет ключа Grok") }
        return try await handler(model, prompt)
    }
}

enum RoleCatalog {
    static let grokModel = "grok-4.7"

    static let plans = AgentRole.allCases.map(plan(for:))

    static func plan(for role: AgentRole) -> RoleModelPlan {
        RoleModelPlan(role: role, primary: grokModel, alternatives: [])
    }
}
