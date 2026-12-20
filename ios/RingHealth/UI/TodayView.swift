import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var model: AppModel

    private var today: DaySummary? { model.days.last }
    private var lastNight: DaySummary? { model.days.last(where: { $0.sleep != nil }) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if model.days.isEmpty {
                        Card(title: "No data yet") {
                            Text("Connect the ring on the Ring tab, or load demo data in Settings.")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        recoveryCard
                        strainCard
                        sleepCard
                        heartCard
                    }
                }
                .padding()
            }
            .navigationTitle("Today")
        }
    }

    // MARK: Recovery

    private var recoveryCard: some View {
        Card(title: "Recovery") {
            Text(recoveryText)
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .foregroundStyle(recoveryColor)
            Text(nightLabel)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(lastNight?.recoveryStatus ?? "")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var recoveryText: String {
        guard let value = lastNight?.recovery else { return "–" }
        return "\(Int(value.rounded()))%"
    }

    private var recoveryColor: Color {
        guard let value = lastNight?.recovery else { return .secondary }
        return Fmt.recoveryColor(value)
    }

    private var nightLabel: String {
        guard let night = lastNight else { return "No night detected yet" }
        return "From the night ending \(Fmt.dayLabel(night.dayStartMs))"
    }

    // MARK: Strain

    private var strainCard: some View {
        Card(title: "Strain today") {
            Text("\(Fmt.number(today?.strain, digits: 1)) / 21")
                .font(.system(size: 40, weight: .bold, design: .rounded))
            Text(strainNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var strainNote: String {
        guard let day = today, day.hasData else { return "No heart-rate data today yet" }
        let zones = day.zoneMinutes.map { String($0) }.joined(separator: " · ")
        return "Minutes in zones 1 to 5: \(zones)"
    }

    // MARK: Sleep

    private var sleepCard: some View {
        Card(title: "Sleep") {
            if let sleep = lastNight?.sleep {
                Text("\(Int(sleep.performance.rounded()))% performance")
                    .font(.title2.bold())
                Text("Asleep \(Fmt.hm(sleep.asleepMin)) of a need of \(Fmt.hm(sleep.needMin))")
                Text("Efficiency \(Fmt.number(sleep.efficiency))% · Consistency \(Fmt.number(sleep.consistency))% · Debt \(Fmt.hm(sleep.debtMin))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text("No sleep detected yet")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Heart

    private var heartCard: some View {
        Card(title: "Heart") {
            Text("Resting HR \(Fmt.number(lastNight?.restingHr)) bpm · HRV \(Fmt.number(lastNight?.hrv)) ms")
            Text("Max HR used: \(Int(model.maxHr)) bpm")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}
