import Foundation

struct RemoteServerConfig: Equatable {
    var baseURL: URL
    var archiveMode: Bool
}

enum RemoteRoute: Equatable {
    case config
    case sources
    case bondSearch(String)
    case runs
    case run(String)
    case chart(String)
    case startRun
    case question(String)
    case revise(String)

    var method: String {
        switch self {
        case .startRun, .question, .revise: return "POST"
        default: return "GET"
        }
    }

    var path: String {
        switch self {
        case .config: return "/api/config"
        case .sources: return "/api/sources"
        case .bondSearch: return "/api/bonds/search"
        case .runs, .startRun: return "/api/runs"
        case .run(let id): return "/api/runs/\(id)"
        case .chart(let id): return "/api/runs/\(id)/chart"
        case .question(let id): return "/api/runs/\(id)/questions"
        case .revise(let id): return "/api/runs/\(id)/revise"
        }
    }

    var isWrite: Bool { method == "POST" }
}

struct RemoteRunBody: Codable, Equatable {
    var ticker: String
    var market: String
    var trade_date: String?
    var analysts: [String]
    var debate_rounds: Int
    var risk_rounds: Int
    var web_search: Bool
}

struct RemoteQuestionBody: Codable, Equatable {
    var text: String
    var mode: String
    var roles: [String]
}

struct RemoteResponseMeta: Equatable {
    var mode: String?
    var capturedAt: String?
    var readOnly: Bool
}

struct RemoteServerAdapter: Sendable {
    var http: any HTTPPerforming
    var config: RemoteServerConfig

    func makeRequest(route: RemoteRoute, body: Data? = nil) throws -> URLRequest {
        if config.archiveMode && route.isWrite {
            throw NetworkFailure.decoding("Архивный режим сервера разрешает только чтение")
        }
        var components = URLComponents(url: config.baseURL, resolvingAgainstBaseURL: false)!
        components.path = route.path
        if case .bondSearch(let query) = route {
            components.queryItems = [URLQueryItem(name: "q", value: query)]
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = route.method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func meta(from response: HTTPURLResponse) -> RemoteResponseMeta {
        let mode = response.value(forHTTPHeaderField: "X-Trading-Mode")
        let captured = response.value(forHTTPHeaderField: "X-Trading-Captured-At")
        let readOnly = (mode ?? "").lowercased() == "archive"
        return RemoteResponseMeta(mode: mode, capturedAt: captured, readOnly: readOnly)
    }

    static func encodeRun(_ request: AnalysisRequest) throws -> Data {
        let body = RemoteRunBody(
            ticker: request.ticker,
            market: request.market.rawValue,
            trade_date: request.tradeDate,
            analysts: request.analysts.map(\.rawValue),
            debate_rounds: request.debateRounds,
            risk_rounds: request.riskRounds,
            web_search: request.webSearch
        )
        return try JSONEncoder().encode(body)
    }

    static func encodeQuestion(text: String, mode: QuestionMode, roles: [AgentRole]) throws -> Data {
        try JSONEncoder().encode(RemoteQuestionBody(text: text, mode: mode.rawValue, roles: roles.map(\.rawValue)))
    }

    /// Автономный запуск этот адаптер не вызывает. Метод оставлен для будущего подключения.
    func send(route: RemoteRoute, body: Data? = nil) async throws -> (Data, RemoteResponseMeta) {
        let request = try makeRequest(route: route, body: body)
        let (data, response) = try await http.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetworkFailure.transport("Сервер вернул ответ без HTTP-статуса")
        }
        let meta = Self.meta(from: httpResponse)
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw NetworkFailure.http(httpResponse.statusCode, "Удалённый сервер отклонил запрос")
        }
        return (data, meta)
    }
}
