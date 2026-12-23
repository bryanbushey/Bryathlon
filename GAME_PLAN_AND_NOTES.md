# Home ERG Trainer App — Game Plan & Notes

Written 2026-12-16 on the Windows PC, from the local Zwift install, for building on the MacBook.
Copy this whole folder (`ERG-Trainer-App-Notes`) to the Mac. It holds:

- `GAME_PLAN_AND_NOTES.md`: this file
- `my-zwift-workouts/`: the 8 custom `.zwo` workouts copied from Zwift on Windows

**Status (2026-12-16, Mac):** Phase 0 done from the Mac Zwift logs (see `PHASE0_DEVICES.md`).
Phases 1–6 built; the app is now **Bryathlon** (blue theme, pairing/settings windows, workout builder,
virtual speed + distance, START/STOP with .FIT export). Phase 2 is assumed to work but has not been ridden yet.

**Bike test checklist (next session at the bike, 2026-12-17):**
- [ ] P1: power and cadence move when pedalling
- [ ] P2: ERG on → status says "ERG holding 150 W"; ↑/↓ and +/− change resistance within a few seconds
- [ ] P2: turning ERG off frees the resistance; pull the Hub's power and check ERG comes back after reconnect
- [x] P3: HRM-Dual connects on its own (confirmed 2026-12-16) (wet the contacts), bpm shows and the battery % appears
- [ ] P3: with the strap off, does "HEART RATE (via Hub)" ever show? (the Hub has a 180D service)
- [ ] P4: Click bar turns green "ready" (handshake OK). If it stays orange "handshaking…", copy the Click log
- [ ] P4: one press of + / − on the Click moves the target by one step; holding does not repeat
- [ ] P4: open "Click log", press each button, and use "Copy log" so the real message bytes can be checked
- [ ] P5: workout menu lists your 10 workouts (macOS may ask to allow access to Documents: allow it)
- [ ] P5: FTP shows the value from Settings; Start → target follows the workout; timer holds when you stop pedalling
- [ ] P5: +/− (keys or Click) during a workout change the bias by 1% and the target follows
- [ ] P5 done-when: ride "Zone 2 for 2" (65% of FTP) start to finish; the Mac must not sleep
- [ ] Pairing window (plug icon): Hub under Resistance, HRM-Dual, Click all connect
- [ ] Speed/distance look sensible for your weight and height
- [ ] Workout end (or "End workout") holds Z2 until STOP
- [ ] STOP (small, lower left) asks "Are you sure?"; Save writes `Documents/BikeTrain/rides/Bryathlon_….fit`
- [ ] START → Select map → Copper Springs → small START → full-screen ride; clock + workout wait until you pedal
- [ ] Ride screen: banner, zone-tinted power box with block checklist, block box, map elevation cursor, power trace
- [ ] 3D world: rider moves with your speed, legs follow cadence; rollers slow you a little; lap counter wraps
- [ ] Strava: create API app, Connect with Strava (browser sign-in), name shows "Signed in as …"
- [ ] P6 done-when: Stop and save auto-uploads; "View activity" opens it on Strava (power, HR, cadence, distance)
- [x] ERG holds a workout target on the Hub (2026-12-17)
- [ ] Rider moves smoothly in the 3D world (fixed 2026-12-21: it surged once a second and snapped in corners)
- [ ] Group ride has real resistance (fixed 2026-12-21: about 190 W average at 85 rpm on Lime Rock in the starting gear; since 2026-12-22 through slope simulation, not ERG); + on the Click and on screen makes it heavier at once, − lighter; shifting feels prompt, climbs aren't too harsh
- [ ] Workout → Screen → Data only: goal power, your power, blocks and workout chart
- If anything fails, note the status line and "Trainer details → Machine status / Last packet".
Built with Command Line Tools only (no Xcode needed so far). Workouts copied to `workouts/`.

---

## 1. Goal

A small app that runs locally on the Mac, with no map, no account and no internet:

- Connects to the **Zwift Hub** trainer over Bluetooth
- Shows live **power, cadence and heart rate**
- Runs **ERG mode**: the app sets the target watts and the trainer applies the resistance
- **Zwift Click** buttons (+/-) raise or lower the target
- Plays structured workouts (the `.zwo` files Zwift already uses)
- Records the ride and exports a **.FIT** file you can upload to Strava or Garmin

