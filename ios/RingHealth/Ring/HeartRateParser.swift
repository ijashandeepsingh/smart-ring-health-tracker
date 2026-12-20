import Foundation

/// Decodes a Heart Rate Measurement notification (Bluetooth SIG, characteristic 0x2A37).
/// Same rules as parseHeartRateMeasurement in web/src/ble.js.
enum HeartRateParser {
    struct Sample: Equatable {
        var bpm: Double
        var rrMs: [Double]
    }

    static func parse(_ data: Data) -> Sample? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }

        let flags = bytes[0]
        let bpm: Double
        var index: Int
        if (flags & 0x01) != 0 {
            guard bytes.count >= 3 else { return nil }
            bpm = Double(UInt16(bytes[1]) | (UInt16(bytes[2]) << 8))
            index = 3
        } else {
            bpm = Double(bytes[1])
            index = 2
        }

        if (flags & 0x08) != 0 {
            index += 2 // energy expended: present but not used
        }

        var rr: [Double] = []
        if (flags & 0x10) != 0 {
            while index + 1 < bytes.count {
                let raw = Int(UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8))
                rr.append(rrFromGattUnits(raw))
                index += 2
            }
        }
        return Sample(bpm: bpm, rrMs: rr)
    }
}
