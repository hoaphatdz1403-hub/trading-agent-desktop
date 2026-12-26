import CryptoKit
import Foundation
import ISSConnection

/// Only public, read-only ISS requests can reach this transport.
actor MoexHTTPClient: HTTPPerforming {
    static let shared = MoexHTTPClient()
    static let userAgent = "TradingAgentMac/0.4.4"

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.waitsForConnectivity = false
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    private let system = MoexHTTPClient.session()
    private let connection = DirectISS()
    private var directUntil: TimeInterval = 0
    private var unavailableUntil: TimeInterval = 0

    static func validate(_ request: URLRequest) throws -> URL {
        let id = #"[A-Za-z0-9][A-Za-z0-9_.-]{0,31}"#
        let quote = #"(?:history/)?engines/stock/markets/(?:bonds|shares)/boards/[A-Za-z0-9_]{1,16}/securities/"# + id
        let path = #"^/iss/(?:index|securities(?:/"# + id + #")?|"# + quote + #")\.json\z"#
        guard let url = request.url, url.scheme == "https", url.host == "iss.moex.com",
              url.port == nil, url.user == nil, url.password == nil, url.fragment == nil,
              url.path.range(of: path, options: .regularExpression) != nil, url.path(percentEncoded: true) == url.path,
              url.standardized.path == url.path, request.httpMethod == "GET",
              request.httpBody == nil, request.httpBodyStream == nil,
              (request.allHTTPHeaderFields ?? [:]).allSatisfy({ name, value in
                  (name.lowercased() == "accept" && value == "application/json") ||
                  (name.lowercased() == "user-agent" && value == userAgent)
              }),
              validQuery(url)
        else { throw NetworkFailure.transport("Маршрут MOEX разрешает только чтение публичных данных ISS.") }
        return url
    }

    private static func validQuery(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        var seen: Set<String> = []
        for item in components.queryItems ?? [] {
            guard let value = item.value, seen.insert(item.name).inserted else { return false }
            switch item.name {
            case "q":
                guard url.path == "/iss/securities.json",
                      value.range(of: #"(?i)(?:^|\s)(?:sk-|xai-|bearer |basic )|[A-Za-z0-9_-]{40,}"#, options: .regularExpression) == nil,
                      value.range(of: #"^[а-яА-ЯёЁA-Za-z0-9_.«»"'() /,-]{1,120}\z"#, options: .regularExpression) != nil else { return false }
            case "engine": guard value == "stock" else { return false }
            case "market": guard ["shares", "bonds"].contains(value) else { return false }
            case "start", "limit":
                guard value.range(of: #"^[0-9]{1,5}\z"#, options: .regularExpression) != nil else { return false }
            case "from", "till":
                guard value.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil else { return false }
            case "iss.meta": guard value == "off" else { return false }
            case "iss.only":
                guard ["engines", "description,boards", "securities,marketdata,marketdata_yields,dataversion"].contains(value) else { return false }
            case "securities.columns":
                guard value == "secid,shortname,name,isin,type,group,primary_boardid,emitent_title,is_traded" else { return false }
            default: return false
            }
        }
        return true
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let url = try Self.validate(request)
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= unavailableUntil else {
            throw NetworkFailure.transport("Прямое соединение с MOEX ISS временно недоступно.")
        }
        do {
            if now < directUntil { return try await direct(url) }
            return try await Self.automatic(system: { try await system.data(for: request) },
                                            direct: { try await direct(url) })
        } catch {
            // Do not repeat a failed DNS lookup for every part of the same report.
            if !Task.isCancelled, case .transport = NetworkFailure.classify(error) {
                unavailableUntil = ProcessInfo.processInfo.systemUptime + 20
            }
            throw error
        }
    }

    private func direct(_ url: URL) async throws -> (Data, URLResponse) {
        let root = try Self.checkedRoot(Bundle.main.url(forResource: "MoexRoot", withExtension: "crt"))
        let result = try await Self.retryDirect { attempt, remaining in
            if attempt < 4 {
                let result = try await connection.read(url: url, root: root, timeout: min(remaining, 9))
                if result.status == 7 || result.status == 28 { throw NetworkFailure.transport("Нет соединения с MOEX ISS.") }
                return result
            }
            return try await Self.transfer(url: url, attempt: attempt, remaining: remaining)
        }
        if let response = result.1 as? HTTPURLResponse, (200..<300).contains(response.statusCode) {
            directUntil = ProcessInfo.processInfo.systemUptime + 60
        }
        return result
    }

    // A proxy can return an HTTP error (e.g. 502 or 526) instead of a URL loading
    // error. Retry the same validated public GET once without proxy configuration.
    static func automatic(system: () async throws -> (Data, URLResponse),
                          direct: () async throws -> (Data, URLResponse)) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        do {
            let response = try await system()
            guard let code = (response.1 as? HTTPURLResponse)?.statusCode, (500...599).contains(code)
            else { return response }
        } catch {
            switch NetworkFailure.classify(error) {
            case .tls, .transport: break
            default: throw error
            }
        }
        try Task.checkCancellation()
        return try await direct()
    }

    // Match the exact public PEM resource distributed with the Windows client.
    // This CA applies only to the fixed ISS peer and is never installed globally.
    static func checkedRoot(_ url: URL?) throws -> URL {
        guard let url, let pem = try? Data(contentsOf: url),
              SHA256.hash(data: pem).map({ String(format: "%02x", $0) }).joined() ==
                "936a43fea6e8e525bcc0f81acd9c3d21b4fc4b9b68acea7906d698005afc6504" else {
            throw NetworkFailure.tls("Сертификат MOEX ISS отсутствует или изменён. Переустановите приложение.")
        }
        return url
    }

    struct Transfer {
        let url: URL
        let bytes: Data
        let status: Int32
    }

    // Some connections are reset during the handshake (curl 35), while the
    // next handshake to the same peer succeeds. Retry only the failed page.
    // The same CA, host verification and protocol floor apply on every attempt.
    static func retryDirect(
        pause: (Int) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0) * 150_000_000) },
        transfer: (Int, Int) async throws -> Transfer
    ) async throws -> (Data, URLResponse) {
        let deadline = ProcessInfo.processInfo.systemUptime + 32
        for attempt in 0..<6 {
            try Task.checkCancellation()
            let remaining = Int(deadline - ProcessInfo.processInfo.systemUptime)
            guard remaining > 0 else { break }
            let result = try await transfer(attempt, min(remaining, 25))
            try Task.checkCancellation()
            // Never retry a certificate verification error, a DNS failure,
            // a response body limit, a redirect or a rate-limited request.
            let transient = [7, 18, 28, 35, 52, 55, 56, 92].contains(result.status)
            let gateway = result.status == 0 && ["502", "504"].contains(String(decoding: result.bytes.suffix(3), as: UTF8.self))
            if attempt == 5 || !(transient || (gateway && attempt < 2)) {
                return try decode(result)
            }
            try await pause(attempt + 1)
        }
        throw NetworkFailure.transport("Истекло время повторного подключения к MOEX ISS. Проверьте сеть.")
    }

    private static func transfer(url: URL, attempt: Int = 0, remaining: Int = 25) async throws -> Transfer {
        let root = try checkedRoot(Bundle.main.url(forResource: "MoexRoot", withExtension: "crt"))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]
        var args = ["-q", "--silent", "--globoff", "--proto", "=https", "--noproxy", "*",
                    "--tlsv1.2", "--cacert", root.path, "--max-filesize", "8388608",
                    "--connect-timeout", attempt < 5 ? "4" : "10",
                    "--max-time", String(remaining), "--compressed",
                    "--header", "Accept: application/json", "--user-agent", userAgent,
                    "--write-out", "%{http_code}"]
        if attempt > 0 { args.append("--http1.1") }
        process.arguments = args + ["--url", url.absoluteString]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        // Register before launch so a fast exit cannot be missed while draining the pipe.
        let termination = AsyncStream<Int32> { continuation in
            process.terminationHandler = { task in
                continuation.yield(task.terminationStatus)
                continuation.finish()
            }
        }
        try process.run()
        let (bytes, status) = try await withTaskCancellationHandler {
            let data = try await Task.detached(priority: .userInitiated) {
                try pipe.fileHandleForReading.readToEnd() ?? Data()
            }.value
            var iterator = termination.makeAsyncIterator()
            guard let status = await iterator.next() else { throw CancellationError() }
            return (data, status)
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        try Task.checkCancellation()
        return Transfer(url: url, bytes: bytes, status: status)
    }

    static func decode(_ transfer: Transfer) throws -> (Data, URLResponse) {
        let (url, bytes, status) = (transfer.url, transfer.bytes, transfer.status)
        switch status {
        case 0: break
        case 35:
            throw NetworkFailure.transport("Соединение с iss.moex.com прервано во время установки TLS (код 35). Повторите запрос позже.")
        case 51, 58, 60, 77, 83, 90:
            throw NetworkFailure.tls("Не удалось установить защищённое соединение с iss.moex.com (TLS, код \(status)). Проверьте дату на Mac и сетевой маршрут.")
        case 6: throw NetworkFailure.transport("DNS не определил адрес iss.moex.com. Проверьте сеть.")
        case 7, 28:
            throw NetworkFailure.transport("Нет соединения с MOEX ISS (код \(status)). Проверьте сеть.")
        default: throw NetworkFailure.transport("Не удалось получить данные MOEX ISS. Код \(status).")
        }
        guard bytes.count <= 8_388_608 + 3 else { throw NetworkFailure.transport("Слишком большой ответ MOEX ISS.") }
        guard bytes.count >= 3, let status = Int(String(decoding: bytes.suffix(3), as: UTF8.self)),
              let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { throw NetworkFailure.decoding("Некорректный ответ MOEX ISS.") }
        return (Data(bytes.dropLast(3)), response)
    }
}

