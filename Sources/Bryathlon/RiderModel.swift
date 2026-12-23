import AppKit
import SceneKit
import simd

/// Colours and cut of the rider's clothing, plus the bike's accent colour.
struct RiderKit {
    enum Cut { case road, tri, champion }
    var id: String
    var name: String
    var cut: Cut
    var primary: NSColor     // jersey / suit
    var secondary: NSColor   // side panels, shorts, gloves
    var trim: NSColor        // bands, stripes
    var helmet: NSColor
    var hair = NSColor(red: 0.22, green: 0.15, blue: 0.1, alpha: 1)
    var shorts = NSColor(white: 0.035, alpha: 1)   // black bib shorts with every kit
    var bikeAccent: NSColor

    static let road = RiderKit(id: "road", name: "Road kit (orange / navy)", cut: .road,
                               primary: NSColor(red: 1.0, green: 0.42, blue: 0.08, alpha: 1),
                               secondary: NSColor(red: 0.07, green: 0.11, blue: 0.26, alpha: 1),
                               trim: NSColor(white: 0.97, alpha: 1),
                               helmet: NSColor(red: 0.07, green: 0.11, blue: 0.26, alpha: 1),
                               bikeAccent: NSColor(red: 0.78, green: 1.0, blue: 0.12, alpha: 1))
    static let tri = RiderKit(id: "tri", name: "Tri suit (white)", cut: .tri,
                              primary: NSColor(white: 0.97, alpha: 1),
                              secondary: NSColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1),
                              trim: NSColor(red: 67 / 255, green: 144 / 255, blue: 199 / 255, alpha: 1),
                              helmet: NSColor(white: 0.97, alpha: 1),
                              bikeAccent: NSColor(red: 67 / 255, green: 144 / 255, blue: 199 / 255, alpha: 1))
    static let all = [road, tri]
    static func named(_ id: String) -> RiderKit { all.first { $0.id == id } ?? road }
}

/// Paint job for the bike: frame colour and finish, the "Bryathlon" down-tube logo, pinstripe/rim accent.
struct BikeStyle {
    var id: String
    var name: String
    var frame: NSColor
    var gloss: Bool
    var logo: NSColor
    var accent: NSColor?     // nil = the kit's accent colour

    static let stealth = BikeStyle(id: "stealth", name: "Stealth black", frame: NSColor(white: 0.055, alpha: 1), gloss: false,
                                   logo: NSColor(white: 0.62, alpha: 1), accent: nil)
    static let blue = BikeStyle(id: "blue", name: "Bryathlon blue", frame: NSColor(red: 0.2, green: 0.5, blue: 0.76, alpha: 1), gloss: true,
                                logo: NSColor(white: 0.97, alpha: 1), accent: NSColor(white: 0.97, alpha: 1))
    static let red = BikeStyle(id: "red", name: "Race red", frame: NSColor(red: 0.72, green: 0.06, blue: 0.08, alpha: 1), gloss: true,
                               logo: NSColor(white: 0.97, alpha: 1), accent: NSColor(white: 0.08, alpha: 1))
    static let white = BikeStyle(id: "white", name: "Pearl white", frame: NSColor(white: 0.9, alpha: 1), gloss: true,
                                 logo: NSColor(red: 0.07, green: 0.11, blue: 0.26, alpha: 1),
                                 accent: NSColor(red: 0.26, green: 0.56, blue: 0.78, alpha: 1))
    static let green = BikeStyle(id: "green", name: "Racing green", frame: NSColor(red: 0.04, green: 0.24, blue: 0.16, alpha: 1), gloss: false,
                                 logo: NSColor(red: 0.85, green: 0.72, blue: 0.4, alpha: 1),
                                 accent: NSColor(red: 0.85, green: 0.72, blue: 0.4, alpha: 1))
    static let silver = BikeStyle(id: "silver", name: "Raw silver", frame: NSColor(white: 0.55, alpha: 1), gloss: true,
                                  logo: NSColor(white: 0.08, alpha: 1), accent: NSColor(red: 1.0, green: 0.42, blue: 0.08, alpha: 1))
    static let orange = BikeStyle(id: "orange", name: "Sunset orange", frame: NSColor(red: 0.95, green: 0.4, blue: 0.06, alpha: 1), gloss: true,
                                  logo: NSColor(white: 0.06, alpha: 1), accent: NSColor(white: 0.06, alpha: 1))
    static let purple = BikeStyle(id: "purple", name: "Deep purple", frame: NSColor(red: 0.25, green: 0.1, blue: 0.4, alpha: 1), gloss: true,
                                  logo: NSColor(red: 0.95, green: 0.6, blue: 0.85, alpha: 1), accent: nil)
    static let all = [stealth, blue, red, white, green, silver, orange, purple]
    static func named(_ id: String) -> BikeStyle { all.first { $0.id == id } ?? stealth }
}

/// The 3D rider and bike. The bike is built from smooth "lofted" meshes (a spine of elliptical cross-sections,
/// Catmull-Rom smoothed) and a fused frame, with generated textures. The rider's body is a sculpted public-domain
/// human mesh (see HumanMesh), posed on the bike and dressed with a painted-on kit.
///
/// Coordinates: the bike faces +z, x is sideways, y is up, metres. Self-contained (no app types), so
/// scripts/render-rider can render it offscreen for checking.
final class RiderModel {
    let node = SCNNode()
    let kit: RiderKit
    let bike: BikeStyle
    let look: RiderLook
    private let body = SCNNode()          // the rider, still on the bike inside `node`
    private var wheels: [SCNNode] = []
    private let crank = SCNNode()

    // Fixed bike/rider geometry
    // Modern aero race geometry (medium frame): 0.56 m stack, 0.40 m reach, 73.5° seat tube, 0.41 m chainstays,
    // 1.00 m wheelbase, bars about 10 cm below the saddle.
    private static let axleY: Float = 0.334
    private let bb = SIMD3<Float>(0, 0.266, -0.08)     // bottom bracket
    private let rearAxle = SIMD3<Float>(0, axleY, -0.487), frontAxle = SIMD3<Float>(0, axleY, 0.518)
    private let hip = SIMD3<Float>(0, 0.990, -0.30)    // hip joint height (side view)
    private let crankLen: Float = 0.17
    private let headTop = SIMD3<Float>(0, 0.826, 0.323), headBot = SIMD3<Float>(0, 0.704, 0.3596)   // head tube
    private let seatTop = SIMD3<Float>(0, 0.758, -0.236)                                           // seat cluster
    private var stemEnd: SIMD3<Float> { headTop + [0, 0.021, 0.130] }

    static let white = NSColor(white: 0.97, alpha: 1)
    static let charcoal = NSColor(red: 0.13, green: 0.15, blue: 0.19, alpha: 1)

    init(kit: RiderKit = .road, bike: BikeStyle = .stealth, look: RiderLook = .you) {
        self.kit = kit
        self.bike = bike
        self.look = look
        node.addChildNode(body)
        buildBike()
        buildBody()
        update(crankAngle: 0.6, wheelAngle: 0, effort: 0)
    }

    /// Call every frame. crankAngle 0 = right pedal at the bottom, increasing forward (2π/3 ≈ 2 o'clock).
    func update(crankAngle: Double, wheelAngle: Double, effort: Double) {
        for w in wheels { w.simdOrientation = simd_quatf(angle: Float(wheelAngle), axis: [1, 0, 0]) }
        crank.simdOrientation = simd_quatf(angle: Float(crankAngle), axis: [1, 0, 0])
        updateLegs(Float(crankAngle))
        // Only the legs move: hips, back, arms and head stay still on the bike, like a smooth rider's.
    }

    // MARK: - Bike: matte black aero frame, neon accents, deep carbon wheels, disc brakes

