import XCTest
@testable import RingHealth

// Same cases as tests/pipeline.test.mjs. The simulator uses a different random generator from the
// web version, so the numbers differ, but the same checks must pass.
final class PipelineTests: XCTestCase {
    private static let end: Date = {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 20
        components.hour = 12
        return Calendar.current.date(from: components)!
    }()

    private static let minutes = Simulator.generateMinutes(days: 21, seed: 7, end: PipelineTests.end)

    private func summaries(_ settings: AppSettings = AppSettings()) -> [DaySummary] {
        return Pipeline.computeDays(PipelineTests.minutes, settings: settings).days
    }

    func testSimulatorIsDeterministicForASeed() {
        let again = Simulator.generateMinutes(days: 21, seed: 7, end: PipelineTests.end)
        XCTAssertEqual(again.count, PipelineTests.minutes.count)
        XCTAssertEqual(Array(again.prefix(50)), Array(PipelineTests.minutes.prefix(50)))
    }

    func testOneSummaryPerLocalDay() {
        let days = summaries()
        XCTAssertEqual(days.count, 21)
        XCTAssertEqual(days.last?.date, "2026-12-20")
    }

    func testSleepIsFoundOnNearlyEveryNight() {
        // The first day is partial: the simulated data starts at its midnight, so its night is cut short.
        let nights = summaries().dropFirst().filter { $0.sleep != nil }
        XCTAssertGreaterThanOrEqual(nights.count, 18, "only \(nights.count) nights detected")
        for day in nights {
            guard let sleep = day.sleep else { continue }
            XCTAssertTrue((240...560).contains(sleep.asleepMin), "\(day.date): \(sleep.asleepMin) min")
            XCTAssertTrue(sleep.efficiency > 0 && sleep.efficiency <= 100, "\(day.date): efficiency")
            XCTAssertTrue((0...100).contains(sleep.performance), "\(day.date): performance")
        }
    }

    func testStrainStaysOnScaleAndShowsLoad() {
        let days = summaries()
        for day in days {
            guard let strain = day.strain else { continue }
            XCTAssertTrue((0...21).contains(strain), "\(day.date): strain \(strain)")
        }
        XCTAssertTrue(days.contains { ($0.strain ?? 0) > 3.76 }, "at least one day should show load")
    }

    func testRecoveryCalibratesThenScores() {
        let days = summaries()
        for day in days[1..<6] where day.sleep != nil {
            XCTAssertNil(day.recovery, "\(day.date) should still be calibrating")
        }
        let scored = days.filter { $0.recovery != nil }
        XCTAssertGreaterThanOrEqual(scored.count, 5, "only \(scored.count) scored days")
        for day in scored {
            guard let recovery = day.recovery else { continue }
            XCTAssertTrue((0...100).contains(recovery), "\(day.date): recovery \(recovery)")
        }
    }

    func testSameMinutesAndSettingsGiveSameSummaries() {
        XCTAssertEqual(summaries(), summaries())
    }

    func testMaxHrOverrideChangesStrain() {
        var lowered = AppSettings()
        lowered.maxHr = 160
        let normal = summaries().map { $0.strain }
        let lower = summaries(lowered).map { $0.strain }
        XCTAssertNotEqual(normal, lower)
    }

    func testEmptyInputGivesNoDays() {
        XCTAssertTrue(Pipeline.computeDays([], settings: AppSettings()).days.isEmpty)
    }
}
