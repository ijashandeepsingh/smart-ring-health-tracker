// Web Bluetooth layer.
// Works in Chrome/Edge on desktop and Android, and in the Bluefy browser on iPhone.
// Safari on iOS does not provide Web Bluetooth, so connecting from plain Safari will not work.
// Web Bluetooth only runs on https:// pages or http://localhost.

export const UUID = {
  heartRateService: 0x180d,
  heartRateMeasurement: 0x2a37,
  batteryService: 0x180f,
  batteryLevel: 0x2a19,
  // A vendor service that several cheap rings use. NOT confirmed for ANKO / JRing.
  // It is only probed, so you can see whether it is there. See docs/PROTOCOL_CAPTURE.md.
  vendorCandidate: '6e40fff0-b5a3-f393-e0a9-e50e24dcca9e',
};

export const isSupported = () => typeof navigator !== 'undefined' && Boolean(navigator.bluetooth);

/**
 * Parses a Heart Rate Measurement notification (Bluetooth SIG GATT spec, characteristic 0x2A37).
 * Flags: bit 0 = HR is uint16, bit 3 = energy field present, bit 4 = RR intervals present.
 */
export function parseHeartRateMeasurement(dv) {
  const flags = dv.getUint8(0);
  let i = 1;
  let bpm;
  if (flags & 0x01) {
    bpm = dv.getUint16(i, true);
    i += 2;
  } else {
    bpm = dv.getUint8(i);
    i += 1;
  }
  if (flags & 0x08) i += 2; // energy expended, not used
  const rrMs = [];
  if (flags & 0x10) {
    while (i + 1 < dv.byteLength) {
      rrMs.push((dv.getUint16(i, true) * 1000) / 1024);
      i += 2;
    }
  }
  return { bpm, rrMs };
}

/** Which of the known services the connected device exposes. */
export async function probeKnownServices(server) {
  const found = [];
  const known = [
    ['heart rate (0x180D)', UUID.heartRateService],
    ['battery (0x180F)', UUID.batteryService],
    ['vendor candidate (6E40FFF0…)', UUID.vendorCandidate],
  ];
  for (const [label, uuid] of known) {
    try {
      await server.getPrimaryService(uuid);
      found.push(label);
    } catch {
      // not exposed
    }
  }
  return found;
}

/**
 * Connects to a ring that exposes the standard Heart Rate service and streams
 * { t, bpm, rrMs[] } samples. Must be called from a click handler (browser rule).
 * Rings that only speak a vendor protocol will throw a clear error here.
 */
export async function connectStandardHeartRate({ onSample, onStatus, onDisconnect }) {
  if (!isSupported()) throw new Error('Web Bluetooth is not available in this browser.');

  onStatus?.('Choose the ring in the Bluetooth picker…');
  const device = await navigator.bluetooth.requestDevice({
    acceptAllDevices: true,
    optionalServices: [UUID.heartRateService, UUID.batteryService, UUID.vendorCandidate],
  });
  device.addEventListener('gattserverdisconnected', () => onDisconnect?.());

  onStatus?.(`Connecting to ${device.name || 'device'}…`);
  const server = await device.gatt.connect();
  const services = await probeKnownServices(server);
  onStatus?.(`Known services found: ${services.join(', ') || 'none'}`);

  let hrChar;
  try {
    const svc = await server.getPrimaryService(UUID.heartRateService);
    hrChar = await svc.getCharacteristic(UUID.heartRateMeasurement);
  } catch {
    server.disconnect();
    throw new Error(
      'This ring has no standard Heart Rate service (0x180D), so it needs its own protocol. ' +
        'See docs/PROTOCOL_CAPTURE.md.',
    );
  }

  hrChar.addEventListener('characteristicvaluechanged', (e) => {
    const { bpm, rrMs } = parseHeartRateMeasurement(e.target.value);
    onSample({ t: Date.now(), bpm, rrMs });
  });
  await hrChar.startNotifications();

  return {
    device,
    stop: () => {
      try {
        hrChar.stopNotifications().catch(() => {});
      } catch {
        // already stopped
      }
      if (device.gatt.connected) device.gatt.disconnect();
    },
  };
}
