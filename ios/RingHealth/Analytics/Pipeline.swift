import Foundation

struct PipelineResult {
    var days: [DaySummary]
    var maxHr: Double
}

/// Turns per-minute records into daily summaries. This mirrors web/src/pipeline.js, so the two
/// apps compute the same numbers from the same minutes.
enum Pipeline {
    static let hourMs = 3_600_000.0
    static let sleepWindowBeforeHours = 8
    static let sleepWindowAfterHours = 14
    static let baselineNights = 28
    static let consistencyPriorNights = 3
    static let recoveryMinHrvNights = 10
    static let fallbackRestingHr = 60.0
    static let fallbackPrevStrain = 8.0
    static let fallbackConsistency = 80.0

    static func computeDays(_ minutes: [MinuteRecord],
                            settings: AppSettings,
                            calendar: Calendar = .current) -> PipelineResult {
        let maxHr = settings.maxHr ?? Formula.estimateMaxHr(age: settings.age).rounded()
        let sorted = minutes.sorted { $0.t < $1.t }
        guard let first = sorted.first, let lastMinute = sorted.last else {
            return PipelineResult(days: [], maxHr: maxHr)
        }

        var days: [DaySummary] = []
        var dayStart = startOfDayMs(first.t, calendar)
        while dayStart <= lastMinute.t {
            let summary = summarizeDay(dayStart: dayStart, sorted: sorted, maxHr: maxHr,
                                       history: days, calendar: calendar)
            days.append(summary)
            dayStart = startOfNextDayMs(dayStart, calendar)
        }

        let loads = Formula.trainingLoad(days.map { $0.load })
        for i in days.indices {
            days[i].atl = loads[i].atl
            days[i].ctl = loads[i].ctl
            days[i].tsb = loads[i].tsb
        }
        return PipelineResult(days: days, maxHr: maxHr)
    }

    // MARK: Calendar helpers

