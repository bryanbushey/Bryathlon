import Foundation
import TrainerCore

let limeRockLayout = CourseLayout(course: .limeRock)

var failures = 0
var count = 0
func check(_ ok: @autoclosure () -> Bool, _ what: String, line: Int = #line) {
    count += 1
    if !ok() { failures += 1; print("FAIL line \(line): \(what)") }
}

// Indoor Bike Data: flags 0x0044 = speed (bit0=0), cadence (bit2), power (bit6)
do {
    let p = IndoorBikeData.parse(Data([0x44, 0x00, 0xB2, 0x0C, 0xB4, 0x00, 0xC8, 0x00]))!
    check(p.speedKmh == 32.5, "speed 32.5")
    check(p.cadenceRpm == 90, "cadence 90")
    check(p.powerW == 200, "power 200")
    check(p.averageSpeedKmh == nil, "no avg speed")
}
// More Data bit set: no speed
do {
    let p = IndoorBikeData.parse(Data([0x45, 0x00, 0xAA, 0x00, 0x96, 0x00]))!
    check(p.speedKmh == nil, "speed absent")
    check(p.cadenceRpm == 85, "cadence 85")
    check(p.powerW == 150, "power 150")
}
// Field offsets with distance (uint24) and HR
do {
    let p = IndoorBikeData.parse(Data([0x54, 0x02, 0xE8, 0x03, 0x64, 0x00, 0x10, 0x27, 0x00, 0xFA, 0x00, 0x8C]))!
    check(p.speedKmh == 10, "speed 10")
    check(p.cadenceRpm == 50, "cadence 50")
    check(p.totalDistanceM == 10000, "distance 10000")
    check(p.powerW == 250, "power 250")
    check(p.heartRateBpm == 140, "hr 140")
}
// Negative power, truncated packet, missing flags
do {
    check(IndoorBikeData.parse(Data([0x41, 0x00, 0xFF, 0xFF]))?.powerW == -1, "power -1")
    let cut = IndoorBikeData.parse(Data([0x45, 0x00, 0xAA, 0x00]))!
    check(cut.cadenceRpm == 85 && cut.powerW == nil, "truncated keeps cadence")
    check(IndoorBikeData.parse(Data([0x44])) == nil, "1 byte -> nil")
}
// Control point commands and responses
check(ControlPointCommand.requestControl.bytes == Data([0x00]), "request control")
check(ControlPointCommand.startOrResume.bytes == Data([0x07]), "start")
check(ControlPointCommand.setTargetPower(watts: 200).bytes == Data([0x05, 0xC8, 0x00]), "200 W")
check(ControlPointCommand.setTargetPower(watts: 300).bytes == Data([0x05, 0x2C, 0x01]), "300 W")
check(ControlPointCommand.stop.bytes == Data([0x08, 0x01]), "stop")
check(ControlPointCommand.pause.bytes == Data([0x08, 0x02]), "pause")
check(ControlPointResponse.parse(Data([0x80, 0x05, 0x01]))?.result == .success, "response success")
check(ControlPointResponse.parse(Data([0x80, 0x05, 0x05]))?.result == .controlNotPermitted, "response not permitted")
check(ControlPointResponse.parse(Data([0x05, 0x01, 0x01])) == nil, "not a response")
// Other parsers
check(PowerRange.parse(Data([0x00, 0x00, 0xDC, 0x05, 0x01, 0x00])) == PowerRange(minW: 0, maxW: 1500, stepW: 1), "power range")
do {
    let f = MachineFeatures.parse(Data([0x02, 0x40, 0, 0, 0x08, 0, 0, 0]))!
    check(f.cadenceSupported && f.powerMeasurementSupported && f.powerTargetSupported && !f.simulationSupported, "features")
}
check(HeartRateMeasurement.parse(Data([0x00, 0x48])) == 72, "hr uint8")
check(HeartRateMeasurement.parse(Data([0x01, 0x2C, 0x01])) == 300, "hr uint16")
do {
    var avg = RollingAverage(window: 3)
    _ = avg.add(100, at: 0); _ = avg.add(200, at: 1)
    check(avg.add(300, at: 2) == 200, "avg 200")
    check(avg.add(300, at: 4) == 300, "old samples drop")
}

// Control queue: one write at a time, newest target wins
do {
    var q = ControlQueue()
    check(q.enqueue(.requestControl) == .requestControl, "first write goes out")
    check(q.enqueue(.startOrResume) == nil, "second waits")
    check(q.enqueue(.setTargetPower(watts: 150)) == nil, "target waits")
    check(q.enqueue(.setTargetPower(watts: 160)) == nil, "target coalesces")
    check(q.pending == [.startOrResume, .setTargetPower(watts: 160)], "pending has newest target only")
    check(q.complete() == .startOrResume, "start after control")
    check(q.complete() == .setTargetPower(watts: 160), "then target")
    check(q.complete() == nil && q.inFlight == nil, "queue drains")
    check(q.enqueue(.setTargetPower(watts: 170)) == .setTargetPower(watts: 170), "idle queue writes at once")
    q.reset()
    check(q.inFlight == nil && q.pending.isEmpty, "reset clears")
}
// Machine status
check(MachineStatus.describe(Data([0x08, 0xC8, 0x00])) == "Target power 200 W", "status target power")
check(MachineStatus.describe(Data([0xFF])) == "Control lost", "status control lost")
check(MachineStatus.describe(Data([0x02, 0x02])) == "Paused", "status paused")

// Zwift Click
check(ClickMessage.parse(Data("RideOn".utf8) + Data([0x01, 0x03])) == .rideOn(extra: Data([0x01, 0x03])), "rideOn reply")
check(ClickMessage.parse(Data([0x37, 0x08, 0x00, 0x10, 0x01])) == .buttons(plus: true, minus: false), "plus pressed")
check(ClickMessage.parse(Data([0x37, 0x08, 0x01, 0x10, 0x00])) == .buttons(plus: false, minus: true), "minus pressed")
check(ClickMessage.parse(Data([0x37, 0x08, 0x01, 0x10, 0x01])) == .buttons(plus: false, minus: false), "released")
check(ClickMessage.parse(Data([0x19, 0x08, 0x55])) == .battery(percent: 85), "battery")
check(ClickMessage.parse(Data([0x15])) == .keepAlive, "keep alive")
check(ClickMessage.parse(Data([0x23, 0x08, 0x01])) == .unknown(type: 0x23), "unknown type")
check(Protobuf.varintFields(Data([0x08, 0xAC, 0x02, 0x12, 0x02, 0xFF, 0xFF, 0x18, 0x05])) == [1: 300, 3: 5], "protobuf skips bytes field")
do {
    var d = ClickPressDetector()
    check(d.update(plus: true, minus: false) == [.plus], "press fires")
    check(d.update(plus: true, minus: false) == [], "hold does not repeat")
    check(d.update(plus: false, minus: false) == [], "release silent")
    check(d.update(plus: true, minus: true) == [.plus, .minus], "both")
}