## 2. What the Windows install showed

| Finding | Where it came from | What it means for us |
|---|---|---|
| Trainer is **"Zwift Hub XXXX"** | `%LOCALAPPDATA%\Zwift\knowndevices.xml` | The four characters at the end of its Bluetooth name (`XXXX` here) help spot it in a scan |
| `Zwift Hub XXXX configured for new FTMS indoor bike trainer implementation (v3)` | `%LOCALAPPDATA%\Zwift\Logs\Log (old 2).txt` | **Key finding.** The Hub uses **FTMS**, the open Bluetooth "Fitness Machine Service" standard. ERG works through a public spec, so no reverse engineering is needed |
| `FTMS Service Data for Zwift Hub XXXX: 01, 20, 00` | same log | Advertisement data: `0x01` = machine available, `0x0020` = indoor bike. Lets us find the Hub during a scan |
| Zwift connects over native BLE (`BleWin10Lib.dll`, "PreferNativeBLE"); `ANT DONGLE NOT CONNECTED` | logs and install folder | Bluetooth only, no ANT+ needed. Fine, because Macs have no ANT+ |
| Zwift's code has per-brand trainer drivers (Wahoo KICKR, Tacx, Elite, Kinetic, Wattbike…) plus `FTMS_ControlComponent_v3` | strings in `ZwiftApp.exe` | We only need the FTMS one |
| HRM consent is on; the heart rate strap was not in the logs I saw | logs | Garmin straps broadcast the standard BLE Heart Rate service (see §4.3) |
| Zwift Click was not in the logs I saw | — | Click uses Zwift's own protocol (see §4.4). **Least certain part of the plan** |
| Workouts are `.zwo` XML files with power as a fraction of FTP | `%LOCALAPPDATA%\Zwift\Workouts\<your Zwift user ID>\` | Reuse your workouts as they are (copies in `my-zwift-workouts/`) |
| FTP was not in `prefs.xml` (it is stored in your online profile) | — | The app needs an FTP setting. Check your FTP in Zwift or Strava and enter it |

Windows Zwift paths, for reference:
- Install: `C:\Program Files (x86)\Zwift\`
- User data, logs, workouts and devices: `C:\Users\<you>\AppData\Local\Zwift\`
- On the **Mac**, Zwift normally keeps user data in `~/Documents/Zwift/` (Workouts, Logs). Check it there.

## 3. Mac-specific notes (macOS is more locked down)

1. **Bluetooth permission.** macOS asks the first time an app uses Bluetooth. A Swift app needs `NSBluetoothAlwaysUsageDescription` in its Info.plist, or it crashes on launch. If you run something from Terminal, Terminal is the app that needs the permission. Manage it in System Settings → Privacy & Security → Bluetooth.
2. **Don't pair the devices in macOS Bluetooth Settings.** Fitness sensors connect straight to the app. Pairing them in System Settings can actually get in the way.
3. **No MAC addresses on macOS.** CoreBluetooth hides them. Each device gets a random UUID that stays fixed on that Mac. Save that UUID to reconnect automatically (`retrievePeripherals(withIdentifiers:)`).
4. **Only one app controls the trainer at a time.** Quit Zwift (and the Zwift Companion app on your phone) before testing. If the Hub won't show up in a scan, something else is probably connected to it.
5. **Keep the Mac awake** during a ride (a power assertion in the app, or `caffeinate` in Terminal). If the Mac sleeps, Bluetooth drops and ERG stops.
6. **Xcode** is free from the Mac App Store. Signing in with a free Apple ID ("Personal Team") is enough to run your own app locally.
7. Helpful free tool: **LightBlue** or **nRF Connect** (Mac App Store). They show each device's services and live data, which is useful for checking §4 before writing code.

## 4. Bluetooth protocol cheat sheet

UUIDs in the `0x1826` style are 16-bit Bluetooth SIG standard UUIDs. All values are little-endian.

### 4.1 Zwift Hub: FTMS (Fitness Machine Service `0x1826`)

| Characteristic | UUID | Use |
|---|---|---|
| Fitness Machine Feature | `0x2ACC` | read: what the trainer supports |
| **Indoor Bike Data** | `0x2AD2` | notify: speed, **cadence, power** |
| Supported Power Range | `0x2AD8` | read: min W (sint16), max W (sint16), step (uint16) |
| **Fitness Machine Control Point** | `0x2AD9` | write + indicate: **ERG commands** |
| Fitness Machine Status | `0x2ADA` | notify: status changes |

**Parsing Indoor Bike Data (`0x2AD2`).** The first 2 bytes are flags (uint16). The fields that follow appear in this order, and each one is present only if its flag says so:

| Flag bit | Field | Format |
|---|---|---|
| bit 0 = **0** (inverted!) | Instantaneous speed | uint16, 0.01 km/h |
| bit 1 | Average speed | uint16 |
| bit 2 | **Instantaneous cadence** | uint16, **0.5 rpm** units (divide by 2) |
| bit 3 | Average cadence | uint16 |
| bit 4 | Total distance | uint24, metres |
| bit 5 | Resistance level | sint16 |
| bit 6 | **Instantaneous power** | **sint16, watts** |
| bit 7 | Average power | sint16 |
| bit 8 | Expended energy | uint16 + uint16 + uint8 |
| bit 9 | Heart rate | uint8 |
| bit 10 | Metabolic equivalent | uint8 |
| bit 11 | Elapsed time | uint16, s |
| bit 12 | Remaining time | uint16, s |

**ERG control sequence (Control Point `0x2AD9`):**
1. Subscribe to **indications** on `0x2AD9` *first*. Writes fail without this.
2. Write `00` → **Request Control**
3. Write `07` → **Start/Resume**
4. Write `05 LL HH` → **Set Target Power**, sint16 watts. Example: 200 W = `05 C8 00`
5. Repeat step 4 whenever the target changes. During ramps, send it every ~1 s.
6. Each write gets an indication back: `80 <opcode> <result>`. Results: `01` success, `02` not supported, `03` invalid parameter, `04` failed, `05` control not permitted (send Request Control again).
7. Other opcodes: `01` Reset; `08 01` Stop / `08 02` Pause; `11` Indoor Bike Simulation (wind, grade, crr, cw) for a possible "sim" mode later.

The Hub probably also exposes Cycling Power (`0x1818` / measurement `0x2A63`), Cycling Speed & Cadence (`0x1816`) and possibly Zwift's own service. FTMS alone covers everything we need.

### 4.2 ERG behaviour to handle in the app
- The trainer does the ERG work itself: hold the wattage at any cadence. The app only sends the target.
- **"ERG spiral"**: if cadence falls very low, resistance stays high and you grind to a stop. Option: when cadence is below ~40 rpm for a few seconds, drop the target (or stop ERG) until you spin back up.
- Smooth the displayed power (3 s average) like Zwift does. The raw value jumps around.

### 4.3 Garmin heart rate strap: Heart Rate Service `0x180D`
- Measurement `0x2A37` (notify). Byte 0 = flags. If flags bit 0 = 0, HR is a **uint8** in byte 1; if it is 1, HR is a **uint16** in bytes 1–2. RR intervals may follow (ignore them for now).
- HRM-Pro / HRM-Dual / HRM 200 broadcast BLE. Some models allow only 1–2 BLE connections at once. If the strap won't show up, check whether a watch or phone is holding it.
- The strap goes to sleep when you're not wearing it. Wet the contacts and put it on before scanning.

### 4.4 Zwift Click: Zwift's own protocol (**needs testing, not verified here**)
Collected from open-source community projects, *not* from your install. Check each point with LightBlue before relying on it:
- Advertises Zwift's 16-bit service UUID, believed to be `0xFC82`.
- Custom service `00000001-19CA-4651-86E5-FA29DCDD09D1` with:
  - `00000002-19CA-…` notify: button events
  - `00000003-19CA-…` write: commands
  - `00000004-19CA-…` indicate: responses
- Handshake: enable notify/indicate, then write the ASCII bytes **`RideOn`** (`52 69 64 65 4F 6E`) to `…0003`. The Click answers with `RideOn…`, then sends button-state messages (protobuf-encoded) on `…0002`, roughly every keypress.
- Firmware versions differ: newer **Click v2** firmware may need a different handshake or encryption. Reference projects to study: **BikeControl / SwiftControl** (jonasbark, GitHub), **qdomyos-zwift**, **zwiftplay** (ajchellew).
- **Fallbacks if Click is a pain:** keyboard keys or on-screen +/- buttons work from day one, and a cheap Bluetooth media remote also works.

## 5. Recommended tech stack

**Swift + SwiftUI + CoreBluetooth**, as a native Mac app in Xcode.
- CoreBluetooth is Apple's own Bluetooth framework, which makes it the most reliable option on macOS. Permission handling is clean.
- No third-party dependencies. Swift Charts draws the live power graph.
- Can be packaged as a normal `.app` in the Dock.

Alternative if Swift feels heavy: Python + `bleak` (also cross-platform, so it could run on this Windows PC too). It is quicker to hack on, but Mac permissions, packaging and the UI are clunkier.

## 6. App architecture (simple)

```
TrainerApp
├─ BLE/
│  ├─ BluetoothManager    scan, connect, reconnect by saved UUID
│  ├─ FTMSTrainer         parses 0x2AD2, sends ERG commands to 0x2AD9
│  ├─ HeartRateMonitor    parses 0x2A37
│  └─ ZwiftClick          handshake and button events → +/- actions
├─ Workout/
│  ├─ ZWOParser           .zwo XML → list of segments
│  └─ WorkoutPlayer       timer; works out target watts each second (FTP × %)
├─ Recording/
│  ├─ RideRecorder        1 Hz samples: time, power, cadence, HR, target
│  └─ FITExporter         writes a .fit file for Strava or Garmin
└─ UI/
   ├─ DevicesView         pair the Hub, HR strap and Click
   ├─ RideView            big numbers: power / target / cadence / HR / time; chart
   └─ WorkoutPickerView   choose a .zwo or "Free ERG" (set the watts by hand)
