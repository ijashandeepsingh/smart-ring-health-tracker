import Foundation

/// Metric formulas. Constants and shapes are from majcheradam/whoop-formulas (MIT), taken from its
/// constants.json and formulas.py. They were fitted to one wearer, so every output is an estimate,
/// not WHOOP's score. See docs/METHODS.md in the repository.
enum Formula {
    // MARK: Recovery
    static let recoveryIntercept = 0.630701
    static let recoveryHrvVs7 = 2.959245
    static let recoveryHrvVs7Sq = 5.13287
    static let recoveryHrvVs30Sq = 3.871758
    static let recoveryHrvVs30OverVar = 0.512569
    static let recoveryMedian7BelowMedian30 = -1.217057
    static let recoveryLogVariability = -0.62106
    static let recoverySleepPerf = 0.196624
    static let recoverySleepPerfBelow65 = 0.197666
    static let recoveryConsistency = -0.119744

    // MARK: Sleep performance
    static let perfAmplitude = 70.963977
    static let perfSteepness = 8.351301
    static let perfMidpoint = 0.448588
    static let perfPerConsistency = 0.191134
    static let perfPerEfficiency = 0.373415
    static let perfOffset = -33.75389

    // MARK: Sleep need and debt
    static let needBaselineMin = 469.768279
    static let needDriftPerDay = -0.008665
    static let needStrainFactor = 9.570884
    static let needStrainPower = -0.281572
    static let needStrainExponent = 0.156237
    static let debtCapMin = 127.8

    // MARK: Strain
    static let strainLogFactor = 8.531223
    static let strainLoadFactor = 0.010644
    static let strainFloor = 3.756623
    static let strainSteepness = 5.991151
    static let strainThreshold = 0.31265
    static let strainSoftness = 0.015
    static let strainXMin = -0.29
    static let strainXMax = 1.1

    /// Zone floors as fractions of heart-rate reserve, zones 1 to 5.
    static let zoneFractions: [Double] = [0.4, 0.6, 0.7, 0.8, 0.9]

    // MARK: Helpers

    static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double {
        return min(hi, max(lo, x))
    }

    static func logistic(_ x: Double) -> Double {
        return 1.0 / (1.0 + exp(-x))
    }

    static func mean(_ xs: [Double]) -> Double? {
        let v = xs.filter { $0.isFinite }
        if v.isEmpty { return nil }
        return v.reduce(0, +) / Double(v.count)
    }

    static func median(_ xs: [Double]) -> Double? {
        let v = xs.filter { $0.isFinite }.sorted()
        if v.isEmpty { return nil }
        let m = v.count / 2
        if v.count % 2 == 1 { return v[m] }
        return (v[m - 1] + v[m]) / 2
    }

    /// Population standard deviation.
    static func stdev(_ xs: [Double]) -> Double {
        let v = xs.filter { $0.isFinite }
        if v.count < 2 { return 0 }
        let mu = v.reduce(0, +) / Double(v.count)
        let ss = v.reduce(0) { $0 + ($1 - mu) * ($1 - mu) }
        return (ss / Double(v.count)).squareRoot()
    }

    /// Sample standard deviation (n - 1), as Python's statistics.stdev.
    static func sampleSd(_ xs: [Double]) -> Double {
        let v = xs.filter { $0.isFinite }
        if v.count < 2 { return 0 }
        let mu = v.reduce(0, +) / Double(v.count)
        let ss = v.reduce(0) { $0 + ($1 - mu) * ($1 - mu) }
        return (ss / Double(v.count - 1)).squareRoot()
    }

    // MARK: Max heart rate and zones

    /// 208 - 0.7 x age (Tanaka et al., 2001).
    static func estimateMaxHr(age: Int) -> Double {
        return 208 - 0.7 * Double(age)
    }

    static func zoneThresholds(restingHr: Double, maxHr: Double) -> [Double] {
        return zoneFractions.map { restingHr + $0 * (maxHr - restingHr) }
    }

    /// 0 = below zone 1, 1 to 5 = zone number.
    static func zoneOf(hr: Double, thresholds: [Double]) -> Int {
        var zone = 0
        for (i, edge) in thresholds.enumerated() where hr >= edge {
            zone = i + 1
        }
        return zone
    }

    // MARK: Strain

    /// Heart-rate-reserve intensity: 0 at resting HR, 1 at max HR.
    static func reserve(hr: Double, restingHr: Double, maxHr: Double) -> Double {
        let span = maxHr - restingHr
        return span > 0 ? (hr - restingHr) / span : 0
    }

    /// Cardiovascular load of one-minute heart-rate values: sum of exp(5.99 (x - 0.5)) times a
    /// soft gate at 0.31265. x is intensity clipped to [-0.29, 1.1].
    static func cardioLoad(minuteHrs: [Double], restingHr: Double, maxHr: Double) -> Double {
        var load = 0.0
        for hr in minuteHrs where hr.isFinite {
            let x = clamp(reserve(hr: hr, restingHr: restingHr, maxHr: maxHr), strainXMin, strainXMax)
            let gate = logistic(clamp((x - strainThreshold) / strainSoftness, -50, 50))
            load += exp(strainSteepness * (x - 0.5)) * gate
        }
        return load
    }