// Workouts: .zwo parsing
do {
    let xml = """
    <workout_file><author>me</author><name>Test</name><workout>
      <Warmup Duration="600" PowerLow="0.25" PowerHigh="0.75" Cadence="85"/>
      <IntervalsT Repeat="2" OnDuration="60" OffDuration="30" OnPower="1.2" OffPower="0.5"/>
      <FreeRide Duration="120"/>
      <SteadyState Duration="300" Power="0.65"><textevent timeoffset="10" message="hi"/></SteadyState>
      <Cooldown Duration="300" PowerLow="0.7" PowerHigh="0.3"/>
    </workout></workout_file>
    """
    let w = try! ZWOParser.parse(Data(xml.utf8))
    check(w.name == "Test" && w.author == "me", "name/author")
    check(w.segments.count == 1 + 4 + 1 + 1 + 1, "interval expansion")
    check(w.segments[0] == WorkoutSegment(duration: 600, kind: .ramp(from: 0.25, to: 0.75), cadence: 85), "warmup")
    check(w.segments[1].kind == .steady(1.2) && w.segments[2].kind == .steady(0.5), "on then off")
    check(w.segments[5].kind == .freeRide, "free ride")
    check(w.segments[7].kind == .ramp(from: 0.7, to: 0.3), "cooldown keeps file order")
    check(w.totalDuration == 600 + 180 + 120 + 300 + 300, "total duration")
    check(w.position(at: 300)?.ftpFraction == 0.5, "ramp midpoint")
    check(w.position(at: 0)?.ftpFraction == 0.25, "ramp start")
    check(w.position(at: 600)?.index == 1 && w.position(at: 600)?.ftpFraction == 1.2, "second segment")
    check(w.position(at: 800)?.ftpFraction == nil && w.position(at: 800)?.index == 5, "free ride has no target")
    check(w.position(at: Double(w.totalDuration)) == nil, "finished")
    check(abs((w.position(at: 1100)?.segmentRemaining ?? 0) - 100) < 0.001, "segment remaining")
    check(Workout.watts(fraction: 0.65, ftp: 200, biasPercent: 0) == 130, "65% of 200")
    check(Workout.watts(fraction: 1.0, ftp: 200, biasPercent: 3) == 206, "bias +3%")
    check((try? ZWOParser.parse(Data("<foo/>".utf8))) == nil, "not a workout")
}
// Every real workout file parses, and the reversed one keeps its order
do {
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../workouts").standardized
    let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "zwo" } ?? []
    check(files.count == 10, "found 10 workout files (got \(files.count))")
    for f in files {
        check((try? ZWOParser.load(f)) != nil, "parses \(f.lastPathComponent)")
    }
    if let z2 = try? ZWOParser.load(dir.appendingPathComponent("Zone_2_for_2.zwo")) {
        check(z2.name == "Zone 2 for 2" && z2.totalDuration == 7200, "Zone 2 for 2 is 2 h")
    }
    if let w = try? ZWOParser.load(dir.appendingPathComponent("50_Min_w__Intervals.zwo")) {
        check(w.segments[0].kind == .steady(0.53917944) && w.segments[1].kind == .steady(1.0315808), "file order: 54% then 103%")
        check(w.totalDuration == 6 * 460 + 240, "50 min intervals total")
    }
}

// Virtual speed (test rider)
do {
    var bike = VirtualBike(riderKg: 93, heightCm: 178)
    let steady = bike.steadySpeed(watts: 200) * 3.6
    check(steady > 30 && steady < 35, "200 W steady ≈ 32 km/h (got \(steady))")
    check(bike.steadySpeed(watts: 0) == 0, "no power, no speed")
    for _ in 0..<300 { bike.step(watts: 200, dt: 1) }
    check(abs(bike.speedMps * 3.6 - steady) < 0.3, "momentum converges to steady speed")
    check(bike.distanceM > 2000 && bike.distanceM < 2800, "5 min at 200 W ≈ 2.4 km (got \(bike.distanceM))")
    let before = bike.speedMps
    bike.step(watts: 0, dt: 5)
    check(bike.speedMps < before && bike.speedMps > before * 0.5, "coasting slows gradually")
    for _ in 0..<600 { bike.step(watts: 0, dt: 1) }
    check(bike.speedMps < 0.5, "eventually stops")
}
// Cycling power (Garmin Rally) and crank cadence
do {
    // flags 0x0021: balance (bit0) + crank data (bit5); power 250; balance 50; revs 100; time 2048
    let m = CyclingPowerMeasurement.parse(Data([0x21, 0x00, 0xFA, 0x00, 0x32, 0x64, 0x00, 0x00, 0x08]))!
    check(m.powerW == 250 && m.crankRevolutions == 100 && m.lastCrankEventTime == 2048, "CPS parse")
    check(CyclingPowerMeasurement.parse(Data([0x00, 0x00, 0x2C, 0x01]))?.powerW == 300, "CPS power only")
    var c = CrankCadence()
    _ = c.update(revs: 65535, eventTime: 64512, now: 0)
    check(abs(c.update(revs: 1, eventTime: 341, now: 1.3) - 90) < 0.1, "cadence across wrap: 2 revs in 1365/1024 s = 90 rpm")
    check(c.update(revs: 1, eventTime: 341, now: 5) == 0, "no crank events -> 0 rpm")
}
// Workout builder -> .zwo -> parser round trip
do {
    let blocks = [BuilderBlock.Preset.warmup.block, BuilderBlock.Preset.intervals.block,
                  BuilderBlock(.steady(duration: 300, power: 0.81)), BuilderBlock.Preset.freeRide.block,
                  BuilderBlock.Preset.cooldown.block]
    let xml = ZWOWriter.xml(name: "Tom & Jerry <test>", description: "d", author: "B", blocks: blocks)
    let w = try! ZWOParser.parse(Data(xml.utf8))
    check(w.name == "Tom & Jerry <test>", "name escapes round trip")
    check(w.segments == blocks.flatMap(\.segments), "segments round trip")
    check(w.totalDuration == blocks.reduce(0) { $0 + $1.duration }, "duration round trip")
    check(w.segments.last?.kind == .ramp(from: 0.75, to: 0.25), "cooldown goes down")
    check(ZWOWriter.fileName(for: "My  Workout!") == "My_Workout.zwo", "file name")
}
// FIT: decode with an independent walker and check the structure
do {
    let t0 = Date(timeIntervalSince1970: 1_797_000_000)
    var bike = VirtualBike(riderKg: 93, heightCm: 178)
    let samples = (0..<600).map { i -> RideSample in
        bike.step(watts: 200, dt: 1)
        return RideSample(time: t0.addingTimeInterval(Double(i)), powerW: 200, cadenceRpm: 90,
                          heartRateBpm: i % 2 == 0 ? 140 : nil, speedMps: bike.speedMps, distanceM: bike.distanceM,
                          altitudeM: Course.sandline.elevation(at: bike.distanceM))
    }
    let bytes = [UInt8](FITWriter.encode(samples: samples))
    check(bytes.count > 600 * 16, "FIT size")
    check(bytes[0] == 14 && Array(bytes[8..<12]) == Array(".FIT".utf8), "FIT header")
    check(FITWriter.crc(Array(bytes[0..<14])) == 0, "header CRC")
    check(FITWriter.crc(bytes) == 0, "file CRC")
    let dataSize = Int(bytes[4]) | Int(bytes[5]) << 8 | Int(bytes[6]) << 16 | Int(bytes[7]) << 24
    check(dataSize == bytes.count - 16, "data size in header")
    // Walk messages
    var i = 14, defs: [Int: (global: Int, size: Int)] = [:], counts: [Int: Int] = [:], ok = true
    var firstRecordPower = -1, lastDistance = -1, lastAltitudeRaw = -1
    while i < 14 + dataSize {
        let h = bytes[i]; i += 1
        if h & 0x80 != 0 { ok = false; break }
        let local = Int(h & 0x0F)
        if h & 0x40 != 0 {
            let global = Int(bytes[i + 2]) | Int(bytes[i + 3]) << 8
            let n = Int(bytes[i + 4]); i += 5
            var size = 0
            for f in 0..<n { size += Int(bytes[i + f * 3 + 1]) }
            i += n * 3
            defs[local] = (global, size)
        } else {
            guard let d = defs[local] else { ok = false; break }
            counts[d.global, default: 0] += 1
            if d.global == 20 {
                if firstRecordPower < 0 { firstRecordPower = Int(bytes[i + 4]) | Int(bytes[i + 5]) << 8 }
                // record layout: time 0-3, power 4-5, cadence 6, hr 7, speed 8-9, distance 10-13
                lastAltitudeRaw = Int(bytes[i + 14]) | Int(bytes[i + 15]) << 8
                lastDistance = Int(bytes[i + 10]) | Int(bytes[i + 11]) << 8 | Int(bytes[i + 12]) << 16 | Int(bytes[i + 13]) << 24
            }
            i += d.size
        }
    }
    check(ok && i == 14 + dataSize, "FIT messages walk cleanly to the end")
    check(counts[20] == 600, "600 records")
    check(counts[0] == 1 && counts[21] == 2 && counts[19] == 1 && counts[18] == 1 && counts[34] == 1,
          "file_id, 2 events, lap, session, activity")
    check(firstRecordPower == 200, "record power field")
    check(lastDistance == Int((samples.last!.distanceM * 100).rounded()), "record distance field")
    check(lastAltitudeRaw == Int((((samples.last!.altitudeM ?? 0) + 500) * 5).rounded()), "record altitude field")
    check(FITWriter.encode(samples: []).isEmpty, "no samples -> no file")
}

