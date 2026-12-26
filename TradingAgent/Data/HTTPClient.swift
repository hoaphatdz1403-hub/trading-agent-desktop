import Foundation

protocol HTTPPerforming: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

struct URLSessionHTTPClient: HTTPPerforming {
    var session: URLSession

    init(timeout: TimeInterval = 12) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout + 4
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

enum NetworkFailure: LocalizedError {
    case tls(String)
    case transport(String)
    case http(Int, String)
    case decoding(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .tls(let text): return text
        case .transport(let text): return text
        case .http(let code, let text): return "HTTP \(code): \(text)"
        case .decoding(let text): return text
        case .cancelled: return "Запрос отменён"
        }
    }

    static func classify(_ error: Error) -> NetworkFailure {
        if let failure = error as? NetworkFailure { return failure }
        if error is CancellationError { return .cancelled }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorCancelled:
                return .cancelled
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                let host = (error as? URLError)?.failingURL?.host ?? "источника"
                return .transport("DNS не определил адрес \(host). Проверьте подключение к сети и DNS.")
            case NSURLErrorNotConnectedToInternet:
                return .transport("Нет подключения к интернету.")
            case NSURLErrorTimedOut:
                return .transport("Сервер не ответил вовремя. Повторите запрос позже.")
            case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
                 NSURLErrorSecureConnectionFailed, NSURLErrorClientCertificateRejected:
                return .tls("Проверка сертификата не пройдена: \(ns.localizedDescription)")
            default:
                return .transport(ns.localizedDescription)
            }
        }
        return .transport(error.localizedDescription)
    }
}

enum JSONTable {
    static func rows(from data: Data, block: String) throws -> [[String: Any]] {
        let object = try JSONSerialization.jsonObject(with: data)
        guard let root = object as? [String: Any] else {
            throw NetworkFailure.decoding("Ответ не является объектом JSON")
        }
        guard let table = root[block] as? [String: Any],
              let columns = table["columns"] as? [String],
              let rawRows = table["data"] as? [[Any]] else {
            return []
        }
        return rawRows.map { row in
            var item: [String: Any] = [:]
            for (index, column) in columns.enumerated() where index < row.count {
                let value = row[index]
                if !(value is NSNull) {
                    item[column] = value
                }
            }
            return item
        }
    }

    static func string(_ row: [String: Any], _ keys: String...) -> String? {
        for key in keys {
            if let value = row[key] as? String, !value.isEmpty { return value }
            if let value = row[key] as? NSNumber { return value.stringValue }
        }
        return nil
    }

    static func double(_ row: [String: Any], _ keys: String...) -> Double? {
        for key in keys {
            if let value = row[key] as? NSNumber, value.doubleValue.isFinite { return value.doubleValue }
            if let value = row[key] as? String, let parsed = Double(value), parsed.isFinite { return parsed }
        }
        return nil
    }

    static func int(_ row: [String: Any], _ key: String) -> Int? {
        if let value = row[key] as? Int { return value }
        if let value = row[key] as? String { return Int(value) }
        return nil
    }
}
