import Combine
import Foundation

/// Holds the stored minutes, the live ring state and the daily summaries the screens show.
/// Everything runs on the main thread except the summary calculation, which runs in the background.
final class AppModel: ObservableObject {
    @Published var settings = AppSettings() {
        didSet { recompute() }
    }
    @Published private(set) var days: [DaySummary] = []
    @Published private(set) var maxHr: Double = 190
    @Published private(set) var minuteCount = 0
    @Published private(set) var liveHr: Double?
    @Published private(set) var liveRmssd: Double?
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var ringState = "Starting Bluetooth…"
    @Published private(set) var discovered: [DiscoveredRing] = []
    @Published private(set) var services: [String] = []
    @Published private(set) var log: [String] = []
    @Published private(set) var exportFile: URL?

    private var minutes: [Double: MinuteRecord] = [:]
    private var aggregator = MinuteAggregator()
    private let ring = RingConnection()
    private var generation = 0
    private var dirty = false
    private var lastSave = Date()
    private var timer: Timer?

    init() {
        let snapshot = Store.load()
        settings = snapshot.settings
        minutes = Dictionary(snapshot.minutes.map { ($0.t, $0) }, uniquingKeysWith: { _, latest in latest })
        minuteCount = minutes.count
        ring.onEvent = { [weak self] event in self?.handle(event) }
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.tick()
        }
        recompute()
    }

    // MARK: Ring

    func startScan() {
        discovered = []
        ring.startScan()
    }

    func stopScan() {
        ring.stopScan()
    }

    func connect(_ id: UUID) {
        ring.connect(id: id)
    }

    func disconnect() {
        ring.disconnect()
    }

    // MARK: Data

    /// Replaces the stored minutes with simulated ones. Use it to try the app without a ring.
    func loadDemo() {
        let demo = Simulator.generateMinutes()
        minutes = Dictionary(demo.map { ($0.t, $0) }, uniquingKeysWith: { _, latest in latest })
        minuteCount = minutes.count
        saveNow()
        recompute()
    }

    func eraseAll() {
        minutes = [:]
        aggregator = MinuteAggregator()
        minuteCount = 0
        dirty = false
        Store.delete()
        recompute()
    }

    func prepareExport() {
        let snapshot = Snapshot(settings: settings, minutes: sortedMinutes())
        do {
            let data = try JSONEncoder().encode(snapshot)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ring-health-export.json")
            try data.write(to: url, options: .atomic)
            exportFile = url
        } catch {
            appendLog("Export failed: \(error.localizedDescription)")
        }
    }

    func saveNow() {
        do {
            try Store.save(Snapshot(settings: settings, minutes: sortedMinutes()))
            dirty = false
            lastSave = Date()
        } catch {
            appendLog("Save failed: \(error.localizedDescription)")
        }
    }

    // MARK: Internals

    private func handle(_ event: RingConnection.Event) {
        switch event {
        case .state(let text):
            ringState = text
        case .discovered(let device):
            if let index = discovered.firstIndex(where: { $0.id == device.id }) {
                discovered[index] = device
            } else {
                discovered.append(device)
            }
        case .connected(let name):
            ringState = "Connected to \(name)"
            appendLog("Connected to \(name)")
        case .services(let lines):
            services = lines
        case .heartRate(let bpm, let rrMs, let t):
            aggregator.addHeartRate(t: t, bpm: bpm)
            for ms in rrMs {
                aggregator.addRr(t: t, rrMs: ms)
            }
            liveHr = bpm
            liveRmssd = aggregator.rollingRmssd()
        case .battery(let percent):
            batteryPercent = percent
        case .disconnected(let reason):
            ringState = "Disconnected: \(reason)"
            liveHr = nil
            liveRmssd = nil
            appendLog("Disconnected: \(reason)")
        case .log(let text):
            appendLog(text)
        }
    }

    private func tick() {
        flush()
        if dirty && Date().timeIntervalSince(lastSave) > 60 {
            saveNow()
        }
    }

    /// Copies the minutes from the live aggregator into the stored set.
    private func flush() {
        let fresh = aggregator.records()
        guard !fresh.isEmpty else { return }
        for record in fresh {
            minutes[record.t] = record
        }
        minuteCount = minutes.count
        dirty = true
        recompute()
    }

    private func recompute() {
        generation += 1
        let token = generation
        let input = sortedMinutes()
        let current = settings
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Pipeline.computeDays(input, settings: current)
            DispatchQueue.main.async { [weak self] in
                self?.applyResult(result, token: token)
            }
        }
    }

    /// Ignores results that were overtaken by a newer change to the minutes or settings.
    private func applyResult(_ result: PipelineResult, token: Int) {
        guard token == generation else { return }
        days = result.days
        maxHr = result.maxHr
    }

    private func sortedMinutes() -> [MinuteRecord] {
        return minutes.values.sorted { $0.t < $1.t }
    }

    private func appendLog(_ text: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        log.append("\(stamp)  \(text)")
        if log.count > 100 {
            log.removeFirst(log.count - 100)
        }
    }
}
