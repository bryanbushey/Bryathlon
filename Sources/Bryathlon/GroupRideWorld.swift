import AppKit
import SceneKit
import TrainerCore
import simd

/// One rider in a group ride (the pacer is first).
struct GroupRider {
    var m: Double            // course metres
    var lateral: Double      // metres from the centre line (+ = rider's left)
    var speed: Double
    var cadence: Double
    var isPacer = false
    var wkg: Double?         // shown under the name of a rider who has one (the guest star)
}

/// Draws the group ride's riders in the 3D world: the bright blue pacer (with a floating PACER tag) and 19 others
/// in assorted original kits, legs turning at their cadence. The guest star comes last, with his name overhead.
@MainActor
final class GroupRideWorld {
    private var models: [RiderModel] = []
    private var cranks: [Double] = []
    private var wheels: [Double] = []
    private var shown: [Double] = []         // 1 = solid, 0 = faded out of the camera's way
    private var leans: [Double] = []
    private var starTag: SCNNode?
    private let starPower = SCNNode()        // his live W/kg, small, under his name
    private var starPowerText = "", starPowerAge = 1.0
    let root = SCNNode()

    static let pacerKit = RiderKit(id: "pacer", name: "Pacer", cut: .road,
                                   primary: NSColor(red: 0.0, green: 0.56, blue: 1.0, alpha: 1),
                                   secondary: NSColor(red: 0.02, green: 0.25, blue: 0.62, alpha: 1),
                                   trim: NSColor(red: 0.55, green: 0.95, blue: 1.0, alpha: 1),
                                   helmet: NSColor(red: 0.0, green: 0.56, blue: 1.0, alpha: 1),
                                   bikeAccent: NSColor(red: 0.3, green: 0.9, blue: 1.0, alpha: 1))

    /// The guest star: the world champion's white UAE jersey with the five stripes. Plain lettering, no sponsor logos.
    static let starKit = RiderKit(id: "star", name: StarRider.name, cut: .champion,
                                  primary: NSColor(white: 0.96, alpha: 1), secondary: NSColor(white: 0.07, alpha: 1),
                                  trim: NSColor(red: 0.86, green: 0.07, blue: 0.12, alpha: 1), helmet: NSColor(white: 0.97, alpha: 1),
                                  bikeAccent: NSColor(red: 0.86, green: 0.07, blue: 0.12, alpha: 1))
    private static var starLook: RiderLook {
        var l = RiderLook()
        l.torso = 0.93; l.limbs = 0.93        // 66 kg
        l.hair = NSColor(red: 0.42, green: 0.29, blue: 0.17, alpha: 1)
        return l
    }

    /// Club-kit-style colour pairs (no real teams).
    private static let palette: [(NSColor, NSColor)] = [
        (NSColor(red: 0.85, green: 0.1, blue: 0.12, alpha: 1), NSColor(white: 0.1, alpha: 1)),
        (NSColor(white: 0.95, alpha: 1), NSColor(red: 0.1, green: 0.3, blue: 0.2, alpha: 1)),
        (NSColor(red: 1.0, green: 0.8, blue: 0.1, alpha: 1), NSColor(white: 0.12, alpha: 1)),
        (NSColor(red: 0.12, green: 0.55, blue: 0.3, alpha: 1), NSColor(white: 0.95, alpha: 1)),
        (NSColor(red: 0.45, green: 0.2, blue: 0.6, alpha: 1), NSColor(red: 0.95, green: 0.85, blue: 0.2, alpha: 1)),
        (NSColor(white: 0.12, alpha: 1), NSColor(red: 0.95, green: 0.3, blue: 0.5, alpha: 1)),
        (NSColor(red: 0.95, green: 0.55, blue: 0.75, alpha: 1), NSColor(white: 0.15, alpha: 1)),
        (NSColor(red: 0.55, green: 0.62, blue: 0.7, alpha: 1), NSColor(red: 0.8, green: 0.15, blue: 0.1, alpha: 1)),
        (NSColor(red: 0.1, green: 0.15, blue: 0.35, alpha: 1), NSColor(red: 0.95, green: 0.6, blue: 0.1, alpha: 1)),
        (NSColor(red: 0.6, green: 0.85, blue: 0.2, alpha: 1), NSColor(white: 0.1, alpha: 1)),
    ]

