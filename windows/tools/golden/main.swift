// Writes the course data the Windows version uses, and the Swift code's own answers for tests/core-test.js.
import Foundation
let dataDir = CommandLine.arguments[1], testDir = CommandLine.arguments[2]
func save(_ j: Any, _ p: String) { try! JSONSerialization.data(withJSONObject: j, options: [.sortedKeys]).write(to: URL(fileURLWithPath: p)) }
func bytes(_ d: Data) -> [Int] { d.map(Int.init) }
save(Course.all.map { c -> [String: Any] in
    var j: [String: Any] = ["id": c.id, "name": c.name, "summary": c.summary, "scenery": c.scenery.rawValue, "points": c.points.map { [$0.distanceM, $0.elevationM] }]
    if let o = c.outline { j["outline"] = o.map { [$0.x, $0.z] } }
    if let k = c.credit { j["credit"] = k }
    if let o = c.origin { j["origin"] = [o.latitude, o.longitude] }
    return j
}, dataDir + "/courses.json")
var g: [String: Any] = [:]
g["course"] = Course.maps.map { c -> [String: Any] in
    let l = CourseLayout(course: c)
    return ["id": c.id, "gain": c.gainM, "scale": l.outlineScale, "count": l.count, "at": (0..<60).map { i -> [Double] in
        let m = Double(i) * 731.7 - 900, p = l.pose(at: m, lateral: 1.3), k = l.coordinate(at: m)!
        return [m, p.x, p.y, p.z, p.heading, c.grade(at: m), l.lean(at: m, speed: 11), k.latitude, k.longitude, Double(c.lap(m))]
    }]
}
var b = VirtualBike(riderKg: 75, heightCm: 175), gs = GearSimulation(), rows: [[Double]] = [], gear = Gearing(index: 8)
for i in 0..<400 {
    let w = 150 + 120 * sin(Double(i) / 23), gr = 0.05 * sin(Double(i) / 41), rpm = i % 90 < 12 ? 0 : 82 + 14 * sin(Double(i) / 60)
    b.draftFactor = i % 50 < 25 ? 1 : 0.7
    b.step(watts: w, dt: 0.25, grade: gr)
    if i % 37 == 0 { if gear.shift(harder: i % 74 == 0) { gs.shifted() } }
    let t = gear.targetPower(bike: b, roadSpeed: b.speedMps, grade: gr, cadence: rpm)
    gs.observe(speedMps: b.speedMps, cadence: rpm, watts: w, dt: 0.25)
    rows.append([w, gr, rpm, b.speedMps, b.distanceM, Double(gear.index), t, Double(gs.slope(forWatts: t, cadence: rpm)), gs.strength, gs.metresPerTurn])
}
g["bike"] = rows
g["steady"] = [0, 80, 165, 250, 400].map { [$0, b.steadySpeed(watts: $0), Double(Gearing.closest(to: b.steadySpeed(watts: $0), cadence: 85).index)] }
g["draft"] = (0..<60).map { i -> [Double] in let a = Double(i) * 0.35 - 3, l = Double(i % 7) * 0.4 - 1; return [a, l, Drafting.factor([.init(ahead: a, lateral: l), .init(ahead: a + 3, lateral: 0.2), .init(ahead: -1, lateral: 1)])] }
g["gears"] = Gearing.gears.map { [Double($0.front), Double($0.rear), $0.ratio] }
g["gaps"] = [0, 3, 12.4, 88, 91.3, 91.6, 100.4, 101, 1234.5].map { [GapText.text(metres: $0, imperial: true), GapText.text(metres: -$0, imperial: false)] }
// Bike sounds: 3 s pedalling off, 3 s coasting, 3 s in a bunch, sampled now and then.
let synth = BikeSynth(sampleRate: 48_000, bikes: 22)
var left = [Float](repeating: 0, count: 800), right = left, sound: [[Double]] = []
for k in 0..<540 {
    let t = Double(k) / 60, v = min(t * 3, 10.5)
    var bikes = [BikeSynth.Bike(cadence: t >= 3 && t < 6 ? 0 : min(60 + t * 10, 90), speed: v, gain: 1)]
    if t >= 6 { for i in 0..<19 { bikes.append(BikeSynth.heard(cadence: 80 + Double(i % 7) * 2.5, speed: v, ahead: Double(i / 4 - 2) * 2.5 + (8 - t) * 6, left: (Double(i % 4) - 1.5) * 0.92)) } }
    synth.set(bikes, volume: 0.6)
    synth.render(left: &left, right: &right, frames: 800)
    if k % 6 == 5 { sound.append(stride(from: 0, to: 800, by: 53).flatMap { [Double(left[$0]), Double(right[$0])] }) }
}
g["sound"] = sound
var pel = Peloton(you: -9, star: -44, seed: 5), pr: [[Double]] = [], you = -9.0, star = -44.0
for i in 0..<12000 {
    let ys = 9.5 + 0.9 * sin(Double(i) / 700), ss = 9.5 + 1.4 * sin(Double(i) / 1500 + 0.5), dt = 1.0 / 60
    you += (ys - 9.5) * dt; star += (ss - 9.5) * dt
    pel.step(dt: dt, pacerSpeed: 9.5, you: you, youSpeed: ys, star: star, starSpeed: ss, moving: true)
    if i % 400 == 399 { pr.append([pel.you.lateral, pel.star.lateral, pel.pacer.lateral] + pel.bunch.flatMap { [$0.along, $0.lateral] }) }
}
g["peloton"] = pr
let zwo = "<workout_file><name>A &amp; B</name><description>x &lt;y&gt;</description><author>t</author><workout><Warmup Duration=\"300\" PowerLow=\"0.4\" PowerHigh=\"0.7\"/><SteadyState duration=\"60.6\" Power=\"0.9\" Cadence=\"90\"><textevent timeoffset=\"0\" message=\"hi\"/></SteadyState><IntervalsT Repeat=\"3\" OnDuration=\"30\" OffDuration=\"20\" OnPower=\"1.2\" OffPower=\"0.5\" Cadence=\"95\" CadenceResting=\"80\"/><FreeRide Duration=\"100\"/><Cooldown Duration=\"200\" PowerLow=\"0.7\" PowerHigh=\"0.3\"/></workout></workout_file>"
let w = try! ZWOParser.parse(Data(zwo.utf8))
g["zwo"] = ["text": zwo, "name": w.name, "description": w.description, "total": w.totalDuration, "cad": w.segments.map { $0.cadence ?? -1 },
            "at": stride(from: 0.0, through: 830, by: 7.3).map { t -> [Double] in let p = w.position(at: t); return [t, Double(p?.index ?? -1), p?.segmentRemaining ?? -1, p?.ftpFraction ?? -1, Double(Workout.watts(fraction: p?.ftpFraction ?? 0, ftp: 211, biasPercent: 3))] }]
