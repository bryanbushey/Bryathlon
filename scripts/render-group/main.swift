// Renders a group ride (pacer + 19) offscreen from the chase camera. Build + run: scripts/render-group.sh [course] [dir]
import AppKit
import SceneKit
import simd

let args = CommandLine.arguments
let courseID = args.count > 1 ? args[1] : "limerock"
let out = URL(fileURLWithPath: args.count > 2 ? args[2] : "build/world-renders")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

MainActor.assumeIsolated {
    let course = Course.named(courseID)
    let world = WorldController()
    world.setCourse(course)
    world.setKit("road", bike: "stealth")
    world.demo = true
    let group = GroupRideWorld()
    world.addOverlay(group.root)
    // Where the guest star rides, metres ahead of you, and where the pacer is: 9 puts you in the bunch, -60 leaves the two of you alone.
    let start = 300.0, starAhead = args.count > 3 ? Double(args[3])! : 5, pacerAhead = args.count > 4 ? Double(args[4])! : 9
    let wkg = args.count > 5 ? Double(args[5])! : 5
    var pel = Peloton(you: -pacerAhead, star: starAhead - pacerAhead, seed: 5)
    // Let them settle first.
    func ride(_ dt: Double) {
        pel.step(dt: dt, pacerSpeed: 9.5, you: -pacerAhead, youSpeed: 9.5, star: starAhead - pacerAhead, starSpeed: 9.5, moving: true)
    }
    for _ in 0..<1200 { ride(1.0 / 60) }
    let close = SCNNode()                     // a second camera beside him
    close.camera = SCNCamera()
    close.camera!.fieldOfView = 58
    world.view.scene!.rootNode.addChildNode(close)
    let high = SCNNode()
    high.camera = SCNCamera()
    high.camera!.fieldOfView = 58
    world.view.scene!.rootNode.addChildNode(high)
    world.onFrame = { layout, m, dt in
        ride(dt)
        let pm = m + pacerAhead
        var riders = [GroupRider(m: pm, lateral: pel.pacer.lateral, speed: 9.5, cadence: 88, isPacer: true)]
        riders += pel.bunch.map { GroupRider(m: pm + $0.along, lateral: $0.lateral, speed: 9.5, cadence: 85) }
        riders.append(GroupRider(m: m + starAhead, lateral: pel.star.lateral, speed: 9.5, cadence: 86, wkg: wkg))
        world.riderLateral = pel.you.lateral
        group.update(riders, layout: layout, userM: m, userLateral: pel.you.lateral, dt: dt)
        let s = riders[riders.count - 1]
        let eye = layout.pose(at: s.m + 3.2, lateral: s.lateral + 2.6), at = layout.pose(at: s.m, lateral: s.lateral)
        close.simdPosition = SIMD3(Float(eye.x), Float(eye.y) + 1.6, Float(eye.z))
        close.simdLook(at: SIMD3(Float(at.x), Float(at.y) + 1.7, Float(at.z)))
        // From above and behind, over the whole bunch (or over the two of you).
        let mid = pacerAhead > 0 ? pm - 4 : m + starAhead / 2, back = pacerAhead > 0 ? 17.0 : 7.0
        let up = layout.pose(at: mid - back, lateral: Peloton.line), look = layout.pose(at: mid, lateral: Peloton.line)
        high.simdPosition = SIMD3(Float(up.x), Float(look.y + back * 0.85), Float(up.z))
        high.simdLook(at: SIMD3(Float(look.x), Float(look.y), Float(look.z)))
    }
    world.targetM = start
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    r.scene = world.view.scene
    for k in 0..<3 {
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        r.pointOfView = k == 2 ? close : k == 1 ? high : world.camera
        let img = r.snapshot(atTime: 0, with: CGSize(width: 1400, height: 800), antialiasingMode: .multisampling4X)
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(courseID)-group-\(k).png"))
    }
    print("saved to \(out.path)")
    exit(0)
}
