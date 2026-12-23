import AppKit
import SceneKit
import SwiftUI
import TrainerCore
import simd

/// Bryathlon's 3D world: the course as a road through its scenery, a rider whose legs follow
/// your cadence, and a chase camera. Everything is generated in code (original art, no assets).
@MainActor
final class WorldController: ObservableObject {
    let view: SCNView
    private let scene = SCNScene()
    private(set) var courseID = ""
    private var layout: CourseLayout?

    private var riderModel: RiderModel      // smooth lofted rider + bike, see RiderModel.swift
    private var rider: SCNNode { riderModel.node }
    private let cameraNode = SCNNode()
    private var world = SCNNode()           // everything course-specific, rebuilt on course change

    private(set) var displayM = 0.0         // where the rider is drawn, course metres (the ride screen's map follows it)
    private var crankAngle = 0.0
    private var wheelAngle = 0.0
    private var camPos: SIMD3<Float>?
    private var camHeading: Double?
    private var showSpeed = 0.0             // eased speed, cadence and pitch: the live numbers step once a second
    private var showCadence = 0.0
    private var showPitch: Double?
    private var showLean = 0.0          // radians into the bend
    private var lastFrame = CACurrentMediaTime()
    private var lastLinkFrame = 0.0
    private var link: CADisplayLink?
    private let linkTarget = FrameTarget()
    private var timer: Timer?

    /// Live inputs, set by the app every frame (from RideRecorder).
    var targetM = 0.0
    var speedMps = 0.0
    var cadenceRpm = 0.0
    var demo = false   // snapshot mode: pretend to ride
    /// Where the live numbers come from (the ride recorder): course metres, speed m/s, cadence rpm.
    var feed: (() -> (m: Double, speed: Double, cadence: Double))?
    /// Your line on the road, metres from the centre (+ = left). Group rides move it to follow a wheel.
    var riderLateral = -1.4
    /// Called every frame with the layout, where you're drawn (course metres) and dt: group riders hook in here.
    var onFrame: ((CourseLayout, Double, Double) -> Void)?

    /// Extra scene content that lives across course changes (e.g. group riders).
    func addOverlay(_ node: SCNNode) { scene.rootNode.addChildNode(node) }

