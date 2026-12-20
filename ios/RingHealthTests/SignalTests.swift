import XCTest
@testable import RingHealth

// Same cases as tests/signal.test.mjs.
final class SignalTests: XCTestCase {

    // MARK: Heart Rate Measurement parsing

    func testUint8HeartRateWithOneRrInterval() {
        let sample = HeartRateParser.parse(Data([0x10, 60, 0x00, 0x04]))
        XCTAssertEqual(sample?.bpm, 60)
        XCTAssertEqual(sample?.rrMs, [1000])
    }

    func testUint16HeartRateWithoutRr() {
        let sample = HeartRateParser.parse(Data([0x01, 180, 0x00]))
        XCTAssertEqual(sample?.bpm, 180)
        XCTAssertEqual(sample?.rrMs, [])
    }

    func testEnergyFieldIsSkippedBeforeRr() {
        // flags 0x18 = energy + RR; energy uint16 0x0102 skipped; RR 512 units = 500 ms
        let sample = HeartRateParser.parse(Data([0x18, 75, 0x02, 0x01, 0x00, 0x02]))
        XCTAssertEqual(sample?.bpm, 75)
        XCTAssertEqual(sample?.rrMs, [500])
    }

    // MARK: Aggregator

    func testRmssdSumsAreExact() {
        let agg = MinuteAggregator()
        XCTAssertTrue(agg.addRr(t: 1000, rrMs: 800))
        XCTAssertTrue(agg.addRr(t: 2000, rrMs: 820))
        XCTAssertTrue(agg.addRr(t: 3000, rrMs: 790))
        let record = agg.records()[0]
        XCTAssertEqual(record.rrSq, 1300, accuracy: 1e-9)
        XCTAssertEqual(record.rrN, 2)
        XCTAssertNil(agg.rollingRmssd(), "rolling RMSSD needs at least 11 beats")
    }

    func testRollingRmssdOfAlternatingRhythmIs20() {
        let agg = MinuteAggregator()
        for i in 0..<12 {
            agg.addRr(t: Double(1000 + i * 1000), rrMs: i % 2 == 1 ? 820 : 800)
        }
        XCTAssertEqual(agg.rollingRmssd() ?? -1, 20, accuracy: 1e-9)
    }

    func testOutOfRangeAndSuddenJumpBeatsAreRejected() {
        let agg = MinuteAggregator()
        _ = agg.addRr(t: 1000, rrMs: 800)
        XCTAssertFalse(agg.addRr(t: 2000, rrMs: 250), "below 300 ms")
        XCTAssertFalse(agg.addRr(t: 3000, rrMs: 2500), "above 2000 ms")
        XCTAssertFalse(agg.addRr(t: 4000, rrMs: 1200), "50 % jump from 800 ms")
        XCTAssertEqual(agg.rrRejected, 3)
    }

    func testSustainedRhythmChangeIsAcceptedAfterThreeRejections() {
        let agg = MinuteAggregator()
        _ = agg.addRr(t: 1000, rrMs: 800)
        XCTAssertFalse(agg.addRr(t: 2000, rrMs: 1300))
        XCTAssertFalse(agg.addRr(t: 3000, rrMs: 1310))
        XCTAssertTrue(agg.addRr(t: 4000, rrMs: 1305), "third beat at the new rate restarts the chain")
    }

    func testHeartRateIsAveragedPerMinute() {
        let agg = MinuteAggregator()
        agg.addHeartRate(t: 5 * minuteMs + 1000, bpm: 60)
        agg.addHeartRate(t: 5 * minuteMs + 30000, bpm: 70)
        agg.addHeartRate(t: 6 * minuteMs + 1, bpm: 90)
        let records = agg.records()
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records[0].t, 5 * minuteMs)
        XCTAssertEqual(records[0].hr ?? 0, 65, accuracy: 1e-9)
        XCTAssertEqual(records[1].hr ?? 0, 90, accuracy: 1e-9)
    }

    // MARK: Sleep detection

    /// Milliseconds since 1970 for `minutes` after local midnight on 19 or 20 December 2026.
    private func localMs(day: Int, minutesFromMidnight: Int) -> Double {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        let midnight = Calendar.current.date(from: components)!
        let time = Calendar.current.date(byAdding: .minute, value: minutesFromMidnight, to: midnight)!
        return time.timeIntervalSince1970 * 1000
    }

    /// Local time of day `hour` on the given December day (hour may be 24 or more to mean the next day).
    private func at(_ day: Int, _ hour: Int) -> Double {
        return localMs(day: day, minutesFromMidnight: hour * 60)
    }

    private func minuteRange(from: Double, to: Double, hr: Double, motion: Double,
                             rmssd: Double?) -> [MinuteRecord] {
        var out: [MinuteRecord] = []
        var t = from
        while t < to {
            out.append(MinuteRecord(t: t,
                                    hr: hr,
                                    hrN: 60,
                                    rrSq: rmssd.map { 60 * $0 * $0 } ?? 0,
                                    rrN: rmssd == nil ? 0 : 60,
                                    motion: motion))
            t += minuteMs
        }
        return out
    }

    func testFindsA2300To0700NightWithRestingHrAndRmssd() throws {
        let records = minuteRange(from: at(19, 16), to: at(19, 23), hr: 75, motion: 1, rmssd: nil)
            + minuteRange(from: at(19, 23), to: at(20, 7), hr: 55, motion: 0, rmssd: 50)
            + minuteRange(from: at(20, 7), to: at(20, 14), hr: 75, motion: 2, rmssd: nil)

        let sleep = try XCTUnwrap(detectMainSleep(records))
        XCTAssertEqual(Calendar.current.component(.hour, from: Date(timeIntervalSince1970: sleep.startMs / 1000)), 23)
        XCTAssertEqual(Calendar.current.component(.hour, from: Date(timeIntervalSince1970: sleep.endMs / 1000)), 7)
        XCTAssertEqual(sleep.asleepMin, 480)
        XCTAssertEqual(sleep.efficiency, 100, accuracy: 1e-9)
        XCTAssertEqual(sleep.restingHr ?? 0, 55, accuracy: 1e-9)
        XCTAssertEqual(sleep.hrvRmssd ?? 0, 50, accuracy: 1e-6)
    }

    func testReturnsNilWithTooLittleData() {
        let records = minuteRange(from: at(19, 1), to: at(19, 1) + 30 * minuteMs,
                                  hr: 55, motion: 0, rmssd: nil)
        XCTAssertNil(detectMainSleep(records))
    }
}
