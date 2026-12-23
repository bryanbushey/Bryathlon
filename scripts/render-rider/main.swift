// Renders the 3D rider offscreen in a neutral grey studio, without starting the app (no Bluetooth, no pop-ups).
// Build + run:  scripts/render-rider.sh [output-dir] [kit: road|tri] [bike: stealth|blue|red|...] [views, e.g. 1-hero,17-face] [bunch rider no.]
import AppKit
import SceneKit
import simd

let args = CommandLine.arguments
let out = URL(fileURLWithPath: args.count > 1 ? args[1] : "rider-renders")
let kit = RiderKit.named(args.count > 2 ? args[2] : "road")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let grey = NSColor(white: 0.52, alpha: 1)
let scene = SCNScene()
scene.background.contents = grey
// Soft studio environment for reflections (helmet, lenses, carbon).
scene.lightingEnvironment.contents = RiderModel.paint(256, 128) { c, w, h in
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                       colors: [NSColor(white: 0.95, alpha: 1).cgColor, NSColor(white: 0.55, alpha: 1).cgColor,
                                NSColor(white: 0.25, alpha: 1).cgColor] as CFArray, locations: [0, 0.5, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: h), end: .zero, options: [])
}
scene.lightingEnvironment.intensity = 1.0
let floor = SCNNode(geometry: SCNFloor())
let fm = SCNMaterial(); fm.lightingModel = .physicallyBased
fm.lightingModel = .constant; fm.diffuse.contents = grey   // seamless: same grey as the backdrop, still takes shadows
floor.geometry!.materials = [fm]
(floor.geometry as! SCNFloor).reflectivity = 0
scene.rootNode.addChildNode(floor)

func light(_ type: SCNLight.LightType, _ intensity: CGFloat, _ euler: SCNVector3, shadow: Bool = false) {
    let n = SCNNode(); n.light = SCNLight(); n.light!.type = type; n.light!.intensity = intensity
    n.light!.color = NSColor(white: 1, alpha: 1)
    if shadow {
        n.light!.castsShadow = true; n.light!.shadowMode = .deferred; n.light!.shadowSampleCount = 16
        n.light!.shadowRadius = 6; n.light!.shadowColor = NSColor(white: 0, alpha: 0.3); n.light!.orthographicScale = 3
    }
    n.eulerAngles = euler
    scene.rootNode.addChildNode(n)
}
light(.directional, 900, SCNVector3(-1.0, 0.7, 0), shadow: true)   // key, high front-right
light(.directional, 380, SCNVector3(-0.4, -2.2, 0))                // fill, left
light(.directional, 450, SCNVector3(-0.5, 3.0, 0))                 // rim, from behind
light(.ambient, 250, SCNVector3(0, 0, 0))

let t0 = Date()
let rider = RiderModel(kit: kit, bike: BikeStyle.named(args.count > 3 ? args[3] : "stealth"),
                       look: args.count > 5 ? RiderLook.bunch(Int(args[5])!) : .you)
print(String(format: "built in %.2f s", -t0.timeIntervalSinceNow))
rider.node.simdPosition = [0, 0.0, 0]
scene.rootNode.addChildNode(rider.node)

let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera!.zNear = 0.05
scene.rootNode.addChildNode(cam)
let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
r.scene = scene; r.pointOfView = cam

let twoOClock = 2 * Double.pi / 3   // right crank at 2 o'clock, left at 8
let only = args.count > 4 ? Set(args[4].split(separator: ",").map(String.init)) : []   // e.g. 1-hero,5-head
func shot(_ name: String, _ pos: SIMD3<Float>, _ look: SIMD3<Float>, fov: CGFloat = 36, crank: Double = twoOClock,
          size: CGSize = CGSize(width: 1200, height: 800)) {
    if !only.isEmpty && !only.contains(name) { return }
    rider.update(crankAngle: crank, wheelAngle: 0.4, effort: 0)
    cam.camera!.fieldOfView = fov
    cam.simdPosition = pos
    cam.simdLook(at: look, up: [0, 1, 0], localFront: [0, 0, -1])
    let img = r.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(kit.id)-\(rider.bike.id)-\(name).png"))
}

