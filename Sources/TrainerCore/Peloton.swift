import Foundation

/// Who rides where on the road. Nobody steers in this game, so everyone, you included, is placed by these rules:
/// - on your own you hold the riding line; close behind someone you tuck in on their wheel, so two riders make a single file;
/// - the bunch is a teardrop: one rider leads, it widens to four abreast, and narrows again to the last wheel;
/// - drop into the bunch and you take a place in it, and whoever had that place takes another;
/// - to get past, a rider swings out, goes by, and moves back in once clear.
/// Your own and the guest star's place along the road comes from watts and physics and is never touched here, only the side to side.
/// The other riders give way both ways. All distances along the road are metres ahead of the pacer.
public struct Peloton: Sendable {
    public struct Rider: Sendable {
        public var along: Double
        public var speed = 0.0
        /// Metres from the centre line (+ = rider's left).
        public internal(set) var lateral = Peloton.line
        var drift = 0.0             // sideways speed, m/s
        var target = Peloton.line
        var slot: Int?
        init(along: Double) { self.along = along }
    }

    /// The line everyone rides, and forms up around: a little right of the centre of the road.
    public static let line = -0.8
    static let edge = 3.2                       // furthest from the centre line anyone goes
    static let rowGap = 2.5, abreast = 0.92     // between rows; between riders side by side
    static let bike = 1.95, elbows = 0.86       // room a rider needs: along the road, and side to side
    static let pacerRow = 2                     // the pacer sits third row, middle: always sheltered, always on the line

    public private(set) var pacer = Rider(along: 0)
    public private(set) var bunch: [Rider]
    public private(set) var you: Rider
    public private(set) var star: Rider

    private var slots: [Slot] = []
    private var rng: UInt64
    private var sincePlan = 1.0, nextSwap = 12.0

    struct Slot { var row: Int, along: Double, lateral: Double }

    /// The teardrop for `n` riders, front to back, left to right.
    static func teardrop(_ n: Int) -> [Slot] {
        let rows: [Int]
        switch n {
        case ...20: rows = [1, 2, 3, 4, 4, 3, 2, 1]
        case 21: rows = [1, 2, 3, 4, 4, 4, 2, 1]
        default: rows = [1, 2, 3, 4, 4, 4, 3, 1]
        }
        return rows.enumerated().flatMap { r, count in
            (0..<count).map { c in
                Slot(row: r, along: Double(pacerRow - r) * rowGap, lateral: line + (Double(count - 1) / 2 - Double(c)) * abreast)
            }
        }
    }
    static let pacerSlot = 4        // row of three, middle

    /// The pacer and 19 others, formed up around you (`you`, `star` = metres ahead of the pacer).
    public init(you: Double, star: Double, seed: UInt64) {
        self.you = Rider(along: you)
        self.star = Rider(along: star)
        rng = seed
        bunch = []
        slots = Self.teardrop(20)
        claimSlots()
        slots = Self.teardrop(20 + guestsInside)
        let taken = Set([Self.pacerSlot, self.you.slot, self.star.slot].compactMap { $0 })
        for i in slots.indices where !taken.contains(i) && bunch.count < 19 {
            var r = Rider(along: slots[i].along)
            r.slot = i
            r.lateral = slots[i].lateral; r.target = r.lateral
            bunch.append(r)
        }
        if let s = self.you.slot { self.you.lateral = slots[s].lateral; self.you.target = self.you.lateral }
    }

    /// Advance `dt` seconds. Positions are metres ahead of the pacer, speeds m/s.
    public mutating func step(dt: Double, pacerSpeed: Double, you youAlong: Double, youSpeed: Double,
                              star starAlong: Double, starSpeed: Double, moving: Bool) {
        pacer.speed = pacerSpeed
        you.along = youAlong; you.speed = youSpeed
        star.along = starAlong; star.speed = starSpeed
        guard moving else {
            for i in bunch.indices { bunch[i].speed = pacerSpeed }
            return
        }
        sincePlan += dt
        if sincePlan >= 0.1 {
            nextSwap -= sincePlan
            sincePlan = 0
            claimSlots()
            if nextSwap <= 0 { shuffle() }
            lineUp()
            plan()
        }
        moveAlong(dt)
        for i in bunch.indices { Self.slide(&bunch[i], dt) }
        Self.slide(&you, dt)
        Self.slide(&star, dt)
        Self.slide(&pacer, dt)
    }

    // MARK: Places in the bunch

    private var guestsInside: Int { (you.slot == nil ? 0 : 1) + (star.slot == nil ? 0 : 1) }

