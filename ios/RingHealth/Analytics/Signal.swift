import Foundation

let minuteMs: Double = 60_000

/// Beat-interval cleaning limits. A simplified version of the rules in Lipponen & Tarvainen (2019).
enum RRLimits {
    static let minMs = 300.0
    static let maxMs = 2000.0
    static let maxJump = 0.2            // reject a beat more than 20 % from the previous accepted beat
    static let acceptShiftAfter = 3     // after 3 rejections in a row, accept the new rhythm
    static let maxGapMs = 5000.0        // beats further apart than this do not form a pair
    static let recentKeep = 121
}

/// Converts a Heart Rate Measurement RR value (1/1024 s units) to milliseconds.
func rrFromGattUnits(_ raw: Int) -> Double {
    return Double(raw) * 1000.0 / 1024.0
}

/// Turns live samples into one record per local minute. rrSq and rrN let the RMSSD of any window
/// be computed exactly from the sums.
final class MinuteAggregator {
    private struct Bucket {
        var t: Double
        var hrSum = 0.0
        var hrN = 0
        var rrSq = 0.0
        var rrN = 0
        var motion = 0.0
        var motionSeen = false
    }

    private var buckets: [Double: Bucket] = [:]
    private var lastRr: Double? = nil
    private var lastRrT: Double = 0
    private var rejectsInRow = 0
    private var recent: [Double] = []

    private(set) var hrCount = 0
    private(set) var rrAccepted = 0
    private(set) var rrRejected = 0

    private func key(_ t: Double) -> Double {
        return (t / minuteMs).rounded(.down) * minuteMs
    }

    private func update(_ t: Double, _ body: (inout Bucket) -> Void) {
        let k = key(t)
        var bucket = buckets[k] ?? Bucket(t: k)
        body(&bucket)
        buckets[k] = bucket
    }

    @discardableResult
    func addHeartRate(t: Double, bpm: Double) -> Bool {
        guard bpm >= 25 && bpm <= 230 else { return false }
        update(t) { b in
            b.hrSum += bpm
            b.hrN += 1
        }
        hrCount += 1
        return true
    }

    @discardableResult
    func addRr(t: Double, rrMs: Double) -> Bool {
        guard rrMs >= RRLimits.minMs && rrMs <= RRLimits.maxMs else {
            rrRejected += 1
            return false
        }
        if lastRr != nil && t - lastRrT > RRLimits.maxGapMs {
            lastRr = nil
        }
        if let last = lastRr, abs(rrMs - last) / last > RRLimits.maxJump {
            rrRejected += 1
            rejectsInRow += 1
            if rejectsInRow < RRLimits.acceptShiftAfter {
                return false
            }
            lastRr = nil // sustained change in rhythm: restart the chain at this beat
        }
        rejectsInRow = 0
        if let last = lastRr {
            let d = rrMs - last
            update(t) { b in
                b.rrSq += d * d
                b.rrN += 1
            }
        }
        lastRr = rrMs
        lastRrT = t
        rrAccepted += 1
        recent.append(rrMs)
        if recent.count > RRLimits.recentKeep {
            recent.removeFirst()
        }
        return true
    }

    func addMotion(t: Double, count: Double) {
        update(t) { b in
            b.motion += count
            b.motionSeen = true
        }
    }

    /// Every minute seen so far, oldest first.
    func records() -> [MinuteRecord] {
        let sorted = buckets.values.sorted { $0.t < $1.t }
        return sorted.map { b in
            MinuteRecord(t: b.t,
                         hr: b.hrN > 0 ? b.hrSum / Double(b.hrN) : nil,
                         hrN: b.hrN,
                         rrSq: b.rrSq,
                         rrN: b.rrN,
                         motion: b.motionSeen ? b.motion : nil)
        }
    }

    /// RMSSD over the most recent accepted beats, for the live view.
    func rollingRmssd() -> Double? {
        guard recent.count >= 11 else { return nil }
        var sq = 0.0
        for i in 1..<recent.count {
            let d = recent[i] - recent[i - 1]
            sq += d * d
        }
        return (sq / Double(recent.count - 1)).squareRoot()
    }
}

struct SleepFound: Equatable {
    var startMs: Double
    var endMs: Double
    var inBedMin: Double
    var asleepMin: Double
    var efficiency: Double
    var restingHr: Double?
    var hrvRmssd: Double?
    var rrCount: Int
}

/// Finds the main overnight sleep in a window of minute records. A heuristic with no sleep stages:
/// a minute is a candidate when its heart rate is at most 90 % of the window's median and no motion
/// was seen. Candidates up to `bridgeMin` minutes apart form a segment. The longest segment of at
/// least `minSleepMin` candidate minutes that ends between 03:00 and 13:59 is the night.
func detectMainSleep(_ records: [MinuteRecord],
                     minSleepMin: Int = 180,
                     bridgeMin: Int = 15,
                     wakeHours: ClosedRange<Int> = 3...13,
                     calendar: Calendar = .current) -> SleepFound? {
    let withHr = records.filter { $0.hr != nil }
    if withHr.count < minSleepMin / 2 { return nil }

    let sortedHr = withHr.compactMap { $0.hr }.sorted()
    let threshold = 0.9 * sortedHr[sortedHr.count / 2]

    var candidates: [MinuteRecord] = []
    for r in withHr {
        guard let hr = r.hr else { continue }
        let still = (r.motion == nil) || (r.motion == 0)
        if hr <= threshold && still {
            candidates.append(r)
        }
    }
    if candidates.isEmpty { return nil }

    var segments: [[MinuteRecord]] = []
    var current: [MinuteRecord] = [candidates[0]]
    if candidates.count > 1 {
        for i in 1..<candidates.count {
            let gapMin = (candidates[i].t - candidates[i - 1].t) / minuteMs
            if gapMin <= Double(bridgeMin + 1) {
                current.append(candidates[i])
            } else {
                segments.append(current)
                current = [candidates[i]]
            }
        }
    }
    segments.append(current)

    var best: [MinuteRecord] = []
    for segment in segments where segment.count >= minSleepMin {
        let endMs = segment[segment.count - 1].t + minuteMs
        let wakeHour = calendar.component(.hour, from: Date(timeIntervalSince1970: endMs / 1000))
        if !wakeHours.contains(wakeHour) { continue }
        if segment.count > best.count { best = segment }
    }
    if best.isEmpty { return nil }

    let start = best[0].t
    let end = best[best.count - 1].t + minuteMs
    let inBedMin = (end - start) / minuteMs
    let asleepMin = Double(best.count)

    var rrSq = 0.0
    var rrN = 0
    var segmentHrs: [Double] = []
    for r in records where r.t >= start && r.t < end {
        rrSq += r.rrSq
        rrN += r.rrN
        if let hr = r.hr { segmentHrs.append(hr) }
    }
    segmentHrs.sort()
    var restingHr: Double? = nil
    if !segmentHrs.isEmpty {
        let k = max(1, Int((Double(segmentHrs.count) * 0.1).rounded()))
        let lowest = segmentHrs.prefix(k)
        restingHr = lowest.reduce(0, +) / Double(k)
    }
    let hrvRmssd: Double? = rrN >= 100 ? (rrSq / Double(rrN)).squareRoot() : nil

    return SleepFound(startMs: start,
                      endMs: end,
                      inBedMin: inBedMin,
                      asleepMin: asleepMin,
                      efficiency: 100 * asleepMin / inBedMin,
                      restingHr: restingHr,
                      hrvRmssd: hrvRmssd,
                      rrCount: rrN)
}