    private func buildBike() {
        let frame = Self.mat(bike.frame, metal: bike.gloss ? 0.15 : 0.1, rough: bike.gloss ? 0.22 : 0.42)
        if bike.gloss { frame.clearCoat.contents = 1.0; frame.clearCoatRoughness.contents = 0.08 }
        let satin = Self.mat(NSColor(white: 0.07, alpha: 1), metal: 0.25, rough: 0.38)       // satin carbon
        let carbon = Self.mat(NSColor(white: 0.075, alpha: 1), metal: 0.1, rough: 0.3)     // carbon rims
        let rubber = Self.mat(NSColor(white: 0.022, alpha: 1), rough: 0.92)                 // black tyres
        let accent = bike.accent ?? kit.bikeAccent
        // Lettering: the same colour on the wheels and frame wherever it reads against both.
        let rim = NSColor(white: 0.075, alpha: 1)
        let wheelInk = [accent, bike.logo, bike.frame].first { Self.contrast($0, rim) > 0.25 } ?? .white
        let frameInk = Self.contrast(wheelInk, bike.frame) > 0.25 ? wheelInk : bike.logo
        let neon = Self.mat(accent, rough: 0.35)
        if bike.accent == nil { neon.emission.contents = accent.withAlphaComponent(1).blended(withFraction: 0.6, of: .black) }
        let steel = Self.mat(NSColor(white: 0.78, alpha: 1), metal: 0.95, rough: 0.18)
        let tape = Self.mat(NSColor(white: 0.08, alpha: 1), rough: 0.9)
        let spoke = Self.mat(NSColor(white: 0.1, alpha: 1), metal: 0.6, rough: 0.35)
        // Brushed, not mirror-polished: flat polished faces just reflect the sky and vanish.
        let brushed = Self.mat(NSColor(white: 0.62, alpha: 1), metal: 0.8, rough: 0.45)
        let cogs = Self.mat(.white, metal: 0.75, rough: 0.42)
        cogs.diffuse.contents = Self.paint(4, 45) { c, w, h in      // one row per band of the cassette's profile
            for b in 0..<45 {
                let tone: CGFloat = b == 0 ? 0.3 : [0.3, 0.78, 0.66, 0.1][b % 4]   // rise, tooth edge, cog face, gap
                c.setFillColor(NSColor(white: tone, alpha: 1).cgColor)
                c.fill(CGRect(x: 0, y: h - CGFloat(b + 1) * h / 45, width: w, height: h / 45 + 0.5))
            }
        }
        cogs.diffuse.magnificationFilter = .nearest

        let rimMat = Self.mat(.white, metal: 0.1, rough: 0.3)
        rimMat.diffuse.contents = Self.rimPaint(wheelInk)
        rimMat.diffuse.mipFilter = .linear
        rimMat.diffuse.maxAnisotropy = 8
        for (axle, front) in [(rearAxle, false), (frontAxle, true)] {
            let hub = SCNNode()
            hub.simdPosition = axle
            let side = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            let tyre = SCNNode(geometry: SCNTorus(ringRadius: 0.3195, pipeRadius: 0.0140))
            (tyre.geometry as! SCNTorus).ringSegmentCount = 72
            tyre.geometry!.materials = [rubber]
            tyre.simdOrientation = side
            hub.addChildNode(tyre)
            // Rim, hub, spokes, rotor and cassette are shared shapes (see WheelParts); only the materials are per bike.
            let parts = Self.wheelParts
            func add(_ g: SCNGeometry, _ m: SCNMaterial, x: Float = 0) {
                let c = g.copy() as! SCNGeometry
                c.materials = [m]
                let n = SCNNode(geometry: c)
                n.simdPosition.x = x
                hub.addChildNode(n)
            }
            add(parts.rim, carbon)
            add(parts.decal, rimMat)
            add(parts.hub, satin)
            add(parts.spokes, spoke)
            add(parts.rotor, brushed, x: 0.036)       // disc on the left (non-drive) side, +x, inboard of the fork leg
            add(parts.rotorSpider, satin, x: 0.036)
            if !front { add(parts.cassette, cogs) } // 11 cogs on the drive side (−x), turning with the wheel
            node.addChildNode(hub)
            wheels.append(hub)
            // Caliper (doesn't rotate), on the non-drive side with the rotor.
            let caliper = SCNNode(geometry: SCNBox(width: 0.02, height: 0.026, length: 0.048, chamferRadius: 0.006))
            caliper.geometry!.materials = [satin]
            // Flat-mount calipers grip the rotor's edge: up front on the back of the fork leg just above the axle,
            // at the back on top of the chainstay just ahead of the axle. Each lies along the rotor's edge.
            caliper.simdPosition = axle + (front ? [0.038, 0.052, -0.05] : [0.038, 0.035, 0.057])
            caliper.simdOrientation = simd_quatf(angle: front ? -0.766 : 1.02, axis: [1, 0, 0])
            node.addChildNode(caliper)
        }

        // Frame: slim, deep aero tubes in the style of a modern aero race bike. Narrow from the front, deep only where
        // it counts (down tube, seat tube), with a thin level top tube, pencil-thin stays dropped low on the seat tube and
        // a straight, slender fork. One fused mesh (FusedFrame), so the joints are moulded like carbon lay-up.
        // Tube 0 is the down tube, which carries the "Bryathlon" logo. It clears the front tyre by about 1.5 cm.
        let up = simd_normalize(seatTop - bb), stayTop = bb + up * 0.335
        var parts: [[FrameTube]] = [
            [FrameTube(bb + [0, 0.012, 0.006], headBot + [0, 0.022, -0.012], 0.020, 0.040, 0.017, 0.033)],   // down tube (logo)
            FrameTube.curve([bb + [0, 0.005, 0], bb + up * 0.17 + [0, 0, 0.007], bb + up * 0.33 + [0, 0, 0.002], seatTop + up * 0.010],
                            [0.021, 0.013, 0.0115, 0.0115], [0.036, 0.026, 0.026, 0.024]),                  // seat tube
            FrameTube.curve([seatTop + [0, -0.012, 0.004], seatTop + (headTop - seatTop) * 0.5 + [0, -0.012, 0], headTop + [0, -0.027, -0.004]],
                            [0.0115, 0.0125, 0.0155], [0.0135, 0.0135, 0.019]),                             // top tube
            FrameTube.curve([headTop, headTop + (headBot - headTop) * 0.5, headBot],
                            [0.0185, 0.0185, 0.022], [0.026, 0.028, 0.030], steps: 3),                      // head tube
            [FrameTube(bb + [-0.036, 0, 0], bb + [0.036, 0, 0], 0.0205, 0.0205, 0.0205, 0.0205)],           // BB shell
            [FrameTube(headBot + [-0.026, -0.016, 0.005], headBot + [0.026, -0.016, 0.005], 0.014, 0.027, 0.014, 0.027)],  // fork crown
        ]
        for x: Float in [-1, 1] {
            parts.append(FrameTube.curve([bb + [0.026 * x, 0, -0.02], bb + (rearAxle - bb) * 0.5 + [0.046 * x, -0.006, 0], rearAxle + [0.056 * x, 0, 0]],
                                         [0.0085, 0.0075, 0.007], [0.0185, 0.0135, 0.0115], steps: 5))      // chainstay
            parts.append(FrameTube.curve([stayTop + [0.006 * x, 0, -0.012], stayTop + [0.034 * x, -0.055, -0.075], rearAxle + [0.056 * x, 0.004, 0]],
                                         [0.007, 0.0065, 0.006], [0.0125, 0.0105, 0.0095], steps: 6))       // seatstay
            parts.append(FrameTube.curve([headBot + [0.024 * x, -0.018, 0.005], headBot + [0.037 * x, -0.085, 0.027], frontAxle + [0.054 * x, 0, 0]],
                                         [0.0115, 0.0095, 0.007], [0.027, 0.024, 0.0115], steps: 8))        // fork blade
        }
        func grouped(_ parts: [[FrameTube]]) -> [FrameTube] {
            parts.enumerated().flatMap { g, part in part.map { var t = $0; t.group = g; return t } }
        }
        let frameNode = SCNNode(geometry: Self.fusedShape("frame", grouped(parts)).geometry(downTubeMaterial(frame, ink: frameInk)))
        frameNode.name = "frame"
        node.addChildNode(frameNode)

        // The seatpost carries straight on up the line of the seat tube to the saddle clamp.
        func onPost(_ y: Float) -> SIMD3<Float> { bb + up * ((y - bb.y) / up.y) }
        // Bare carbon parts: a slim aero seatpost, and a one-piece cockpit whose stem runs straight off the head tube.
        let se = stemEnd, barHalf: Float = 0.185   // 37 cm bar at the hoods, narrow like the pros ride
        var bare: [[FrameTube]] = [
            [FrameTube(onPost(seatTop.y - 0.004), onPost(hip.y - 0.100), 0.0095, 0.021, 0.0095, 0.019)],
            FrameTube.curve([headTop + [0, 0.001, 0.001], headTop + [0, 0.012, 0.003]], [0.0185, 0.0185], [0.026, 0.026], steps: 1),
            FrameTube.curve([headTop + [0, 0.018, 0.008], headTop + [0, 0.0205, 0.06], se], [0.0185, 0.0165, 0.019], [0.0155, 0.0115, 0.008], steps: 4),
        ]
        bare.append(FrameTube.curve([se + [-barHalf, -0.001, 0.002], se + [-barHalf * 0.55, 0.002, -0.002], se, se + [barHalf * 0.55, 0.002, -0.002], se + [barHalf, -0.001, 0.002]],
                                    [0.0095, 0.0062, 0.0068, 0.0062, 0.0095], [0.0115, 0.0195, 0.023, 0.0195, 0.0115], steps: 6))
        let bareNode = SCNNode(geometry: Self.fusedShape("cockpit", grouped(bare)).geometry(satin))
        bareNode.name = "frame"
        node.addChildNode(bareNode)
        let collarRing = SCNNode(geometry: SCNBox(width: 0.0245, height: 0.004, length: 0.0475, chamferRadius: 0.0018))  // seat clamp
        collarRing.geometry!.materials = [rubber]
        collarRing.simdPosition = seatTop + up * 0.011
        collarRing.simdOrientation = simd_quatf(from: [0, 1, 0], to: up)
        node.addChildNode(collarRing)

        // Saddle (short-nose race saddle): a thin shell, kicked up at the tail
        node.addChildNode(Self.loftNode([
            LoftRing(hip + [0, -0.041, -0.138], 0.050, 0.007),
            LoftRing(hip + [0, -0.047, -0.115], 0.068, 0.010),
            LoftRing(hip + [0, -0.051, -0.055], 0.060, 0.012),
            LoftRing(hip + [0, -0.051, 0.005], 0.034, 0.011),
            LoftRing(hip + [0, -0.052, 0.060], 0.020, 0.010),
            LoftRing(hip + [0, -0.056, 0.108], 0.016, 0.008),
        ], side: [1, 0, 0], mat: rubber))

        // Saddle rails down to a two-bolt clamp on the seatpost head.
        for x: Float in [-1, 1] {
            node.addChildNode(Self.loftNode([
                LoftRing(hip + [0.03 * x, -0.07, -0.1], 0.0035, 0.0035),
                LoftRing(hip + [0.024 * x, -0.09, -0.06], 0.0035, 0.0035),
                LoftRing(hip + [0.022 * x, -0.094, -0.02], 0.0035, 0.0035),
                LoftRing(hip + [0.022 * x, -0.094, 0.048], 0.0035, 0.0035),
                LoftRing(hip + [0.012 * x, -0.074, 0.082], 0.0035, 0.0035),
            ], side: [1, 0, 0], segments: 8, subdiv: 4, mat: brushed))
        }
        let clamp = SCNNode(geometry: SCNBox(width: 0.050, height: 0.014, length: 0.046, chamferRadius: 0.006))
        clamp.geometry!.materials = [satin]
        clamp.simdPosition = onPost(hip.y - 0.096)
        node.addChildNode(clamp)
        for z: Float in [-0.016, 0.016] {
            let bolt = SCNNode(geometry: SCNCylinder(radius: 0.004, height: 0.018))
            bolt.geometry!.materials = [brushed]
            bolt.simdPosition = onPost(hip.y - 0.096) + [0, 0, z]
            node.addChildNode(bolt)
        }

        // Taped drops and hoods.
        for x: Float in [-1, 1] {
            let corner = se + [barHalf * x, 0, 0]
            // One continuous drop: from the bar corner forward over the ramp, round the curve, back to the ends.
            // The path stays in a side plane, so the sideways axis gives a steady frame (no twisting or gaps).
            node.addChildNode(Self.loftNode([
                LoftRing(corner + [-0.004 * x, -0.001, -0.004], 0.0115, 0.0115),
                LoftRing(corner + [0.003 * x, -0.004, 0.035], 0.0115, 0.0115),
                LoftRing(corner + [0.006 * x, -0.015, 0.075], 0.012, 0.012),
                LoftRing(corner + [0.008 * x, -0.05, 0.102], 0.012, 0.012),
                LoftRing(corner + [0.011 * x, -0.092, 0.090], 0.0115, 0.0115),
                LoftRing(corner + [0.015 * x, -0.121, 0.048], 0.0115, 0.0115),
                LoftRing(corner + [0.019 * x, -0.127, -0.028], 0.0115, 0.0115),
            ], side: [1, 0, 0], segments: 16, subdiv: 5, mat: tape))
            // Brake hood: a rubber body sitting on the ramp, swelling toward the front and rising into a horn.
            node.addChildNode(Self.loftNode([
                LoftRing(corner + [0.006 * x, 0.003, 0.028], 0.0145, 0.015),
                LoftRing(corner + [0.006 * x, 0.01, 0.06], 0.0165, 0.02),
                LoftRing(corner + [0.007 * x, 0.02, 0.092], 0.0175, 0.025),
                LoftRing(corner + [0.007 * x, 0.034, 0.116], 0.0155, 0.024),
                LoftRing(corner + [0.007 * x, 0.05, 0.13], 0.011, 0.013),
            ], side: [1, 0, 0], segments: 18, subdiv: 4, mat: rubber))
            // Brake/shift lever: a broad blade pivoting from the front of the hood, curving down and back with the drop.
            node.addChildNode(Self.loftNode([
                LoftRing(corner + [0.007 * x, 0.022, 0.126], 0.0065, 0.009),
                LoftRing(corner + [0.008 * x, -0.02, 0.141], 0.006, 0.0115),
                LoftRing(corner + [0.01 * x, -0.065, 0.138], 0.005, 0.0105),
                LoftRing(corner + [0.011 * x, -0.1, 0.124], 0.0045, 0.009),
                LoftRing(corner + [0.011 * x, -0.118, 0.112], 0.004, 0.006),
            ], side: [1, 0, 0], segments: 12, subdiv: 4, mat: satin))
            // Shift paddle tucked behind the blade.
            node.addChildNode(Self.loftNode([
                LoftRing(corner + [0.003 * x, -0.012, 0.131], 0.004, 0.007),
                LoftRing(corner + [0.003 * x, -0.05, 0.13], 0.0035, 0.009),
                LoftRing(corner + [0.004 * x, -0.078, 0.121], 0.003, 0.006),
            ], side: [1, 0, 0], segments: 10, subdiv: 3, mat: satin))
        }

        // Crank (rotates): arms both sides, an aero chainring on a dished spider, road pedals.
        crank.simdPosition = bb
        for (x, a) in [(Float(0.08), Float(0)), (Float(-0.08), Float.pi)] {
            let sx: Float = x > 0 ? 1 : -1
            let root = SIMD3<Float>(x - 0.004 * sx, 0, 0)
            let armEnd = SIMD3<Float>(x, -cos(a) * crankLen, sin(a) * crankLen)
            crank.addChildNode(Self.loftNode([LoftRing(root, 0.011, 0.021), LoftRing(root + (armEnd - root) * 0.5, 0.008, 0.016),
                                              LoftRing(armEnd, 0.0075, 0.013)],
                                             side: [1, 0, 0], segments: 14, subdiv: 2, mat: satin))
            let pedal = SCNNode()                                  // kept level under the shoe by updateLegs
            pedal.name = "pedal"
            pedal.simdPosition = armEnd + [0.03 * sx, 0, 0]
            pedal.addChildNode(Self.loftNode([LoftRing([0, -0.002, -0.034], 0.016, 0.004), LoftRing([0, 0, -0.008], 0.03, 0.008),
                                              LoftRing([0, 0, 0.02], 0.027, 0.007), LoftRing([0, -0.002, 0.036], 0.014, 0.004)],
                                             side: [1, 0, 0], segments: 12, subdiv: 2, mat: satin))
            pedal.addChildNode(Self.tube([-0.03 * sx, 0, 0], [0, 0, 0], radius: 0.006, mat: steel))
            crank.addChildNode(pedal)
        }
        crank.addChildNode(Self.tube([-0.08, 0, 0], [0.08, 0, 0], radius: 0.012, mat: satin))
        let ringMat = Self.mat(NSColor(white: 0.05, alpha: 1), metal: 0.5, rough: 0.3)
        ringMat.isDoubleSided = true
        let teeth = Self.mat(NSColor(white: 0.2, alpha: 1), metal: 0.8, rough: 0.4)
        for (g, m) in [(Self.wheelParts.bigRing, teeth), (Self.wheelParts.smallRing, brushed), (Self.wheelParts.spider, ringMat)] {
            let c = g.copy() as! SCNGeometry
            c.materials = [m]
            crank.addChildNode(SCNNode(geometry: c))
        }

        // Bottle in a cage on the down tube.
        let dtDir = simd_normalize(headBot - (bb + [0, 0.02, 0]))
        let dtUp = SIMD3<Float>(0, dtDir.z, -dtDir.y)                 // out of the tube's top face
        let bottle = SCNNode()
        bottle.simdTransform = simd_float4x4(SIMD4<Float>(dtDir, 0), SIMD4<Float>(dtUp, 0), SIMD4<Float>(simd_cross(dtDir, dtUp), 0),
                                             SIMD4<Float>(bb + dtDir * 0.17 + dtUp * 0.094, 1))
        let bottleBody = Self.mat(NSColor(white: 0.9, alpha: 1), rough: 0.35)
        for (g, m) in [(Self.wheelParts.bottle, bottleBody), (Self.wheelParts.bottleCap, satin), (Self.wheelParts.bottleBand, neon),
                       (Self.wheelParts.cage, satin)] {
            let c = g.copy() as! SCNGeometry
            c.materials = [m]
            bottle.addChildNode(SCNNode(geometry: c))
        }
        let cageSpine = SCNNode(geometry: SCNBox(width: 0.15, height: 0.006, length: 0.02, chamferRadius: 0.002))
        cageSpine.geometry!.materials = [satin]
        cageSpine.simdPosition = [0.07, -0.0395, 0]
        bottle.addChildNode(cageSpine)
        Self.merge(bottle)
        bottle.name = "bottle"
        node.addChildNode(bottle)
        node.addChildNode(crank)
        buildDrivetrain(satin: satin, steel: steel, brushed: brushed)

        // Everything that never moves on its own is drawn as one piece: far fewer draw calls in a bunch of twenty.
        for w in wheels { Self.merge(w) }
        Self.merge(crank) { $0.name != "pedal" }
        for p in crank.childNodes where p.name == "pedal" { Self.merge(p) }
        Self.merge(node) { [body, crank] n in n !== body && n !== crank && n.name != "bottle" && n.name != "frame" && !self.wheels.contains(n) }
    }