g["zwoOut"] = ZWOWriter.xml(name: "A & \"B\"", description: "d", author: "me", blocks: BuilderBlock.Preset.allCases.map(\.block))
g["zwoName"] = ZWOWriter.fileName(for: "My  Workout! é3")
let t0 = Date(timeIntervalSince1970: 1_790_000_000)
let track = CourseLayout(course: .limeRock)
let samples: [RideSample] = (0..<150).map { (i: Int) -> RideSample in
    let d = Double(i), m = d * 6.37
    let power: Int? = i % 17 == 0 ? nil : 100 + i, hr: Int? = i < 20 ? nil : 90 + i / 3
    return RideSample(time: t0.addingTimeInterval(d), powerW: power, cadenceRpm: i % 11, heartRateBpm: hr, speedMps: 5 + d / 30, distanceM: m,
                      altitudeM: 12.3 + d / 9, position: track.coordinate(at: m))
}
g["fit"] = bytes(FITWriter.encode(samples: samples, movingSeconds: 140)); g["fitTZ"] = TimeZone.current.secondsFromGMT(for: samples.last!.time)
g["fitSamples"] = samples.map { (s: RideSample) -> [Any] in
    let p: Any = s.powerW.map { $0 as Any } ?? NSNull(), h: Any = s.heartRateBpm.map { $0 as Any } ?? NSNull()
    let at: [Double] = [s.position!.latitude, s.position!.longitude]
    return [s.time.timeIntervalSince1970, p, s.cadenceRpm!, h, s.speedMps, s.distanceM, s.altitudeM!, at]
}
g["commands"] = [ControlPointCommand.requestControl, .reset, .setTargetPower(watts: 213), .setTargetPower(watts: -5), .startOrResume, .stop, .pause, .setSimulation(gradeHundredths: -731)].map { bytes($0.bytes) }
let packet = Data([0xF4, 0x0B, 0x10, 0x0E, 0xB4, 0x00, 0x01, 0x02, 0x03, 0xFE, 0xFF, 0xD2, 0x00, 0x05, 0x00, 0x10, 0x00, 1, 2, 3, 0x8C, 0x2C, 0x01]), p = IndoorBikeData.parse(packet)!
g["bikeData"] = ["b": bytes(packet), "v": [p.speedKmh ?? -1, p.cadenceRpm ?? -1, Double(p.totalDistanceM ?? -1), Double(p.resistanceLevel ?? -99), Double(p.powerW ?? -1), Double(p.averagePowerW ?? -1), Double(p.totalEnergyKcal ?? -1), Double(p.heartRateBpm ?? -1), Double(p.elapsedTimeS ?? -1)]]
g["sim"] = [[0.123, 0.5], [-0.3, 1], [0.0333, 0.77], [-0.01255, 1]].map { [$0[0], $0[1], Double(SimulationGrade.hundredths(roadGrade: $0[0], feel: $0[1]))] }
let key = Data((0..<32).map { UInt8($0) }), nonce = Data((40..<48).map { UInt8($0) })
g["ccm"] = ["key": bytes(key), "nonce": bytes(nonce), "plain": [55, 8, 0, 16, 1, 9, 9, 9, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10], "sealed": bytes(AESCCM.seal(Data([55, 8, 0, 16, 1, 9, 9, 9, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]), key: key, nonce: nonce, tagLength: 4)!)]
save(g, testDir + "/golden.json")
