import CoreBluetooth
import Foundation

struct DiscoveredRing: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
}

/// CoreBluetooth link to the ring. It subscribes to the standard Heart Rate Measurement (0x2A37)
/// and reads the battery level (0x2A19) when present. It lists every service and characteristic the
/// ring exposes, for protocol capture. It never writes to the ring.
final class RingConnection: NSObject {
    enum Event {
        case state(String)
        case discovered(DiscoveredRing)
        case connected(String)
        case services([String])
        case heartRate(bpm: Double, rrMs: [Double], t: Double)
        case battery(Int)
        case disconnected(String)
        case log(String)
    }

    /// Called on the main thread.
    var onEvent: ((Event) -> Void)?

    private static let rememberedKey = "ringhealth.rememberedRing"
    private static let restoreKey = "ringhealth.central"
    private static let heartRateService = CBUUID(string: "180D")
    private static let heartRateMeasurement = CBUUID(string: "2A37")
    private static let batteryService = CBUUID(string: "180F")
    private static let batteryLevel = CBUUID(string: "2A19")

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var seen: [UUID: CBPeripheral] = [:]
    private var scanning = false
    private var pendingServices = 0
    private var serviceLines: [String] = []
    private var sawHeartRate = false

    override init() {
        super.init()
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: RingConnection.restoreKey]
        )
    }

    private var rememberedId: UUID? {
        guard let text = UserDefaults.standard.string(forKey: RingConnection.rememberedKey) else { return nil }
        return UUID(uuidString: text)
    }

    // MARK: Actions

    func startScan() {
        guard central.state == .poweredOn else {
            emit(.state(stateText))
            return
        }
        scanning = true
        central.scanForPeripherals(withServices: nil,
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        emit(.state("Scanning for nearby devices…"))
    }

    func stopScan() {
        guard scanning else { return }
        central.stopScan()
        scanning = false
        emit(.state("Scan stopped"))
    }

    func connect(id: UUID) {
        guard central.state == .poweredOn else {
            emit(.state(stateText))
            return
        }
        guard let device = seen[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            emit(.log("That device is not known yet. Scan first."))
            return
        }
        stopScan()
        if let old = peripheral, old.identifier != id {
            central.cancelPeripheralConnection(old)
        }
        UserDefaults.standard.set(id.uuidString, forKey: RingConnection.rememberedKey)
        peripheral = device
        device.delegate = self
        emit(.state("Connecting to \(displayName(device))…"))
        central.connect(device, options: nil)
    }

    /// Forgets the ring and closes the link. The app will not reconnect until you connect again.
    func disconnect() {
        UserDefaults.standard.removeObject(forKey: RingConnection.rememberedKey)
        if let device = peripheral {
            central.cancelPeripheralConnection(device)
        }
        peripheral = nil
        emit(.state("Disconnected"))
    }

    // MARK: Helpers

    private func reconnectRemembered() {
        guard peripheral == nil, let id = rememberedId else { return }
        connect(id: id)
    }

    private func retryIfRemembered(_ device: CBPeripheral) {
        guard rememberedId == device.identifier else { return }
        // A pending connect has no timeout, so this completes when the ring is back in range.
        central.connect(device, options: nil)
    }

    private func finishServices() {
        emit(.services(serviceLines.isEmpty ? ["No services reported"] : serviceLines))
        if !sawHeartRate {
            emit(.log("No standard heart rate service (0x180D). The ring uses its own protocol. See docs/PROTOCOL_CAPTURE.md."))
        }
    }

    private var stateText: String {
        switch central.state {
        case .poweredOn: return "Bluetooth is on"
        case .poweredOff: return "Bluetooth is off. Turn it on in Control Centre."
        case .unauthorized: return "Bluetooth permission denied. Allow it in Settings for Ring Health."
        case .unsupported: return "Bluetooth Low Energy is not supported on this device."
        case .resetting: return "Bluetooth is resetting…"
        default: return "Starting Bluetooth…"
        }
    }

    private func displayName(_ device: CBPeripheral, advertised: String? = nil) -> String {
        if let name = device.name, !name.isEmpty { return name }
        if let advertised = advertised, !advertised.isEmpty { return advertised }
        return "Unnamed device"
    }

    private func label(for uuid: CBUUID) -> String {
        var note = ""
        if uuid == RingConnection.heartRateService {
            note = " (heart rate)"
        } else if uuid == RingConnection.batteryService {
            note = " (battery)"
        }
        return "Service \(uuid.uuidString)\(note)"
    }

    private func propertyText(_ properties: CBCharacteristicProperties) -> String {
        var names: [String] = []
        if properties.contains(.read) { names.append("read") }
        if properties.contains(.write) || properties.contains(.writeWithoutResponse) { names.append("write") }
        if properties.contains(.notify) { names.append("notify") }
        if properties.contains(.indicate) { names.append("indicate") }
        return names.joined(separator: ",")
    }

    private func emit(_ event: Event) {
        onEvent?(event)
    }
}

// MARK: - Central manager

extension RingConnection: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        emit(.state(stateText))
        if central.state == .poweredOn {
            reconnectRemembered()
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral],
              let device = restored.first else { return }
        peripheral = device
        seen[device.identifier] = device
        device.delegate = self
        emit(.log("Restored link to \(displayName(device))"))
        if device.state == .connected {
            device.discoverServices(nil)
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        seen[peripheral.identifier] = peripheral
        let advertised = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = displayName(peripheral, advertised: advertised)
        emit(.discovered(DiscoveredRing(id: peripheral.identifier, name: name, rssi: RSSI.intValue)))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        pendingServices = 0
        serviceLines = []
        sawHeartRate = false
        emit(.connected(displayName(peripheral)))
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        emit(.log("Could not connect: \(error?.localizedDescription ?? "unknown error")"))
        retryIfRemembered(peripheral)
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        emit(.disconnected(error?.localizedDescription ?? "link closed"))
        retryIfRemembered(peripheral)
    }
}

// MARK: - Peripheral

extension RingConnection: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error = error {
            emit(.log("Service discovery failed: \(error.localizedDescription)"))
            return
        }
        let services = peripheral.services ?? []
        pendingServices = services.count
        if services.isEmpty {
            finishServices()
            return
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        if let error = error {
            emit(.log("Characteristic discovery failed: \(error.localizedDescription)"))
        }
        serviceLines.append(label(for: service.uuid))
        for characteristic in service.characteristics ?? [] {
            serviceLines.append("    \(characteristic.uuid.uuidString)  \(propertyText(characteristic.properties))")
            if service.uuid == RingConnection.heartRateService,
               characteristic.uuid == RingConnection.heartRateMeasurement {
                sawHeartRate = true
                peripheral.setNotifyValue(true, for: characteristic)
            }
            if service.uuid == RingConnection.batteryService,
               characteristic.uuid == RingConnection.batteryLevel,
               characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
        }
        if pendingServices > 0 {
            pendingServices -= 1
            if pendingServices == 0 {
                finishServices()
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard error == nil, let data = characteristic.value else { return }
        if characteristic.uuid == RingConnection.heartRateMeasurement {
            if let sample = HeartRateParser.parse(data) {
                emit(.heartRate(bpm: sample.bpm, rrMs: sample.rrMs, t: Date().timeIntervalSince1970 * 1000))
            }
        } else if characteristic.uuid == RingConnection.batteryLevel, let level = data.first {
            emit(.battery(Int(level)))
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error = error {
            emit(.log("Notification setup failed: \(error.localizedDescription)"))
        } else if characteristic.isNotifying {
            emit(.log("Heart rate notifications on"))
        }
    }
}