    /// Replaces a node's children (those that `pick` allows) with a single node that holds all their shapes.
    static func merge(_ parent: SCNNode, _ pick: (SCNNode) -> Bool = { _ in true }) {
        let parts = parent.childNodes.filter(pick)
        guard parts.count > 1 else { return }
        let group = SCNNode()
        for p in parts { group.addChildNode(p) }        // moves it out of `parent`
        parent.addChildNode(group.flattenedClone())
    }

    /// Rear derailleur and chain on the drive side (−x). The chain runs from the big ring over the top to a mid cog,
    /// wraps it, drops through the derailleur's two jockey wheels in an S, and runs back along the bottom to the ring.
    private func buildDrivetrain(satin: SCNMaterial, steel: SCNMaterial, brushed: SCNMaterial) {
        let axle = rearAxle
        let cogR: Float = 0.05 - 5 * 0.0027, cogX: Float = -0.022 - 5 * 0.0028   // the 6th cog
        let ringR: Float = 0.1, ringX: Float = -0.058
        let up = axle + [0, -0.062, 0.008], low = axle + [0, -0.128, 0.032]      // jockey wheel centres
        let jr: Float = 0.017, jx: Float = -0.047
        // Chain path in the y–z plane: (z, y) around circles, straight runs between.
        func arc(_ c: SIMD3<Float>, _ r: Float, _ a0: Float, _ a1: Float, _ x: Float, _ n: Int = 8) -> [SIMD3<Float>] {
            (0...n).map { i in
                let a = a0 + (a1 - a0) * Float(i) / Float(n)
                return SIMD3<Float>(x, c.y + sin(a) * r, c.z + cos(a) * r)
            }
        }
        let bbC = bb
        var pts: [SIMD3<Float>] = []
        pts += arc(bbC, ringR, -.pi / 2, .pi / 2, ringX, 12)                // bottom → front → top of the ring
        pts += arc(axle, cogR, .pi / 2, .pi * 1.38, cogX, 8)                // over the top, round the back of the cog
        pts += arc(up, jr, .pi * 0.55, -.pi / 2, jx, 6)                     // round the front of the upper jockey
        pts += arc(low, jr, .pi * 0.95, .pi * 1.5, jx, 5)                   // round the back and under the lower jockey
        // ...then forward to the bottom of the ring (the first point), closing the loop.
        pts.append(pts[0])
        // Resample densely so the chain reads as a run of links.
        var path: [SIMD3<Float>] = []
        for i in 0..<(pts.count - 1) {
            let a = pts[i], b = pts[i + 1]
            let n = max(1, Int(simd_distance(a, b) / 0.012))
            for k in 0..<n { path.append(a + (b - a) * Float(k) / Float(n)) }
        }
        path.append(path[0])
        let chainMat = Self.mat(NSColor(white: 0.32, alpha: 1), metal: 0.9, rough: 0.35)
        chainMat.diffuse.contents = Self.paint(16, 64) { c, w, h in   // alternating inner/outer plates
            c.setFillColor(NSColor(white: 0.45, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.setFillColor(NSColor(white: 0.18, alpha: 1).cgColor)
            for k in stride(from: 0, to: Int(h), by: 8) { c.fill(CGRect(x: 0, y: CGFloat(k), width: w, height: 3)) }
        }
        chainMat.diffuse.wrapT = .repeat
        let L = zip(path, path.dropFirst()).reduce(Float(0)) { $0 + simd_distance($1.0, $1.1) }
        chainMat.diffuse.contentsTransform = SCNMatrix4MakeScale(1, CGFloat(L / 0.0508), 1)  // ½-inch pitch, 2 plates a link
        // One continuous band: thin across (x), tall in the plane of the drive, like the side plates.
        node.addChildNode(Self.loftNode(path.map { LoftRing($0, 0.0032, 0.0048) }, side: [1, 0, 0],
                                        segments: 6, subdiv: 1, mat: chainMat))
        // Rear derailleur: hanger knuckle off the dropout, parallelogram body, cage, two jockey wheels.
        let dark = Self.mat(NSColor(white: 0.1, alpha: 1), rough: 0.4)
        // Hanger and upper knuckle (bolted below the axle), a slanted parallelogram of two link plates, and the lower
        // knuckle that carries the cage.
        let knuckleB = axle + [-0.054, -0.03, -0.014]
        let knuckleP = SIMD3<Float>(jx - 0.013, up.y + 0.006, up.z + 0.002)
        node.addChildNode(Self.loftNode([
            LoftRing(axle + [-0.05, 0.004, -0.002], 0.006, 0.01),
            LoftRing(axle + [-0.052, -0.014, -0.008], 0.007, 0.011),
            LoftRing(knuckleB, 0.011, 0.014),
            LoftRing(knuckleB + [0, -0.012, 0.0], 0.009, 0.01),
        ], side: [1, 0, 0], segments: 14, subdiv: 3, mat: dark))
        for (dx, m) in [(Float(-0.009), brushed), (Float(0.004), dark)] {       // outer and inner link plates
            node.addChildNode(Self.loftNode([
                LoftRing(knuckleB + [dx, -0.002, 0.002], 0.0022, 0.009),
                LoftRing((knuckleB + knuckleP) / 2 + [dx, 0, 0], 0.0022, 0.0105),
                LoftRing(knuckleP + [dx + 0.002, 0.002, -0.002], 0.0022, 0.009),
            ], side: [1, 0, 0], segments: 10, subdiv: 2, mat: m))
        }
        node.addChildNode(Self.loftNode([
            LoftRing(knuckleP + [0.004, 0.01, -0.004], 0.008, 0.009),
            LoftRing(knuckleP, 0.011, 0.013),
            LoftRing(knuckleP + [0.004, -0.012, 0.004], 0.008, 0.009),
        ], side: [1, 0, 0], segments: 14, subdiv: 3, mat: dark))
        for c in [knuckleB + [-0.011, 0, 0], knuckleP + [-0.011, 0, 0]] {       // pivot bolts
            let bolt = SCNNode(geometry: SCNCylinder(radius: 0.0045, height: 0.004))
            bolt.geometry!.materials = [brushed]
            bolt.simdOrientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            bolt.simdPosition = c
            node.addChildNode(bolt)
        }
        // Gear cable: out of the back of the upper knuckle, looping round to the chainstay.
        node.addChildNode(Self.loftNode([
            LoftRing(knuckleB + [0.002, 0.004, -0.012], 0.0022, 0.0022),
            LoftRing(knuckleB + [0.004, 0.014, -0.04], 0.0022, 0.0022),
            LoftRing(axle + [-0.05, 0.022, -0.052], 0.0022, 0.0022),
            LoftRing(axle + [-0.05, 0.04, -0.024], 0.0022, 0.0022),
            LoftRing(axle + [-0.05, 0.03, 0.03], 0.0022, 0.0022),
        ], side: [1, 0, 0], segments: 6, subdiv: 4, mat: dark))
        for x in [jx + 0.0065, jx - 0.0065] {    // cage plates
            node.addChildNode(Self.loftNode([
                LoftRing([x, up.y + 0.006, up.z - 0.004], 0.0015, 0.013),
                LoftRing([x, (up.y + low.y) / 2, (up.z + low.z) / 2], 0.0015, 0.011),   // waisted cage plate
                LoftRing([x, low.y - 0.004, low.z + 0.004], 0.0015, 0.015),
            ], side: [1, 0, 0], segments: 8, subdiv: 3, mat: dark))
        }
        for c in [up, low] {
            let w = SCNNode(geometry: SCNCylinder(radius: CGFloat(jr - 0.001), height: 0.005))
            w.geometry!.materials = [dark]
            w.simdOrientation = simd_quatf(angle: .pi / 2, axis: [0, 0, 1])
            w.simdPosition = [jx, c.y, c.z]
            node.addChildNode(w)
            let hubCap = SCNNode(geometry: SCNCylinder(radius: 0.005, height: 0.015))
            hubCap.geometry!.materials = [steel]
            hubCap.simdOrientation = w.simdOrientation
            hubCap.simdPosition = w.simdPosition
            node.addChildNode(hubCap)
        }
    }

    // MARK: - Body

    private var human: HumanBody!
    private var shoes: [SCNNode] = []          // 0 = left (+x), 1 = right
    private static var bodyTextures: [String: NSImage] = [:]

    /// The body is a sculpted human mesh (HumanMesh) wearing a painted-on kit; helmet, glasses and shoes are separate
    /// models carried by the head and feet.
    private func buildBody() {
        let key = "\(kit.id)|\(kit.cut)|\(kit.primary)|\(kit.secondary)|\(kit.trim)|\(look.skin)"
        let tri = kit.cut == .tri
        let tex = Self.bodyTextures[key] ?? HumanMesh.texture(kit.cut, palette: bodyPalette(), fine: kit.cut == .champion || RiderKit.all.contains { $0.id == kit.id })
        Self.bodyTextures[key] = tex
        let skinMat = Self.texMat(tex, rough: 0.6)
        skinMat.normal.contents = HumanMesh.normalMap(kit.cut)
        skinMat.normal.mipFilter = .linear
        // Hands on the brake hoods.
        let wrist = stemEnd + [0.19, 0.072, 0.013]
        let seat = HumanBody.Seat(hips: hip + [0, 0.005, 0.0], hands: wrist)
        human = HumanBody(parent: body, material: skinMat, seat: seat,
                          torso: look.torso, limbs: look.limbs)

        // Head and head gear, modelled around the centre of the head and carried by the head bone.
        let head = SCNNode()
        head.simdTransform = human.headTransform(seat)
        head.name = "head"
        body.addChildNode(head)
        let accent = kit.cut == .tri ? kit.trim : kit.primary
        head.addChildNode(RiderHead.node(look: look, hair: look.hair ?? kit.hair))
        head.addChildNode(RiderGear.helmetNode(base: kit.helmet, accent: accent, trim: kit.trim))
        if look.glasses {
            head.addChildNode(RiderGear.glassesNode(tint: look.lens, frame: NSColor(white: 0.05, alpha: 1)))
        }

        let collar = SCNNode(geometry: RiderGear.collar.geometry(Self.mat(accent, rough: 0.62)))
        collar.simdTransform = human.collarTransform(seat)
        collar.castsShadow = false
        body.addChildNode(collar)

        if look.banana && !tri { body.addChildNode(bananaNode()) }   // the tri suit has no pockets

        // The helmet's shadow covers the rest of the head.
        head.enumerateHierarchy { n, _ in n.castsShadow = n.name == "shell" }

        // Road shoes, origin at the ankle, toe toward +z. Posed every frame with the legs.
        let shoeTex = RiderGear.shoeTexture(body: Self.white, accent: accent, dark: Self.charcoal)
        for s: Float in [1, -1] {
            let foot = RiderGear.shoeNode(side: s, body: Self.white, accent: accent, texture: shoeTex)
            body.addChildNode(foot)
            shoes.append(foot)
        }
    }

    /// A banana in the right-hand back pocket, its lower half inside. Laid out on the standing body, where the pocket's
    /// opening is at y = 0.26, and carried by the lower back.
    private func bananaNode() -> SCNNode {
        let mouth = SIMD3<Float>(-0.072, 0.262, -0.066)
        func ring(_ x: Float, _ y: Float, _ z: Float, _ r: Float) -> LoftRing {
            LoftRing((SIMD3<Float>(x, y, z) - mouth) * HumanMesh.scale, r, r * 0.94)
        }
        let peel = Self.texMat(Self.bananaPeel, rough: 0.5)
        let n = Self.loftNode([ring(-0.082, 0.158, 0.0300, 0.0120), ring(-0.084, 0.190, 0.0100, 0.0170),
                               ring(-0.087, 0.226, -0.0160, 0.0185), ring(-0.092, 0.262, -0.0455, 0.0180),
                               ring(-0.097, 0.291, -0.0720, 0.0138), ring(-0.100, 0.303, -0.0850, 0.0062),
                               ring(-0.103, 0.315, -0.1010, 0.0050), ring(-0.105, 0.321, -0.1090, 0.0060)],
                              side: [1, 0, 0], segments: 10, mat: peel)
        n.name = "banana"
        // The pocket stretched over it, with its hemmed edge.
        func cloth(_ x: Float, _ y: Float, _ z: Float, _ rx: Float, _ ry: Float) -> LoftRing {
            LoftRing((SIMD3<Float>(x, y, z) - mouth) * HumanMesh.scale, rx, ry)
        }
        let paint = bodyPalette()
        n.addChildNode(Self.loftNode([cloth(-0.080, 0.150, 0.034, 0.012, 0.010), cloth(-0.083, 0.182, 0.015, 0.023, 0.0185),
                                      cloth(-0.086, 0.214, -0.007, 0.028, 0.0205), cloth(-0.089, 0.240, -0.0275, 0.029, 0.0208)],
                                     side: [1, 0, 0], mat: Self.mat(paint[.jersey]!, rough: 0.6)))
        n.addChildNode(Self.loftNode([cloth(-0.0890, 0.2405, -0.0279, 0.0282, 0.0202), cloth(-0.0893, 0.2425, -0.0295, 0.0282, 0.0202)],
                                     side: [1, 0, 0], subdiv: 1, mat: Self.mat(paint[.pocket]!, rough: 0.6)))
        n.simdTransform = human.attachment("spine.002", restPosition: mouth)
        return n
    }
    /// Yellow peel with darker ridges and a few freckles, green toward the stem, brown at its cut end.
    private static let bananaPeel = paint(128, 256) { c, w, h in
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(red: 0.97, green: 0.79, blue: 0.13, alpha: 1).cgColor, NSColor(red: 0.98, green: 0.82, blue: 0.16, alpha: 1).cgColor,
            NSColor(red: 0.74, green: 0.73, blue: 0.20, alpha: 1).cgColor, NSColor(red: 0.50, green: 0.47, blue: 0.16, alpha: 1).cgColor,
            NSColor(red: 0.24, green: 0.16, blue: 0.08, alpha: 1).cgColor] as CFArray, locations: [0, 0.66, 0.80, 0.93, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: h), end: .zero, options: [])      // v runs down the image
        c.setFillColor(NSColor(red: 0.62, green: 0.44, blue: 0.08, alpha: 0.35).cgColor)
        for i in 0..<5 { c.fill(CGRect(x: (CGFloat(i) + 0.5) * w / 5 - 1.5, y: 0, width: 3, height: h)) }
        c.setFillColor(NSColor(red: 0.36, green: 0.22, blue: 0.08, alpha: 0.6).cgColor)
        for i in 0..<26 {
            let x = CGFloat(Sculpt.hash(i, 3)) * w, y = h * (0.35 + 0.6 * CGFloat(Sculpt.hash(i, 11)))
            c.fillEllipse(in: CGRect(x: x, y: y, width: 2.5, height: 5))
        }
    }