    /// You and the star take the nearest place when you're among the bunch and roughly at its speed. Whoever had it
    /// takes the place you left (or the new one at the back).
    private mutating func claimSlots() {
        for isYou in [true, false] {
            let g = isYou ? you : star
            let taken = isYou ? star.slot : you.slot
            let front = Double(Self.pacerRow) * Self.rowGap, back = (slots.last?.along ?? 0)
            let margin = g.slot == nil ? 0.8 : 1.6
            let inside = g.along < front + margin && g.along > back - margin && abs(g.speed - pacer.speed) < (g.slot == nil ? 1.5 : 2.2)
            var want: Int?
            if inside {
                func far(_ i: Int) -> Double {
                    abs(slots[i].along - g.along) + 0.8 * abs(slots[i].lateral - g.lateral) - (i == g.slot ? 1.3 : 0)
                }
                want = slots.indices.filter { $0 != Self.pacerSlot && $0 != taken }.min { far($0) < far($1) }
            }
            guard want != g.slot else { continue }
            let old = g.slot
            if isYou { you.slot = want } else { star.slot = want }
            if let want, let old, let b = bunch.firstIndex(where: { $0.slot == want }) { bunch[b].slot = old }
            if (want == nil) != (old == nil) { reform() }
        }
    }

    /// The number of riders changed: lay the teardrop out again and give everyone the nearest place, front to back.
    private mutating func reform() {
        slots = Self.teardrop(20 + guestsInside)
        for isYou in [true, false] {
            guard let s = isYou ? you.slot : star.slot, s >= slots.count else { continue }
            if isYou { you.slot = slots.count - 1 } else { star.slot = slots.count - 1 }
        }
        var free = slots.indices.filter { $0 != Self.pacerSlot && $0 != you.slot && $0 != star.slot }
        for b in bunch.indices.sorted(by: { bunch[$0].along > bunch[$1].along }) {
            // Among the places in the first row that still has one, the closest to where they are.
            guard let row = free.first.map({ slots[$0].row }) else { break }
            let k = free.indices.filter { slots[free[$0]].row == row }
                .min { abs(slots[free[$0]].lateral - bunch[b].lateral) < abs(slots[free[$1]].lateral - bunch[b].lateral) }!
            bunch[b].slot = free.remove(at: k)
        }
    }

    /// Within a row, places go left to right in the order the riders already are, so nobody has to cross anybody.
    private mutating func lineUp() {
        for row in 0...(slots.last?.row ?? 0) {
            let who = bunch.indices.filter { bunch[$0].slot.map { slots[$0].row } == row }
            let places = who.compactMap { bunch[$0].slot }.sorted { slots[$0].lateral > slots[$1].lateral }
            for (b, s) in zip(who.sorted { bunch[$0].lateral > bunch[$1].lateral }, places) { bunch[b].slot = s }
        }
    }

    /// Now and then two neighbours trade places, so the bunch keeps moving and the lead changes.
    private mutating func shuffle() {
        nextSwap = 5 + 9 * random()
        guard !bunch.isEmpty else { return }
        let a = Int(random() * Double(bunch.count)) % bunch.count
        guard let sa = bunch[a].slot else { return }
        let near = bunch.indices.filter { b in
            guard b != a, let sb = bunch[b].slot else { return false }
            let aside = abs(slots[sb].lateral - slots[sa].lateral)      // not straight through each other
            return abs(slots[sb].row - slots[sa].row) == 1 && aside > 0.4 && aside < 1
        }
        guard !near.isEmpty else { return }
        let b = near[Int(random() * Double(near.count)) % near.count]
        bunch[a].slot = bunch[b].slot
        bunch[b].slot = sa
    }

    private mutating func random() -> Double {      // SplitMix64, 0..<1
        rng &+= 0x9E37_79B9_7F4A_7C15
        var z = rng
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }

    // MARK: Side to side

    /// Everyone picks the side-to-side spot to head for.
    private mutating func plan() {
        var all = bunch + [pacer, you, star]
        for i in bunch.indices {
            let s = bunch[i].slot.map { slots[$0].lateral } ?? Self.line
            bunch[i].target = Self.pick(all, i, want: s)
            all[i] = bunch[i]
        }
        you.target = Self.pick(all, all.count - 2, want: you.slot.map { slots[$0].lateral } ?? Self.wheel(all, all.count - 2))
        star.target = Self.pick(all, all.count - 1, want: star.slot.map { slots[$0].lateral } ?? Self.wheel(all, all.count - 1))
    }