    static func startOfDayMs(_ ms: Double, _ calendar: Calendar) -> Double {
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: ms / 1000))
        return day.timeIntervalSince1970 * 1000
    }

    static func startOfNextDayMs(_ ms: Double, _ calendar: Calendar) -> Double {
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: ms / 1000))
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        return calendar.startOfDay(for: next).timeIntervalSince1970 * 1000
    }

    static func dateKey(_ ms: Double, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: ms / 1000))
        return String(format: "%04ld-%02ld-%02ld", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Minutes after 18:00 local time, so bedtimes either side of midnight sort together.
    static func minutesAfter18(ms: Double, calendar: Calendar) -> Double {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let h = calendar.component(.hour, from: d)
        let m = calendar.component(.minute, from: d)
        return Double((h * 60 + m - 18 * 60 + 1440) % 1440)
    }

    /// Records with from <= t < to. `sorted` must be sorted by t.
    static func records(in sorted: [MinuteRecord], from: Double, to: Double) -> [MinuteRecord] {
        var lo = 0
        var hi = sorted.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sorted[mid].t < from {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        var end = lo
        while end < sorted.count && sorted[end].t < to {
            end += 1
        }
        return Array(sorted[lo..<end])
    }

    // MARK: Daily summary

    /// Approximate sleep consistency: 100 minus a third of the spread of bedtimes over the last four
    /// nights. This is our formula; whoop-formulas takes consistency as an input and does not define it.
    static func onsetConsistency(_ startMs: Double, history: [DaySummary], calendar: Calendar) -> Double {
        var onsets: [Double] = history.suffix(consistencyPriorNights).compactMap { $0.sleep?.startMs }
        onsets.append(startMs)
        if onsets.count < 3 { return fallbackConsistency }
        let offsets = onsets.map { minutesAfter18(ms: $0, calendar: calendar) }
        return Formula.clamp(100 - Formula.stdev(offsets) / 3, 0, 100)
    }

    static func summarizeDay(dayStart: Double, sorted: [MinuteRecord], maxHr: Double,
                             history: [DaySummary], calendar: Calendar) -> DaySummary {
        let dayRecords = records(in: sorted, from: dayStart, to: startOfNextDayMs(dayStart, calendar))
        let nightRecords = records(in: sorted,
                                   from: dayStart - Double(sleepWindowBeforeHours) * hourMs,
                                   to: dayStart + Double(sleepWindowAfterHours) * hourMs)
        let previous = history.last

        // Strain, against the mean resting HR of the previous 28 nights
        let restingBaseline = Formula.mean(history.suffix(baselineNights).compactMap { $0.restingHr })
            ?? fallbackRestingHr
        let heartRates: [Double] = dayRecords.compactMap { $0.hr }
        let load: Double? = heartRates.isEmpty
            ? nil
            : Formula.cardioLoad(minuteHrs: heartRates, restingHr: restingBaseline, maxHr: maxHr)
        let strain: Double? = load.map { Formula.strainFromLoad($0) }

        // Heart-rate zones, in minutes
        let thresholds = Formula.zoneThresholds(restingHr: restingBaseline, maxHr: maxHr)
        var zoneMinutes = [0, 0, 0, 0, 0]
        for hr in heartRates {
            let zone = Formula.zoneOf(hr: hr, thresholds: thresholds)
            if zone > 0 {
                zoneMinutes[zone - 1] += 1
            }
        }

        var summary = DaySummary(date: dateKey(dayStart, calendar),
                                 dayStartMs: dayStart,
                                 hasData: !dayRecords.isEmpty,
                                 restingHr: nil,
                                 load: load,
                                 strain: strain,
                                 zoneMinutes: zoneMinutes,
                                 sleep: nil,
                                 hrv: nil,
                                 recovery: nil,
                                 recoveryStatus: "no sleep detected")

        guard let found = detectMainSleep(nightRecords, calendar: calendar) else {
            return summary
        }
        summary.restingHr = found.restingHr

        // Sleep need, debt, consistency and performance
        let debt = Formula.sleepDebt(lastNeedMin: previous?.sleep?.needMin,
                                     lastAsleepMin: previous?.sleep?.asleepMin,
                                     lastPerformance: previous?.sleep?.performance)
        let previousStrain = previous?.strain ?? fallbackPrevStrain
        let onset = Date(timeIntervalSince1970: found.startMs / 1000)
        let need = Formula.sleepNeed(dayStrain: previousStrain, debtMin: debt, onset: onset)
        let consistency = onsetConsistency(found.startMs, history: history, calendar: calendar)
        let performance = Formula.sleepPerformance(asleepMin: found.asleepMin,
                                                   needMin: need,
                                                   consistency: consistency,
                                                   efficiency: found.efficiency)
        summary.sleep = SleepSummary(startMs: found.startMs,
                                     endMs: found.endMs,
                                     inBedMin: found.inBedMin,
                                     asleepMin: found.asleepMin,
                                     efficiency: found.efficiency,
                                     needMin: need,
                                     debtMin: debt,
                                     consistency: consistency,
                                     performance: performance)

        // HRV and recovery
        summary.hrv = found.hrvRmssd
        guard let hrv = found.hrvRmssd else {
            summary.recoveryStatus = "no HRV in sleep"
            return summary
        }
        let pastHrv = history.compactMap { $0.hrv }
        if pastHrv.count < recoveryMinHrvNights {
            summary.recoveryStatus = "calibrating (\(pastHrv.count) of \(recoveryMinHrvNights) nights)"
            return summary
        }
        let lnPast = pastHrv.map { log($0) }
        let last7 = Array(lnPast.suffix(7))
        let last30 = Array(lnPast.suffix(30))
        summary.recovery = Formula.recoveryScore(hrv: hrv,
                                                 lnMed7: Formula.median(last7) ?? 0,
                                                 lnMed30: Formula.median(last30) ?? 0,
                                                 lnSd30: Formula.sampleSd(last30),
                                                 sleepPerf: performance,
                                                 consistency: consistency)
        summary.recoveryStatus = "ok"
        return summary
    }
}