    private func bodyPalette() -> [HumanMesh.Region: NSColor] {
        let k = kit, tri = k.cut == .tri
        func mix(_ a: NSColor, _ b: NSColor, _ f: CGFloat) -> NSColor {
            let x = a.usingColorSpace(.sRGB) ?? a, y = b.usingColorSpace(.sRGB) ?? b
            return x.blended(withFraction: f, of: y) ?? x
        }
        func light(_ c: NSColor) -> Bool { let s = Sculpt.rgb(c); return s.x * 0.3 + s.y * 0.6 + s.z * 0.1 > 0.62 }
        let accent = tri ? k.trim : k.primary
        if k.cut == .champion {
            let grey = mix(k.primary, .black, 0.12)
            func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(red: r, green: g, blue: b, alpha: 1) }
            return [.skin: look.skin, .shoe: Self.white, .jersey: k.primary, .sleeve: k.primary, .collar: k.primary, .hem: k.primary,
                    .pocket: grey, .zip: grey, .wordmark: k.secondary, .shorts: k.shorts, .shortsPanel: mix(k.shorts, .white, 0.055),
                    .gripper: k.shorts, .sock: Self.white, .sockBand: Self.white, .sockBand2: Self.white, .glove: k.primary, .gloveTrim: grey,
                    .bandBlue: c(0.0, 0.33, 0.70), .bandRed: c(0.87, 0.08, 0.13), .bandBlack: c(0.03, 0.03, 0.03),
                    .bandYellow: c(1.0, 0.80, 0.0), .bandGreen: c(0.0, 0.55, 0.26)]
        }
        return [.skin: look.skin, .shoe: Self.white, .jersey: k.primary, .sleeve: k.primary, .side: k.secondary,
                .yoke: tri ? k.trim : k.secondary, .pinstripe: tri ? k.secondary : k.trim,
                .collar: mix(accent, .black, 0.25), .cuff: k.secondary, .cuffLine: light(k.primary) && light(k.trim) ? k.secondary : k.trim,
                .hem: k.secondary, .pocket: mix(k.primary, k.secondary, 0.6), .zip: mix(k.secondary, .black, 0.4),
                .wordmark: light(k.primary) ? (light(k.secondary) ? Self.charcoal : k.secondary) : Self.white,
                .shorts: k.shorts, .shortsPanel: mix(k.shorts, .white, 0.055), .gripper: accent,
                .sock: Self.white, .sockBand: accent, .sockBand2: k.secondary, .glove: k.secondary, .gloveTrim: accent]
    }

    /// Feet follow the pedals; the legs follow the feet.
    private func updateLegs(_ crankAngle: Float) {
        var ankles: [SIMD3<Float>] = [], pitch: [Float] = []
        for (s, side) in [Float(1), -1].enumerated() {
            let a = crankAngle + (side > 0 ? 0 : .pi)
            let x = 0.108 * side
            // Same circle as the crank node: bottom → back → top → front (forward pedalling).
            let pedal = SIMD3<Float>(x, bb.y - cos(a) * crankLen, bb.z - sin(a) * crankLen)
            // The cleat stays on the pedal while the foot rocks: heel highest just past the bottom of the stroke, lowest
            // as the leg pushes over the top. (The cleat is 79 mm below and 71 mm ahead of the ankle.)
            let tip = 0.12 + 0.12 * cos(a - 0.7)
            let ankle = pedal + [0, 0.079 * cos(tip) + 0.071 * sin(tip), 0.079 * sin(tip) - 0.071 * cos(tip)]
            ankles.append(ankle)
            pitch.append(tip + 0.12)
            shoes[s].simdPosition = ankle
            shoes[s].simdOrientation = simd_quatf(angle: tip, axis: [1, 0, 0])
        }
        human.setLegs(ankles: ankles, footPitch: pitch)
        // Keep the pedals level under the shoes.
        for p in crank.childNodes where p.name == "pedal" {
            p.simdOrientation = simd_quatf(angle: -crankAngle, axis: [1, 0, 0])
        }
    }

    // MARK: - Helpers

    /// A fused shape (frame, bare carbon parts) is the same for every rider, so it's built once per launch and shared (each rider copies it
    /// and sets its own paint).
    static func fusedShape(_ name: String, _ tubes: [FrameTube]) -> Sculpt.Shape {
        Sculpt.shape(name, near: 0.0030, far: 0.0060, farFrom: 12) { FusedFrame.geometry(tubes, cell: $0) }
    }

    /// The spaced-capitals "BRYATHLON" used on the wheels, frame and helmet, centred on a point, `width` wide. `stretch`
    /// scales its height, for textures whose pixels aren't square on the model.
    static func wordmark(_ ink: NSColor, width: CGFloat, centre: CGPoint, stretch: CGFloat = 1) {
        let font = NSFont(name: "Futura-CondensedExtraBold", size: 100) ?? .boldSystemFont(ofSize: 100), kern: CGFloat = 17.5
        let t = NSAttributedString(string: "BRYATHLON", attributes: [.font: font, .foregroundColor: ink, .kern: kern])
        let size = t.size(), k = width / (size.width - kern), c = NSGraphicsContext.current!.cgContext
        c.saveGState()
        c.translateBy(x: centre.x, y: centre.y)
        c.scaleBy(x: k, y: k / 1.18 * stretch)           // the wheels' letters are a little wider than the font's
        t.draw(at: NSPoint(x: -(size.width - kern) / 2, y: font.descender - font.capHeight / 2))
        c.restoreGState()
    }
    /// How far apart two colours are in lightness (0...1).
    static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        func l(_ c: NSColor) -> Float { simd_dot(Sculpt.rgb(c), [0.3, 0.59, 0.11]) }
        return CGFloat(abs(l(a) - l(b)))
    }

    /// Down tube paint: frame colour with "BRYATHLON" along each side, lettered like the wheels.
    /// Loft UVs: u around the tube (0 = +x side, 0.5 = −x side), v along it from the bottom bracket (0) up to the head tube (1).
    private func downTubeMaterial(_ frame: SCNMaterial, ink: NSColor) -> SCNMaterial {
        let img = Self.paint(512, 2048) { c, w, h in
            c.setFillColor(bike.frame.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            // Each side: text runs along v (image y), letters upright when seen from that side.
            // Texture v runs up the tube while the image y runs down, so both sides draw mirrored in y. Left side (+x,
            // front on the viewer's left): reads head tube → bottom bracket. Right side: bottom bracket → head tube.
            for (u, angle) in [(CGFloat(0), CGFloat.pi / 2), (CGFloat(1), .pi / 2), (CGFloat(0.5), -.pi / 2)] {
                c.saveGState()
                c.translateBy(x: u * w, y: h * 0.5)          // v = 0.5: centre of the tube
                c.rotate(by: angle)
                c.scaleBy(x: 1, y: -1)
                Self.wordmark(ink, width: h * 0.50, centre: .zero, stretch: 0.75)
                c.restoreGState()
            }
        }
        let m = Self.texMat(img, rough: 0)
        m.roughness.contents = frame.roughness.contents
        m.metalness.contents = frame.metalness.contents
        m.clearCoat.contents = frame.clearCoat.contents
        m.clearCoatRoughness.contents = frame.clearCoatRoughness.contents
        return m
    }

    static func paint(_ w: Int, _ h: Int, _ draw: (CGContext, CGFloat, CGFloat) -> Void) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ctx
        draw(ctx.cgContext, CGFloat(w), CGFloat(h))
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: NSSize(width: w, height: h))
        img.addRepresentation(rep)
        return img
    }

    /// Fills u0...u1 × v0...v1 (texture space, v = 0 at the top row of the image).
    static func fill(_ c: CGContext, _ color: NSColor, _ u0: Float, _ u1: Float, _ v0: Float, _ v1: Float, _ w: CGFloat, _ h: CGFloat) {
        c.setFillColor(color.cgColor)
        c.fill(CGRect(x: CGFloat(u0) * w, y: h - CGFloat(v1) * h, width: CGFloat(u1 - u0) * w, height: CGFloat(v1 - v0) * h))
    }

    static func mat(_ c: NSColor, metal: CGFloat = 0, rough: CGFloat = 0.6) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c
        m.metalness.contents = metal
        m.roughness.contents = rough
        return m
    }

    static func texMat(_ img: NSImage, rough: CGFloat) -> SCNMaterial {
        let m = mat(.white, rough: rough)
        m.diffuse.contents = img
        m.diffuse.mipFilter = .linear
        m.diffuse.wrapS = .repeat
        return m
    }

    /// Shapes every bike shares: built once, then each bike gives its own copies their materials.
    struct WheelParts {
        var rim, decal, hub, spokes, rotor, rotorSpider, cassette: SCNGeometry
        var bigRing, smallRing, spider: SCNGeometry
        var bottle, bottleCap, bottleBand, cage: SCNGeometry
    }
    static let wheelParts: WheelParts = {
        typealias P = SIMD2<Float>      // (x along the axle, radius)
        // Deep-section carbon rim (about 50 mm): wide at the tyre bed, tapering to a rounded nose.
        let rim = lathe([[P(-0.0125, 0.306), P(-0.0135, 0.3), P(-0.0135, 0.285), P(-0.0108, 0.270), P(-0.006, 0.2585),
                          P(-0.002, 0.2545), P(0.002, 0.2545), P(0.006, 0.2585), P(0.0108, 0.270), P(0.0135, 0.285),
                          P(0.0135, 0.3), P(0.0125, 0.306)]], closed: true, smooth: true, segments: 96)
        let decal = rimDecal(inner: SIMD2<Float>(0.0113, 0.2705), outer: SIMD2<Float>(0.0139, 0.2850))
        let hub = lathe([[P(0.05, 0.008), P(0.045, 0.012), P(0.036, 0.012), P(0.032, 0.024), P(0.028, 0.024), P(0.022, 0.013),
                          P(0, 0.011), P(-0.022, 0.013), P(-0.028, 0.024), P(-0.032, 0.024), P(-0.036, 0.012), P(-0.045, 0.012),
                          P(-0.05, 0.008)]], segments: 24)
        // 24 bladed spokes, laced from alternate hub flanges and crossing on the way to the rim.
        var segs: [(SIMD3<Float>, SIMD3<Float>, Float, Float)] = []
        for k in 0..<24 {
            let t = Float(k) * .pi / 12, lead: Float = (k % 4 < 2) ? 1.15 : -1.15
            let x: Float = k % 2 == 0 ? 0.03 : -0.03
            segs.append(([x, cos(t + lead) * 0.0225, sin(t + lead) * 0.0225], [0, cos(t) * 0.258, sin(t) * 0.258], 0.0011, 0.0005))
        }
        let spokes = prisms(segs)
        let rotor = lathe([[P(0.001, 0.062), P(0.001, 0.08), P(-0.001, 0.08), P(-0.001, 0.062)]], closed: true, segments: 48)
        var arms: [(SIMD3<Float>, SIMD3<Float>, Float, Float)] = []
        for k in 0..<6 {
            let t = Float(k) * .pi / 3
            arms.append(([0, cos(t + 0.5) * 0.018, sin(t + 0.5) * 0.018], [0, cos(t) * 0.066, sin(t) * 0.066], 0.0032, 0.0012))
        }
        let rotorSpider = prisms(arms)
        var cogs: [P] = [P(-0.0205, 0.014)]
        for k in 0..<11 {
            let r = 0.05 - Float(k) * 0.0027, x = -0.022 - Float(k) * 0.0028
            cogs += [P(x + 0.0008, r), P(x - 0.0008, r), P(x - 0.0008, r - 0.012), P(x - 0.002, r - 0.012)]
        }
        cogs.append(P(-0.022 - 11 * 0.0028, 0.014))
        let cassette = lathe([cogs], segments: 40)
        // Chainrings in the crank's own space (drive side, −x): a solid aero outer ring, a small inner ring, a dished spider.
        let bigRing = lathe([[P(-0.056, 0.066), P(-0.056, 0.102), P(-0.0575, 0.106), P(-0.0585, 0.106), P(-0.06, 0.102),
                              P(-0.06, 0.066)]], closed: true, segments: 72)
        let smallRing = lathe([[P(-0.05, 0.07), P(-0.05, 0.086), P(-0.053, 0.086), P(-0.053, 0.07)]], closed: true, segments: 60)
        let spider = lathe([[P(-0.0605, 0.068), P(-0.066, 0.04), P(-0.073, 0.02), P(-0.075, 0.0)]], smooth: true, segments: 48)
        // Bottle, lying along +x from its base, and its cage.
        let bottle = lathe([[P(0.165, 0.012), P(0.165, 0.033), P(0.152, 0.0365), P(0.108, 0.0365), P(0.1, 0.033), P(0.09, 0.033),
                             P(0.082, 0.0365), P(0.012, 0.0365), P(0.0, 0.03), P(0.0, 0.0)]], smooth: true, segments: 32)
        let bottleCap = lathe([[P(0.212, 0.0), P(0.212, 0.009), P(0.2, 0.011), P(0.198, 0.022), P(0.172, 0.024), P(0.165, 0.03),
                                P(0.165, 0.012)]], segments: 32)
        let bottleBand = lathe([[P(0.148, 0.0369), P(0.112, 0.0369)]], segments: 32)
        let cage = lathe([[P(0.03, 0.0372), P(0.03, 0.0395), P(0.018, 0.0395), P(0.018, 0.0372)],
                          [P(0.135, 0.0372), P(0.135, 0.0395), P(0.123, 0.0395), P(0.123, 0.0372)]], closed: true, segments: 32)
        return WheelParts(rim: rim, decal: decal, hub: hub, spokes: spokes, rotor: rotor, rotorSpider: rotorSpider,
                          cassette: cassette, bigRing: bigRing, smallRing: smallRing, spider: spider,
                          bottle: bottle, bottleCap: bottleCap, bottleBand: bottleBand, cage: cage)
    }()

    /// A painted band on both faces of the rim. The texture runs once round the wheel, its top edge at the tyre, and reads
    /// the right way from either side.
    static func rimDecal(inner: SIMD2<Float>, outer: SIMD2<Float>, segments: Int = 96) -> SCNGeometry {
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = [], idx: [UInt32] = []
        let d = simd_normalize(outer - inner), n = SIMD2<Float>(d.y, -d.x)
        for sx: Float in [1, -1] {
            let base = UInt32(verts.count)
            for j in 0...segments {
                let f = Float(j) / Float(segments), a = f * 2 * .pi
                for (p, v) in [(inner, 1.0), (outer, 0.0)] {
                    verts.append(SCNVector3(sx * p.x, p.y * cos(a), p.y * sin(a)))
                    norms.append(SCNVector3(sx * n.x, n.y * cos(a), n.y * sin(a)))
                    uvs.append(CGPoint(x: CGFloat(sx > 0 ? 1 - f : f), y: v))
                }
            }
            for j in 0..<segments {
                let a = base + UInt32(j * 2), b = a + 1, c = a + 2, e = a + 3
                idx += sx > 0 ? [a, b, c, b, e, c] : [a, c, b, b, c, e]
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                     SCNGeometrySource(textureCoordinates: uvs)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    /// Carbon-coloured band with two small "BRYATHLON" marks, opposite each other.
    static func rimPaint(_ ink: NSColor) -> NSImage {
        paint(4096, 40) { c, w, h in
            c.setFillColor(NSColor(white: 0.075, alpha: 1).cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let font = NSFont(name: "Futura-CondensedExtraBold", size: 40) ?? .boldSystemFont(ofSize: 40)
            let t = NSAttributedString(string: "BRYATHLON", attributes: [.font: font, .foregroundColor: ink, .kern: 7])
            let s = t.size()
            for x in [w * 0.25, w * 0.75] { t.draw(at: NSPoint(x: x - s.width / 2, y: (h - s.height) / 2)) }
        }
    }

    /// Surfaces of revolution about the x axis. Each profile is a run of (x, radius) points, anticlockwise seen with x
    /// to the right and radius up, so the outside is on the left of the direction of travel... i.e. the top of a
    /// shape runs toward −x. `smooth` shares normals along the profile; otherwise every band is flat-shaded.
    static func lathe(_ profiles: [[SIMD2<Float>]], closed: Bool = false, smooth: Bool = false, segments: Int = 48) -> SCNGeometry {
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = [], idx: [UInt32] = []
        for prof in profiles {
            let n = prof.count, bands = closed ? n : n - 1
            func bandNormal(_ i: Int) -> SIMD2<Float> {
                let d = prof[(i + 1) % n] - prof[i]
                return simd_length(d) > 0 ? simd_normalize(SIMD2<Float>(d.y, -d.x)) : [0, 1]
            }
            for i in 0..<bands {
                let i1 = (i + 1) % n
                var n0 = bandNormal(i), n1 = n0
                if smooth {
                    if closed || i > 0 { n0 = simd_normalize(bandNormal((i + bands - 1) % bands) + bandNormal(i)) }
                    if closed || i < bands - 1 { n1 = simd_normalize(bandNormal(i) + bandNormal((i + 1) % bands)) }
                }
                let base = UInt32(verts.count)
                for j in 0...segments {
                    let a = Float(j) / Float(segments) * 2 * .pi, c = cos(a), s = sin(a)
                    for (p, nn, v) in [(prof[i], n0, Float(i)), (prof[i1], n1, Float(i + 1))] {
                        verts.append(SCNVector3(p.x, p.y * c, p.y * s))
                        norms.append(SCNVector3(nn.x, nn.y * c, nn.y * s))
                        uvs.append(CGPoint(x: CGFloat(j) / CGFloat(segments), y: CGFloat(v) / CGFloat(bands)))
                    }
                }
                for j in 0..<segments {
                    let a = base + UInt32(j * 2), b = a + 1, d = a + 2, c = a + 3
                    idx += [a, b, d, b, c, d]
                }
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                     SCNGeometrySource(textureCoordinates: uvs)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    /// Many thin flat bars in one mesh (spokes, rotor arms). Each runs a → b; `u` is its half-width in the wheel's plane,
    /// `w` its half-thickness along the axle (x).
    static func prisms(_ bars: [(SIMD3<Float>, SIMD3<Float>, Float, Float)]) -> SCNGeometry {
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], idx: [UInt32] = []
        for (a, b, hu, hw) in bars {
            let dir = simd_normalize(b - a)
            let u = simd_normalize(simd_cross(dir, [1, 0, 0])), w = simd_cross(dir, u)
            let corners = [u * hu + w * hw, w * hw - u * hu, -u * hu - w * hw, u * hu - w * hw]
            for f in 0..<4 {
                let c0 = corners[f], c1 = corners[(f + 1) % 4]
                var nrm = simd_normalize(simd_cross(c1 - c0, dir))
                if simd_dot(nrm, c0 + c1) < 0 { nrm = -nrm }
                let base = UInt32(verts.count)
                for p in [a + c0, a + c1, b + c1, b + c0] { verts.append(SCNVector3(p)); norms.append(SCNVector3(nrm)) }
                if simd_dot(simd_cross((a + c1) - (a + c0), (b + c0) - (a + c0)), nrm) > 0 {
                    idx += [base, base + 1, base + 3, base + 1, base + 2, base + 3]
                } else {
                    idx += [base, base + 3, base + 1, base + 1, base + 3, base + 2]
                }
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms)],
                           elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
    }

    static func tube(_ a: SIMD3<Float>, _ b: SIMD3<Float>, radius: Float, mat: SCNMaterial) -> SCNNode {
        let len = max(simd_distance(a, b), 0.0001)
        let g = SCNCylinder(radius: CGFloat(radius), height: CGFloat(len))
        g.radialSegmentCount = 12
        g.materials = [mat]
        let n = SCNNode(geometry: g)
        n.simdPosition = (a + b) / 2
        n.simdOrientation = simd_quatf(from: [0, 1, 0], to: (b - a) / len)
        return n
    }

    static func loftNode(_ rings: [LoftRing], side: SIMD3<Float>, segments: Int = 20, subdiv: Int = 4, mat: SCNMaterial) -> SCNNode {
        let n = SCNNode(geometry: Loft.geometry(rings, side: side, segments: segments, subdiv: subdiv))
        n.geometry!.materials = [mat]
        return n
    }
}

// MARK: - Lofted meshes

struct LoftRing {
    var c: SIMD3<Float>   // centre
    var rx: Float         // half-size along the side axis
    var ry: Float         // half-size across it
    init(_ c: SIMD3<Float>, _ rx: Float, _ ry: Float) { self.c = c; self.rx = rx; self.ry = ry }
}

enum Loft {
    /// A smooth closed tube through `rings` (Catmull-Rom between them), with rounded end caps.
    /// UVs: u around (0 = +side axis, 0.25 = the axis "up" from it), v along the spine (0 at the first ring).
    static func geometry(_ input: [LoftRing], side: SIMD3<Float>, segments: Int = 20, subdiv: Int = 4) -> SCNGeometry {
        precondition(input.count >= 2)
        // 1. Smooth the spine.
        var rings: [LoftRing] = []
        let n = input.count
        for i in 0..<(n - 1) {
            let p0 = input[max(i - 1, 0)], p1 = input[i], p2 = input[i + 1], p3 = input[min(i + 2, n - 1)]
            for s in 0..<subdiv {
                let t = Float(s) / Float(subdiv)
                func cr(_ a: Float, _ b: Float, _ c: Float, _ d: Float) -> Float {
                    0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (-a + 3 * b - 3 * c + d) * t * t * t)
                }
                func crv(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>) -> SIMD3<Float> {
                    [cr(a.x, b.x, c.x, d.x), cr(a.y, b.y, c.y, d.y), cr(a.z, b.z, c.z, d.z)]
                }
                rings.append(LoftRing(crv(p0.c, p1.c, p2.c, p3.c),
                                      max(cr(p0.rx, p1.rx, p2.rx, p3.rx), 0.001), max(cr(p0.ry, p1.ry, p2.ry, p3.ry), 0.001)))
            }
        }
        rings.append(input[n - 1])

        // 2. Tangents, then rounded caps (quarter-ellipse profiles) at both ends.
        func tangent(_ r: [LoftRing], _ i: Int) -> SIMD3<Float> {
            let a = r[max(i - 1, 0)].c, b = r[min(i + 1, r.count - 1)].c
            let d = b - a
            return simd_length(d) > 1e-6 ? simd_normalize(d) : [0, 1, 0]
        }
        let t0 = tangent(rings, 0), t1 = tangent(rings, rings.count - 1)
        func cap(_ r: LoftRing, _ t: SIMD3<Float>, reversed: Bool) -> [LoftRing] {
            let depth = min(r.rx, r.ry) * 0.85
            var out: [LoftRing] = []
            for k in stride(from: 4, through: 1, by: -1) {
                let phi = Float(k) / 4 * (.pi / 2)
                let scale = max(cos(phi), 0.02)
                out.append(LoftRing(r.c + t * (reversed ? 1 : -1) * depth * sin(phi), r.rx * scale, r.ry * scale))
            }
            return reversed ? out.reversed() : out
        }
        rings = cap(rings[0], t0, reversed: false) + rings + cap(rings[rings.count - 1], t1, reversed: true)

        // 3. Frames, arc length, radius slope.
        let count = rings.count
        var tangents: [SIMD3<Float>] = []
        var arc: [Float] = [0]
        for i in 0..<count {
            tangents.append(tangent(rings, i))
            if i > 0 { arc.append(arc[i - 1] + simd_distance(rings[i].c, rings[i - 1].c)) }
        }
        let total = max(arc[count - 1], 1e-5)
        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = []
        verts.reserveCapacity(count * (segments + 1))
        for i in 0..<count {
            let r = rings[i], t = tangents[i]
            var sx = side - t * simd_dot(side, t)
            if simd_length(sx) < 1e-4 { sx = abs(t.x) < 0.9 ? simd_cross(t, [1, 0, 0]) : simd_cross(t, [0, 1, 0]) }
            sx = simd_normalize(sx)
            let uy = simd_cross(t, sx)
            // dr/ds for normals that lean along the spine where the radius changes (caps, bulges).
            let ia = max(i - 1, 0), ib = min(i + 1, count - 1)
            let ds = max(arc[ib] - arc[ia], 1e-5)
            let drx = (rings[ib].rx - rings[ia].rx) / ds, dry = (rings[ib].ry - rings[ia].ry) / ds
            for k in 0...segments {
                let th = Float(k) / Float(segments) * 2 * .pi
                let co = cos(th), si = sin(th)
                let p = r.c + sx * (r.rx * co) + uy * (r.ry * si)
                let e = simd_normalize(sx * (co / r.rx) + uy * (si / r.ry))
                let slope = drx * co * co + dry * si * si
                var nn = simd_normalize(e - t * slope)
                if i == 0 { nn = -t } else if i == count - 1 { nn = t }
                verts.append(SCNVector3(p))
                norms.append(SCNVector3(nn))
                uvs.append(CGPoint(x: CGFloat(Float(k) / Float(segments)), y: CGFloat(arc[i] / total)))
            }
        }
        var idx: [UInt32] = []
        idx.reserveCapacity((count - 1) * segments * 6)
        let row = UInt32(segments + 1)
        for i in 0..<(count - 1) {
            for k in 0..<segments {
                let a = UInt32(i) * row + UInt32(k), b = a + row
                idx += [a, a + 1, b, a + 1, b + 1, b]
            }
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                        SCNGeometrySource(textureCoordinates: uvs)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        return geo
    }
}

// MARK: - Fused frame (one seamless mesh)

/// One frame tube for the fused frame: a tapered aero section (rounded rectangle, flat sides) from a to b.
struct FrameTube {
    var a: SIMD3<Float>, b: SIMD3<Float>
    var wa: Float, da: Float      // half width (sideways) and half depth at a
    var wb: Float, db: Float      // ... and at b
    var group = 0                 // pieces of one curved tube share a group: joined exactly, not filleted
    var capA = true, capB = true  // rounded ends (only the outer ends of a curved tube)
    init(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ wa: Float, _ da: Float, _ wb: Float, _ db: Float) {
        self.a = a; self.b = b; self.wa = wa; self.da = da; self.wb = wb; self.db = db
    }

    /// A smoothly curved, smoothly tapering tube through `pts` (Catmull-Rom), cut into short straight pieces.
    static func curve(_ pts: [SIMD3<Float>], _ w: [Float], _ d: [Float], steps: Int = 8) -> [FrameTube] {
        let n = pts.count
        var samples: [(SIMD3<Float>, Float, Float)] = []
        for i in 0..<(n - 1) {
            let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, n - 1)]
            for s in 0..<steps {
                let t = Float(s) / Float(steps)
                let a = 2 * p1, b = (p2 - p0) * t, c = (2 * p0 - 5 * p1 + 4 * p2 - p3) * (t * t)
                let e = (3 * p1 - p0 - 3 * p2 + p3) * (t * t * t)
                samples.append((0.5 * (a + b + c + e), w[i] + (w[i + 1] - w[i]) * t, d[i] + (d[i + 1] - d[i]) * t))
            }
        }
        samples.append((pts[n - 1], w[n - 1], d[n - 1]))
        let last = samples.count - 2
        return (0...last).map { k in
            var t = FrameTube(samples[k].0, samples[k + 1].0, samples[k].1, samples[k].2, samples[k + 1].1, samples[k + 1].2)
            t.capA = k == 0; t.capB = k == last
            return t
        }
    }
}

/// Builds the whole frame as one closed surface: every tube is a signed distance field, the tubes are blended with a
/// smooth union (so the joints get real fillets, like a moulded carbon frame), and the surface is extracted with
/// "surface nets". UVs follow tube 0 (the down tube) the same way a loft would, so the down-tube logo texture works.
enum FusedFrame {
    static func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    struct Local { var tt: Float; var cx: Float; var cy: Float; var w: Float; var h: Float }

    static func local(_ p: SIMD3<Float>, _ t: FrameTube) -> Local {
        let ab = t.b - t.a, L = max(simd_length(ab), 1e-5), ax = ab / L
        let s = simd_dot(p - t.a, ax)
        let tt = min(max(s / L, 0), 1)
        var sx = SIMD3<Float>(1, 0, 0) - ax * ax.x
        if abs(ax.x) > 0.8 { sx = [0, 1, 0] - ax * ax.y }   // a tube running sideways: w is its height
        sx = simd_normalize(sx)
        let uy = simd_cross(ax, sx)
        let d = p - (t.a + ax * (tt * L))
        return Local(tt: tt, cx: simd_dot(d, sx), cy: simd_dot(d, uy),
                     w: t.wa + (t.wb - t.wa) * tt, h: t.da + (t.db - t.da) * tt)
    }

    static func dist(_ p: SIMD3<Float>, _ t: FrameTube) -> Float {
        let ab = t.b - t.a, L = max(simd_length(ab), 1e-5)
        let s = simd_dot(p - t.a, ab / L)
        let l = local(p, t)
        let r = min(l.w, l.h) * 0.8
        let qx = abs(l.cx) - (l.w - r), qy = abs(l.cy) - (l.h - r)
        let d2 = simd_length(SIMD2<Float>(max(qx, 0), max(qy, 0))) + min(max(qx, qy), 0) - r
        let de = max(t.capA ? -s : -1, t.capB ? s - L : -1)
        let e: Float = 0.004      // softened edge round the end caps
        return min(max(d2 + e, de + e), 0) + simd_length(SIMD2<Float>(max(d2 + e, 0), max(de + e, 0))) - e
    }

    static func field(_ p: SIMD3<Float>, _ tubes: [FrameTube], _ boxes: [(SIMD3<Float>, SIMD3<Float>)], k: Float) -> Float {
        // Within one tube, the piece whose axis is nearest decides (seamless along a curve); between tubes, a
        // smooth union makes the fillets.
        var d: Float = 1, first = true
        var bestAxis = Float.infinity, g: Float = 1
        for (i, t) in tubes.enumerated() {
            let (lo, hi) = boxes[i]
            let bound = simd_length(simd_max(simd_max(lo - p, p - hi), .zero))
            if bound <= 0.03 {
                let ab = t.b - t.a
                let tt = min(max(simd_dot(p - t.a, ab) / max(simd_dot(ab, ab), 1e-9), 0), 1)
                let axis = simd_distance(p, t.a + ab * tt)
                if axis < bestAxis { bestAxis = axis; g = dist(p, t) }
            } else if bestAxis == .infinity { g = min(g, bound) }
            if i == tubes.count - 1 || tubes[i + 1].group != t.group {
                d = first ? g : smin(d, g, k)
                first = false; g = 1; bestAxis = .infinity
            }
        }
        return d
    }

    static func geometry(_ tubes: [FrameTube], cell h: Float = 0.0035, blend kb: Float = 0.016) -> SCNGeometry {
        let boxes = tubes.map { t -> (SIMD3<Float>, SIMD3<Float>) in
            let m = max(max(t.wa, t.da), max(t.wb, t.db))
            return (simd_min(t.a, t.b) - m, simd_max(t.a, t.b) + m)
        }
        var lo = boxes[0].0, hi = boxes[0].1
        for b in boxes { lo = simd_min(lo, b.0); hi = simd_max(hi, b.1) }
        lo -= 0.02; hi += 0.02
        let nx = Int((hi.x - lo.x) / h) + 2, ny = Int((hi.y - lo.y) / h) + 2, nz = Int((hi.z - lo.z) / h) + 2
        func pos(_ i: Int, _ j: Int, _ k: Int) -> SIMD3<Float> { lo + SIMD3<Float>(Float(i), Float(j), Float(k)) * h }
        func idx(_ i: Int, _ j: Int, _ k: Int) -> Int { (k * ny + j) * nx + i }
        let f = SkinBody.sample(nx, ny, nz, cell: h, pos) { field($0, tubes, boxes, k: kb) }

        // One vertex per cell that the surface crosses: the average of its edge crossings.
        var cellVert = [Int32](repeating: -1, count: nx * ny * nz)
        var cv: [SIMD3<Float>] = []
        let corners: [(Int, Int, Int)] = [(0,0,0),(1,0,0),(0,1,0),(1,1,0),(0,0,1),(1,0,1),(0,1,1),(1,1,1)]
        let edges: [(Int, Int)] = [(0,1),(2,3),(4,5),(6,7),(0,2),(1,3),(4,6),(5,7),(0,4),(1,5),(2,6),(3,7)]
        for k in 0..<(nz - 1) { for j in 0..<(ny - 1) { for i in 0..<(nx - 1) {
            var v = [Float](repeating: 0, count: 8); var neg = 0
            for (c, o) in corners.enumerated() { v[c] = f[idx(i + o.0, j + o.1, k + o.2)]; if v[c] < 0 { neg += 1 } }
            if neg == 0 || neg == 8 { continue }
            var sum = SIMD3<Float>.zero; var n: Float = 0
            for (a, b) in edges where (v[a] < 0) != (v[b] < 0) {
                let t = v[a] / (v[a] - v[b])
                let pa = SIMD3<Float>(Float(corners[a].0), Float(corners[a].1), Float(corners[a].2))
                let pb = SIMD3<Float>(Float(corners[b].0), Float(corners[b].1), Float(corners[b].2))
                sum += pa + (pb - pa) * t; n += 1
            }
            cellVert[idx(i, j, k)] = Int32(cv.count)
            cv.append(pos(i, j, k) + sum / n * h)
        } } }

        func grad(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let e: Float = 0.0008
            let g = SIMD3<Float>(field(p + [e, 0, 0], tubes, boxes, k: kb) - field(p - [e, 0, 0], tubes, boxes, k: kb),
                                 field(p + [0, e, 0], tubes, boxes, k: kb) - field(p - [0, e, 0], tubes, boxes, k: kb),
                                 field(p + [0, 0, e], tubes, boxes, k: kb) - field(p - [0, 0, e], tubes, boxes, k: kb))
            return simd_length(g) > 1e-9 ? simd_normalize(g) : [0, 1, 0]
        }
        // UVs: down-tube coordinates (u around from the +x side, v from the bottom bracket up), as a loft would give.
        // Points that belong to another tube keep v outside the logo band so the lettering never spills onto them.
        func uv(_ p: SIMD3<Float>) -> SIMD2<Float> {
            let l = local(p, tubes[0])
            var u = atan2(l.cy / l.h, l.cx / l.w) / (2 * .pi)
            if u < 0 { u += 1 }
            var v = l.tt
            var nearest = 0, best = Float.infinity
            for t in tubes { let d = dist(p, t); if d < best { best = d; nearest = t.group } }
            if nearest != 0 || best < -0.003 || (p.y > tubes[0].b.y - 0.03) { v = v < 0.5 ? min(v, 0.12) : max(v, 0.88) }
            return [u, v]
        }
        // Snap each vertex onto the true surface (two Newton steps), so curved tubes come out smooth, not stepped.
        for n in cv.indices {
            for _ in 0..<2 { cv[n] -= grad(cv[n]) * field(cv[n], tubes, boxes, k: kb) }
        }
        let vn = cv.map(grad), vt = cv.map(uv)

        var verts: [SCNVector3] = [], norms: [SCNVector3] = [], uvs: [CGPoint] = [], tri: [UInt32] = []
        func quad(_ c: [Int]) {
            let ids = c.map { Int(cellVert[$0]) }
            if ids.contains(-1) { return }
            var q = ids.map { vt[$0] }
            if (q.map { $0.x }.max()! - q.map { $0.x }.min()!) > 0.5 { for n in 0..<4 where q[n].x < 0.5 { q[n].x += 1 } }
            let base = UInt32(verts.count)
            for (n, id) in ids.enumerated() {
                verts.append(SCNVector3(cv[id])); norms.append(SCNVector3(vn[id]))
                uvs.append(CGPoint(x: CGFloat(q[n].x), y: CGFloat(q[n].y)))
            }
            let p = ids.map { cv[$0] }
            let nrm = simd_cross(p[1] - p[0], p[2] - p[0])
            let out = vn[ids[0]] + vn[ids[1]] + vn[ids[2]] + vn[ids[3]]
            if simd_dot(nrm, out) >= 0 { tri += [base, base + 1, base + 2, base, base + 2, base + 3] }
            else { tri += [base, base + 2, base + 1, base, base + 3, base + 2] }
        }
        for k in 1..<(nz - 1) { for j in 1..<(ny - 1) { for i in 1..<(nx - 1) {
            let f0 = f[idx(i, j, k)] < 0
            if i + 1 < nx, f0 != (f[idx(i + 1, j, k)] < 0) {
                quad([idx(i, j - 1, k - 1), idx(i, j, k - 1), idx(i, j, k), idx(i, j - 1, k)])
            }
            if j + 1 < ny, f0 != (f[idx(i, j + 1, k)] < 0) {
                quad([idx(i - 1, j, k - 1), idx(i, j, k - 1), idx(i, j, k), idx(i - 1, j, k)])
            }
            if k + 1 < nz, f0 != (f[idx(i, j, k + 1)] < 0) {
                quad([idx(i - 1, j - 1, k), idx(i, j - 1, k), idx(i, j, k), idx(i - 1, j, k)])
            }
        } } }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms),
                                      SCNGeometrySource(textureCoordinates: uvs)],
                            elements: [SCNGeometryElement(indices: tri, primitiveType: .triangles)])
        return g
    }
}

