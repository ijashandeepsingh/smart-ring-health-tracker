import Charts
import SwiftUI

struct RecoveryPoint: Identifiable {
    let id: String
    let date: Date
    let value: Double
}

struct TrendsView: View {
    @EnvironmentObject private var model: AppModel

    private var points: [RecoveryPoint] {
        model.days.compactMap { day -> RecoveryPoint? in
            guard let value = day.recovery else { return nil }
            return RecoveryPoint(id: day.date,
                                 date: Date(timeIntervalSince1970: day.dayStartMs / 1000),
                                 value: value)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Recovery") {
                    if points.isEmpty {
                        Text("Recovery is scored after 10 nights with HRV.")
                            .foregroundStyle(.secondary)
                    } else {
                        Chart(points) { point in
                            LineMark(x: .value("Day", point.date), y: .value("Recovery", point.value))
                            PointMark(x: .value("Day", point.date), y: .value("Recovery", point.value))
                        }
                        .chartYScale(domain: 0...100)
                        .frame(height: 180)
                    }
                }
                Section("Days") {
                    ForEach(model.days.reversed()) { day in
                        DayRow(day: day)
                    }
                }
            }
            .navigationTitle("Trends")
        }
    }
}