    /// The rider can be built beforehand (the loading screen does that off the main thread).
    init(rider: RiderModel = RiderModel()) {
        riderModel = rider
        view = SCNView(frame: NSRect(x: 0, y: 0, width: 900, height: 420))
        view.scene = scene
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.backgroundColor = NSColor(Theme.blue)
        buildStatic()
        // Move the scene in step with the screen's refresh. A free-running timer drifts against it, which shows some
        // positions twice and skips others.
        linkTarget.onFrame = { [weak self] t in
            self?.lastLinkFrame = CACurrentMediaTime()
            self?.frame(at: t)
        }
        link = view.displayLink(target: linkTarget, selector: #selector(FrameTarget.tick(_:)))
        link?.add(to: .main, forMode: .common)
        // The display link stops while the view is off screen (another window or Space in front). Group rides still
        // need their physics and trainer resistance then, so a timer fills in.
        timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                if now - self.lastLinkFrame > 0.1 { self.frame(at: now) }
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    // MARK: Static scene (sky, light, rider, camera)

    private func buildStatic() {
        scene.background.contents = Self.skyImage()
        scene.fogStartDistance = 600
        scene.fogEndDistance = 5000
        scene.fogColor = NSColor(red: 0.80, green: 0.89, blue: 0.95, alpha: 1)
        scene.fogDensityExponent = 1.4

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light!.type = .directional
        sun.light!.intensity = 1100
        sun.light!.color = NSColor(red: 1, green: 0.96, blue: 0.88, alpha: 1)
        sun.light!.castsShadow = true
        sun.light!.shadowMode = .deferred
        sun.light!.shadowColor = NSColor(white: 0, alpha: 0.35)
        sun.light!.orthographicScale = 12
        sun.light!.automaticallyAdjustsShadowProjection = true
        // Two cascades: a sharp map around the rider, a coarser one out to the trees and buildings along the road.
        sun.light!.shadowCascadeCount = 2
        sun.light!.shadowCascadeSplittingFactor = 0.85
        sun.light!.maximumShadowDistance = 120
        sun.light!.shadowMapSize = CGSize(width: 2048, height: 2048)
        sun.light!.shadowSampleCount = 8
        sun.light!.shadowRadius = 2.5
        sun.light!.shadowBias = 2
        sun.eulerAngles = SCNVector3(-0.78, 0.6, 0)   // mid-morning: shadows long enough to lie across the road
        scene.rootNode.addChildNode(sun)

        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light!.type = .ambient
        amb.light!.intensity = 480
        amb.light!.color = NSColor(red: 0.75, green: 0.85, blue: 1, alpha: 1)
        scene.rootNode.addChildNode(amb)

        let cam = SCNCamera()
        cam.fieldOfView = 58
        cam.zNear = 0.2
        cam.zFar = 12000
        cameraNode.camera = cam
        scene.rootNode.addChildNode(cameraNode)

        scene.rootNode.addChildNode(rider)
        scene.rootNode.addChildNode(world)
    }

    // MARK: Rider kit

    func setKit(_ id: String, bike bikeID: String) {
        guard id != riderModel.kit.id || bikeID != riderModel.bike.id else { return }
        let pos = rider.simdTransform
        rider.removeFromParentNode()
        riderModel = RiderModel(kit: RiderKit.named(id), bike: BikeStyle.named(bikeID))
        rider.simdTransform = pos
        scene.rootNode.addChildNode(rider)
    }

    // MARK: Course

    func setCourse(_ course: Course) {
        guard course.id != courseID else { return }
        courseID = course.id
        let l = CourseLayout(course: course)
        layout = l
        world.removeFromParentNode()
        world = WorldBuilder.build(layout: l)
        scene.rootNode.addChildNode(world)
        // Sky and haze to suit the place: hazy green hills, or clear desert air. The sky also lights the scene softly.
        let sky = course.scenery == .parkland ? ProcTex.skyParkland : ProcTex.skyDesert
        scene.background.contents = sky
        scene.lightingEnvironment.contents = sky
        scene.lightingEnvironment.intensity = 0.35
        if course.scenery == .parkland {
            scene.fogStartDistance = 250
            scene.fogEndDistance = 6500
            scene.fogDensityExponent = 1.25
            scene.fogColor = NSColor(red: 0.74, green: 0.82, blue: 0.9, alpha: 1)
        } else {
            scene.fogStartDistance = 500
            scene.fogEndDistance = 7000
            scene.fogDensityExponent = 1.3
            scene.fogColor = NSColor(red: 0.88, green: 0.85, blue: 0.8, alpha: 1)
        }
        camPos = nil
        showPitch = nil
        showLean = 0
    }

    // MARK: Frame

    private func frame(at now: CFTimeInterval) {
        let dt = min(max(now - lastFrame, 0), 0.25)
        guard dt > 0 else { return }
        lastFrame = now
        guard let layout else { return }
        if !demo, let f = feed?() { targetM = f.m; speedMps = f.speed; cadenceRpm = f.cadence }

        let speed = demo ? 9.5 : speedMps
        let cadence = demo ? 90 : cadenceRpm
        if demo { targetM += speed * dt }

        showSpeed += (speed - showSpeed) * min(1, dt * 3)
        showCadence += (cadence - showCadence) * min(1, dt * 4)

        // Move smoothly: run at the current speed, and ease toward where the recorder says we are. Never roll backwards.
        let err = targetM - displayM
        if abs(err) > 60 {
            displayM = targetM
        } else {
            displayM += max(showSpeed * dt + err * min(1, dt * 1.5), 0)
        }

        onFrame?(layout, displayM, dt)
        let p = layout.pose(at: displayM, lateral: riderLateral) // right of the centre line unless following a wheel
        let ahead = layout.pose(at: displayM + 1.5, lateral: riderLateral)
        let slope = atan2(ahead.y - p.y, 1.5)
        let pitch = showPitch.map { $0 + (slope - $0) * min(1, dt * 6) } ?? slope
        showPitch = pitch
        showLean += (layout.lean(at: displayM, speed: showSpeed) - showLean) * min(1, dt * 5)
        rider.simdPosition = SIMD3(Float(p.x), Float(p.y) + 0.05, Float(p.z))
        rider.simdOrientation = simd_quatf(angle: Float(p.heading), axis: [0, 1, 0])
            * simd_quatf(angle: Float(-pitch), axis: [1, 0, 0])
            * simd_quatf(angle: Float(-showLean), axis: [0, 0, 1])     // tips from the tyres, into the bend

        // Pedalling and wheels.
        crankAngle += showCadence / 60 * 2 * .pi * dt
        wheelAngle += showSpeed / 0.34 * dt
        riderModel.update(crankAngle: crankAngle, wheelAngle: wheelAngle, effort: min(showCadence / 100, 1))

        // Chase camera: behind and above, smoothed so turns feel natural.
        let h = camHeading.map { $0 + remainder(p.heading - $0, 2 * .pi) * min(1, dt * 2.5) } ?? p.heading
        camHeading = h
        let back = 3.6, up = 1.55
        let target = SIMD3<Float>(Float(p.x - sin(h) * back), Float(p.y + up), Float(p.z - cos(h) * back))
        let c = camPos.map { $0 + (target - $0) * Float(min(1, dt * 4)) } ?? target
        camPos = c
        cameraNode.simdPosition = c
        cameraNode.simdLook(at: SIMD3(Float(p.x + sin(h) * 6), Float(p.y + 0.9), Float(p.z + cos(h) * 6)),
                            up: [0, 1, 0], localFront: [0, 0, -1])
    }

    /// Sends the scene's meshes, textures and shaders to the graphics card ahead of the first frame.
    func prepare() async {
        await withCheckedContinuation { done in
            view.prepare([scene]) { _ in done.resume() }
        }
    }

    func snapshot() -> NSImage { view.snapshot() }
    /// The chase camera (for offscreen previews: scripts/render-world.sh).
    var camera: SCNNode { cameraNode }

    /// Where a spot on the course (`up` metres above the road) shows in a view of `size`, y down. Not in front of the camera
    /// = behind you, and the point then means nothing.
    func project(m: Double, lateral: Double, up: Double, in size: CGSize) -> (point: CGPoint, inFront: Bool)? {
        guard let layout, let cam = cameraNode.camera, size.width > 0, size.height > 0 else { return nil }
        let p = layout.pose(at: m, lateral: lateral)
        let v = cameraNode.simdTransform.inverse * SIMD4(Float(p.x), Float(p.y + up), Float(p.z), 1)
        guard v.z < -0.5 else { return (.zero, false) }
        let across = cam.projectionDirection == .horizontal ? size.width : size.height
        let focal = across / 2 / tan(cam.fieldOfView * .pi / 360)
        return (CGPoint(x: size.width / 2 + CGFloat(v.x / -v.z) * focal, y: size.height / 2 - CGFloat(v.y / -v.z) * focal), true)
    }

    // MARK: Helpers

    static func mat(_ c: NSColor, metal: CGFloat = 0, rough: CGFloat = 0.7) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c
        m.metalness.contents = metal
        m.roughness.contents = rough
        return m
    }

    /// A cylinder or capsule from a to b.
    static func limb(_ a: SIMD3<Float>, _ b: SIMD3<Float>, radius: Float, mat: SCNMaterial, capsule: Bool = false) -> SCNNode {
        let g: SCNGeometry = capsule ? SCNCapsule(capRadius: CGFloat(radius), height: 1) : SCNCylinder(radius: CGFloat(radius), height: 1)
        g.materials = [mat]
        let pivot = SCNNode()
        let shape = SCNNode(geometry: g)
        shape.name = "shape"
        pivot.addChildNode(shape)
        place(pivot, from: a, to: b, radius: radius, capsule: capsule)
        return pivot
    }

    static func place(_ node: SCNNode, from a: SIMD3<Float>, to b: SIMD3<Float>, radius: Float? = nil, capsule: Bool? = nil) {
        let len = max(simd_distance(a, b), 0.001)
        node.simdPosition = (a + b) / 2
        node.simdOrientation = simd_quatf(from: [0, 1, 0], to: (b - a) / len)
        guard let shape = node.childNode(withName: "shape", recursively: false) else { return }
        if let c = shape.geometry as? SCNCapsule {
            c.height = CGFloat(len) + 2 * c.capRadius
        } else if let c = shape.geometry as? SCNCylinder {
            c.height = CGFloat(len)
        }
    }

    static func skyImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 8, height: 256))
        img.lockFocus()
        NSGradient(colors: [NSColor(red: 0.80, green: 0.89, blue: 0.95, alpha: 1),
                            NSColor(red: 0.50, green: 0.74, blue: 0.91, alpha: 1),
                            NSColor(red: 0.20, green: 0.48, blue: 0.75, alpha: 1)],
                   atLocations: [0, 0.35, 1], colorSpace: .deviceRGB)!
            .draw(in: NSRect(x: 0, y: 0, width: 8, height: 256), angle: 90)
        img.unlockFocus()
        return img
    }
}