```

### `.zwo` elements to support (from your files and the Zwift format)
- `SteadyState Duration Power`
- `IntervalsT Repeat OnDuration OffDuration OnPower OffPower`
- `Warmup` / `Cooldown` / `Ramp Duration PowerLow PowerHigh` (linear ramp)
- `FreeRide Duration` (ERG off)
- Optional `Cadence` attribute (show only)
- Power values are fractions of FTP. `0.65` = 65% FTP.
- Note: in `50_Min_w__Intervals.zwo` the "On" step is 54% and the "Off" step is 103%, the opposite of the usual order. The parser should follow the file exactly.

### Click / +/- behaviour (like Zwift)
- **Free ERG:** each press = ±5 W (adjustable)
- **Workout:** each press = ±1% intensity applied to the whole workout (the "bias" Zwift shows)

## 7. Build phases (each one ends with something you can ride)

| Phase | Build | Done when |
|---|---|---|
| 0 | Install Xcode. Use LightBlue to see the Hub, HR strap and Click; write down their actual services | All 3 devices visible, §4 UUIDs confirmed |
| 1 | Connect to the Hub, show live power and cadence | Numbers move when you pedal |
| 2 | Free ERG: set watts, with on-screen and keyboard +/- | Resistance changes when you change the target |
| 3 | Heart rate strap | HR on screen |
| 4 | Zwift Click | Pressing +/- changes the target |
| 5 | Workout player: load `.zwo`, FTP setting, segment timeline, ramps, bias | Ride "Zone 2 for 2" start to finish |
| 6 | Recording + FIT export | Upload a ride to Strava and see it |
| 7 | Polish: auto-reconnect, ERG spiral protection, keep awake, workout chart, ride history | Daily driver |

## 8. To-do before or while starting on the Mac
- [ ] Copy this folder to the Mac
- [ ] Find your current **FTP** (Zwift profile or Strava)
- [ ] Note your exact Garmin HR strap model
- [ ] Note your Click model (original Click or Click v2) and that its battery is OK
- [ ] Install Xcode and LightBlue
- [ ] Quit Zwift and Zwift Companion before each test session
- [ ] When starting the coding session on the Mac, tell Claude: "Read GAME_PLAN_AND_NOTES.md and start Phase 0/1"
