import XCTest
@testable import TradingAgent

final class BondMathTests: XCTestCase {
    func testDurationShockOfFivePercent() {
        let change = BondMath.durationPriceChange(modifiedDuration: 5, yieldChange: 0.01)
        XCTAssertEqual(change, -0.05, accuracy: 1e-12)
        let price = BondMath.shockedPrice(price: 100, modifiedDuration: 5, yieldChange: 0.01)
        XCTAssertEqual(price, 95, accuracy: 1e-12)
    }

    func testTrendOnStraightLine() {
        let points = (0..<12).map { index -> PricePoint in
            let day = String(format: "2026-01-%02d", index + 1)
            return PricePoint(date: day, close: 10 + Double(index), yield: 5)
        }
        let fit = BondMath.trend(points: points, value: { $0.close })
        XCTAssertNotNil(fit)
        XCTAssertEqual(fit?.rSquared ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(fit?.slopePerDay ?? 0, 1, accuracy: 1e-6)
        XCTAssertEqual(fit?.sampleCount, 12)
    }

    func testFuturePointsAreDropped() {
        let points = [
            PricePoint(date: "2026-12-01", close: 70, yield: 14),
            PricePoint(date: "2026-12-20", close: 71, yield: 14.1),
            PricePoint(date: "2026-12-22", close: 99, yield: 20)
        ]
        let window = BondMath.points(points, endingOn: "2026-12-21", months: 3) { $0.close }
        XCTAssertEqual(window.map(\.date), ["2026-12-01", "2026-12-20"])
    }

    func testDemoParametersChangeSeriesNote() {
        let first = DemoCatalog.bond(secid: "SU26238RMFS4", tradeDate: "2026-12-21", debateRounds: 1, riskRounds: 1).0
        let second = DemoCatalog.bond(secid: "SU26238RMFS4", tradeDate: "2026-12-21", debateRounds: 3, riskRounds: 2).0
        XCTAssertTrue(first.dataDelayNote?.contains("Раунды дебатов: 1") == true)
        XCTAssertTrue(second.dataDelayNote?.contains("Раунды дебатов: 3") == true)
        XCTAssertEqual(first.modifiedDuration, 5)
        XCTAssertTrue(first.educational)
    }
}
