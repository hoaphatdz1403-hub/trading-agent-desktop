import Foundation

// Each request is for one user-selected instrument. No relay or account credentials.
// Never pass the original ISS URL, free-form search text or headers to a second site.
actor PublicMarket {
    static let shared = PublicMarket()
    struct Snapshot: Sendable {
        var hit: InstrumentHit
        var bond: BondFacts?
        var stock: StockFacts?
        var points: [PricePoint]
    }
    typealias Fetch = @Sendable (URL) async throws -> Data
    private let fetch: Fetch
    private let clock: @Sendable () -> Date
    private var pages = [URL: (expiry: TimeInterval, data: Data)]()
    init(fetch: @escaping Fetch = { try await PublicReader.shared.load($0) },
         clock: @escaping @Sendable () -> Date = { Date() }) {
        self.fetch = fetch
        self.clock = clock
    }

    static func canRecover(_ error: Error) -> Bool {
        guard !Task.isCancelled else { return false }
        switch NetworkFailure.classify(error) {
        case .transport, .tls: return true
        case .http(let status, _): return (500...599).contains(status)
        case .cancelled, .decoding: return false
        }
    }

    private static func validCode(_ code: String) -> Bool {
        code.range(of: #"^[A-Z0-9][A-Z0-9_.-]{0,23}\z"#, options: .regularExpression) != nil
            && !["SK-", "XAI-", "OC_SK_", "GHP_"].contains(where: { code.hasPrefix($0) })
    }

    private func read(_ url: URL, lifetime: TimeInterval) async throws -> Data {
        try Task.checkCancellation()
        let now = ProcessInfo.processInfo.systemUptime
        if let existing = pages[url], existing.expiry > now { return existing.data }
        let data = try await fetch(url)
        try Task.checkCancellation()
        guard !data.isEmpty, data.count <= 8_388_608 else { throw NetworkFailure.decoding("Публичная страница недоступна.") }
        pages = pages.filter { $0.value.expiry > now }
        if pages.count >= 8, let key = pages.min(by: { $0.value.expiry < $1.value.expiry })?.key {
            pages.removeValue(forKey: key)
        }
        pages[url] = (now + lifetime, data)
        return data
    }

    // A dated query must not use today's coupon, nominal or price from a broker card.
    func snapshot(code: String, market: Market, board: String?, asOf: String?) async throws -> Snapshot {
        try Task.checkCancellation()
        guard market != .us, Self.validCode(code) else {
            throw NetworkFailure.decoding("Проверьте код российской бумаги.")
        }
        let kind = market == .bonds ? "bonds" : "stocks"
        let history = URL(string: "https://tradealmanac.com/ru/markets/ru/\(kind)/\(code.lowercased())/history")!
        let snapshot: Snapshot
        do {
            let data = try await read(history, lifetime: 60)
            let item = try AlmanacSnapshot.parse(data, code: code, market: market, asOf: asOf)
            snapshot = Snapshot(hit: item.hit, bond: item.bond, stock: item.stock, points: item.points)
        } catch {
            try Task.checkCancellation()
            if case .cancelled = NetworkFailure.classify(error) { throw CancellationError() }
            guard asOf == nil || asOf == DateStamp.todayUTC() else {
                throw NetworkFailure.transport("Нет подтверждённой истории \(code) на выбранную дату. Текущая цена не подставлена.")
            }
            let url = URL(string: "https://www.tbank.ru/invest/\(kind)/\(code)/")!
            let card: PublicCard
            do {
                let data = try await read(url, lifetime: 60)
                card = try PublicCard.parse(data, code: code, market: market)
            } catch {
                try Task.checkCancellation()
                if case .cancelled = NetworkFailure.classify(error) { throw CancellationError() }
                throw NetworkFailure.transport("Нет проверенной котировки \(code). MOEX ISS не отвечает, резервные источники недоступны или не подтвердили бумагу.")
            }
            var bond = card.bond
            var stock = card.stock
            let last = bond?.priceDate ?? stock?.priceDate
            let today = DateStamp.day.string(from: clock())
            guard let day = last, day <= today, let start = DateStamp.addDays(today, -7), day >= start else {
                throw NetworkFailure.decoding("Т-Инвестиции не подтвердили свежую дату котировки \(code).")
            }
            let detail = card.monthly.isEmpty ? " История недоступна." : " График по месячным точкам."
            let note = detail + "\n" + url.absoluteString
            bond?.dataDelayNote?.append(note)
            stock?.dataDelayNote?.append(note)
            var points = card.monthly
            if !points.isEmpty { points[points.count - 1].close = bond?.pricePercent ?? stock?.price }
            snapshot = Snapshot(hit: card.hit, bond: bond, stock: stock, points: points)
        }
        try Task.checkCancellation()
        guard snapshot.hit.secid == code, board == nil || board == snapshot.hit.board else {
            throw NetworkFailure.decoding("Код или режим торгов резервного источника не совпал с выбранным.")
        }
        return snapshot
    }

    func search(query: String, market: Market, issue: String?) async throws -> [InstrumentHit] {
        try Task.checkCancellation()
        guard market != .us, (2...120).contains(query.count) else { return [] }
        if market == .bonds {
            let matches = Self.issues.filter { hit in
                if let issue { return hit.secid.hasPrefix("SU" + issue) }
                return query == hit.secid || query == hit.isin
            }
            if !matches.isEmpty { return matches }
        }
        let exact = issue == nil && Self.validCode(query)
        if exact && !(market == .moex && query.count == 12) {
            // Resolve to an actual quote before returning a ticker as a search result.
            return [try await snapshot(code: query, market: market, board: nil, asOf: nil).hit]
        }

        let category = market == .moex ? "shares" : (issue == nil && !query.hasPrefix("ОФЗ") ? "bonds" : "ofz")
        let url = URL(string: "https://smart-lab.ru/q/\(category)/")!
        let data = try await read(url, lifetime: 3600)
        let hits = Self.directory(data, market: market)
        let result = hits.filter {
            $0.secid == query || $0.isin == query || $0.shortName.uppercased().contains(issue ?? query)
        }
        guard !result.isEmpty else {
            throw NetworkFailure.decoding("ISS недоступен. В резервном справочнике бумага не найдена. Введите точный торговый код.")
        }
        return Array(result.prefix(50))
    }

    static func directory(_ data: Data, market: Market) -> [InstrumentHit] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        let shares = market == .moex
        let expression = shares
            ? #"href="/forum/([A-Z0-9_.-]{1,24})" title="Форум акций [^"]{1,180}">([^<>]{1,120})</a>"#
            : #"href="/q/bonds/([A-Z0-9_.-]{1,24})/" title="[^"]{1,260}\(([A-Z]{2}[A-Z0-9]{9}[0-9])\)">([^<>]{1,120})</a>"#
        guard let regex = try? NSRegularExpression(pattern: expression) else { return [] }
        var seen = Set<String>()
        let string = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: string.length)).compactMap { match in
            let code = string.substring(with: match.range(at: 1))
            guard validCode(code), seen.insert(code).inserted else { return nil }
            let name = string.substring(with: match.range(at: shares ? 2 : 3))
            return InstrumentHit(secid: code, shortName: name, name: name,
                                 isin: shares ? nil : string.substring(with: match.range(at: 2)),
                                 issuer: nil, board: nil, traded: true)
        }
    }

    // Identifiers only. An OFZ number is not itself a valid SECID.
    // Refreshed from https://smart-lab.ru/q/ofz/ (26 Dec 2026).
    private static let issues: [InstrumentHit] = """
        SU26207RMFS9 RU000A0JS3W6
        SU26212RMFS9 RU000A0JTK38
        SU26218RMFS6 RU000A0JVW48
        SU26221RMFS0 RU000A0JXFM1
        SU26224RMFS4 RU000A0ZYUA9
        SU26225RMFS1 RU000A0ZYUB7
        SU26228RMFS5 RU000A100A82
        SU26230RMFS1 RU000A100EF5
        SU26231RMFS9 RU000A100MY9
        SU26232RMFS7 RU000A1014N4
        SU26233RMFS5 RU000A101F94
        SU26235RMFS0 RU000A1028E3
        SU26236RMFS8 RU000A102BT8
        SU26237RMFS6 RU000A1038Z7
        SU26238RMFS4 RU000A1038V6
        SU26239RMFS2 RU000A103901
        SU26240RMFS0 RU000A103BR0
        SU26241RMFS8 RU000A105FZ9
        SU26242RMFS6 RU000A105RV3
        SU26243RMFS4 RU000A106E90
        SU26244RMFS2 RU000A1074G2
        SU26245RMFS9 RU000A108EG6
        SU26246RMFS7 RU000A108EE1
        SU26247RMFS5 RU000A108EF8
        SU26248RMFS3 RU000A108EH4
        SU26249RMFS1 RU000A10BVC8
        SU26250RMFS9 RU000A10BVH7
        SU26251RMFS7 RU000A10CKT3
        SU26252RMFS5 RU000A10D4Y2
        SU26253RMFS3 RU000A10D517
        SU26254RMFS1 RU000A10D533
        SU29007RMFS0 RU000A0JV4M0
        SU29008RMFS8 RU000A0JV4P3
        SU29009RMFS6 RU000A0JV4N8
        SU29010RMFS4 RU000A0JV4Q1
        SU29013RMFS8 RU000A101KT1
        SU29015RMFS3 RU000A1025A7
        SU29017RMFS9 RU000A1028D5
        SU29018RMFS7 RU000A102A31
        SU29019RMFS5 RU000A102A49
        SU29020RMFS3 RU000A102BV4
        SU29021RMFS1 RU000A105B11
        SU29022RMFS9 RU000A105G16
        SU29023RMFS7 RU000A105L19
        SU29024RMFS5 RU000A1066D5
        SU29025RMFS2 RU000A106Z61
        SU29026RMFS0 RU000A10A7D2
        SU29027RMFS8 RU000A10AA93
        SU29028RMFS6 RU000A10D4Z9
        SU29029RMFS4 RU000A10D525
        SU29030RMFS2 RU000A10FR81
        SU29031RMFS0 RU000A10FRA1
        SU29032RMFS8 RU000A10GRG6
        SU46012RMFS9 RU0002868001
        SU46020RMFS2 RU000A0GN9A7
        SU52002RMFS1 RU000A0ZYZ26
        SU52003RMFS9 RU000A102069
        SU52004RMFS7 RU000A103MX5
        SU52005RMFS4 RU000A105XV1
        SU52006RMFS2 RU000A10GKX6
        """.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ")
            guard fields.count == 2 else { return nil }
            let name = "ОФЗ " + fields[0].dropFirst(2).prefix(5)
            return InstrumentHit(secid: String(fields[0]), shortName: name, name: name, isin: String(fields[1]),
                                 issuer: nil, board: "TQOB", traded: true)
        }
}