// MARK: - Field sampling

/// Shared by the fused frame.
enum SkinBody {
    static func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    /// Samples a field on an nx×ny×nz grid: a coarse pass every 4 cells, then exact values only near the surface.
    static func sample(_ nx: Int, _ ny: Int, _ nz: Int, cell h: Float, _ pos: (Int, Int, Int) -> SIMD3<Float>,
                       _ F: (SIMD3<Float>) -> Float) -> [Float] {
        let c = 4
        let cx = nx / c + 2, cy = ny / c + 2, cz = nz / c + 2
        var coarse = [Float](repeating: 1, count: cx * cy * cz)
        for k in 0..<cz { for j in 0..<cy { for i in 0..<cx { coarse[(k * cy + j) * cx + i] = F(pos(i * c, j * c, k * c)) } } }
        let band = Float(c) * h * 1.8
        var f = [Float](repeating: 1, count: nx * ny * nz)
        for k in 0..<nz { for j in 0..<ny { for i in 0..<nx {
            let ci = i / c, cj = j / c, ck = k / c
            var near = false, v: Float = 1
            outer: for dk in 0...1 { for dj in 0...1 { for di in 0...1 {
                let w = coarse[((ck + dk) * cy + cj + dj) * cx + ci + di]
                if abs(w) < band { near = true; break outer }
                v = w
            } } }
            f[(k * ny + j) * nx + i] = near ? F(pos(i, j, k)) : v
        } } }
        return f
    }
}

