import Foundation

enum ReportChecks {
    static func run() async throws {
        let day = "2026-12-21"
        let (first, bondHistory) = DemoCatalog.bond(secid: "SU26238RMFS4", tradeDate: day, debateRounds: 1, riskRounds: 1)
        let (second, _) = DemoCatalog.bond(secid: "SU26240RMFS0", tradeDate: day, debateRounds: 2, riskRounds: 1)
        precondition(first.maturity == "2041-05-15" && first.nextCoupon == "2027-06-02")
        precondition(second.maturity == "2036-07-30" && second.nextCoupon == "2027-02-10")
        precondition(second.couponPercent == 7 && second.couponValue == 34.90)
        precondition(first.modifiedDuration == 5 && first.educational && second.educational)
        precondition(DemoCatalog.searchBonds("262380").isEmpty)
        precondition(DemoCatalog.searchBonds("OFZ-26238").first?.secid == first.secid)
        precondition(DemoCatalog.searchBonds("ОФЗ").count == 2)
        precondition(DemoCatalog.searchBonds("ru000a103br0").first?.secid == second.secid)

        let (_, stocks) = DemoCatalog.stock(symbol: "AAPL", market: .us, tradeDate: day)
        let (prior, _) = DemoCatalog.stock(symbol: "AAPL", market: .us, tradeDate: "2026-12-20")
        precondition(prior.priceDate == "2026-12-18" && prior.price == stocks.dropLast().last?.close)
        for series in [bondHistory, stocks] {
            let windows = BondMath.chartWindows(history: series, tradeDate: day)
            precondition(windows.map(\.months) == [3, 6, 12])
            precondition(windows.last?.points.first?.date == "2025-12-22")
            precondition(windows.last?.points.last?.date == day)
        }
        // Only the latest value per day and metric should enter a fit. No future records.
        let rows = [
            PricePoint(date: "2026-06-01", close: 100, yield: nil),
            PricePoint(date: "2026-06-01", close: nil, yield: 8),
            PricePoint(date: "2026-06-02", close: 110, yield: nil),
            PricePoint(date: "2026-03-01", close: 99, yield: nil),
            PricePoint(date: "2026-02-28", close: 102, yield: nil),
            PricePoint(date: "2026-03-02", close: .infinity, yield: nil)
        ]
        let windows = BondMath.chartWindows(history: rows, tradeDate: "2026-06-01")
        let quarter = windows[0]
        precondition(quarter.points.map(\.date) == ["2026-03-01", "2026-06-01"])
        precondition(quarter.points.last?.close == 100 && quarter.points.last?.yield == 8)
        precondition(quarter.priceTrend == nil && quarter.yieldTrend == nil)
        _ = try JSONEncoder().encode(windows)
        precondition(BondMath.modifiedDuration(macaulayYears: 5, yieldPercent: -200) == nil)
        precondition(BondMath.modifiedDuration(macaulayYears: 5, yieldPercent: .nan) == nil)
        let line = (1...10).map { index in
            PricePoint(date: String(format: "2026-03-%02d", index), close: Double(index), yield: nil)
        }
        let trend = BondMath.trend(points: line.reversed(), value: { $0.close })
        precondition(trend?.startDate == "2026-03-01" && trend?.endDate == "2026-03-10")
        precondition(trend?.slopePerDay == 1 && trend?.rSquared == 1 && trend?.sigma == 0)
    }
}