/// One serial libcurl handle keeps a successful ISS connection available for
/// the instrument description, quote and history pages. Only the ISS host
/// uses this handle. Blocking transfers run off Swift's executors.
final class DirectISS: @unchecked Sendable {
    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        var isCancelled: Bool { lock.withLock { cancelled } }
        func cancel() { lock.withLock { cancelled = true } }
        var data = Data()  // only accessed by the serial queue
    }

    private let queue = DispatchQueue(label: "local.tradingagent.iss", qos: .userInitiated)
    private let client = curl_easy_init()
    deinit { if let client { curl_easy_cleanup(client) } }

    func read(url: URL, root: URL, timeout: Int) async throws -> MoexHTTPClient.Transfer {
        let buffer = Buffer()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    guard !buffer.isCancelled else { return continuation.resume(throwing: CancellationError()) }
                    guard let client else {
                        return continuation.resume(throwing: NetworkFailure.transport("Не удалось создать подключение к MOEX ISS."))
                    }
                    var code = 0
                    let result = ISSRead(client, url.absoluteString, root.path, MoexHTTPClient.userAgent, 5, timeout,
                                         { bytes, size, count, raw in
                        guard let raw, let bytes else { return 0 }
                        let target = Unmanaged<Buffer>.fromOpaque(raw).takeUnretainedValue()
                        let (length, overflow) = size.multipliedReportingOverflow(by: count)
                        guard !overflow, length >= 0, length <= 8_388_608 - target.data.count else { return 0 }
                        target.data.append(UnsafeRawPointer(bytes).assumingMemoryBound(to: UInt8.self), count: length)
                        return length
                    }, Unmanaged.passUnretained(buffer).toOpaque(), { raw, _, _, _, _ in
                        guard let raw else { return 1 }
                        return Unmanaged<Buffer>.fromOpaque(raw).takeUnretainedValue().isCancelled ? 1 : 0
                    }, &code)
                    guard !buffer.isCancelled else { return continuation.resume(throwing: CancellationError()) }
                    if result == CURLE_OK && !(100...599).contains(code) {
                        return continuation.resume(throwing: NetworkFailure.decoding("Некорректный ответ MOEX ISS."))
                    }
                    buffer.data.append(contentsOf: String(code).utf8)
                    continuation.resume(returning: .init(url: url, bytes: buffer.data, status: Int32(result.rawValue)))
                }
            }
        } onCancel: { buffer.cancel() }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