    /// strain = floor + log_factor x ln(1 + load_factor x load), clamped to 0 to 21.
    /// The published fit gives 3.76 at zero load, so a day with no load still scores 3.76.
    static func strainFromLoad(_ load: Double) -> Double {
        return clamp(strainFloor + strainLogFactor * log(1 + strainLoadFactor * load), 0, 21)
    }

    // MARK: Sleep

    /// Whole days from the baseline date (5 May 2025) to the local date of `date`.
    static func daysSinceBaseline(_ date: Date, calendar: Calendar = .current) -> Int {
        var components = DateComponents()
        components.year = 2025
        components.month = 5
        components.day = 5
        let baseline = calendar.date(from: components) ?? date
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: baseline),
                                           to: calendar.startOfDay(for: date)).day
        return days ?? 0
    }

    /// Sleep need in minutes for the night starting at `onset`. dayStrain is the strain of the
    /// cycle that just ended.
    static func sleepNeed(dayStrain: Double, debtMin: Double, napMin: Double = 0, onset: Date) -> Double {
        let s = max(dayStrain, 0.1)
        let baseline = needBaselineMin + needDriftPerDay * Double(daysSinceBaseline(onset))
        let fromStrain = needStrainFactor * pow(s, needStrainPower) * exp(needStrainExponent * s)
        return baseline + fromStrain + debtMin - napMin
    }

    /// Sleep debt in minutes, 0 to 127.8. Share of (need - asleep) is 9/14 after a night above 74 %
    /// performance, otherwise 1/2. Rounded down to a whole minute.
    static func sleepDebt(lastNeedMin: Double?, lastAsleepMin: Double?, lastPerformance: Double?) -> Double {
        guard let need = lastNeedMin, let asleep = lastAsleepMin else { return 0 }
        var share = 0.5
        if let performance = lastPerformance, performance > 74 {
            share = 9.0 / 14.0
        }
        return clamp((share * (need - asleep)).rounded(.down), 0, debtCapMin)
    }

    /// Sleep performance, 0 to 100. A consistency of 0 or missing counts as 80.
    static func sleepPerformance(asleepMin: Double, needMin: Double, consistency: Double, efficiency: Double) -> Double {
        let share = min(asleepMin / needMin, 1)
        let c = (consistency.isFinite && consistency != 0) ? consistency : 80
        var v = perfAmplitude * logistic(perfSteepness * (share - perfMidpoint))
        v += perfPerConsistency * c
        v += perfPerEfficiency * efficiency
        v += perfOffset
        return clamp(v, 0, 100)
    }

    // MARK: Recovery

    /// hrv: tonight's RMSSD in ms. lnMed7 and lnMed30: medians of ln(HRV) over the previous 7 and 30
    /// nights. lnSd30: sample standard deviation of ln(HRV) over the previous 30 nights.
    static func recoveryScore(hrv: Double, lnMed7: Double, lnMed30: Double, lnSd30: Double,
                              sleepPerf: Double, consistency: Double) -> Double {
        let lnHrv = log(hrv)
        let vs7 = lnHrv - lnMed7
        let vs30 = lnHrv - lnMed30
        let v = max(lnSd30, 0.001)
        let sleep = (sleepPerf - 75) / 10
        let c = (consistency.isFinite && consistency != 0) ? consistency : 80
        var z = recoveryIntercept
        z += recoveryHrvVs7 * vs7
        z += recoveryHrvVs7Sq * vs7 * vs7
        z += recoveryHrvVs30Sq * vs30 * vs30
        z += recoveryHrvVs30OverVar * (vs30 / v)
        z += recoveryMedian7BelowMedian30 * max(vs30 - vs7, 0)
        z += recoveryLogVariability * log(v / 0.15)
        z += recoverySleepPerf * sleep
        z += recoverySleepPerfBelow65 * min(sleep + 1, 0)
        z += recoveryConsistency * ((c - 60) / 20)
        return clamp(100 * logistic(z), 0, 100)
    }

    // MARK: Training load

    struct LoadPoint: Equatable {
        var atl: Double
        var ctl: Double
        var tsb: Double
    }

    /// Exponentially weighted acute (7-day) and chronic (42-day) load. tsb = ctl - atl.
    static func trainingLoad(_ dailyLoads: [Double?]) -> [LoadPoint] {
        var atl = 0.0
        var ctl = 0.0
        var out: [LoadPoint] = []
        for load in dailyLoads {
            let x = load ?? 0
            atl += (x - atl) * (2.0 / 8.0)
            ctl += (x - ctl) * (2.0 / 43.0)
            out.append(LoadPoint(atl: atl, ctl: ctl, tsb: ctl - atl))
        }
        return out
    }
}
