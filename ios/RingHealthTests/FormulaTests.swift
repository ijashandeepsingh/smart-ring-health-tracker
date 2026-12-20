import XCTest
@testable import RingHealth

// Same worked examples as tests/formulas.test.mjs. The upstream README rounds its constants, so the
// recovery and sleep examples are checked to within one unit.
final class FormulaTests: XCTestCase {
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return Calendar.current.date(from: components)!
    }

    func testMaxHrAndZoneFloors() {
        XCTAssertEqual(Formula.estimateMaxHr(age: 35), 183.5, accuracy: 1e-9)
        let floors = Formula.zoneThresholds(restingHr: 60, maxHr: 190).map { $0.rounded() }
        XCTAssertEqual(floors, [112, 138, 151, 164, 177])
    }

    func testZoneOf() {
        let thresholds = Formula.zoneThresholds(restingHr: 60, maxHr: 190)
        XCTAssertEqual(Formula.zoneOf(hr: 100, thresholds: thresholds), 0)
        XCTAssertEqual(Formula.zoneOf(hr: 112, thresholds: thresholds), 1)
        XCTAssertEqual(Formula.zoneOf(hr: 160, thresholds: thresholds), 3)
        XCTAssertEqual(Formula.zoneOf(hr: 185, thresholds: thresholds), 5)
    }

    func testStrainWorkedExample() {
        let load = Formula.cardioLoad(minuteHrs: Array(repeating: 150, count: 45), restingHr: 60, maxHr: 190)
        XCTAssertEqual(String(format: "%.1f", Formula.strainFromLoad(load)), "11.6")
    }

    func testRestingMinutesAddAlmostNoLoad() {
        let rest = Formula.cardioLoad(minuteHrs: [60, 60, 60], restingHr: 60, maxHr: 190)
        XCTAssertLessThan(rest, 1e-3)
        let hard = Formula.cardioLoad(minuteHrs: [170], restingHr: 60, maxHr: 190)
        let easy = Formula.cardioLoad(minuteHrs: [130], restingHr: 60, maxHr: 190)
        XCTAssertGreaterThan(hard, easy)
    }

    func testZeroLoadGivesFloorAndStrainIsCapped() {
        XCTAssertEqual(Formula.strainFromLoad(0), 3.756623, accuracy: 1e-6)
        XCTAssertEqual(Formula.strainFromLoad(1e9), 21)
    }

    func testRecoveryWorkedExamples() {
        let cases: [(hrv: Double, want: Double)] = [(55, 80), (50, 67), (45, 54)]
        for c in cases {
            let got = Formula.recoveryScore(hrv: c.hrv,
                                            lnMed7: log(50.0),
                                            lnMed30: log(50.0),
                                            lnSd30: 0.15,
                                            sleepPerf: 80,
                                            consistency: 60)
            XCTAssertLessThan(abs(got - c.want), 1, "HRV \(c.hrv): got \(got), want about \(c.want)")
        }
    }

    func testSleepPerformanceWorkedExample() {
        let performance = Formula.sleepPerformance(asleepMin: 420, needMin: 480, consistency: 60, efficiency: 90)
        XCTAssertLessThan(abs(performance - 80), 1, "got \(performance)")
    }

    func testSleepNeedWorkedExample() {
        let need = Formula.sleepNeed(dayStrain: 14, debtMin: 40, onset: date(2026, 12, 20, 23))
        XCTAssertLessThan(abs(need - 545), 1, "got \(need)")
    }

    func testSleepNeedDriftsLower() {
        let earlier = Formula.sleepNeed(dayStrain: 10, debtMin: 0, onset: date(2025, 5, 5, 23))
        let later = Formula.sleepNeed(dayStrain: 10, debtMin: 0, onset: date(2026, 5, 5, 23))
        XCTAssertGreaterThan(earlier, later)
    }

    func testSleepDebtWorkedExample() {
        let debt = Formula.sleepDebt(lastNeedMin: 480, lastAsleepMin: 400, lastPerformance: 70)
        XCTAssertEqual(debt, 40)
    }

    func testSleepDebtShareAndCap() {
        let good = Formula.sleepDebt(lastNeedMin: 480, lastAsleepMin: 400, lastPerformance: 90)
        XCTAssertEqual(good, (9.0 / 14.0 * 80).rounded(.down))
        let capped = Formula.sleepDebt(lastNeedMin: 900, lastAsleepMin: 0, lastPerformance: 10)
        XCTAssertEqual(capped, 127.8, accuracy: 1e-9)
    }

    func testMedianStdevAndSampleSdIgnoreNonFinite() {
        XCTAssertEqual(Formula.median([3, .nan, 1, 2]), 2)
        XCTAssertNil(Formula.median([]))
        let values: [Double] = [2, 4, 4, 4, 5, 5, 7, 9]
        XCTAssertEqual(Formula.stdev(values), 2, accuracy: 1e-9)
        XCTAssertEqual(Formula.sampleSd(values), (32.0 / 7.0).squareRoot(), accuracy: 1e-9)
    }

    func testTrainingLoadAcuteRisesFasterThanChronic() {
        let points = Formula.trainingLoad([0, 0, 100, 100, 100])
        guard let last = points.last else {
            return XCTFail("no points")
        }
        XCTAssertGreaterThan(last.atl, last.ctl)
        XCTAssertEqual(last.tsb, last.ctl - last.atl, accuracy: 1e-12)
    }
}