shot("1-hero", [2.3, 1.25, 2.1], [0, 0.78, 0.05])
shot("2-side", [3.3, 0.85, 0.02], [0, 0.78, 0.02])
shot("3-rear34", [-2.0, 1.45, -2.3], [0, 0.85, 0.05])
shot("4-chase", [0, 1.6, -3.6], [0, 0.95, 6], fov: 58)
shot("5-head", [0.75, 1.5, 1.15], [0, 1.38, 0.33], fov: 26)
shot("6-drive", [-3.3, 0.85, 0.02], [0, 0.78, 0.02])
shot("7-drivetrain", [-1.05, 0.6, -0.2], [0, 0.32, -0.3], fov: 32)
shot("8-seat", [-0.35, 1.25, -1.35], [0, 0.85, -0.3], fov: 30)
shot("9-behind", [0.05, 1.35, -2.4], [0, 0.85, 0.1], fov: 38)
print("saved to \(out.path)")
shot("10-arm", [-1.1, 1.15, 0.35], [-0.15, 1.15, 0.25], fov: 24)
shot("11-hands", [0.55, 1.15, 1.25], [0.05, 0.9, 0.55], fov: 24)
shot("12-front", [0.0, 1.25, 2.6], [0, 0.95, 0.2], fov: 32)
shot("13-bike", [-2.2, 1.0, 1.7], [0, 0.6, 0.05], fov: 34)
shot("14-hoods", [-0.75, 1.05, 1.25], [-0.1, 0.87, 0.6], fov: 22)
shot("15-saddle", [-0.75, 0.95, -0.85], [0, 0.88, -0.3], fov: 24)
shot("16-mech", [-0.7, 0.4, -0.75], [-0.04, 0.27, -0.49], fov: 22)

shot("17-face", [0.30, 1.52, 1.02], [0, 1.45, 0.40], fov: 26)
shot("18-profile", [1.0, 1.47, 0.36], [0, 1.45, 0.36], fov: 26)
shot("19-headrear", [0.45, 1.65, -0.45], [0, 1.45, 0.34], fov: 26)
shot("20-shoe", [0.75, 0.45, 0.35], [0.1, 0.28, 0.0], fov: 26)
shot("21-legs", [1.7, 0.8, -0.9], [0, 0.65, -0.1], fov: 30)
shot("22-chasenear", [0.25, 1.75, -2.2], [0, 1.0, 0.4], fov: 40)
if ProcessInfo.processInfo.environment["DUMP"] != nil {
    rider.node.enumerateHierarchy { n, _ in
        if n.name == "skin", let i = n.geometry?.firstMaterial?.diffuse.contents as? NSImage {
            try! NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("tex.png"))
        }
    }
}
shot("23-yoke-close", [0.5, 1.45, 0.9], [0.1, 1.2, 0.25], fov: 14)
for i in 0..<4 { shot("m\(i)", [2.6, 0.75, -0.9], [0, 0.65, -0.1], fov: 28, crank: Double(i) * .pi / 2 + 0.3) }
shot("face-front", [0.0, 1.47, 1.25], [0, 1.44, 0.40], fov: 24)
shot("30-headtube", [1.0, 0.95, 1.0], [0, 0.78, 0.36], fov: 18)
shot("31-cluster", [0.9, 1.0, -0.7], [0, 0.74, -0.2], fov: 18)
shot("32-crown", [0.7, 0.7, 1.1], [0, 0.66, 0.38], fov: 18)
shot("33-cockpit", [0.35, 1.5, 0.9], [0, 0.85, 0.42], fov: 28)
shot("34-bb", [0.9, 0.35, 0.2], [0, 0.29, -0.1], fov: 22)
shot("35-dropout", [0.7, 0.45, -0.75], [0, 0.34, -0.47], fov: 20)