/// Disk cache for the generated frame and body meshes (they take a few seconds to build). Keyed to this build of the
/// program, so any rebuild makes fresh ones.
enum ModelCache {
    static let version = "1"
    static var dir: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let exe = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let stamp = (try? exe.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? 0
        return base.appendingPathComponent("Bryathlon/models-v\(version)-\(exe.lastPathComponent)-\(Int(stamp))")
    }
    /// Has this build saved its meshes already?
    static var exists: Bool { dir.map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    static func load(_ name: String) -> [String: Any]? {
        guard let url = dir?.appendingPathComponent(name + ".bin"), let data = try? Data(contentsOf: url) else { return nil }
        let classes: [AnyClass] = [NSDictionary.self, NSString.self, SCNGeometry.self, SCNGeometrySource.self,
                                   SCNGeometryElement.self, SCNMaterial.self, NSArray.self, NSData.self, NSNumber.self]
        return (try? NSKeyedUnarchiver.unarchivedObject(ofClasses: classes, from: data)) as? [String: Any]
    }
    static func save(_ name: String, _ objects: [String: Any]) {
        guard let d = dir else { return }
        // Drop caches from older builds.
        let parent = d.deletingLastPathComponent()
        let folder = d.lastPathComponent
        let prefix = String(folder[..<folder.lastIndex(of: "-")!])   // same program, older builds
        for old in (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent.hasPrefix(prefix) && old != d { try? FileManager.default.removeItem(at: old) }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: objects as NSDictionary, requiringSecureCoding: false) {
            try? data.write(to: d.appendingPathComponent(name + ".bin"))
        }
    }
}