    /// The wheel to follow: the nearest rider ahead within 14 m, or the riding line.
    private static func wheel(_ all: [Rider], _ me: Int) -> Double {
        let r = all[me]
        let ahead = all.indices.filter { $0 != me && all[$0].along - r.along > 0.6 && all[$0].along - r.along < 14 }
        guard let w = ahead.min(by: { all[$0].along < all[$1].along }) else { return line }
        // Someone who has swung out to pass is not a wheel to chase across the road; they'll be back on the line.
        return abs(all[w].target - line) > 1.6 ? line : all[w].target
    }

    /// The free spot nearest to where rider `me` wants to be. `all` is the bunch, the pacer, you, the star.
    private static func pick(_ all: [Rider], _ me: Int, want: Double) -> Double {
        let r = all[me], pacer = all.count - 3
        let guest = me > pacer
        var near: [(lateral: Double, target: Double, weight: Double, beside: Bool)] = []
        for (j, o) in all.enumerated() where j != me {
            let ahead = o.along - r.along, closing = ahead > 0 ? r.speed - o.speed : o.speed - r.speed
            let out = guest && abs(o.lateral - r.lateral) > elbows - 0.15
            // Catching someone: move out early. Coming back in: wait for a clear bike length. The bunch makes way for
            // you and the star coming through; anyone else in front holds their line, and the one behind goes round.
            let early = ahead > 0 ? (guest ? 5.0 : 2.0) : guest && j <= pacer ? 4.0 : !guest && j > pacer ? 3.0 : 0.5
            let room = bike + (out ? 0.4 : 0) + min(max(0, closing) * early, 25)
            guard abs(ahead) < room, guest || j != pacer || abs(ahead) < bike else { continue }
            // On the road you hold your line for whoever comes up behind; falling back onto the bunch, you move over.
            if guest, ahead < -bike, !out, j > pacer { continue }
            let firm = j >= pacer ? 20.0 : guest ? 6 : 12        // the bunch can give way to you; the pacer won't
            near.append((o.lateral, o.target, firm, abs(ahead) < bike))
        }
        if near.isEmpty { return want }
        var best = r.target, bestCost = Double.infinity
        for k in 0...64 {
            let x = -edge + Double(k) * 0.1
            var cost = abs(x - want) + (guest ? 0.7 : 0.3) * abs(x - r.target) + (x < want ? 0.1 : 0)     // pass on the left, all else equal
            for o in near {
                cost += max(0, elbows - abs(x - o.lateral)) * o.weight + max(0, elbows - abs(x - o.target)) * o.weight * 0.5
                if o.beside, (x - o.lateral) * (r.lateral - o.lateral) < 0 { cost += 40 }   // not through them
            }
            if cost < bestCost { bestCost = cost; best = x }
        }
        // The grid is only for finding a way through: when the spot they want is as good, take it exactly.
        return abs(best - want) < 0.06 ? want : best
    }

    /// Ease across the road: no jumps, and no sliding sideways at a standstill.
    private static func slide(_ r: inout Rider, _ dt: Double) {
        let top = min(1.3, r.speed * 0.16)
        let want = max(-top, min(top, (r.target - r.lateral) * 1.3))
        r.drift += max(-2 * dt, min(2 * dt, (want - r.drift) * min(1, dt * 5)))
        r.drift = max(-top, min(top, r.drift))
        r.lateral = min(max(r.lateral + r.drift * dt, -edge), edge)
    }

    // MARK: Along the road (the bunch only)

    private mutating func moveAlong(_ dt: Double) {
        let all = bunch + [pacer, you, star]
        for i in bunch.indices {
            var rel = 0.0
            if let s = bunch[i].slot { rel = max(-0.7, min(0.7, (slots[s].along - bunch[i].along) * 0.4)) }
            // Don't ride into anyone on the same bit of road: ease off behind them, or move up ahead of them.
            for (j, o) in all.enumerated() where j != i {
                let gap = o.along - bunch[i].along
                let side = 1 - abs(o.lateral - bunch[i].lateral) / 0.75
                guard side > 0, abs(gap) < Self.bike + 0.35 else { continue }
                rel -= (gap >= 0 ? 1 : -1) * (Self.bike + 0.35 - abs(gap)) * min(1, side * 2) * 3
            }
            rel = max(-1.5, min(1.5, rel))
            let now = bunch[i].speed - pacer.speed
            let eased = abs(now) > 3 ? rel : now + (rel - now) * min(1, dt * 3)
            bunch[i].along += eased * dt
            bunch[i].speed = max(0, pacer.speed + eased)
        }
    }
}
