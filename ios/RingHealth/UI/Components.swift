import SwiftUI

/// A titled, rounded panel.
struct Card<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
    }
}

/// Number and date formatting shared by the screens.
enum Fmt {
    /// Minutes as "7h 05m".
    static func hm(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return "\(total / 60)h \(String(format: "%02d", total % 60))m"
    }

    static func number(_ value: Double?, digits: Int = 0) -> String {
        guard let value = value else { return "–" }
        return String(format: "%.\(digits)f", value)
    }

    static func dayLabel(_ ms: Double) -> String {
        let date = Date(timeIntervalSince1970: ms / 1000)
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// Display bands for recovery: 67 and above green, 34 to 66 yellow, below 34 red.
    static func recoveryColor(_ recovery: Double) -> Color {
        if recovery >= 67 { return .green }
        if recovery >= 34 { return .yellow }
        return .red
    }
}

/// One line per day in the Trends list.
struct DayRow: View {
    let day: DaySummary

    private var recoveryText: String {
        guard let value = day.recovery else { return "–" }
        return "\(Int(value.rounded()))%"
    }

    private var sleepText: String {
        guard let value = day.sleep?.performance else { return "–" }
        return "\(Int(value.rounded()))%"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Fmt.dayLabel(day.dayStartMs))
                .font(.headline)
            HStack(spacing: 12) {
                Text("Strain \(Fmt.number(day.strain, digits: 1))")
                Text("Recovery \(recoveryText)")
                Text("Sleep \(sleepText)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}
