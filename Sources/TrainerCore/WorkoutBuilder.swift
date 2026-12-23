import Foundation

/// A block in the workout builder. Unlike `WorkoutSegment`, intervals stay one block (as in Zwift's editor).
public struct BuilderBlock: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case steady(duration: Int, power: Double)
        case ramp(duration: Int, from: Double, to: Double)
        case intervals(repeats: Int, onDuration: Int, offDuration: Int, onPower: Double, offPower: Double)
        case freeRide(duration: Int)
    }

    public let id: UUID
    public var kind: Kind

    public init(id: UUID = UUID(), _ kind: Kind) { self.id = id; self.kind = kind }

    public var duration: Int {
        switch kind {
        case .steady(let d, _), .ramp(let d, _, _), .freeRide(let d): return d
        case .intervals(let r, let on, let off, _, _): return r * (on + off)
        }
    }

    public var segments: [WorkoutSegment] {
        switch kind {
        case .steady(let d, let p): return [.init(duration: d, kind: .steady(p))]
        case .ramp(let d, let a, let b): return [.init(duration: d, kind: .ramp(from: a, to: b))]
        case .freeRide(let d): return [.init(duration: d, kind: .freeRide)]
        case .intervals(let r, let on, let off, let onP, let offP):
            return (0..<max(r, 1)).flatMap { _ in
                [WorkoutSegment(duration: on, kind: .steady(onP)), WorkoutSegment(duration: off, kind: .steady(offP))]
            }
        }
    }

    /// Zwift's editor palette.
    public enum Preset: String, CaseIterable, Sendable {
        case z1, z2, z3, z4, z5, z6, warmup, cooldown, intervals, freeRide

        public var block: BuilderBlock {
            switch self {
            case .z1: return .init(.steady(duration: 300, power: 0.50))
            case .z2: return .init(.steady(duration: 300, power: 0.65))
            case .z3: return .init(.steady(duration: 300, power: 0.81))
            case .z4: return .init(.steady(duration: 300, power: 0.95))
            case .z5: return .init(.steady(duration: 180, power: 1.10))
            case .z6: return .init(.steady(duration: 60, power: 1.25))
            case .warmup: return .init(.ramp(duration: 600, from: 0.25, to: 0.75))
            case .cooldown: return .init(.ramp(duration: 600, from: 0.75, to: 0.25))
            case .intervals: return .init(.intervals(repeats: 4, onDuration: 120, offDuration: 120, onPower: 1.05, offPower: 0.55))
            case .freeRide: return .init(.freeRide(duration: 600))
            }
        }
    }
}

public enum ZWOWriter {
    public static func xml(name: String, description: String, author: String, blocks: [BuilderBlock]) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func p(_ v: Double) -> String { String(format: "%.4f", v) }
        var lines = ["<workout_file>",
                     "    <author>\(esc(author))</author>",
                     "    <name>\(esc(name))</name>",
                     "    <description>\(esc(description))</description>",
                     "    <sportType>bike</sportType>",
                     "    <tags/>",
                     "    <workout>"]
        for b in blocks {
            switch b.kind {
            case .steady(let d, let pw):
                lines.append("        <SteadyState Duration=\"\(d)\" Power=\"\(p(pw))\"/>")
            case .ramp(let d, let a, let z):
                // PowerLow is where it starts, PowerHigh where it ends (as Zwift writes cooldowns).
                let tag = z >= a ? "Warmup" : "Cooldown"
                lines.append("        <\(tag) Duration=\"\(d)\" PowerLow=\"\(p(a))\" PowerHigh=\"\(p(z))\"/>")
            case .intervals(let r, let on, let off, let onP, let offP):
                lines.append("        <IntervalsT Repeat=\"\(r)\" OnDuration=\"\(on)\" OffDuration=\"\(off)\" OnPower=\"\(p(onP))\" OffPower=\"\(p(offP))\"/>")
            case .freeRide(let d):
                lines.append("        <FreeRide Duration=\"\(d)\"/>")
            }
        }
        lines += ["    </workout>", "</workout_file>", ""]
        return lines.joined(separator: "\n")
    }

    /// A safe file name from a workout name: "My Workout!" -> "My_Workout.zwo".
    public static func fileName(for name: String) -> String {
        let cleaned = name.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
            .split(separator: "_").joined(separator: "_")
        return (cleaned.isEmpty ? "Workout" : cleaned) + ".zwo"
    }
}
