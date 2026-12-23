# Phase 0: confirmed devices and services (Mac)

Source: the Mac Zwift logs in `~/Documents/Zwift/Logs/`, read 2026-12-16. Zwift on Mac uses
CoreBluetooth and logs every service and characteristic it discovers, so these are the real
values from your devices, not guesses. Read with LightBlue/nRF Connect only if something below
turns out wrong in practice.

CoreBluetooth property bits: 2 read, 4 write-without-response, 8 write, 16 notify, 32 indicate.

## Zwift Hub XXXX (trainer)
- Advertised name **"Zwift Hub"** (Zwift shows it as "Zwift Hub XXXX"), firmware **5.2.2**, hardware rev 1
- CoreBluetooth identifier on this Mac (as Zwift saw it): `<device identifier>`.
  Our app finds the device by scan and saves its own identifier; this one is for reference.
- FTMS service data in adverts: `01 20 00` (available, indoor bike)

| Service | Characteristic | Props | Confirmed |
|---|---|---|---|
| FTMS `1826` | `2ACC` Feature | read | ✅ |
| | `2AD2` Indoor Bike Data | notify | ✅ |
| | `2AD9` Control Point | write + indicate (40) | ✅ |
| | `2ADA` Machine Status | notify | ✅ |
| | `2AD8` Supported Power Range | — | not seen (Zwift may not have asked for it; the app looks for it) |
| Cycling Power `1818` | `2A63` | notify | ✅ |
| Heart Rate `180D` | `2A37` | notify | ✅ (the Hub relays HR too) |
| Zwift `00000001-19CA-4651-86E5-FA29DCDD09D1` | `…0002` notify, `…0003` write-no-resp, `…0004` read+indicate | | ✅ |

Note: on Mac, Zwift drives ERG through its own protocol on the Zwift service
(`[ZwiftProtocol] Set ERG (150w)`), not FTMS. FTMS `2AD9` is still there with write+indicate,
so the FTMS plan in §4.1 stands. If FTMS ERG misbehaves in Phase 2, the Zwift service is the fallback.

## HRM-Dual (Garmin HRM-Dual)
- Identifier seen: `<device identifier>`
- Heart Rate `180D` → `2A37` notify ✅, plus Battery and Device Information

## Zwift Click YYYY (original Click, firmware 1.0.0, hardware A.0)
- Advertised name **"Zwift Click"**, identifier seen: `<device identifier>`
- Service `00000001-19CA-4651-86E5-FA29DCDD09D1`:

| Characteristic | Props | Plan said |
|---|---|---|
| `…0002` | notify (16) | button events ✅ |
| `…0003` | write + write-no-resp (12) | commands ✅ |
| `…0004` | read + indicate (34) | responses ✅ |
| `…0006` | read + write-no-resp + write + indicate (46) | **not in plan**: probably the newer sync channel |

- Zwift logs `Comms established with Zwift Click YYYY` and `Timeout for GET [object ID: 16]`,
  so Zwift talks to it with a newer request/response protocol, but the old `RideOn`
  handshake on `…0003` is still the first thing to try in Phase 4.
- There is a second Click, **ZZZZ**, in `knowndevices.xml` (plus Zwift Play-L/R). YYYY is the one in recent logs.

## Other notes
- FTP is not stored locally on Mac either. Enter it in the app (Phase 5).
- The 10 workouts were copied from `~/Documents/Zwift/Workouts/<your Zwift user ID>/` into `workouts/`.
