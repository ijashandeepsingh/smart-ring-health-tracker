import SwiftUI

struct RingView: View {
    @EnvironmentObject private var model: AppModel

    private var sortedDevices: [DiscoveredRing] {
        model.discovered.sorted { $0.rssi > $1.rssi }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Status") {
                    Text(model.ringState)
                    if let hr = model.liveHr {
                        Text("Heart rate \(Int(hr.rounded())) bpm")
                    }
                    if let rmssd = model.liveRmssd {
                        Text("Live RMSSD \(Int(rmssd.rounded())) ms")
                    }
                    if let battery = model.batteryPercent {
                        Text("Battery \(battery)%")
                    }
                }

                Section {
                    Button("Scan for ring") { model.startScan() }
                    Button("Stop scan") { model.stopScan() }
                    Button("Forget and disconnect", role: .destructive) { model.disconnect() }
                } footer: {
                    Text("Close the JRing app first. Most rings accept one phone at a time. The app reconnects to the last ring it used.")
                }

                Section("Nearby devices") {
                    if sortedDevices.isEmpty {
                        Text("Tap Scan for ring")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(sortedDevices) { device in
                        Button {
                            model.connect(device.id)
                        } label: {
                            HStack {
                                Text(device.name)
                                Spacer()
                                Text("\(device.rssi) dBm")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Services the ring exposes") {
                    if model.services.isEmpty {
                        Text("Connect to list them")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(model.services.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                    }
                }

                Section("Log") {
                    ForEach(Array(model.log.reversed().enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                    }
                }
            }
            .navigationTitle("Ring")
        }
    }
}
