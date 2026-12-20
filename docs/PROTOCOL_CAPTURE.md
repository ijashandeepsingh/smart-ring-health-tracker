# Capturing the ring's Bluetooth protocol

**Goal:** find out which Bluetooth services and characteristics the ring exposes, and, if the standard Heart Rate service is missing, what bytes JRing exchanges with the ring.

Nothing in this guide writes to the ring. Keep it that way until we know what each characteristic does. Writing unknown commands can change settings or reset the device.

## Before you start

- **Fully close JRing:** swipe it away in the app switcher. Rings like this usually accept one phone connection at a time.
- Charge the ring and keep it near the phone.
- **Treat captures as sensitive.** They contain health data and device identifiers. Keep them on your own machine. Before sharing anything, remove your name and any account details.

## Step 1: Discover what the ring offers (iPhone, about 10 minutes)

1. Install **nRF Connect for Mobile** (Nordic Semiconductor, free on the App Store).
2. **Scan** and find the ring. Write down or screenshot:
   - the advertised name (is it "ANKO…", "JRing…", or something else?)
   - the advertised service UUIDs, if any
   - the signal strength (RSSI)
3. **Connect**, then open the services list. For every service, record:
   - the UUID. 16-bit ones look like `0x180D`; 128-bit ones look like `6E40FFF0-…`
   - every characteristic and its properties: Read, Write, Write No Response, Notify, Indicate
4. Check for these:

| Service | Meaning for us |
| --- | --- |
| `0x180D` Heart Rate, with characteristic `0x2A37` | **Good news.** The web app can read live heart rate and RR intervals directly. Try it in Bluefy first |
| `0x180F` Battery, with characteristic `0x2A19` | Read it to get the battery level. Harmless |
| A 128-bit vendor service | Record every UUID and property. This is where the protocol lives |

5. Enable **Notify** on the notifying characteristics and watch for a minute. Do not write to anything.

**Send back:** the advertised name, a screenshot or export of the services list, and any notification bytes you saw.

## Step 2: See what JRing says to the ring (only if 0x180D is missing)

nRF Connect only sees its own connection. To see JRing's traffic you need a Bluetooth sniffer:

- **Mac:** Apple's Bluetooth logging tool, PacketLogger. It comes from Apple's *Additional Tools for Xcode* download. I believe a free Apple ID is enough. Check on developer.apple.com. Capture while JRing syncs, then export the `.pklg` file.
- **Android phone:** enable *Developer options → Bluetooth HCI snoop log*, use JRing on that phone, then pull `btsnoop_hci.log`. Only possible if you have an Android device.

There is no simple way to capture another app's Bluetooth traffic on an iPhone without a Mac.

## Step 3: Compare with protocols others have documented (optional)

Other cheap rings have had their protocols reverse engineered. These are leads, not answers:

- `tahnok/colmi_r02_client`: Python client for the Colmi R02 family, with a protocol write-up.
- `qlam-ai/qring`: a sync tool for the Colmi R02, R06 and R10.
- `jphein/smartring`: a Python client for LeFun-style rings.
- Several cheap rings use the vendor service `6E40FFF0-B5A3-F393-E0A9-E50E24DCCA9E`. The app already probes for it, so you can see whether the ring has it.

Compare UUIDs and packet shapes with your capture. Do not assume a match.

## What a driver needs

Once a vendor protocol is captured, a driver for `web/src/ble.js` needs:

1. the write characteristic and the notify characteristic
2. the frame layout: header, length, checksum or CRC
3. the commands for real-time heart rate, history or sync, and battery
4. how timestamps are encoded, and their epoch
5. the units for heart rate, RR or PPG, and motion counts

Sleep stages, SpO2 and steps depend on which of these the ring really sends.