    private func build() {
        for i in 0..<Self.count {
            let kit: RiderKit
            if i == 0 {
                kit = Self.pacerKit
            } else if i == Self.starIndex {
                kit = Self.starKit
            } else {
                let (a, b) = Self.palette[(i - 1) % Self.palette.count]
                let swap = i > Self.palette.count
                kit = RiderKit(id: "bot\(i)", name: "Rider \(i)", cut: .road, primary: swap ? b : a, secondary: swap ? a : b,
                               trim: NSColor(white: 0.95, alpha: 1), helmet: i % 3 == 0 ? NSColor(white: 0.95, alpha: 1) : (swap ? a : b),
                               bikeAccent: i % 2 == 0 ? a : NSColor(white: 0.9, alpha: 1))
            }
            // Mixed bikes in the bunch; the pacer rides a blue one.
            let m = RiderModel(kit: kit, bike: i == 0 ? .blue : i == Self.starIndex ? .white : BikeStyle.all[(i * 3) % BikeStyle.all.count],
                               look: i == Self.starIndex ? Self.starLook : .bunch(i))
            root.addChildNode(m.node)
            models.append(m)
            cranks.append(Double(i) * 0.7)
            wheels.append(0)
            shown.append(1)
            leans.append(0)
        }
        addTag("PACER", color: NSColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 1), to: models[0].node)
        starTag = addTag(StarRider.name.uppercased(), color: NSColor(red: 1.0, green: 0.84, blue: 0.2, alpha: 1), to: models[Self.starIndex].node, lift: 0.8)   // clear of the PACER tag
        starTag?.childNodes.first?.position.y = 0.76            // room for the W/kg between the name and the arrow
        starPower.position = SCNVector3(0, 0.44, 0)
        starTag?.addChildNode(starPower)
        addGlow(to: models[0].node)
    }

    /// Twice a second is plenty to read, and new lettering isn't free.
    private func showStarPower(_ wkg: Double, dt: Double) {
        starPowerAge += dt
        let s = String(format: "%.1f W/kg", wkg)
        guard starPowerAge > 0.5, s != starPowerText else { return }
        starPowerAge = 0; starPowerText = s
        let text = SCNText(string: s, extrusionDepth: 0.02)
        text.font = NSFont(name: "Futura-CondensedExtraBold", size: 0.26) ?? .boldSystemFont(ofSize: 0.26)
        text.flatness = 0.01
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = NSColor.white
        text.materials = [m]
        starPower.geometry = text
        let (lo, hi) = text.boundingBox
        starPower.pivot = SCNMatrix4MakeTranslation((lo.x + hi.x) / 2, lo.y, 0)
    }

    /// A name above a rider's head, always facing the camera.
    @discardableResult
    private func addTag(_ name: String, color: NSColor, to rider: SCNNode, lift: CGFloat = 0) -> SCNNode {
        let text = SCNText(string: name, extrusionDepth: 0.02)
        text.font = NSFont(name: "Futura-CondensedExtraBold", size: 0.45) ?? .boldSystemFont(ofSize: 0.45)
        text.flatness = 0.01
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        text.materials = [m]
        let label = SCNNode(geometry: text)
        let (lo, hi) = label.boundingBox
        label.pivot = SCNMatrix4MakeTranslation((lo.x + hi.x) / 2, lo.y, 0)
        label.position = SCNVector3(0, 0.42, 0)
        // Arrow under the tag, pointing down at the rider, bobbing gently.
        let tri = NSBezierPath()
        tri.move(to: NSPoint(x: -0.22, y: 0.26)); tri.line(to: NSPoint(x: 0.22, y: 0.26)); tri.line(to: NSPoint(x: 0, y: 0))
        tri.close()
        let arrowShape = SCNShape(path: tri, extrusionDepth: 0.03)
        arrowShape.materials = [m]
        let arrow = SCNNode(geometry: arrowShape)
        arrow.position = SCNVector3(0, 0.08, 0)
        let bob = SCNAction.sequence([.moveBy(x: 0, y: 0.1, z: 0, duration: 0.6), .moveBy(x: 0, y: -0.1, z: 0, duration: 0.6)])
        bob.timingMode = .easeInEaseOut
        arrow.runAction(.repeatForever(bob))
        let tag = SCNNode()
        tag.position = SCNVector3(0, 1.85 + lift, 0)
        tag.constraints = [SCNBillboardConstraint()]
        tag.addChildNode(label)
        tag.addChildNode(arrow)
        rider.addChildNode(tag)
        return tag
    }

    /// Thin blue outline on the pacer (inverted hull): each part gets a copy pushed out along its normals, drawn
    /// back faces only in flat blue, so only a crisp rim shows around the silhouette. No halo, no tint.
    private func addGlow(to pacer: SCNNode) {
        let blue = NSColor(red: 0.78, green: 0.93, blue: 1.0, alpha: 1)   // ice white, reads against the blue kit
        let outline = SCNMaterial()
        outline.lightingModel = .constant
        outline.diffuse.contents = blue
        outline.cullMode = .front
        outline.shaderModifiers = [.geometry: "_geometry.position.xyz += _geometry.normal * 0.022;"]
        var parts: [SCNNode] = []
        pacer.enumerateHierarchy { n, _ in
            guard let g = n.geometry, let m = g.firstMaterial, m.lightingModel != .constant else { return }
            parts.append(n)
        }
        for n in parts {
            let g = n.geometry!.copy() as! SCNGeometry
            g.levelsOfDetail = nil                  // the light versions carry the rider's own materials
            g.materials = [outline]
            let shell = SCNNode(geometry: g)
            shell.name = "pacer-outline"
            if let sk = n.skinner {        // the rider's skin bends with its bones, so its outline must too
                let s2 = SCNSkinner(baseGeometry: g, bones: sk.bones, boneInverseBindTransforms: sk.boneInverseBindTransforms,
                                    boneWeights: sk.boneWeights, boneIndices: sk.boneIndices)
                s2.skeleton = sk.skeleton
                shell.skinner = s2
                n.parent?.addChildNode(shell)
            } else {
                n.addChildNode(shell)
            }
        }
    }

    static let count = 21         // pacer, 19 others, guest star
    static let starIndex = count - 1

    func update(_ riders: [GroupRider], layout: CourseLayout, userM: Double, userLateral: Double, dt: Double) {
        guard !riders.isEmpty else {
            root.isHidden = true
            return
        }
        if models.isEmpty { build() }
        root.isHidden = false
        // His name grows with distance, so it can still be read when he's off the front.
        if riders.count > Self.starIndex {
            let away = abs(riders[Self.starIndex].m - userM)
            showStarPower(riders[Self.starIndex].wkg ?? 0, dt: dt)
            starTag?.simdScale = SIMD3(repeating: Float(min(max(away / 22, 1), 6)))
        }
        for (i, r) in riders.enumerated() where i < models.count {
            let node = models[i].node
            // Only draw (and animate) riders near you.
            guard abs(r.m - userM) < 220 else { node.isHidden = true; continue }
            // Whoever rides between you and the chase camera would fill the screen, so they fade out. Not the guest star:
            // seeing him come by is the point.
            let behind = userM - r.m
            let inTheWay = i != Self.starIndex && behind > 1.7 && behind < 6 && abs(r.lateral - userLateral) < 1.4
            shown[i] += max(-dt * 4, min(dt * 4, (inTheWay ? 0 : 1) - shown[i]))
            node.opacity = shown[i]
            node.isHidden = shown[i] < 0.01
            let p = layout.pose(at: r.m, lateral: r.lateral)
            let ahead = layout.pose(at: r.m + 1.5, lateral: r.lateral)
            let pitch = atan2(ahead.y - p.y, 1.5)
            leans[i] += (layout.lean(at: r.m, speed: r.speed) - leans[i]) * min(1, dt * 5)
            node.simdPosition = SIMD3(Float(p.x), Float(p.y) + 0.05, Float(p.z))
            node.simdOrientation = simd_quatf(angle: Float(p.heading), axis: [0, 1, 0])
                * simd_quatf(angle: Float(-pitch), axis: [1, 0, 0])
                * simd_quatf(angle: Float(-leans[i]), axis: [0, 0, 1])     // tips from the tyres, into the bend
            cranks[i] += r.cadence / 60 * 2 * .pi * dt
            wheels[i] += r.speed / 0.34 * dt
            if abs(r.m - userM) < 90 {
                models[i].update(crankAngle: cranks[i], wheelAngle: wheels[i], effort: min(r.cadence / 100, 1))
            }
        }
    }
}
