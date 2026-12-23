import Foundation

/// A spot on the real-world map, degrees (WGS84).
public struct GeoPoint: Equatable, Sendable {
    public var latitude: Double, longitude: Double
    public init(_ latitude: Double, _ longitude: Double) { self.latitude = latitude; self.longitude = longitude }

    /// The point `x` metres east and `z` metres south. Same metres-per-degree as the map generators in scripts/maps,
    /// so a real track's outline goes back to exactly the coordinates it came from.
    public func offset(x: Double, z: Double) -> GeoPoint {
        GeoPoint(latitude - z / 110_540, longitude + x / (111_320 * cos(latitude * .pi / 180)))
    }
}

/// A looping road: elevation against distance. Speed on it comes from VirtualBike with the local grade.
public struct Course: Identifiable, Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public var distanceM: Double
        public var elevationM: Double
        public init(_ d: Double, _ e: Double) { distanceM = d; elevationM = e }
    }

    /// A point of a real track's outline, metres: x east, z south.
    public struct OutlinePoint: Equatable, Sendable {
        public var x: Double, z: Double
        public init(_ x: Double, _ z: Double) { self.x = x; self.z = z }
    }

    /// What the 3D world around the road looks like.
    public enum Scenery: String, Sendable { case desert, parkland }

    public var id: String
    public var name: String
    public var summary: String
    /// Sorted by distance; first at 0, last at the lap length. A loop ends at its start elevation.
    public var points: [Point]
    /// Real-world shape of the loop (closed; scaled to the lap length). Nil = Bryathlon's generated loop.
    public var outline: [OutlinePoint]?
    public var scenery: Scenery
    /// Data credit to show with the map (licences that require attribution).
    public var credit: String?
    /// Where the outline's (0, 0) sits on the real-world map, for the route map on Strava. Nil = no map.
    public var origin: GeoPoint?

    public init(id: String, name: String, summary: String, points: [Point],
                outline: [OutlinePoint]? = nil, scenery: Scenery = .desert, credit: String? = nil,
                origin: GeoPoint? = nil) {
        self.id = id; self.name = name; self.summary = summary
        self.points = points.sorted { $0.distanceM < $1.distanceM }
        self.outline = outline; self.scenery = scenery; self.credit = credit; self.origin = origin
    }

    /// Evenly spaced elevations over a lap of `length` metres (closes the loop at the first value).
    public static func profile(_ elevations: [Double], length: Double) -> [Point] {
        guard let first = elevations.first else { return [] }
        let step = length / Double(elevations.count)
        return elevations.enumerated().map { Point(Double($0.offset) * step, $0.element) } + [Point(length, first)]
    }

    public var lapLengthM: Double { points.last?.distanceM ?? 0 }
    public var minElevation: Double { points.map(\.elevationM).min() ?? 0 }
    public var maxElevation: Double { points.map(\.elevationM).max() ?? 0 }

    /// Total climbing per lap.
    public var gainM: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + max($1.1.elevationM - $1.0.elevationM, 0) }
    }

    /// Position within the lap for a ride distance.
    public func lapPosition(_ rideM: Double) -> Double {
        let l = lapLengthM
        guard l > 0 else { return 0 }
        let m = rideM.truncatingRemainder(dividingBy: l)
        return m < 0 ? m + l : m
    }

    public func lap(_ rideM: Double) -> Int { lapLengthM > 0 ? Int(rideM / lapLengthM) + 1 : 1 }

    /// Elevation (linear between points) at a ride distance.
    public func elevation(at rideM: Double) -> Double {
        let d = lapPosition(rideM)
        guard let i = segmentIndex(d) else { return points.first?.elevationM ?? 0 }
        let a = points[i], b = points[i + 1]
        let f = (d - a.distanceM) / max(b.distanceM - a.distanceM, 0.001)
        return a.elevationM + (b.elevationM - a.elevationM) * f
    }

    /// Grade as a fraction (0.05 = 5%) at a ride distance.
    public func grade(at rideM: Double) -> Double {
        let d = lapPosition(rideM)
        guard let i = segmentIndex(d) else { return 0 }
        let a = points[i], b = points[i + 1]
        return (b.elevationM - a.elevationM) / max(b.distanceM - a.distanceM, 0.001)
    }

    private func segmentIndex(_ d: Double) -> Int? {
        guard points.count >= 2 else { return nil }
        var lo = 0, hi = points.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].distanceM <= d { lo = mid } else { hi = mid }
        }
        return lo
    }

    /// Smooth profile from (distance, elevation) control points every `step` metres (cosine eased).
    public static func eased(_ control: [(Double, Double)], step: Double = 50) -> [Point] {
        guard let last = control.last else { return [] }
        var out: [Point] = []
        var j = 0
        var d = 0.0
        while d <= last.0 {
            while j < control.count - 2 && control[j + 1].0 <= d { j += 1 }
            let a = control[j], b = control[min(j + 1, control.count - 1)]
            let f = b.0 > a.0 ? (d - a.0) / (b.0 - a.0) : 0
            let e = (1 - cos(.pi * min(max(f, 0), 1))) / 2
            out.append(Point(d, a.1 + (b.1 - a.1) * e))
            d += step
        }
        if out.last?.distanceM != last.0 { out.append(Point(last.0, last.1)) }
        return out
    }
}