// Route map: each course's laps land on the real-world map, and the file carries them as a virtual ride.
do {
    /// Record positions (degrees) plus the session's sport and sub-sport, read back from the file's own definitions.
    func readBack(_ data: Data) -> (positions: [GeoPoint?], sport: Int, subSport: Int) {
        let b = [UInt8](data)
        var i = 14, defs: [UInt8: (global: Int, fields: [(num: UInt8, size: Int)])] = [:]
        var positions: [GeoPoint?] = [], sport = -1, sub = -1
        while i < b.count - 2 {
            let h = b[i]; i += 1
            if h & 0x40 != 0 {
                let n = Int(b[i + 4])
                defs[h & 0x0F] = (Int(b[i + 2]) | Int(b[i + 3]) << 8, (0..<n).map { (b[i + 5 + $0 * 3], Int(b[i + 6 + $0 * 3])) })
                i += 5 + n * 3
            } else {
                let d = defs[h & 0x0F]!
                var v: [UInt8: UInt32] = [:]
                for f in d.fields { v[f.num] = (0..<f.size).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * UInt32($1)) }; i += f.size }
                if d.global == 20 {
                    func deg(_ n: UInt8) -> Double? {
                        guard let r = v[n], r != 0x7FFF_FFFF else { return nil }
                        return Double(Int32(bitPattern: r)) * 180 / 2_147_483_648
                    }
                    if let la = deg(0), let lo = deg(1) { positions.append(GeoPoint(la, lo)) } else { positions.append(nil) }
                }
                if d.global == 18 { sport = Int(v[5] ?? 0); sub = Int(v[6] ?? 0) }
            }
        }
        return (positions, sport, sub)
    }
    func metres(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        hypot((a.latitude - b.latitude) * 111_200, (a.longitude - b.longitude) * 111_320 * cos(a.latitude * .pi / 180))
    }
    // Real spots, looked up in OpenStreetMap independently of the map data: start line, then the lap's extent.
    let places: [(Course, ClosedRange<Double>, ClosedRange<Double>)] = [
        (.limeRock, 41.924...41.931, -73.390 ... -73.377), (.nordschleife, 50.32...50.39, 6.92...7.01),
        (.sandline, 41.02...41.10, -118.85 ... -118.75)]
    for (c, lats, lons) in places {
        let l = CourseLayout(course: c), t0 = Date(timeIntervalSince1970: 1_797_000_000)
        let n = Int(c.lapLengthM / 9)
        let ride = (0...n).map { RideSample(time: t0.addingTimeInterval(Double($0)), powerW: 200, cadenceRpm: 90, heartRateBpm: 140,
                                            speedMps: 9, distanceM: Double($0) * 9, position: l.coordinate(at: Double($0) * 9)) }
        let fit = FITWriter.encode(samples: ride)
        if let dir = ProcessInfo.processInfo.environment["FIT_OUT"] { try? fit.write(to: URL(fileURLWithPath: "\(dir)/\(c.id).fit")) }
        let r = readBack(fit), p = r.positions.compactMap { $0 }
        check(p.count == ride.count, "\(c.id): every record has a position")
        check(p.allSatisfy { lats.contains($0.latitude) && lons.contains($0.longitude) }, "\(c.id): lap is where the place is")
        check(zip(p, p.dropFirst()).allSatisfy { metres($0, $1) < 9.6 }, "\(c.id): no jumps along the lap")
        check(metres(p[0], p[p.count - 1]) < 25, "\(c.id): the lap closes")
        check(r.sport == 2 && r.subSport == 58, "\(c.id): cycling, virtual activity")
    }
    let bare = readBack(FITWriter.encode(samples: [RideSample(time: Date(), powerW: 1, cadenceRpm: 1, heartRateBpm: 1, speedMps: 1, distanceM: 1)]))
    check(bare.positions == [nil], "no positions -> no map fields")
}

