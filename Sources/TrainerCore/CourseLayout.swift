import Foundation

/// The course's shape on the ground: a smooth closed loop whose length equals the lap length.
/// Points are spaced evenly by distance, so position(at:) is a cheap lookup.
public struct CourseLayout: Sendable {
    public struct Pose: Equatable, Sendable {
        public var x: Double        // metres, east
        public var z: Double        // metres, south (SceneKit's +z)
        public var y: Double        // elevation
        public var heading: Double  // radians, direction of travel in the x/z plane (atan2(dx, dz))
    }

    public let course: Course
    public let spacing: Double
    public private(set) var xs: [Double] = []
    public private(set) var zs: [Double] = []

    /// `wobble` shapes the loop: (harmonic, amplitude, phase) on a circle's radius.
    /// Factor from the course's outline metres to the layout (the outline is stretched to the lap length).
    public private(set) var outlineScale: Double = 1

    public init(course: Course, spacing: Double = 5,
                wobble: [(Int, Double, Double)] = [(2, 0.22, 0.4), (3, 0.12, 1.9), (5, 0.05, 0.7)]) {
        self.course = course
        self.spacing = spacing
        let length = max(course.lapLengthM, 100)

        // Fine closed curve (a real outline through Catmull-Rom, or the generated polar loop), then measure it.
        var px: [Double] = [], pz: [Double] = []
        if let o = course.outline, o.count >= 3 {
            let m = o.count, sub = 24
            for i in 0..<m {
                let p0 = o[(i - 1 + m) % m], p1 = o[i], p2 = o[(i + 1) % m], p3 = o[(i + 2) % m]
                for s in 0..<sub {
                    let t = Double(s) / Double(sub)
                    func cr(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
                        0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (-a + 3 * b - 3 * c + d) * t * t * t)
                    }
                    px.append(cr(p0.x, p1.x, p2.x, p3.x)); pz.append(cr(p0.z, p1.z, p2.z, p3.z))
                }
            }
            px.append(o[0].x); pz.append(o[0].z)
        } else {
            for i in 0...4000 {
                let t = Double(i) / 4000 * 2 * .pi
                var r = 1.0
                for (h, a, ph) in wobble { r += a * sin(Double(h) * t + ph) }
                px.append(r * cos(t)); pz.append(r * sin(t))
            }
        }
        let n = px.count - 1
        var cum = [0.0]
        for i in 1...n { cum.append(cum[i - 1] + hypot(px[i] - px[i - 1], pz[i] - pz[i - 1])) }
        let scale = length / cum[n]
        self.outlineScale = scale

        // Resample at even spacing along the scaled curve.
        let count = Int((length / spacing).rounded())
        var j = 0
        for k in 0..<count {
            let target = Double(k) * spacing / scale
            while j < n - 1 && cum[j + 1] < target { j += 1 }
            let f = (target - cum[j]) / max(cum[j + 1] - cum[j], 1e-12)
            xs.append((px[j] + (px[j + 1] - px[j]) * f) * scale)
            zs.append((pz[j] + (pz[j + 1] - pz[j]) * f) * scale)
        }
    }

    public var count: Int { xs.count }

    /// Pose at a ride distance (wraps every lap). `lateral` shifts sideways (+ = right of travel).
    public func pose(at rideM: Double, lateral: Double = 0) -> Pose {
        guard count > 1 else { return Pose(x: 0, z: 0, y: 0, heading: 0) }
        let d = course.lapPosition(rideM)
        let fi = d / spacing
        let i = Int(fi) % count, i2 = (i + 1) % count
        let f = fi - floor(fi)
        let x = xs[i] + (xs[i2] - xs[i]) * f
        let z = zs[i] + (zs[i2] - zs[i]) * f
        // Heading from a few points ahead/behind, blended between the two nearest points: one heading per
        // 5 m stretch would make riders snap round corners in steps.
        let h0 = pointHeading(i)
        let heading = h0 + remainder(pointHeading(i2) - h0, 2 * .pi) * f
        // Right of travel when facing +heading: (cos h, -sin h) in (x, z).
        return Pose(x: x + cos(heading) * lateral, z: z - sin(heading) * lateral,
                    y: course.elevation(at: rideM), heading: heading)
    }

    /// How far a rider tips into the bend here, in radians (+ = towards +lateral). The angle that balances the turn at
    /// this speed, played up a little so it reads from the chase camera, and eased off well before a bike would slide.
    public func lean(at rideM: Double, speed: Double) -> Double {
        let reach = 8.0                     // look a little either side, so the lean builds and fades smoothly
        let turn = remainder(pose(at: rideM + reach).heading - pose(at: rideM - reach).heading, 2 * .pi) / (2 * reach)
        let limit = 0.40
        return limit * tanh(1.6 * atan(turn * speed * speed / 9.81) / limit)
    }

    /// Where a ride distance falls on the real-world map; nil if the course has no place on it.
    public func coordinate(at rideM: Double) -> GeoPoint? {
        guard let origin = course.origin else { return nil }
        let p = pose(at: rideM)
        // A real outline is stretched a little to the official lap length: undo that, so the line follows the real road.
        let s = course.outline == nil ? 1 : outlineScale
        return origin.offset(x: p.x / s, z: p.z / s)
    }

    /// Direction of travel at layout point `i`, from its neighbours two points either side.
    private func pointHeading(_ i: Int) -> Double {
        let a = (i - 2 + count) % count, b = (i + 2) % count
        return atan2(xs[b] - xs[a], zs[b] - zs[a])
    }

    public var bounds: (minX: Double, maxX: Double, minZ: Double, maxZ: Double) {
        (xs.min() ?? 0, xs.max() ?? 0, zs.min() ?? 0, zs.max() ?? 0)
    }
}