/// Receives the display link's callbacks (it needs an Objective-C target).
@MainActor
private final class FrameTarget: NSObject {
    var onFrame: ((CFTimeInterval) -> Void)?
    @objc func tick(_ link: CADisplayLink) { onFrame?(link.targetTimestamp) }
}

// MARK: - Course geometry: road, shoulders, ground, scenery

@MainActor
enum WorldBuilder {
    static func build(layout l: CourseLayout) -> SCNNode {
        let root = SCNNode()
        let course = l.course
        let n = l.count
        let groundY = Float(course.minElevation - 1.5)
        // Lime Rock is built from survey data (ground, trees, barriers, bridges), not from the generic circuit scenery.
        if course.id == "limerock", let real = LimeRockBuilder.build(layout: l) { return real }

        func pose(_ i: Int, _ lat: Double) -> SIMD3<Float> {
            let p = l.pose(at: Double(i) * l.spacing, lateral: lat)
            return [Float(p.x), Float(p.y), Float(p.z)]
        }

        // Road (8 m wide): one textured strip with the painted lines in it. A 12 m tile carries the highway's centre dashes.
        var road = MeshBuf()
        road.strip(l, from: 0, to: course.lapLengthM, profile: [(4.0, 0, 0), (0, 0, 0.5), (-4.0, 0, 1)],
                   vMetres: course.scenery == .desert ? 12 : 16)
        root.addChildNode(road.node(ProcTex.roadMaterial(highway: course.scenery == .desert), shadows: false))
        let desert = course.scenery == .desert
        var rng = SeededRNG(seed: 0xB2A7_4104 ^ UInt64(abs(course.id.hashValue % 1000)))
        if desert {
            DesertBuilder.add(to: root, layout: l, rng: &rng)
        } else {
            ParklandBuilder.add(to: root, layout: l, rng: &rng)
        }

        // Kilometre posts on the right of the road.
        let postMat = WorldController.mat(NSColor(Theme.accent))
        let posts = SCNNode()
        for km in stride(from: 1000.0, to: course.lapLengthM, by: 1000) {
            let p = l.pose(at: km, lateral: -6)
            let post = SCNNode(geometry: SCNBox(width: 0.12, height: 1.4, length: 0.12, chamferRadius: 0.02))
            post.geometry!.materials = [postMat]
            post.simdPosition = [Float(p.x), Float(p.y) + 0.7, Float(p.z)]
            posts.addChildNode(post)
            let sign = SCNNode(geometry: SCNText(string: "\(Int(km / 1000))", extrusionDepth: 0.05))
            (sign.geometry as! SCNText).font = NSFont(name: "Futura-CondensedExtraBold", size: 1) ?? .boldSystemFont(ofSize: 1)
            (sign.geometry as! SCNText).flatness = 0.05
            sign.geometry!.materials = [WorldController.mat(NSColor(Theme.blue))]
            sign.simdScale = [0.5, 0.5, 0.5]
            sign.simdPosition = [Float(p.x), Float(p.y) + 1.45, Float(p.z)]
            sign.simdOrientation = simd_quatf(angle: Float(p.heading) + .pi, axis: [0, 1, 0])
            posts.addChildNode(sign)
        }
        root.addChildNode(posts)

        // Start/finish arch
        let start = l.pose(at: 0)
        let arch = SCNNode()
        let archMat = WorldController.mat(NSColor(Theme.blue), rough: 0.5)
        for side: Float in [-1, 1] {
            let leg = SCNNode(geometry: SCNBox(width: 0.5, height: 6, length: 0.5, chamferRadius: 0.05))
            leg.geometry!.materials = [archMat]
            leg.simdPosition = [5.5 * side, 3, 0]
            arch.addChildNode(leg)
        }
        let banner = SCNNode(geometry: SCNBox(width: 11.5, height: 1.4, length: 0.4, chamferRadius: 0.05))
        banner.geometry!.materials = [archMat]
        banner.simdPosition = [0, 6, 0]
        arch.addChildNode(banner)
        let title = SCNNode(geometry: SCNText(string: "BRYATHLON", extrusionDepth: 0.1))
        (title.geometry as! SCNText).font = NSFont(name: "Futura-CondensedExtraBold", size: 1) ?? .boldSystemFont(ofSize: 1)
        title.geometry!.materials = [WorldController.mat(NSColor(Theme.accent))]
        let (tmin, tmax) = title.boundingBox
        title.pivot = SCNMatrix4MakeTranslation((tmin.x + tmax.x) / 2, (tmin.y + tmax.y) / 2, 0)
        title.simdScale = [1.1, 1.1, 1.1]
        title.simdPosition = [0, 6, -0.25]
        title.simdOrientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
        arch.addChildNode(title)
        arch.simdPosition = [Float(start.x), Float(start.y), Float(start.z)]
        arch.simdOrientation = simd_quatf(angle: Float(start.heading), axis: [0, 1, 0])
        root.addChildNode(arch)

        return root
    }
}

struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 { // SplitMix64
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - SwiftUI

struct WorldView: NSViewRepresentable {
    let controller: WorldController
    func makeNSView(context: Context) -> SCNView { controller.view }
    func updateNSView(_ nsView: SCNView, context: Context) {}
}
