import Foundation

/// One local minute of data. Same shape as the web app's minute records.
struct MinuteRecord: Codable, Equatable {
    var t: Double          // start of the minute, ms since 1970
    var hr: Double?        // mean bpm, nil when there was no heart rate
    var hrN: Int           // heart-rate samples in the minute
    var rrSq: Double       // sum of squared successive RR differences, ms^2
    var rrN: Int           // number of those differences
    var motion: Double?    // motion count, nil when the ring reports no motion
}

struct AppSettings: Codable, Equatable {
    var age: Int = 35
    var maxHr: Double? = nil
}

struct SleepSummary: Equatable {
    var startMs: Double
    var endMs: Double
    var inBedMin: Double
    var asleepMin: Double
    var efficiency: Double
    var needMin: Double
    var debtMin: Double
    var consistency: Double
    var performance: Double
}

/// One local calendar day. The night belongs to the day it ends on (the morning).
struct DaySummary: Equatable, Identifiable {
    var id: String { date }
    var date: String
    var dayStartMs: Double
    var hasData: Bool
    var restingHr: Double?
    var load: Double?
    var strain: Double?
    var zoneMinutes: [Int]
    var sleep: SleepSummary?
    var hrv: Double?
    var recovery: Double?
    var recoveryStatus: String
    var atl: Double = 0
    var ctl: Double = 0
    var tsb: Double = 0
}
