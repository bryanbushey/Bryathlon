import Foundation

/// One step of a workout. Power values are fractions of FTP (0.65 = 65%).
public struct WorkoutSegment: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case steady(Double)
        case ramp(from: Double, to: Double) // Warmup, Cooldown, Ramp: linear, in file order
        case freeRide                       // ERG off
    }
    public var duration: Int // seconds
    public var kind: Kind
    public var cadence: Int?

    public init(duration: Int, kind: Kind, cadence: Int? = nil) {
        self.duration = duration; self.kind = kind; self.cadence = cadence
    }

    /// FTP fraction at `t` seconds into this segment, or nil for free ride.
    public func power(at t: Double) -> Double? {
        switch kind {
        case .steady(let p): return p
        case .freeRide: return nil
        case .ramp(let a, let b):
            guard duration > 0 else { return a }
            let f = min(max(t / Double(duration), 0), 1)
            return a + (b - a) * f
        }
    }
}

public struct Workout: Equatable, Sendable {
    public var name: String
    public var description: String
    public var author: String
    public var segments: [WorkoutSegment]

    public init(name: String, description: String = "", author: String = "", segments: [WorkoutSegment]) {
        self.name = name; self.description = description; self.author = author; self.segments = segments
    }

    public var totalDuration: Int { segments.reduce(0) { $0 + $1.duration } }

    public struct Position: Equatable, Sendable {
        public var index: Int          // segment index
        public var intoSegment: Double // seconds into that segment
        public var segmentRemaining: Double
        public var ftpFraction: Double? // nil = free ride
    }

    /// Where the workout is at `elapsed` seconds. Nil once the workout is over.
    public func position(at elapsed: Double) -> Position? {
        var start = 0.0
        for (i, s) in segments.enumerated() {
            let end = start + Double(s.duration)
            if elapsed < end {
                let into = max(elapsed - start, 0)
                return Position(index: i, intoSegment: into, segmentRemaining: end - elapsed, ftpFraction: s.power(at: into))
            }
            start = end
        }
        return nil
    }

    /// Start time (seconds) of each segment.
    public var segmentStarts: [Int] {
        var t = 0
        return segments.map { s in defer { t += s.duration }; return t }
    }

    /// Watts for an FTP fraction, with the +/- bias in percent (Zwift-style: +1 = 101%).
    public static func watts(fraction: Double, ftp: Int, biasPercent: Int) -> Int {
        Int((fraction * Double(ftp) * (1 + Double(biasPercent) / 100)).rounded())
    }
}

// MARK: - .zwo parsing

public enum ZWOError: Error, Equatable {
    case notAWorkout
    case noSegments
}

public enum ZWOParser {
    public static func parse(_ data: Data, fallbackName: String = "Workout") throws -> Workout {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        guard delegate.sawWorkoutFile else { throw ZWOError.notAWorkout }
        guard !delegate.segments.isEmpty else { throw ZWOError.noSegments }
        let name = delegate.text["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Workout(
            name: (name?.isEmpty == false ? name! : fallbackName),
            description: delegate.text["description"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            author: delegate.text["author"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            segments: delegate.segments)
    }

    public static func load(_ url: URL) throws -> Workout {
        try parse(Data(contentsOf: url), fallbackName: url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "_", with: " "))
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var segments: [WorkoutSegment] = []
        var text: [String: String] = [:]
        var sawWorkoutFile = false
        private var inWorkout = false
        private var currentTextKey: String?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes a: [String: String]) {
            if name == "workout_file" { sawWorkoutFile = true }
            if name == "workout" { inWorkout = true; return }
            if !inWorkout {
                currentTextKey = ["name", "description", "author"].contains(name) ? name : nil
                return
            }
            // Attribute names vary in case between files (Duration / duration), so look up case-insensitively.
            func num(_ key: String) -> Double? {
                a.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }.flatMap { Double($0.value) }
            }
            func dur(_ key: String) -> Int { Int((num(key) ?? 0).rounded()) }
            let cadence = num("Cadence").map { Int($0) }

            switch name.lowercased() {
            case "steadystate":
                let p = num("Power") ?? avg(num("PowerLow"), num("PowerHigh")) ?? 0.5
                segments.append(.init(duration: dur("Duration"), kind: .steady(p), cadence: cadence))
            case "warmup", "cooldown", "ramp":
                let lo = num("PowerLow") ?? num("Power") ?? 0.5
                let hi = num("PowerHigh") ?? num("Power") ?? lo
                segments.append(.init(duration: dur("Duration"), kind: .ramp(from: lo, to: hi), cadence: cadence))
            case "intervalst":
                let repeats = max(Int(num("Repeat") ?? 1), 1)
                let onP = num("OnPower") ?? 1, offP = num("OffPower") ?? 0.5
                let onCad = num("Cadence").map { Int($0) }, offCad = num("CadenceResting").map { Int($0) }
                for _ in 0..<repeats {
                    segments.append(.init(duration: dur("OnDuration"), kind: .steady(onP), cadence: onCad))
                    segments.append(.init(duration: dur("OffDuration"), kind: .steady(offP), cadence: offCad))
                }
            case "freeride", "maxeffort":
                segments.append(.init(duration: dur("Duration"), kind: .freeRide, cadence: cadence))
            default:
                break // textevent etc.
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard let key = currentTextKey else { return }
            text[key, default: ""] += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "workout" { inWorkout = false }
            currentTextKey = nil
        }

        private func avg(_ a: Double?, _ b: Double?) -> Double? {
            guard let a, let b else { return a ?? b }
            return (a + b) / 2
        }
    }
}