// MARK: Course
do {
    let c = Course.sandline
    check(abs(c.lapLengthM - 17_200) < 1, "Sandline lap length")
    check(c.gainM > 15 && c.gainM < 25, "Sandline climbing ~20 m (got \(Int(c.gainM)))")
    check(abs(c.elevation(at: 0) - c.elevation(at: c.lapLengthM - 0.01)) < 0.1, "loop closes")
    check(c.points.indices.dropFirst().allSatisfy { abs(c.grade(at: c.points[$0 - 1].distanceM + 1)) < 0.03 }, "grades gentle (<3%)")
    check(c.lap(0) == 1 && c.lap(17_300) == 2 && abs(c.lapPosition(17_300) - 100) < 0.01, "laps wrap")
    let hill = Course(id: "t", name: "t", summary: "", points: [.init(0, 0), .init(1000, 50), .init(2000, 0)])
    check(abs(hill.grade(at: 500) - 0.05) < 1e-9 && abs(hill.grade(at: 1500) + 0.05) < 1e-9, "grade up/down")
    check(abs(hill.elevation(at: 2500) - 25) < 1e-9, "elevation wraps into next lap")

    var flatB = VirtualBike(riderKg: 93, heightCm: 178), up = flatB, down = flatB, still = flatB
    for _ in 0..<300 { flatB.step(watts: 200, dt: 1); up.step(watts: 200, dt: 1, grade: 0.04); down.step(watts: 0, dt: 1, grade: -0.04) }
    check(up.speedMps < flatB.speedMps * 0.6, "4% climb is much slower")
    check(down.speedMps > 10, "coasting down 4% picks up speed (\(down.speedMps))")
    still.step(watts: 0, dt: 5, grade: 0)
    check(still.speedMps == 0 && still.distanceM == 0, "no power on the flat stays still")
}

// MARK: Course layout
do {
    let l = CourseLayout(course: .sandline)
    check(abs(Double(l.count) * l.spacing - 17_200) < 10, "layout covers the lap")
    var len = 0.0
    for i in 0..<l.count { let j = (i + 1) % l.count; len += hypot(l.xs[j] - l.xs[i], l.zs[j] - l.zs[i]) }
    check(abs(len - 17_200) < 60, "layout perimeter ≈ lap length (\(Int(len)))")
    let p0 = l.pose(at: 0), pEnd = l.pose(at: 17_199.9)
    check(hypot(p0.x - pEnd.x, p0.z - pEnd.z) < 10, "layout closes")
    let a = l.pose(at: 1000), b = l.pose(at: 1010)
    check(abs(hypot(b.x - a.x, b.z - a.z) - 10) < 0.5, "10 m along the road moves ~10 m")
    let fwd = atan2(b.x - a.x, b.z - a.z)
    check(abs(remainder(fwd - a.heading, 2 * .pi)) < 0.1, "heading points along travel")
    var maxTurn = 0.0
    for m in stride(from: 0.0, to: 2400, by: 0.15) {   // one frame at 9 m/s
        let l2 = limeRockLayout
        maxTurn = max(maxTurn, abs(remainder(l2.pose(at: m + 0.15).heading - l2.pose(at: m).heading, 2 * .pi)))
    }
    check(maxTurn * 180 / .pi < 0.6, "corners turn smoothly (\(maxTurn * 180 / .pi) deg in a frame)")
    let r = l.pose(at: 1000, lateral: 3)
    check(abs(hypot(r.x - a.x, r.z - a.z) - 3) < 1e-6, "lateral offset distance")
    let b0 = l.bounds
    check(b0.maxX - b0.minX > 3000 && b0.maxZ - b0.minZ > 3000, "loop is a real loop, not a line")
}