public extension Course {
    /// The old behaviour: a dead-flat road.
    static let flat = Course(id: "flat", name: "Flat road", summary: "No hills: speed from power only",
                             points: [Point(0, 0), Point(10_000, 0)])

    /// Not a real road, so its Strava map is drawn on empty playa in Nevada's Black Rock Desert, clear of the roads and
    /// tracks on OpenStreetMap, where it shouldn't cross anyone's real segments.
    /// Bryathlon's own loop: ~17 km, mostly flat with a few low rollers (about 20 m of climbing a lap).
    static let sandline = Course(
        id: "sandline", name: "Copper Springs",
        summary: "17.2 km loop, flat and fast with gentle rollers",
        points: eased([
            (0, 12), (1_400, 12), (2_100, 15), (2_800, 12.5), (4_300, 11), (5_200, 11.5),
            (6_000, 16), (6_700, 13), (8_200, 10.5), (9_600, 10), (10_300, 13.5), (11_000, 11),
            (12_600, 9.5), (13_800, 10), (14_500, 14.5), (15_300, 12), (17_200, 12),
        ]),
        origin: GeoPoint(41.060, -118.804))

    /// Lime Rock Park, Connecticut: the real 2.4 km full circuit (clockwise), from open map and elevation data.
    static let limeRock = Course(
        id: "limerock", name: "Lime Rock Park",
        summary: "2.4 km circuit in the Connecticut hills: Big Bend, the Uphill and the Diving Turn",
        points: profile(LimeRockData.elevation, length: 2414),
        outline: LimeRockData.outline.map { OutlinePoint($0.0, $0.1) },
        scenery: .parkland,
        credit: "Track © OpenStreetMap contributors (ODbL) · elevation USGS 3DEP",
        origin: GeoPoint(41.9285995, -73.3810094))   // start/finish line, as in scripts/maps/limerock

    /// Nürburgring Nordschleife, Germany: the real 20.8 km lap (clockwise, from the T13 line), from open map data
    /// and the Rheinland-Pfalz lidar ground model.
    static let nordschleife = Course(
        id: "nordschleife", name: "Nürburgring Nordschleife",
        summary: "20.8 km through the Eifel forest: Fuchsröhre, the Karussell and the long climb to Hohe Acht",
        points: profile(NordschleifeData.elevation, length: 20_832),
        outline: NordschleifeData.outline.map { OutlinePoint($0.0, $0.1) },
        scenery: .parkland,
        credit: "Track © OpenStreetMap contributors (ODbL) · elevation GeoBasis-DE / LVermGeoRP (dl-de/by-2.0)",
        origin: GeoPoint(50.3384123, 6.9496195))     // OSM node 65385942, the T13 line

    static let all: [Course] = [.sandline, .limeRock, .nordschleife, .flat]
    /// Maps offered in the Select map pop-up.
    static let maps: [Course] = [.sandline, .limeRock, .nordschleife]
    static func named(_ id: String) -> Course { all.first { $0.id == id } ?? .sandline }
}
