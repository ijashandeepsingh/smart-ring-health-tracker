import Foundation

/// Small seeded random generator (xorshift64*), so demo data repeats for a given seed.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    /// Uniform value in [0, 1).
    mutating func next() -> Double {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        let value = state &* 2_685_821_657_736_338_717
        return Double(value >> 11) / 9_007_199_254_740_992.0
    }

    mutating func between(_ low: Double, _ high: Double) -> Double {
        return low + (high - low) * next()
    }

    /// Standard normal value (Box-Muller).
    mutating func gaussian() -> Double {
        let u = max(next(), 1e-12)
        let v = next()
        return (-2.0 * log(u)).squareRoot() * cos(2.0 * Double.pi * v)
    }
}

/// Synthetic data for the demo and the tests. Plausible numbers, not physiology.
enum Simulator {
    private struct Night {
        var onset: Double
        var wake: Double
        var baseHr: Double
        var rmssd: Double
    }

    private struct Plan {
        var hasWorkout: Bool
        var start: Double
        var lengthMin: Double
    }

    /// One record per minute over `days` local days ending at `end`.
    static func generateMinutes(days: Int = 21,
                                seed: UInt64 = 7,
                                end: Date = Date(),
                                calendar: Calendar = .current) -> [MinuteRecord] {
        var rnd = SeededRandom(seed: seed)
        let endMs = end.timeIntervalSince1970 * 1000
        let today = calendar.startOfDay(for: end)

        // starts[j] is local midnight of day offset (firstOffset - 1 + j).
        // starts[1] is the first simulated day.
        let firstOffset = -(days - 1)
        var starts: [Double] = []
        for offset in (firstOffset - 1)...1 {
            let day = calendar.date(byAdding: .day, value: offset, to: today) ?? today
            starts.append(calendar.startOfDay(for: day).timeIntervalSince1970 * 1000)
        }

        var nights: [Night] = []
        for j in 0...days {
            let jitter = rnd.between(-30, 60)
            let onset = starts[j] + (23 * 60 + jitter) * minuteMs
            let durationMin = min(540, max(360, 450 + 35 * rnd.gaussian()))
            let baseHr = rnd.between(50, 58)
            let rmssd = rnd.between(42, 80)
            nights.append(Night(onset: onset,
                                wake: onset + durationMin * minuteMs,
                                baseHr: baseHr,
                                rmssd: rmssd))
        }

        var plans: [Plan] = []
        for index in starts.indices {
            let hasWorkout = rnd.next() < 0.7
            let start = starts[index] + rnd.between(17, 19.5) * 3_600_000
            let lengthMin = rnd.between(35, 70)
            plans.append(Plan(hasWorkout: hasWorkout, start: start, lengthMin: lengthMin))
        }

        var out: [MinuteRecord] = []
        var nightIndex = 0
        var dayIndex = 1
        var t = starts[1]
        while t < endMs {
            while dayIndex + 1 < starts.count && t >= starts[dayIndex + 1] {
                dayIndex += 1
            }
            while nightIndex < nights.count && t >= nights[nightIndex].wake {
                nightIndex += 1
            }

            // Dropped samples: the watch was off for this minute.
            if rnd.next() < 0.02 {
                t += minuteMs
                continue
            }

            let inBed = nightIndex < nights.count
                && t >= nights[nightIndex].onset
                && t < nights[nightIndex].wake

            let hr: Double
            let motion: Double
            let rmssd: Double
            if inBed {
                let night = nights[nightIndex]
                let phase = (t - night.onset) / minuteMs
                hr = night.baseHr + 4 * sin(2 * Double.pi * phase / 90) + 1.2 * rnd.gaussian()
                motion = rnd.next() < 0.04 ? 1 : 0
                rmssd = night.rmssd
            } else {
                let plan = plans[dayIndex]
                let workoutEnd = plan.start + plan.lengthMin * minuteMs
                let inWorkout = plan.hasWorkout && t >= plan.start && t < workoutEnd
                if inWorkout {
                    hr = rnd.between(125, 160)
                    motion = 6 + Double(Int(rnd.next() * 10))
                    rmssd = 30
                } else if rnd.next() < 0.25 {
                    hr = rnd.between(92, 115)
                    motion = 2 + Double(Int(rnd.next() * 8))
                    rmssd = 35
                } else {
                    hr = rnd.between(64, 80)
                    motion = rnd.next() < 0.2 ? 0 : 1 + Double(Int(rnd.next() * 3))
                    rmssd = 40
                }
            }

            let rrN = max(1, Int(hr.rounded()) - 1)
            let rrSq = Double(rrN) * rmssd * rmssd * (0.85 + 0.3 * rnd.next())
            out.append(MinuteRecord(t: t,
                                    hr: (hr * 10).rounded() / 10,
                                    hrN: 60,
                                    rrSq: rrSq.rounded(),
                                    rrN: rrN,
                                    motion: motion))
            t += minuteMs
        }
        return out
    }
}
