// Renders the 3D world (track, scenery, rider) offscreen from the chase camera and a few overview angles,
// without starting the app. Build + run:  scripts/render-world.sh [course-id] [output-dir]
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
    let t0 = Date()
    world.setCourse(course)
    print(String(format: "world built in %.2f s", Date().timeIntervalSince(t0)))
    world.setKit("road", bike: "stealth")
    world.demo = true
    let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
    r.scene = world.view.scene
    func save(_ name: String, _ pov: SCNNode) {
        r.pointOfView = pov
        let img = r.snapshot(atTime: 0, with: CGSize(width: 1400, height: 800), antialiasingMode: .multisampling4X)
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(courseID)-\(name).png"))
    }
    // Chase views at a few points around the lap (let the camera settle at each).
    let lap = course.lapLengthM
    for (i, f) in [0.0, 0.2, 0.42, 0.7, 0.9].enumerated() {
        world.targetM = lap * f
        RunLoop.main.run(until: Date().addingTimeInterval(1.6))
        save("chase-\(i)-\(Int(lap * f))m", world.camera)
        if ProcessInfo.processInfo.environment["WORLD_PROBE"] != nil, i == 0 {
            r.pointOfView = world.camera
            for pt in [CGPoint(x: 300, y: 200), CGPoint(x: 100, y: 500), CGPoint(x: 600, y: 150)] {
                if let h = r.hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first {
                    print("hit", pt, h.node.name ?? "-", type(of: h.node.geometry!), h.worldCoordinates,
                          h.node.geometry?.firstMaterial?.diffuse.contents ?? "nil", "parent", h.node.parent?.name ?? "-")
                }
            }
            print("camera", world.camera.simdWorldPosition)
        }
    }
    // Overview from high above, looking down at the whole circuit.
    let l = CourseLayout(course: course)
    let b = l.bounds
    let cx = Float((b.minX + b.maxX) / 2), cz = Float((b.minZ + b.maxZ) / 2)
    let span = Float(max(b.maxX - b.minX, b.maxZ - b.minZ))
    let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera!.zFar = 8000; cam.camera!.fieldOfView = 50
    world.view.scene!.rootNode.addChildNode(cam)
    cam.simdPosition = [cx - span * 0.2, span * 0.55, cz + span * 0.95]
    cam.simdLook(at: [cx, 0, cz], up: [0, 1, 0], localFront: [0, 0, -1])
    save("overview", cam)
    print("saved to \(out.path)")
    exit(0)
}