// MARK: Strava
do {
    let u = StravaAPI.authorizeURL(clientID: "12345", redirectURI: "http://localhost:53682/exchange", state: "abc")
    let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    check(u.host == "www.strava.com" && u.path == "/oauth/authorize", "authorize URL host/path")
    check(q["client_id"] == "12345" && q["response_type"] == "code" && q["state"] == "abc"
          && q["redirect_uri"] == "http://localhost:53682/exchange" && q["scope"]?.contains("activity:write") == true,
          "authorize URL query")

    let cb = StravaAPI.callbackParameters(requestLine: "GET /exchange?state=abc&code=f00d&scope=read,activity:write HTTP/1.1")
    check(cb["code"] == "f00d" && cb["state"] == "abc", "callback code/state")
    check(StravaAPI.callbackParameters(requestLine: "GET /exchange?state=abc&error=access_denied HTTP/1.1")["error"] == "access_denied",
          "callback error")
    check(StravaAPI.callbackParameters(requestLine: "garbage").isEmpty, "bad request line")

    let ex = StravaAPI.tokenExchange(clientID: "12345", secret: "s&cret", code: "f00d")
    let exBody = String(data: ex.httpBody ?? Data(), encoding: .utf8) ?? ""
    check(ex.httpMethod == "POST" && exBody.contains("grant_type=authorization_code") && exBody.contains("client_secret=s%26cret"),
          "token exchange form (escaped)")
    let rf = String(data: StravaAPI.tokenRefresh(clientID: "1", secret: "s", refreshToken: "r1").httpBody ?? Data(), encoding: .utf8) ?? ""
    check(rf.contains("grant_type=refresh_token") && rf.contains("refresh_token=r1"), "refresh form")

    let tok = try StravaTokens.parse(Data("""
    {"token_type":"Bearer","expires_at":1800000000,"expires_in":21600,"refresh_token":"r2","access_token":"a2",
     "athlete":{"id":1,"firstname":"Test","lastname":"Rider"}}
    """.utf8))
    check(tok == StravaTokens(accessToken: "a2", refreshToken: "r2", expiresAt: 1_800_000_000, athleteName: "Test Rider"), "token parse")
    check(!tok.needsRefresh(now: Date(timeIntervalSince1970: 1_799_000_000)), "token fresh")
    check(tok.needsRefresh(now: Date(timeIntervalSince1970: 1_799_999_900)), "token about to expire")
    do { _ = try StravaTokens.parse(Data(#"{"message":"Bad Request","errors":[]}"#.utf8)); check(false, "token error throws") }
    catch { check((error as? StravaError) == .api("Strava said: Bad Request"), "token error message") }
    do { _ = try StravaTokens.parse(Data(#"{"message":"Bad Request","errors":[{"resource":"RefreshToken","field":"refresh_token","code":"invalid"}]}"#.utf8)); check(false, "dead sign-in throws") }
    catch { check((error as? StravaError) == .signInExpired, "dead sign-in asks to connect again") }
    do { _ = try StravaUploadStatus.parse(Data(#"{"message":"Bad Request","errors":[{"resource":"Upload","field":"file","code":"empty"}]}"#.utf8)); check(false, "upload error throws") }
    catch { check(error.localizedDescription == "Strava said: Bad Request (Upload file empty)", "upload error says why") }

    let fit = Data([1, 2, 3, 0, 255])
    let up = StravaAPI.upload(fit: fit, fileName: "r.fit", name: "Ride \"1\"", description: "d", accessToken: "a2", boundary: "BB")
    let ub = up.httpBody ?? Data()
    check(up.value(forHTTPHeaderField: "Authorization") == "Bearer a2"
          && up.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=BB", "upload headers")
    check(ub.range(of: fit) != nil && ub.range(of: Data("name=\"data_type\"\r\n\r\nfit\r\n".utf8)) != nil
          && ub.range(of: Data("filename=\"r.fit\"".utf8)) != nil && ub.suffix(8) == Data("--BB--\r\n".utf8),
          "upload multipart body")
    check(ub.range(of: Data("name=\"sport_type\"\r\n\r\nVirtualRide\r\n".utf8)) != nil, "uploads as a Virtual Ride")
    check(ub.range(of: Data("name=\"trainer\"".utf8)) == nil, "no trainer tag: it hides the map")

    let s1 = try StravaUploadStatus.parse(Data(#"{"id":99,"external_id":"r.fit","error":null,"status":"Your activity is still being processed.","activity_id":null}"#.utf8))
    check(s1.id == 99 && !s1.isDone, "upload processing")
    let s2 = try StravaUploadStatus.parse(Data(#"{"id":99,"error":"","status":"Your activity is ready.","activity_id":4242}"#.utf8))
    check(s2.activityID == 4242 && s2.error == nil && s2.isDone, "upload ready")
    let s3 = try StravaUploadStatus.parse(Data(#"{"id":99,"error":"r.fit duplicate of activity 4242","status":"There was an error processing your activity.","activity_id":null}"#.utf8))
    check(s3.isDone && s3.error?.contains("duplicate") == true, "upload duplicate error")
} catch {
    check(false, "Strava checks threw \(error)")
}

// Lime Rock Park: real outline (OSM) + elevation (USGS)
do {
    let c = Course.limeRock
    check(abs(c.lapLengthM - 2414) < 0.01, "Lime Rock lap is 2414 m")
    check(Course.maps.contains { $0.id == "limerock" }, "Lime Rock offered in Select map")
    check((c.maxElevation - c.minElevation) > 12 && (c.maxElevation - c.minElevation) < 20, "Lime Rock about 16 m of relief")
    let grades = stride(from: 0.0, to: c.lapLengthM, by: 5).map { c.grade(at: $0) }
    check(grades.max()! < 0.13 && grades.min()! > -0.13, "Lime Rock grades within ±13% (the Uphill is steep)")
    check(grades.max()! > 0.02, "Lime Rock has a real climb")
    let l = CourseLayout(course: c)
    var per = 0.0
    for i in 0..<l.count { let j = (i + 1) % l.count; per += hypot(l.xs[j] - l.xs[i], l.zs[j] - l.zs[i]) }
    check(abs(per - 2414) < 25, "Lime Rock layout perimeter ≈ lap length (\(Int(per)) m)")
    check(hypot(l.xs[0] - l.xs[l.count - 1], l.zs[0] - l.zs[l.count - 1]) < 8, "Lime Rock layout closes")
    // Clockwise seen from above (x east, z south): shoelace area in (x, -z) is negative.
    var area = 0.0
    for i in 0..<l.count { let j = (i + 1) % l.count; area += l.xs[i] * -l.zs[j] - l.xs[j] * -l.zs[i] }
    check(area < 0, "Lime Rock runs clockwise")
    let b = l.bounds
    check((b.maxX - b.minX) > 500 && (b.maxX - b.minX) < 1500, "Lime Rock footprint about a kilometre across")
}

// Lime Rock surroundings: map features and the elevation grid
do {
    check(LimeRockScenery.buildings.count > 100, "Lime Rock buildings from the map")
    check(LimeRockScenery.roads.contains { $0.name == "Pit Lane" }, "Lime Rock pit lane mapped")
    let h = LimeRockTerrain.heights
    check(h.count == LimeRockTerrain.columns * LimeRockTerrain.rows, "Lime Rock terrain grid complete")
    check((h.min() ?? 0) > -10 && (h.max() ?? 0) > 150, "Lime Rock valley with ridges above the track")
    // Grid near the S/F line is close to the track's own elevation there.
    let i = Int((0 - LimeRockTerrain.originX) / LimeRockTerrain.cell), j = Int((0 - LimeRockTerrain.originZ) / LimeRockTerrain.cell)
    check(abs(Double(h[j * LimeRockTerrain.columns + i]) - Course.limeRock.elevation(at: 0)) < 6, "Lime Rock terrain lines up with the track")
}

// Nürburgring Nordschleife: OSM outline + RLP DGM1 elevation, woods and buildings
do {
    let c = Course.nordschleife
    check(abs(c.lapLengthM - 20_832) < 0.01, "Nordschleife lap is 20 832 m")
    check(Course.maps.contains { $0.id == "nordschleife" }, "Nordschleife offered in Select map")
    check(c.minElevation > 320 && c.minElevation < 350 && c.maxElevation > 610 && c.maxElevation < 640,
          "Nordschleife from Breidscheid (~335 m) to T13 (~625 m)")
    check(c.gainM > 400 && c.gainM < 650, "Nordschleife about 500 m of climbing a lap (\(Int(c.gainM)) m)")
    let grades = stride(from: 0.0, to: c.lapLengthM, by: 10).map { c.grade(at: $0) }
    check(grades.max()! > 0.1 && grades.max()! < 0.18 && grades.min()! > -0.14, "Nordschleife grades: steep but real")
    let l = CourseLayout(course: c)
    var per = 0.0, area = 0.0
    for i in 0..<l.count {
        let j = (i + 1) % l.count
        per += hypot(l.xs[j] - l.xs[i], l.zs[j] - l.zs[i]); area += l.xs[i] * -l.zs[j] - l.xs[j] * -l.zs[i]
    }
    check(abs(per - 20_832) < 120, "Nordschleife layout perimeter ≈ lap length (\(Int(per)) m)")
    check(area < 0, "Nordschleife runs clockwise")
    check(NordschleifeScenery.buildings.count > 1000, "Nordschleife buildings from the map")
    check(NordschleifeScenery.roads.contains { $0.name.contains("Sprintstrecke") }, "GP circuit mapped beside the Nordschleife")
    let t = NordschleifeTerrain.self
    check(t.heights.count == t.columns * t.rows && t.forest.count == t.heights.count, "Nordschleife terrain + woods grids complete")
    check(t.heights.max()! > 700, "Hohe Acht (747 m) is in the terrain")
    let mean = t.forest.reduce(0, +) / Float(t.forest.count)
    check(mean > 0.3 && mean < 0.8, "Nordschleife mostly wooded (\(Int(mean * 100))%)")
    let i = Int((0 - t.originX) / t.cell), j = Int((0 - t.originZ) / t.cell)
    check(abs(Double(t.heights[j * t.columns + i]) - c.elevation(at: 0)) < 6, "Nordschleife terrain lines up with the track")
}

// Simulation mode (hills on free rides)
check(ControlPointCommand.setSimulation(gradeHundredths: 550).bytes == Data([0x11, 0, 0, 0x26, 0x02, 40, 51]), "sim 5.5% grade")
check(ControlPointCommand.setSimulation(gradeHundredths: -300).bytes == Data([0x11, 0, 0, 0xD4, 0xFE, 40, 51]), "sim -3% grade")
check(SimulationGrade.hundredths(roadGrade: 0.08, feel: 0.5) == 400, "hill feel 50% halves the grade")
check(SimulationGrade.hundredths(roadGrade: 0.35, feel: 1) == 2000, "grade limited to 20%")
check(SimulationGrade.hundredths(roadGrade: -0.11, feel: 1) == -1100, "descents sent too")
do {
    var q = ControlQueue()
    _ = q.enqueue(.requestControl)
    _ = q.enqueue(.setSimulation(gradeHundredths: 100))
    _ = q.enqueue(.setSimulation(gradeHundredths: 250))
    check(q.pending == [.setSimulation(gradeHundredths: 250)], "only the newest grade waits")
}

// Zwift encryption: AES-CCM against RFC 3610 packet vector #1, then both ends of a handshake
do {
    func hex(_ s: String) -> Data { Data(stride(from: 0, to: s.count, by: 2).map { i in
        let a = s.index(s.startIndex, offsetBy: i); return UInt8(s[a..<s.index(a, offsetBy: 2)], radix: 16)! }) }
    let key = hex("C0C1C2C3C4C5C6C7C8C9CACBCCCDCECF"), nonce = hex("00000003020100A0A1A2A3A4A5")
    let plain = Data(0x08...0x1E), aad = Data(0...7)
    let sealed = AESCCM.seal(plain, key: key, nonce: nonce, aad: aad, tagLength: 8)
    check(sealed == hex("588C979A61C663D2F066D0C2C0F989806D5F6B61DAC38417E8D12CFDF926E0"), "AES-CCM matches RFC 3610")
    check(sealed.flatMap { AESCCM.open($0, key: key, nonce: nonce, aad: aad, tagLength: 8) } == plain, "AES-CCM opens")
    var app = ZwiftCrypto(), click = ZwiftCrypto()
    check(!app.accept(reply: ZwiftUUID.rideOn + Data([1, 3])), "plain reply has no key")
    check(app.accept(reply: ZwiftUUID.rideOn + Data([1, 3]) + click.publicKey) && click.agree(devicePublicKey: app.publicKey, appIsDevice: true), "keys agreed")
    let press = Data([0x37, 0x08, 0x00, 0x10, 0x01])
    let sent = click.seal(press, counter: 7)!
    check(app.open(sent).flatMap(ClickMessage.parse) == .buttons(plus: true, minus: false), "encrypted press read")
    check(app.open(press) == nil && app.open(sent.dropLast() + [sent.last! ^ 1]) == nil, "plain or damaged messages aren't decrypted")
}

// Group ride: 24-speed gearing, drafting
do {
    let g = Gearing.gears
    check(g.count == 24, "24 gears")
    check(zip(g, g.dropFirst()).allSatisfy { $1.ratio > $0.ratio }, "every shift goes the right way")
    check(g[0].label == "36 × 30" && g[23].label == "52 × 11" && abs(g[23].ratio - 4.727) < 0.001, "the Canyon's easiest and hardest gears")
    check(GapText.text(metres: -91.4, imperial: true) == "300 ft" && GapText.text(metres: 92, imperial: true) == "0.06 mi"
          && GapText.text(metres: 40, imperial: false) == "40 m" && GapText.text(metres: 1500, imperial: false) == "1.50 km", "gap in feet, then miles")
    var gear = Gearing(index: 23)
    check(!gear.shift(harder: true) && gear.number == 24, "can't shift past the hardest gear")
    gear = Gearing(index: 0)
    check(!gear.shift(harder: false) && gear.shift(harder: true) && gear.number == 2, "shifting moves one gear")
    let mid = Gearing(index: 10)
    let v90 = mid.speed(cadence: 90)
    check(abs(v90 - 90.0 / 60 * mid.gear.ratio * 2.105) < 1e-9, "gear speed from cadence")
    var b = VirtualBike(riderKg: 93, heightCm: 180, bikeKg: 8)
    b.draftFactor = 0.7
    func watts(_ g: Gearing, _ rpm: Double, road: Double = 8, grade: Double = 0) -> Double {
        g.targetPower(bike: b, roadSpeed: road, grade: grade, cadence: rpm)
    }
    check(watts(mid, 100) > watts(mid, 80), "spin faster = heavier")
    check(watts(Gearing(index: 15), 90) > watts(mid, 90), "harder gear = heavier")
    check(watts(mid, 85, grade: 0.04) > watts(mid, 85) * 2, "a climb is much heavier")
    check(watts(mid, 85, grade: -0.05) > watts(mid, 85) * 0.45, "descents never go slack")
    check(watts(mid, 0) > 10, "something to push against before the first pedal stroke")

    // Group ride at 1.7 W/kg on the flat, from a standstill at 85 rpm in the starting gear.
    var pacer = VirtualBike(riderKg: 93, heightCm: 180, bikeKg: 8)
    pacer.draftFactor = 0.82
    let pace = pacer.steadySpeed(watts: 1.7 * 93)
    let start = Gearing.closest(to: pace, cadence: 85)
    var asked = 0.0, at10 = 0.0
    for t in 0..<120 {
        asked = watts(start, 85, road: b.speedMps)
        if t == 10 { at10 = asked }
        b.step(watts: asked, dt: 1)
    }
    check(at10 > 120, "real resistance while getting up to speed (\(Int(at10)) W)")
    check(asked > 100 && asked < 1.7 * 93, "sitting in holds the pace for less than the pacer (\(Int(asked)) W)")
    check(abs(b.speedMps - pace) < 0.8, "the starting gear holds the pacer's speed at 85 rpm")

    check(Drafting.factor([]) == 1, "alone: full drag")
    let wheel = Drafting.factor([.init(ahead: 1, lateral: 0)])
    check(wheel < 0.72 && wheel > 0.6, "on a wheel saves about a third (\(wheel))")
    check(Drafting.factor([.init(ahead: 1, lateral: 3)]) > 0.95, "no draft from beside you")
    check(Drafting.factor([.init(ahead: -3, lateral: 0)]) > 0.97, "no draft from behind")
    let bunch = (0..<19).map { Drafting.Neighbour(ahead: Double($0 / 3) * 2 + 1, lateral: Double($0 % 3) - 1) }
    check(Drafting.factor(bunch) >= 0.5 && Drafting.factor(bunch) < wheel, "bunch saves more, at most half")

    var solo = VirtualBike(riderKg: 93, heightCm: 180, bikeKg: 9)
    var group = solo
    group.draftFactor = Drafting.factor(bunch)
    let vs = solo.steadySpeed(watts: 186), vg = group.steadySpeed(watts: 186)
    check(vg - vs > 0.6, "2 W/kg is faster in the group (\(Int(vs * 3.6)) vs \(Int(vg * 3.6)) km/h)")
    solo.draftFactor = 1
}

// Group ride gears on a simulated trainer in slope mode: wrong rider weight, unknown physical gear, a real flywheel.
do {
    for (kg, turn) in [(70.0, 5.1), (100.0, 7.5)] {
        var sim = GearSimulation()
        var bike = VirtualBike(riderKg: 93, heightCm: 180, bikeKg: 8)
        var gear = Gearing.closest(to: 9, cadence: 85)
        var v = 0.5 * turn, legs = 200.0, power = 0.0   // wheel speed; rider's steady effort in watts
        func ride(_ seconds: Int) -> (watts: Double, rpm: Double, needed: Double) {
            var needed = 0.0
            for k in 0..<(seconds * 20) {
                let rpm = v / turn * 60, dt = 0.05
                power = legs * min(1, rpm / 40)          // legs give what they give: nothing holds the wattage
                sim.observe(speedMps: v, cadence: rpm, watts: power, dt: dt)
                if k % 5 == 0 {
                    needed = gear.targetPower(bike: bike, roadSpeed: bike.speedMps, grade: 0, cadence: rpm)
                    _ = sim.slope(forWatts: needed, cadence: rpm)
                }
                let resist = kg * 9.81 * (Double(sim.sent) / 10_000 + 0.004) + 0.255 * v * v
                v = max(v + (power / max(v, 1) - resist) / 40 * dt, 0.5)
                bike.step(watts: power, dt: dt)
            }
            return (power, v / turn * 60, needed)
        }
        let easy = ride(90)
        check(abs(easy.needed - easy.watts) < 20, "gear weight right on a \(Int(kg)) kg trainer (\(Int(easy.needed)) vs \(Int(easy.watts)) W)")
        legs = 260
        let hard = ride(60)
        check(hard.rpm > easy.rpm + 3, "push harder = more watts and faster legs, not held like ERG (\(Int(easy.rpm)) to \(Int(hard.rpm)) rpm)")
        let before = sim.strength
        legs = 600; _ = ride(8); legs = 200; _ = ride(8)
        check(abs(sim.strength / before - 1) < 0.15, "a sprint doesn't change how the gear feels (\(before) to \(sim.strength))")
        legs = 260; _ = ride(40)
        _ = gear.shift(harder: true); _ = gear.shift(harder: true)
        let shifted = ride(60)
        check(shifted.rpm < hard.rpm - 3, "harder gear = slower, heavier legs (\(Int(hard.rpm)) to \(Int(shifted.rpm)) rpm)")
        print("slope gears, \(Int(kg)) kg trainer: 200 W \(Int(easy.rpm)) rpm, 260 W \(Int(hard.rpm)) rpm, +2 gears \(Int(shifted.rpm)) rpm, strength \(sim.strength)")
    }
}

// The Zwift Hub as measured: 1.5 s of nothing, then it eases to a new slope over 3 s. How long until a shift is felt?
do {
    func shiftTime(boosted: Bool) -> (seconds: Double, peak: Double, end: Double) {
        var sim = GearSimulation(), slope = 0.0, queue: [Int] = [], out: [Double] = []
        for k in 0..<(60 * 20) {
            let dt = 0.05, v = 6.5
            sim.observe(speedMps: v, cadence: 75, watts: nil, dt: dt)
            var want = sim.sent
            if k == 600 { sim.shifted() }
            if k % 5 == 0 { want = sim.slope(forWatts: k < 600 ? 150 : 300, cadence: 75) }
            if !boosted { want = k < 600 ? 60 : 310 }
            queue.append(want)
            if queue.count > 30 { slope += (Double(queue.removeFirst()) - slope) * dt / 3 }
            if k >= 599 { out.append(slope) }
        }
        let a = out[0], b = out.last!
        return (Double(out.firstIndex { ($0 - a) / (b - a) > 0.8 }!) * 0.05, (out.max()! - a) / (b - a), b)
    }
    let plain = shiftTime(boosted: false), quick = shiftTime(boosted: true)
    print(String(format: "shift felt (80%%) after %.1f s, was %.1f s; overshoot %.0f%%", quick.seconds, plain.seconds, (quick.peak - 1) * 100))
    check(quick.seconds < plain.seconds - 2.5, "shifts arrive sooner")
    check(quick.peak < 1.05, "and don't overshoot at the pedals")
}

// The group ride's guest star hunting riders at 1.5 to 3 W/kg: flat, then rolling, then a pause.
do {
    for (wkg, hilly) in [(2.0, false), (2.0, true), (1.5, false), (3.0, false), (3.0, true)] {
        var prey = VirtualBike(riderKg: 93, heightCm: 180, bikeKg: 8), star = StarRider()
        prey.draftFactor = 0.75
        var p = 0.0, s = StarRider.lair, strikes = 0, passes = 0, best = 0.0, low = 0.0, peak = 0.0, was = star.phase, seen = false, attacked = false
        func grade(_ m: Double) -> Double { hilly ? 0.05 * sin(m / 250) : 0 }
        for _ in 0..<(40 * 60 * 20) {
            let v = prey.step(watts: wkg * 93, dt: 0.05, grade: grade(p)), before = s - p
            p = prey.distanceM
            s += star.step(dt: 0.05, gap: s - p, preySpeed: v, preyWatts: wkg * 93, grade: grade(s), moving: true)
            if star.phase != was { if star.phase == .striking { strikes += 1 }; was = star.phase }
            if star.phase == .attacking { attacked = true }
            if star.phase == .striking, before <= 0, s > p { passes += 1 }
            if star.phase == .lurking, s >= p { seen = true }
            best = max(best, s - p); low = min(low, s - p); if star.phase == .striking { peak = max(peak, star.watts) }
        }
        check(!seen, "star lurks behind you")
        check(!attacked, "no attack unless you chase")
        check(strikes >= 3 && passes >= 3, "star hunts again and again (\(strikes) strikes, \(passes) passes in 40 min)")
        // Over a crest he coasts away while you still climb, so the gap can stretch well past 200 m.
        check(best > (wkg > 2.5 ? 50 : 190) && best < 700, "star gets clear but not lost (\(Int(best)) m)")
        check(low > -150, "star never dropped (\(Int(low)) m)")
        check(abs(peak - 330) < 0.1, "star comes past at Zone 2 (\(Int(peak)) W)")
        for _ in 0..<(120 * 20) { _ = star.step(dt: 0.05, gap: 0, preySpeed: 0, preyWatts: 0, grade: 0, moving: false) }
        check(star.speedMps < 0.5, "star stops when the ride is paused (\(star.speedMps) m/s)")
        print("star vs \(wkg) W/kg, \(hilly ? "rolling" : "flat"): \(passes) passes in 40 min, up to \(Int(best)) m clear, furthest back \(Int(low)) m")
    }
}

// Chase him: 2 W/kg until he comes past, then 400 W to get on his wheel.
do {
    var prey = VirtualBike(riderKg: 93, heightCm: 180, bikeKg: 8), star = StarRider()
    prey.draftFactor = 0.75
    var p = 0.0, s = StarRider.lair, was = star.phase, inHunt = 0, most = 0, total = 0, time = 0.0, work = 0.0, peak = 0.0
    var length = 0.0, longest = 0.0, rest = 1e9, shortest = 1e9
    for _ in 0..<(60 * 60 * 20) {
        let w = s > p ? 400.0 : 186.0, v = prey.step(watts: w, dt: 0.05)
        p = prey.distanceM
        s += star.step(dt: 0.05, gap: s - p, preySpeed: v, preyWatts: w, grade: 0, moving: true)
        if star.phase == .attacking {
            if was != .attacking { inHunt += 1; total += 1; length = 0; shortest = min(shortest, rest) }
            length += 0.05; time += 0.05; work += star.watts * 0.05; peak = max(peak, star.watts); rest = 0
        } else { rest += 0.05 }
        if star.phase == .lurking { inHunt = 0 }
        most = max(most, inHunt); longest = max(longest, length); was = star.phase
    }
    check(total > 0, "chase him and he attacks (\(total) in an hour)")
    check(longest < 17.2 && most <= 3 && shortest >= 90, "attacks are short, limited and rested (\(longest) s, \(most) a hunt, \(Int(shortest)) s apart)")
    check(peak > 870 && peak <= 880 && abs(work / time - 645) < 10, "attack power (peak \(Int(peak)) W, average \(Int(work / time)) W)")
    print("star, chased at 400 W: \(total) attacks in an hour, at most \(most) a hunt, \(Int(longest)) s each, average \(Int(work / time)) W")
}

// Leaning into bends: upright on the straight and at a crawl, towards the inside of the turn, never past sliding.
do {
    let l = limeRockLayout
    var most = 0.0, wrong = 0
    for m in stride(from: 0.0, to: l.course.lapLengthM, by: 5) {
        let turn = remainder(l.pose(at: m + 8).heading - l.pose(at: m - 8).heading, 2 * .pi)
        let lean = l.lean(at: m, speed: 9)
        if turn * lean < 0 { wrong += 1 }
        most = max(most, abs(lean))
    }
    check(wrong == 0, "riders lean towards the inside of the bend")
    check(most > 0.15 && most < 0.40, "lean at 20 mph shows, but stays short of sliding")
    check(l.lean(at: 700, speed: 0) == 0, "no lean at a standstill")
    print("lean on Lime Rock at 9 m/s: up to \(Int(most * 180 / .pi)) degrees")
}

// The peloton: where everyone rides on the road.
do {
    func touching(_ a: Peloton.Rider, _ b: Peloton.Rider) -> Bool { abs(a.along - b.along) < 1.6 && abs(a.lateral - b.lateral) < 0.33 }
    // Left alone, the bunch is a teardrop: one in front, wide in the middle, one at the back, everyone apart.
    var pel = Peloton(you: 400, star: 360, seed: 3)
    var clash = 0, ends = 0.0, widest = 0.0
    for k in 0..<(300 * 20) {
        pel.step(dt: 0.05, pacerSpeed: 9, you: 400, youSpeed: 9, star: 360, starSpeed: 9, moving: true)
        let all = (pel.bunch + [pel.pacer]).sorted { $0.along > $1.along }
        for a in all.indices { for b in 0..<a where touching(all[a], all[b]) { clash += 1 } }
        if k % 100 == 0 { ends = max(ends, abs(all.first!.lateral - Peloton.line), abs(all.last!.lateral - Peloton.line)) }
        widest = max(widest, all.map(\.lateral).max()! - all.map(\.lateral).min()!)
    }
    check(clash < 20, "nobody in the bunch rides into anybody (\(clash) of 6000)")
    check(widest > 2.6 && widest < 5.5, "the bunch bulges in the middle (\(widest) m)")
    check(ends < 1.5, "and comes to a point at both ends (\(ends) m off the line)")

    // Two riders: he passes you wide, moves back in front, and you sit on his wheel.
    pel = Peloton(you: 400, star: 380, seed: 3)
    var star = 380.0, side = 9.0, jump = 0.0, last = pel.you.lateral
    for _ in 0..<(120 * 20) {
        let v = star < 403 ? 11.0 : 9.0
        star += (v - 9) * 0.05
        pel.step(dt: 0.05, pacerSpeed: 9, you: 400, youSpeed: 9, star: star, starSpeed: v, moving: true)
        if abs(star - 400) < 1.7 { side = min(side, abs(pel.star.lateral - pel.you.lateral)) }
        jump = max(jump, abs(pel.you.lateral - last)); last = pel.you.lateral
    }
    check(side > 0.6, "he passes beside you, not through you (\(side) m)")
    check(abs(pel.star.lateral - pel.you.lateral) < 0.1, "then you're on his wheel (\(pel.star.lateral - pel.you.lateral) m off)")
    check(jump < 0.07, "no sideways jumps")

    // Stopped: nobody slides sideways.
    let before = pel.you.lateral
    for _ in 0..<200 { pel.step(dt: 0.05, pacerSpeed: 0, you: 400, youSpeed: 0, star: 401, starSpeed: 0, moving: false) }
    check(pel.you.lateral == before, "nobody slides sideways while paused")
    print("peloton: \(String(format: "%.1f", widest)) m at its widest, passed at \(String(format: "%.2f", side)) m")
}

print(failures == 0 ? "All \(count) checks passed" : "\(failures) of \(count) checks FAILED")
exit(failures == 0 ? 0 : 1)