private actor PublicReader {
    static let shared = PublicReader()
    private let session = MoexHTTPClient.session()
    private let bank = DirectISS()

    func load(_ url: URL) async throws -> Data {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil,
              ["tradealmanac.com", "smart-lab.ru", "www.tbank.ru"].contains(url.host ?? "") else {
            throw NetworkFailure.decoding("Недопустимый адрес источника.")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 7)
        request.httpShouldHandleCookies = false
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        request.setValue(MoexHTTPClient.userAgent, forHTTPHeaderField: "User-Agent")
        let pair: (Data, URLResponse)
        do {
            pair = try await session.data(for: request)
        } catch {
            try Task.checkCancellation()
            // The bank may present a Russian Trusted Root chain. Scope the additional
            // trust anchor strictly to the bank, on a dedicated connection.
            guard url.host == "www.tbank.ru", case .tls = NetworkFailure.classify(error) else { throw error }
            let root = try MoexHTTPClient.checkedRoot(Bundle.main.url(forResource: "MoexRoot", withExtension: "crt"))
            let result = try await bank.read(url: url, root: root, timeout: 9)
            pair = try MoexHTTPClient.decode(result)
        }
        try Task.checkCancellation()
        guard let response = pair.1 as? HTTPURLResponse, response.url == url else {
            throw NetworkFailure.decoding("Источник перенаправил запрос.")
        }
        guard response.statusCode == 200 else { throw NetworkFailure.http(response.statusCode, "Источник не вернул карточку.") }
        return pair.0
    }
}
