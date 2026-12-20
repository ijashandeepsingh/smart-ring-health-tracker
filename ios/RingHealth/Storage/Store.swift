import Foundation

/// What is kept on the phone: the raw minutes and the settings, as one JSON file in Application
/// Support. Daily summaries are not stored. They are recomputed from the minutes, as in the web app.
struct Snapshot: Codable {
    var version = 1
    var settings = AppSettings()
    var minutes: [MinuteRecord] = []
}

enum Store {
    static var fileURL: URL {
        let folder = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                   in: .userDomainMask,
                                                   appropriateFor: nil,
                                                   create: true))
            ?? FileManager.default.temporaryDirectory
        return folder.appendingPathComponent("ring-health.json")
    }

    static func load() -> Snapshot {
        guard let data = try? Data(contentsOf: fileURL) else { return Snapshot() }
        return (try? JSONDecoder().decode(Snapshot.self, from: data)) ?? Snapshot()
    }

    static func save(_ snapshot: Snapshot) throws {
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }

    static func delete() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
