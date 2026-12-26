import Foundation

enum BondMath {
    /// Линейная оценка изменения цены: ΔP/P ≈ −Dмод × Δy.
    /// `yieldChange` задаётся в долях единицы: +100 б.п. = 0.01.
    static func durationPriceChange(modifiedDuration: Double, yieldChange: Double) -> Double {
        -modifiedDuration * yieldChange
    }

    static func shockedPrice(price: Double, modifiedDuration: Double, yieldChange: Double) -> Double {
        price * (1 + durationPriceChange(modifiedDuration: modifiedDuration, yieldChange: yieldChange))
    }

    static func modifiedDuration(macaulayYears: Double, yieldPercent: Double, paymentsPerYear: Double = 2) -> Double? {
        guard paymentsPerYear.isFinite, paymentsPerYear > 0, macaulayYears.isFinite, macaulayYears >= 0 else { return nil }
        let divisor = 1 + (yieldPercent / 100) / paymentsPerYear
        guard divisor.isFinite, divisor > 0 else { return nil }
        let result = macaulayYears / divisor
        return result.isFinite ? result : nil
    }

    static func points(_ points: [PricePoint], endingOn tradeDate: String, months: Int, value: (PricePoint) -> Double?) -> [PricePoint] {
        guard months > 0, let end = DateStamp.parse(tradeDate) else { return [] }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = DateStamp.day.timeZone
        guard let start = calendar.date(byAdding: .month, value: -months, to: end) else { return [] }
        // A second feed/page may only provide one field for an existing session.
        var byDate: [String: PricePoint] = [:]
        for point in points {
            guard let date = DateStamp.parse(point.date), date >= start, date <= end else { continue }
            let day = DateStamp.day.string(from: date)
            var session = byDate[day] ?? PricePoint(date: day, close: nil, yield: nil)
            if let close = point.close, close.isFinite { session.close = close }
            if let yield = point.yield, yield.isFinite { session.yield = yield }
            byDate[day] = session
        }
        return byDate.values.filter { value($0)?.isFinite == true }.sorted { $0.date < $1.date }
    }

    static func trend(points: [PricePoint], value: (PricePoint) -> Double?) -> TrendFit? {
        let usable = points.compactMap { point -> (Double, Double, String)? in
            guard let y = value(point), y.isFinite, let date = DateStamp.parse(point.date) else { return nil }
            return (date.timeIntervalSince1970 / 86_400, y, point.date)
        }
        guard usable.count >= 8, let start = usable.min(by: { $0.0 < $1.0 }),
              let end = usable.max(by: { $0.0 < $1.0 }) else { return nil }
        let n = Double(usable.count)
        // Center first: chart dates span months but are measured from 1970.
        let meanX = usable.reduce(0) { $0 + $1.0 } / n
        let meanY = usable.reduce(0) { $0 + $1.1 } / n
        let covariance = usable.reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) }
        let variance = usable.reduce(0) { $0 + ($1.0 - meanX) * ($1.0 - meanX) }
        guard variance > 0 else { return nil }
        let slope = covariance / variance
        let intercept = meanY - slope * meanX
        var ssTot = 0.0
        var ssRes = 0.0
        for item in usable {
            let fitted = meanY + slope * (item.0 - meanX)
            ssRes += (item.1 - fitted) * (item.1 - fitted)
            ssTot += (item.1 - meanY) * (item.1 - meanY)
        }
        guard ssTot.isFinite, ssRes.isFinite, intercept.isFinite else { return nil }
        let rSquared = ssTot > 0 ? max(0, 1 - ssRes / ssTot) : 0
        let sigma = sqrt(ssRes / (n - 2))
        return TrendFit(
            slopePerDay: slope,
            intercept: intercept,
            rSquared: rSquared,
            sigma: sigma,
            sampleCount: usable.count,
            startDate: start.2,
            endDate: end.2
        )
    }

    static func fittedValue(trend: TrendFit, date: String) -> Double? {
        guard let day = DateStamp.parse(date) else { return nil }
        return trend.intercept + trend.slopePerDay * (day.timeIntervalSince1970 / 86_400)
    }

    static func chartWindows(history: [PricePoint], tradeDate: String) -> [ChartWindow] {
        [3, 6, 12].map { months in
            let window = points(history, endingOn: tradeDate, months: months) { $0.close ?? $0.yield }
            return ChartWindow(
                months: months,
                points: window,
                priceTrend: trend(points: window, value: { $0.close }),
                yieldTrend: trend(points: window, value: { $0.yield })
            )
        }
    }
}
