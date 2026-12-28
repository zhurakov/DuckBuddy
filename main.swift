import Cocoa

// Sprite: 9 yaw frames 200x176 (@2x of 100x88 pt), shown with linear/trilinear filtering.
// Frame 0 = left profile, 4 = front, 8 = right profile. Walk rows are a waddle.
let spriteW: CGFloat = 100, spriteH: CGFloat = 88
let feetPad: CGFloat = 4
let panelS: CGFloat = 130
let myPID = ProcessInfo.processInfo.processIdentifier

struct Surface {
    var id: String
    var y: CGFloat          // top-left based coordinates (like CGWindow bounds)
    var originX: CGFloat
    var segs: [(CGFloat, CGFloat)]
}

func screenInfo() -> (w: CGFloat, h: CGFloat, menuH: CGFloat, dockH: CGFloat) {
    guard let s = NSScreen.screens.first else { return (1440, 900, 24, 0) }
    let f = s.frame, v = s.visibleFrame
    return (f.width, f.height, max(0, f.maxY - v.maxY), max(0, v.minY - f.minY))
}

func subtract(_ segs: [(CGFloat, CGFloat)], _ a: CGFloat, _ b: CGFloat) -> [(CGFloat, CGFloat)] {
    var out: [(CGFloat, CGFloat)] = []
    for (s0, s1) in segs {
        if b <= s0 || a >= s1 { out.append((s0, s1)); continue }
        if a > s0 { out.append((s0, a)) }
        if b < s1 { out.append((b, s1)) }
    }
    return out
}

// the robot standing upright on a surface needs this much room under the menu bar (body ~80 pt tall)
let topClearance: CGFloat = 86
func standable(_ s: Surface) -> Bool { s.id == "ground" || s.y >= screenInfo().menuH + topClearance }

func fetchSurfaces() -> [Surface] {
    let (W, H, menuH, dockH) = screenInfo()
    let groundY = H - dockH
    var result: [Surface] = []
    var front: [CGRect] = []
    if let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
        for w in list {
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let pid = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
            let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            let num = (w[kCGWindowNumber as String] as? NSNumber)?.intValue ?? 0
            guard layer == 0, pid != myPID, alpha > 0.5,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bd as CFDictionary),
                  r.width >= 160, r.height >= 80 else { continue }
            let top = r.minY
            var segs: [(CGFloat, CGFloat)] = [(max(0, r.minX), min(W, r.maxX))]
            for f in front where f.minY <= top + 2 && f.maxY > top + 2 {
                segs = subtract(segs, f.minX, f.maxX)
            }
            segs = segs.filter { $0.1 - $0.0 >= 80 }
            front.append(r)
            // a window top right under the menu bar is no floor: the body would hide behind the menu bar / above the screen
            if top < menuH + topClearance || top > groundY - 40 || segs.isEmpty { continue }
            result.append(Surface(id: "w\(num)", y: top, originX: r.minX, segs: segs))
        }
    }
    // (no "menubar" floor: standing on it put the whole body above the menu bar, invisible and impossible to grab)
    result.append(Surface(id: "ground", y: groundY, originX: 0, segs: [(0, W)]))
    return result
}

enum Mode {
    case idle(until: Double)
    case walk(dir: CGFloat, until: Double)
    case jump(t: CGFloat, dur: CGFloat, from: CGPoint, to: CGPoint)
    case fall(vy: CGFloat)
    case roam(theta: CGFloat, omega: CGFloat, until: Double, target: CGPoint?)
    case tour(s: CGFloat, dir: CGFloat, left: CGFloat, approach: Bool)
    case leave(dir: CGFloat)
    case hidden(until: Double, side: CGFloat)
    case peekIn(t: CGFloat, side: CGFloat)
    case peekHold(until: Double, side: CGFloat)
    case peekOut(t: CGFloat, side: CGFloat)
    case dance(start: Double, until: Double)
    case hop(t: CGFloat, awayDir: CGFloat)
    case held
    case drop(vx: CGFloat, vy: CGFloat)          // real ballistic fall after being released in the air
    case settle(t: CGFloat, amp: CGFloat)        // landing reaction: squash + damped wobble, then idle
}

// falling physics (points, seconds; screen y grows downward)
let gravity: CGFloat = 2600
let maxFallSpeed: CGFloat = 2500
let maxThrowVX: CGFloat = 1400
let throwGainX: CGFloat = 1.0          // cursor speed -> horizontal throw speed
let throwGainY: CGFloat = 0.6
let throwDeadZone: CGFloat = 60        // slower cursor = no throw
let throwRampEnd: CGFloat = 160        // full speed from here on
let throwWindow: Double = 0.14         // regression window before release
let throwHaltKeep: Double = 0.14       // a pause shorter than this before release still throws (~120 ms + event latency)
let throwVYRange: ClosedRange<CGFloat> = -900...1200

// ---- sound effects: preloaded NSSound pool, master volume ----
final class SoundFX {
    static let shared = SoundFX()
    var enabled = true            // menu toggle «Звуки»
    var suppressed = false        // --selftest: never play
    var master: Float = 0.3
    var requested = 0, played = 0
    var counts: [String: Int] = [:]
    private var pools: [String: [NSSound]] = [:]
    private var lastPlay: [String: Double] = [:]
    private var lastVariant: [String: String] = [:]
    /// Logical names map to one or more WAV stems; play() picks a random variant.
    let groups: [String: [String]] = [
        "quack":  ["quack1", "quack2", "quack3", "quack4", "quack5"],
        "squeak": ["squeak1", "squeak2"],
        "land":   ["land"],
    ]
    let relVol: [String: Float] = ["quack": 0.85, "squeak": 0.65, "land": 0.75]
    func load() {
        guard !suppressed else { return }
        for name in Set(groups.values.flatMap { $0 }) {
            guard let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "sounds")
                    ?? Bundle.main.url(forResource: name, withExtension: "wav") else { NSLog("DuckBuddy: no sound %@", name); continue }
            pools[name] = (0..<3).compactMap { _ in NSSound(contentsOf: url, byReference: false) }
        }
    }
    var canPlay: Bool { enabled && !suppressed }
    // vol: 0...1 relative (e.g. landing strength)
    func play(_ name: String, vol: Float = 1) {
        requested += 1
        guard canPlay else { return }
        let t = CACurrentMediaTime()
        if let l = lastPlay[name], t - l < 0.08 { return }
        let file = pick(name)
        guard let pool = pools[file], !pool.isEmpty else { return }
        lastPlay[name] = t
        let snd = pool.first { !$0.isPlaying } ?? pool[0]
        if snd.isPlaying { snd.stop() }
        snd.volume = max(0, min(1, master * (relVol[name] ?? 0.5) * vol))
        snd.currentTime = 0
        snd.play()
        played += 1; counts[name, default: 0] += 1
        SoundFX.log("sound \(name)/\(file) vol=\(String(format: "%.3f", snd.volume))")
    }
    private func pick(_ name: String) -> String {
        let opts = groups[name] ?? [name]
        if opts.count == 1 { return opts[0] }
        var pool = opts
        if let last = lastVariant[name], pool.count > 1 { pool.removeAll { $0 == last } }
        let chosen = pool.randomElement() ?? opts[0]
        lastVariant[name] = chosen
        return chosen
    }
    static var logPath = NSTemporaryDirectory() + "duckbuddy-events.log"
    static var logEnabled = CommandLine.arguments.contains("--debug")
    static func log(_ msg: String) {
        guard logEnabled else { return }
        let line = String(format: "%.3f ", CACurrentMediaTime()) + msg + "\n"
        if let h = FileHandle(forWritingAtPath: logPath) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile() }
        else { try? line.write(toFile: logPath, atomically: true, encoding: .utf8) }
    }
}
func sfx(_ name: String, _ vol: Float = 1) { SoundFX.shared.play(name, vol: vol) }

func mouseCG() -> CGPoint {
    let m = NSEvent.mouseLocation
    return CGPoint(x: m.x, y: screenInfo().h - m.y)
}

final class Robot {
    var x: CGFloat, feetY: CGFloat
    var yaw: CGFloat = 0, yawTarget: CGFloat = 0
    var mode: Mode = .fall(vy: 0)
    var surfaceId: String? = nil
    var lastOriginX: CGFloat = 0
    var surfaces: [Surface] = []
    var bob: CGFloat = 0
    var nextReact = 0.0
    var direct = false   // yaw set directly (dance)
    // test hooks: simulated cursor and clock (--selftest)
    var mouseOverride: CGPoint? = nil
    var simTime: Double? = nil
    func mouse() -> CGPoint { mouseOverride ?? mouseCG() }
    var isDriving = false                // set by tick: driving mode this frame
    var treadK: CGFloat = 0   // tread odometer (points, signed)
    var treadPhase: Int { let p = Int((treadK / 5.0 * 6).rounded(.down)) % 6; return p < 0 ? p + 6 : p }
    var animPhase: Int {
        switch mode {
        case .walk, .dance, .held, .hop, .leave, .peekIn, .peekOut:
            return treadPhase
        default:
            return 0
        }
    }
    var rot: CGFloat = 0, rotTarget: CGFloat = 0   // visual clockwise rotation (0 = normal, pi/2 = left wall, pi = ceiling, -pi/2 = right wall)
    func angDiff(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        var d = a - b
        while d > .pi { d -= 2 * .pi }; while d < -.pi { d += 2 * .pi }
        return d
    }
    var blinkUntil = 0.0, blinkPeriod = 0.18
    func blink(_ seconds: Double, period: Double = 0.18) { blinkUntil = now() + seconds; blinkPeriod = period }
    func lightsOn() -> Bool {
        let t = now()
        if t < blinkUntil { return Int(t / blinkPeriod) % 2 == 0 }
        return true
    }
    init() {
        let i = screenInfo()
        x = i.w / 2; feetY = -90
    }

    var frameIndex: Int { max(0, min(8, Int(((yaw + 1) * 4).rounded()))) }
    func now() -> Double { simTime ?? CACurrentMediaTime() }
    func currentSurface() -> Surface? { surfaces.first { $0.id == surfaceId } }

    var onSurfaceMode: Bool {
        switch mode { case .idle, .walk: return surfaceId != nil; default: return false }
    }

    func refresh() {
        surfaces = fetchSurfaces()
        guard let id = surfaceId else { return }
        switch mode { case .idle, .walk, .dance, .hop, .settle: break; default: return }
        guard let s = surfaces.first(where: { $0.id == id }) else { startFall(); return }
        x += s.originX - lastOriginX
        lastOriginX = s.originX
        feetY = s.y
        if !s.segs.contains(where: { x >= $0.0 + 5 && x <= $0.1 - 5 }) { startFall() }
    }

    // Lost its footing / has to get down: a real fall with gravity (.drop), not a slow drive through the air.
    // Already standing on something -> just land; outside the screen (coming back from a peek) -> .fall drives in first.
    func startFall() {
        yawTarget = 0
        if surfaceId == nil, abs(angDiff(rot, 0)) < 0.2, let b = surfaceBelow(x: x, from: feetY - 3), abs(b.y - feetY) < 3,
           x > 30, x < screenInfo().w - 30 {
            land(on: b); return
        }
        surfaceId = nil
        let W = screenInfo().w
        if x < 30 || x > W - 30 { mode = .fall(vy: 0); return }
        mode = .drop(vx: 0, vy: 0)
    }
    // jump down to a lower spot: a little hop up, then a ballistic fall that lands on `to` (air drag of .drop compensated)
    func leapDown(to: CGPoint, hop: CGFloat = 320) {
        let dy = max(1, to.y - feetY)
        let vy0 = -hop
        let t = (-vy0 + sqrt(vy0 * vy0 + 2 * gravity * dy)) / gravity
        let vImp = sqrt(vy0 * vy0 + 2 * gravity * dy)
        let tb: CGFloat = vImp > 1000 ? 2 * 0.22 * vImp / gravity : 0        // the small bounce after a hard landing drifts on
        let vx = (to.x - x) / ((1 - exp(-0.8 * t)) / 0.8 + 0.55 * exp(-0.8 * t) * tb)
        dropIgnore = surfaceId                                  // don't land back on the ledge it jumps off
        surfaceId = nil
        mode = .drop(vx: max(-maxThrowVX, min(maxThrowVX, vx)), vy: vy0)
    }
    var dropT0 = -1.0, dropY0: CGFloat = 0
    var dropIgnore: String? = nil
    var lastDropInfo = ""

    func land(on s: Surface) {
        surfaceId = s.id; feetY = s.y; lastOriginX = s.originX
        mode = .idle(until: now() + Double.random(in: 0.8...2.0))
    }

    // ---- grabbing with the mouse ----
    var downPoint: CGPoint? = nil
    var dragging = false
    var lastHeldX: CGFloat = 0
    // ring buffer of cursor samples while held: mouseDragged events (event time/location) + the 60 fps timer
    var mouseTrail: [(t: Double, p: CGPoint)] = []
    var lastThrowInfo = ""
    func recordMouse(_ p: CGPoint, at tIn: Double? = nil) {
        let t = tIn ?? now()
        // keep the buffer sorted by time (an event can be stamped slightly earlier than the last timer sample)
        var i = mouseTrail.count
        while i > 0 && mouseTrail[i - 1].t > t { i -= 1 }
        mouseTrail.insert((t, p), at: i)
        let newest = mouseTrail.last!.t
        if mouseTrail.count > 96 || (mouseTrail.first.map { newest - $0.t > 0.35 } ?? false) {
            mouseTrail.removeAll { newest - $0.t > 0.35 }
            if mouseTrail.count > 96 { mouseTrail.removeFirst(mouseTrail.count - 96) }
        }
    }
    // dead zone + smooth ramp: |v| < 60 -> 0, 60...160 smoothly up to full speed, above -> unchanged
    static func throwShape(_ v: CGFloat) -> CGFloat {
        let a = abs(v)
        if a <= throwDeadZone { return 0 }
        let u = min(1, (a - throwDeadZone) / (throwRampEnd - throwDeadZone))
        return v * u * u * (3 - 2 * u)
    }
    // cursor velocity at release from timestamped samples (pure, used by --selftest):
    //  * a pause before release shorter than throwHaltKeep is ignored (velocity of the motion just before it);
    //    a longer pause means "put it down" -> 0
    //  * weighted linear regression over the last ~140 ms, recent samples weigh more (tau 50 ms)
    //  * sparse events: the window grows to include at least 2 samples (up to 300 ms back)
    static func throwVelocity(samples raw: [(t: Double, p: CGPoint)], tUp: Double) -> (v: CGVector, raw: CGVector, halt: Double) {
        let smp = raw.filter { $0.t <= tUp + 0.002 }.sorted { $0.t < $1.t }
        guard smp.count >= 2, let end = smp.last else { return (.zero, .zero, 0) }
        // start of the final rest: first sample of the trailing run that stays within 1.5 pt of the release point
        var k = smp.count - 1
        while k > 0 && hypot(smp[k - 1].p.x - end.p.x, smp[k - 1].p.y - end.p.y) <= 1.5 { k -= 1 }
        if k == 0 { return (.zero, .zero, tUp - smp[0].t) }            // never moved inside the buffer
        let halt = max(0, tUp - smp[k].t)
        if halt >= throwHaltKeep { return (.zero, .zero, halt) }       // held still before letting go
        let tEnd = smp[k].t
        var win = smp.filter { $0.t <= tEnd && tEnd - $0.t <= throwWindow }
        if win.count < 2 || (win.last!.t - win.first!.t) < 0.02 {
            let older = smp.filter { $0.t <= tEnd && tEnd - $0.t <= 0.3 }
            win = Array(older.suffix(max(2, win.count + 1)))
        }
        guard win.count >= 2, win.last!.t - win.first!.t > 0.006 else { return (.zero, .zero, halt) }
        var sw = 0.0, st = 0.0, sx = 0.0, sy = 0.0
        for q in win { let w = exp(-(tEnd - q.t) / 0.05); sw += w; st += w * q.t; sx += w * Double(q.p.x); sy += w * Double(q.p.y) }
        let mt = st / sw, mx = sx / sw, my = sy / sw
        var stt = 0.0, stx = 0.0, sty = 0.0
        for q in win {
            let w = exp(-(tEnd - q.t) / 0.05), dt = q.t - mt
            stt += w * dt * dt; stx += w * dt * (Double(q.p.x) - mx); sty += w * dt * (Double(q.p.y) - my)
        }
        guard stt > 1e-9 else { return (.zero, .zero, halt) }
        let rvx = CGFloat(stx / stt), rvy = CGFloat(sty / stt)
        let vx = throwShape(rvx) * throwGainX, vy = throwShape(rvy) * throwGainY
        return (CGVector(dx: max(-maxThrowVX, min(maxThrowVX, vx)), dy: max(throwVYRange.lowerBound, min(throwVYRange.upperBound, vy))),
                CGVector(dx: rvx, dy: rvy), halt)
    }
    func throwVelocity(tUp: Double) -> CGVector {
        let r = Robot.throwVelocity(samples: mouseTrail, tUp: tUp)
        lastThrowInfo = String(format: "raw vx=%.0f vy=%.0f -> vx=%.0f vy=%.0f halt=%.0fms n=%d", r.raw.dx, r.raw.dy, r.v.dx, r.v.dy, r.halt * 1000, mouseTrail.count)
        return r.v
    }
    // the surface the robot would land on falling straight down from (x, feetY)
    func surfaceBelow(x px: CGFloat, from py: CGFloat) -> Surface? {
        surfaces.filter { standable($0) && $0.y >= py - 2 && $0.segs.contains(where: { px >= $0.0 + 10 && px <= $0.1 - 10 }) }
                .min { $0.y < $1.y }
    }
    // released after a drag: fall for real when in the air, keep the old "drive to the surface" near the top edge
    func release(throwV v: CGVector) {
        surfaceId = nil; yawTarget = 0
        let info = screenInfo()
        x = max(30, min(info.w - 30, x))
        let nearTop = feetY < info.menuH + 110 && v.dy < 300        // body pressed against the menu bar / ceiling
        let below = surfaceBelow(x: x, from: feetY)
        if nearTop || below == nil || below!.y - feetY < 6 && v.dy <= 0 {
            if let b = below, abs(b.y - feetY) < 6 { land(on: b); mode = .settle(t: 0, amp: 2); return }
            startFall(); return
        }
        mode = .drop(vx: v.dx, vy: v.dy)
    }
    var isHeld: Bool { if case .held = mode { return true }; return false }
    func bodyCenter() -> CGPoint {
        let half = spriteH / 2 - feetPad
        return CGPoint(x: x + sin(rot) * half, y: feetY - cos(rot) * half - bob)
    }
    func hit(_ p: CGPoint) -> Bool {
        if case .hidden = mode { return false }
        let c = bodyCenter()
        return abs(p.x - c.x) < 46 && abs(p.y - c.y) < 38
    }
    func mouseDownOnRobot(_ p: CGPoint) { downPoint = p; dragging = false }
    func mouseDraggedOnRobot(_ p: CGPoint, at t: Double? = nil) {
        guard let d = downPoint else { return }
        if dragging { recordMouse(p, at: t) }
        if !dragging && hypot(p.x - d.x, p.y - d.y) > 5 {
            dragging = true
            surfaceId = nil
            mode = .held
            lastHeldX = x
            mouseTrail = []
            recordMouse(p, at: t)
            blink(0.9, period: 0.1); sfx("squeak")
        }
    }
    func mouseUpOnRobot(_ p: CGPoint, at tIn: Double? = nil) {
        defer { downPoint = nil; dragging = false }
        if dragging {
            let t = tIn ?? now()
            blink(0.6, period: 0.12)
            recordMouse(p, at: t)
            let v = throwVelocity(tUp: t)
            release(throwV: v)
            if SoundFX.logEnabled { try? (lastThrowInfo + "\n").write(toFile: NSTemporaryDirectory() + "duckbuddy-lastthrow.txt", atomically: true, encoding: .utf8) }
        } else if let d = downPoint, hypot(p.x - d.x, p.y - d.y) > 5 {
            // moved but no drag was registered: not a click, no dance
        } else {
            clickedAt(p)
        }
    }

    // Reaction to a click on the robot
    func clickedAt(_ p: CGPoint) {
        guard onSurfaceMode else { return }
        if abs(p.x - x) < 55 && p.y > feetY - 90 && p.y < feetY + 10 {
            mode = .dance(start: now(), until: now() + 0.7); blink(0.4, period: 0.12); sfx("quack")
        }
    }

    func startRoam(target: CGPoint? = nil) {
        // The duck does not fly along walls or the ceiling. Walk on the current surface instead.
        if surfaceId != nil {
            let dir: CGFloat
            if let t = target { dir = t.x >= x ? 1 : -1 } else { dir = Bool.random() ? 1 : -1 }
            mode = .walk(dir: dir, until: now() + Double.random(in: 1.5...3.0))
        } else { startFall() }
    }

    // Perimeter tour: the rover drives along all four sides of the screen
    func tourRect() -> (l: CGFloat, r: CGFloat, t: CGFloat, b: CGFloat) {
        let i = screenInfo()
        return (0, i.w, i.menuH, i.h - i.dockH)
    }
    // The tour path is a rounded rectangle: the feet go round each corner on a quarter circle of radius tourR,
    // so the body (pointing inward) never sticks out over a screen edge or under the menu bar at the corners.
    // pose(s) = contact point and rotation; s = arc length clockwise from the top-left end of the top edge.
    let tourR: CGFloat = 44
    func tourLength() -> CGFloat {
        let q = tourRect(); return 2 * ((q.r - q.l) + (q.b - q.t)) - 8 * tourR + 2 * .pi * tourR
    }
    func tourPose(_ s: CGFloat) -> (p: CGPoint, th: CGFloat) {
        let q = tourRect(); let R = tourR
        let w = q.r - q.l - 2 * R, h = q.b - q.t - 2 * R, A = .pi * R / 2
        let P = tourLength()
        var d = s.truncatingRemainder(dividingBy: P); if d < 0 { d += P }
        func arc(_ cx: CGFloat, _ cy: CGFloat, _ a0: CGFloat, _ d: CGFloat) -> (CGPoint, CGFloat) {
            let a = a0 + d / R                                  // contact point = centre + R * outward normal (-sin a, cos a)
            return (CGPoint(x: cx - R * sin(a), y: cy + R * cos(a)), a)
        }
        var th: CGFloat, pt: CGPoint
        if d < w { pt = CGPoint(x: q.l + R + d, y: q.t); th = .pi }                                  // top, upside down
        else if (d - w) < A { (pt, th) = arc(q.r - R, q.t + R, .pi, d - w) }
        else if (d - w - A) < h { pt = CGPoint(x: q.r, y: q.t + R + (d - w - A)); th = 1.5 * .pi }   // right wall
        else if (d - w - A - h) < A { (pt, th) = arc(q.r - R, q.b - R, 1.5 * .pi, d - w - A - h) }
        else if (d - w - 2 * A - h) < w { pt = CGPoint(x: q.r - R - (d - w - 2 * A - h), y: q.b); th = 2 * .pi }   // bottom
        else if (d - 2 * w - 2 * A - h) < A { (pt, th) = arc(q.l + R, q.b - R, 2 * .pi, d - 2 * w - 2 * A - h) }
        else if (d - 2 * w - 3 * A - h) < h { pt = CGPoint(x: q.l, y: q.b - R - (d - 2 * w - 3 * A - h)); th = 2.5 * .pi }   // left wall
        else { (pt, th) = arc(q.l + R, q.t + R, 2.5 * .pi, d - 2 * w - 3 * A - 2 * h) }
        return (pt, angDiff(th, 0))
    }
    func tourPoint(_ s: CGFloat) -> CGPoint { tourPose(s).p }
    func tourNearest(_ p: CGPoint) -> CGFloat {
        let q = tourRect(); let R = tourR
        let w = q.r - q.l - 2 * R, h = q.b - q.t - 2 * R, A = .pi * R / 2
        let cx = max(q.l + R, min(q.r - R, p.x)), cy = max(q.t + R, min(q.b - R, p.y))
        let c: [(CGFloat, CGFloat)] = [
            (.greatestFiniteMagnitude, cx - q.l - R),      // top edge: never start there (the approach is upright)
            (abs(p.x - q.r), w + A + (cy - q.t - R)),
            (abs(p.y - q.b), w + 2 * A + h + (q.r - R - cx)),
            (abs(p.x - q.l), 2 * w + 3 * A + h + (q.b - R - cy))]
        return c.min { $0.0 < $1.0 }!.1
    }
    func startTour() {
        // The duck does not drive upside down on walls or the ceiling.
        if surfaceId != nil {
            mode = .idle(until: now() + 1.0)
        } else { startFall() }
    }

    // Invariant: outside the tour / peeking / hiding / being carried / in-flight modes the robot stands upright,
    // fully below the menu bar and inside the screen. If not (a surface too high, an odd transition), it lets go and falls.
    var topFixes = 0
    var lastTopFix = ""
    func topGuard(_ info: (w: CGFloat, h: CGFloat, menuH: CGFloat, dockH: CGFloat)) {
        switch mode {
        case .tour, .leave, .hidden, .peekIn, .peekHold, .peekOut, .held, .drop, .jump, .fall: return
        default: break
        }
        if downPoint != nil { return }
        let tooHigh = feetY - 76 < info.menuH
        let flipped = surfaceId != nil && abs(angDiff(rot, 0)) > 1.2        // upside down / on a wall while "standing"
        let outside = x < 20 || x > info.w - 20
        // (a robot upside down / on a wall outside the tour rights itself anyway: rotTarget is 0 there; near the top tooHigh catches it)
        guard tooHigh || outside else { return }
        topFixes += 1
        lastTopFix = String(format: "top guard: mode=%@ surface=%@ x=%.0f feetY=%.0f rot=%.2f%@%@%@",
                            String(describing: mode).components(separatedBy: "(").first ?? "?", surfaceId ?? "nil", x, feetY, rot,
                            tooHigh ? " tooHigh" : "", flipped ? " flipped" : "", outside ? " outside" : "")
        SoundFX.log(lastTopFix)
        surfaceId = nil
        x = max(30, min(info.w - 30, x))
        mode = .drop(vx: 0, vy: 0)                                           // lets go: falls down, rights itself on the way
    }

    func decideNext() {
        guard let s = currentSurface() else { startFall(); return }
        let r = Double.random(in: 0..<1)
        let seg = s.segs.first(where: { x >= $0.0 && x <= $0.1 }) ?? s.segs[0]
        let info = screenInfo()
        if r < 0.40 {
            var dir: CGFloat = Bool.random() ? 1 : -1
            if x - seg.0 < 60 { dir = 1 } else if seg.1 - x < 60 { dir = -1 }
            mode = .walk(dir: dir, until: now() + Double.random(in: 1.8...4.2))
        } else if r < 0.64 {
            var options: [(Surface, CGFloat)] = []
            for o in surfaces where o.id != s.id && standable(o) {
                for sg in o.segs where sg.1 - sg.0 >= 80 {
                    let lx = CGFloat.random(in: (sg.0 + 30)...(sg.1 - 30))
                    if abs(lx - x) < 900 && o.y - feetY > -280 { options.append((o, lx)) }
                }
            }
            if let (o, lx) = options.randomElement() {
                let from = CGPoint(x: x, y: feetY), to = CGPoint(x: lx, y: o.y)
                let dist = hypot(to.x - from.x, to.y - from.y)
                if to.y - from.y > 60 { leapDown(to: to) }          // down: hop + real fall
                else {
                    mode = .jump(t: 0, dur: max(0.55, min(1.2, dist / 650)), from: from, to: to)
                    surfaceId = nil
                }
            } else { mode = .idle(until: now() + 1.5) }
        } else if r < 0.86 {
            mode = .idle(until: now() + Double.random(in: 1.0...3.0))
        } else {
            surfaceId = nil                                // go off-screen and peek out
            mode = .leave(dir: x < info.w / 2 ? -1 : 1)
        }
    }

    func tick(_ dt: CGFloat) {
        bob = 0
        direct = false
        rotTarget = 0
        let info = screenInfo()
        let W = info.w
        let t0 = now()

        // reactions to the cursor
        if onSurfaceMode && !isHeld && t0 > nextReact {
            let m = mouse()
            if hypot(m.x - x, m.y - (feetY - 40)) < 65 {
                nextReact = t0 + 6
                mode = .hop(t: 0, awayDir: m.x < x ? 1 : -1); blink(0.6, period: 0.12)
            }
        }

        let px0 = x, py0 = feetY
        switch mode {
        case .idle(let until):
            let m = mouse()
            let d = hypot(m.x - x, m.y - (feetY - 40))
            yawTarget = d < 350 ? max(-0.8, min(0.8, (m.x - x) / 150)) : 0   // watches the cursor
            if t0 > until { decideNext() }
        case .walk(let dir, let until):
            yawTarget = dir
            if abs(yaw - dir) < 0.2 {
                x += dir * 58 * dt
                bob = abs(sin(CGFloat(t0) * 9)) * 2.2
            }
            if let s = currentSurface(), let seg = s.segs.first(where: { x >= $0.0 - 1 && x <= $0.1 + 1 }) {
                if x < seg.0 + 25 { x = seg.0 + 25; mode = .idle(until: t0 + 0.4) }
                if x > seg.1 - 25 { x = seg.1 - 25; mode = .idle(until: t0 + 0.4) }
            }
            if t0 > until, case .walk = mode { mode = .idle(until: t0 + Double.random(in: 0.8...2.0)) }
        case .jump(var t, let dur, let from, let to):
            t += dt / dur
            yawTarget = to.x >= from.x ? 1 : -1
            if abs(to.x - from.x) < 40 { yawTarget = 0 }
            let tt = min(1, t)
            let h = 50 + max(0, from.y - to.y) * 0.6
            x = from.x + (to.x - from.x) * tt
            feetY = from.y + (to.y - from.y) * tt - 4 * h * tt * (1 - tt)
            if t >= 1 {
                if let s = surfaces.first(where: { abs($0.y - to.y) < 8 && $0.segs.contains(where: { x >= $0.0 && x <= $0.1 }) }) {
                    land(on: s); sfx("land", 0.4)
                } else { startFall() }
            } else { mode = .jump(t: t, dur: dur, from: from, to: to) }
        case .fall:
            // outside the screen (back from peeking): drive in at the current height, then fall from there
            if x < 30 || x > W - 30 {
                let dir: CGFloat = x < 30 ? 1 : -1
                yawTarget = dir
                x += dir * 200 * dt
                bob = sin(CGFloat(t0) * 18) * 0.6
            } else {
                mode = .drop(vx: yaw * 110, vy: 0)                     // rolls off the edge of nothing and falls
            }
        case .roam(var th, let om, let until, let target):
            let speed: CGFloat = 150
            let lo = CGPoint(x: 70, y: info.menuH + 100), hi = CGPoint(x: W - 70, y: info.h - info.dockH)
            var steerHome = false
            if let tg = target {
                let want = atan2(tg.y - (feetY - 40), tg.x - x)
                var diff = want - th
                while diff > .pi { diff -= 2 * .pi }; while diff < -.pi { diff += 2 * .pi }
                th += max(-2.6 * dt, min(2.6 * dt, diff))
                if hypot(tg.x - x, tg.y - (feetY - 40)) < 130 {
                    mode = .idle(until: t0 + 2.5); break      // arrives, looks at cursor, then drops down
                }
            } else {
                if x < lo.x || x > hi.x || feetY < lo.y || feetY > hi.y { steerHome = true }
                if steerHome {
                    let want = atan2((lo.y + hi.y) / 2 - feetY, W / 2 - x)
                    var diff = want - th
                    while diff > .pi { diff -= 2 * .pi }; while diff < -.pi { diff += 2 * .pi }
                    th += max(-2.6 * dt, min(2.6 * dt, diff))
                } else { th += om * dt }
            }
            x += cos(th) * speed * dt
            feetY += sin(th) * speed * dt
            feetY = max(lo.y - 20, min(hi.y + 4, feetY))
            yawTarget = abs(sin(th)) > 0.88 ? 0 : max(-1, min(1, cos(th) * 1.4))
            bob = sin(CGFloat(t0) * 18) * 0.8
            if t0 > until { mode = .idle(until: t0 + 0.3) } else { mode = .roam(theta: th, omega: om, until: until, target: target) }
        case .tour(var ts, let dir, var left, let approach):
            // approach upright to the spot from which the robot can spin around its body centre onto the path
            // (pivoting on the wheels at a wall used to swing half the body off the screen)
            let half = spriteH / 2 - feetPad
            let sp0 = tourPose(ts)
            let target = CGPoint(x: sp0.p.x + sin(sp0.th) * half, y: sp0.p.y - cos(sp0.th) * half + half)
            bob = 0
            if approach {
                let dx = target.x - x, dy = target.y - feetY
                let dist = hypot(dx, dy)
                if dist < 10 { mode = .tour(s: ts, dir: dir, left: left, approach: false) }
                else {
                    x += dx / dist * 260 * dt; feetY += dy / dist * 260 * dt
                    yawTarget = abs(dy) > abs(dx) * 1.5 ? 0 : (dx > 0 ? 1 : -1)
                    bob = sin(CGFloat(t0) * 18) * 0.8
                    mode = .tour(s: ts, dir: dir, left: left, approach: true)
                }
            } else {
                // orientation here (wheels toward the wall, rounded corners) and the driving direction
                let q = tourRect()
                let pose = tourPose(ts), ahead = tourPose(ts + dir * 2)
                let th = pose.th
                let vl = max(0.001, hypot(ahead.p.x - pose.p.x, ahead.p.y - pose.p.y))
                let v = CGPoint(x: (ahead.p.x - pose.p.x) / vl, y: (ahead.p.y - pose.p.y) / vl)
                rotTarget = th
                let right = CGPoint(x: cos(rot), y: sin(rot))
                yawTarget = max(-1, min(1, (v.x * right.x + v.y * right.y) * 1.2))
                let aligned = abs(angDiff(th, rot)) < 0.12 && abs(yaw - yawTarget) < 0.25
                if aligned {
                    let step = 210 * dt
                    ts += dir * step; left -= step
                    bob = sin(CGFloat(t0) * 18) * 0.5
                }
                let np = tourPose(ts)
                if aligned && abs(angDiff(np.th, rot)) < 0.3 { rot = np.th; rotTarget = np.th }   // follows the corner arc smoothly
                if abs(angDiff(np.th, rot)) > 0.02 {                 // still turning onto the path: spin around the body centre
                    let cx = np.p.x + sin(np.th) * half, cy = np.p.y - cos(np.th) * half
                    x = cx - sin(rot) * half; feetY = cy + cos(rot) * half
                } else { x = np.p.x; feetY = np.p.y }
                // finish only on the bottom edge, away from the corners: lands right on the ground, upright
                // (finishing on the top edge / a wall used to drive "up" onto the menu bar and stand there upright)
                let onBottom = abs(feetY - q.b) < 0.5 && x > q.l + 60 && x < q.r - 60 && abs(angDiff(rot, 0)) < 0.15
                if left <= 0 && onBottom, let g = surfaces.first(where: { $0.id == "ground" && abs($0.y - feetY) < 2 }) {
                    land(on: g)
                } else if left <= -(q.b - q.t) - 200 {                          // safety net (no ground surface)
                    x = max(60, min(W - 60, x)); feetY = max(info.menuH + topClearance, min(info.h - info.dockH, feetY))
                    startFall()
                } else { mode = .tour(s: ts, dir: dir, left: left, approach: false) }
            }
        case .leave(let dir):
            yawTarget = dir
            if abs(yaw - dir) < 0.25 { x += dir * 170 * dt; bob = sin(CGFloat(t0) * 16) * 0.8 }
            if x < -80 || x > W + 80 {
                feetY = CGFloat.random(in: (info.menuH + 160)...(info.h - info.dockH - 20))
                mode = .hidden(until: t0 + Double.random(in: 2...5), side: x > W / 2 ? 1 : -1)
            }
        case .hidden(let until, let side):
            x = side > 0 ? W + 80 : -80
            if t0 > until { mode = .peekIn(t: 0, side: side); blink(0.7 + 4, period: 0.2) }
        case .peekIn(var t, let side):
            t += dt / 0.7
            let far: CGFloat = side > 0 ? W + 80 : -80, near: CGFloat = side > 0 ? W + 8 : -8
            let e = 1 - pow(1 - min(1, t), 3)
            x = far + (near - far) * e
            yawTarget = side > 0 ? -1 : 1
            mode = t >= 1 ? .peekHold(until: t0 + Double.random(in: 2...4), side: side) : .peekIn(t: t, side: side)
        case .peekHold(let until, let side):
            x = side > 0 ? W + 8 : -8
            // looks around: toward the screen, then straight ahead
            yawTarget = sin(CGFloat(t0) * 2.2) > 0 ? (side > 0 ? -1 : 1) : 0
            bob = sin(CGFloat(t0) * 9) * 0.6
            if t0 > until { mode = .peekOut(t: 0, side: side); blinkUntil = 0 }
        case .peekOut(var t, let side):
            t += dt / 0.6
            let far: CGFloat = side > 0 ? W + 80 : -80, near: CGFloat = side > 0 ? W + 8 : -8
            let e = min(1, t) * min(1, t)
            x = near + (far - near) * e
            yawTarget = side > 0 ? -1 : 1
            if t >= 1 {
                x = side > 0 ? W + 80 : -80; surfaceId = nil   // comes back in from the same side
                mode = .fall(vy: 0); blink(1.2, period: 0.15)
            } else { mode = .peekOut(t: t, side: side) }
        case .held:
            let m = mouse()
            if downPoint != nil { recordMouse(m) }
            let half = spriteH / 2 - feetPad
            let tx = m.x, ty = m.y + half
            let ox = x
            let k = min(1, 22 * dt)
            x += (tx - x) * k; feetY += (ty - feetY) * k
            let vx = dt > 0 ? (x - ox) / dt : 0
            rotTarget = max(-0.55, min(0.55, vx / 1400))
            yawTarget = max(-1, min(1, vx / 500))
            bob = sin(CGFloat(t0) * 14) * 1.2
            treadK += dt * 40
        case .drop(var vx, var vy):
            let info = screenInfo()
            let py = feetY
            if dropT0 < 0 { dropT0 = t0; dropY0 = feetY }
            vy = min(maxFallSpeed, vy + gravity * dt)
            vx *= exp(-0.8 * dt)                                   // a little air drag
            x += vx * dt; feetY += vy * dt
            // side walls of the screen: bounce back softly
            if x < 30 { x = 30; vx = abs(vx) * 0.35 } else if x > info.w - 30 { x = info.w - 30; vx = -abs(vx) * 0.35 }
            if feetY < info.menuH + topClearance - 6 && vy < 0 { feetY = info.menuH + topClearance - 6; vy = 0 }   // head hits the menu bar
            yawTarget = abs(vx) > 120 ? (vx > 0 ? 1 : -1) * min(1, abs(vx) / 600) : 0
            rotTarget = max(-0.35, min(0.35, vx / 3000))
            var landed = false
            if vy > 0 {
                // first surface crossed on the way down (window top, ground)
                let hitS = surfaces.filter { standable($0) && $0.id != dropIgnore && $0.y >= py - 0.5 && $0.y <= feetY && $0.segs.contains(where: { x >= $0.0 + 10 && x <= $0.1 - 10 }) }
                                   .min { $0.y < $1.y }
                let groundY = info.h - info.dockH
                if let s = hitS ?? (feetY >= groundY ? surfaces.first { $0.id == "ground" } : nil) {
                    feetY = s.y
                    if vy > 850 {
                        sfx("land", Float(min(1, 0.45 + vy / 3000)))
                        vy = -vy * 0.30; vx *= 0.55                // soft rubber bounce
                        blink(0.3, period: 0.08)
                    } else {
                        landed = true
                        if let seg = s.segs.first(where: { x >= $0.0 && x <= $0.1 }) { x = max(seg.0 + 25, min(seg.1 - 25, x)) }
                        land(on: s)
                        sfx("land", Float(max(0.15, min(1, vy / 1000))))
                        lastDropInfo = String(format: "drop landed after %.2fs, fell %.0f pt (y %.0f -> %.0f) on %@", t0 - dropT0, s.y - dropY0, dropY0, s.y, s.id)
                        SoundFX.log(lastDropInfo)
                        mode = .settle(t: 0, amp: max(2, min(10, vy / 70)))
                    }
                }
            }
            if !landed { mode = .drop(vx: vx, vy: vy) }
        case .settle(var t, let amp):
            t += dt
            // squash into the surface, then a quick damped wobble
            bob = -amp * sin(t * 2 * .pi * 2.6) * exp(-6 * t)
            rotTarget = 0
            yawTarget = 0
            if t >= 0.5 { bob = 0; mode = .idle(until: t0 + Double.random(in: 0.8...1.6)) } else { mode = .settle(t: t, amp: amp) }
        case .dance(let start, let until):
            let e = CGFloat(t0 - start)
            direct = true
            // squeeze-toy on click: squash into the surface, a little wobble, and a hop
            let u = min(1, e / 0.16)
            bob = -9 * sin(u * .pi) * exp(-2.4 * e) + abs(sin(e * 10)) * 3 * exp(-2.0 * e)
            rotTarget = sin(e * 16) * 0.16 * exp(-3.2 * e)
            yaw = sin(e * 8) * 0.35 * exp(-2.2 * e)
            treadK += dt * 60
            if t0 > until { yaw = 0; rotTarget = 0; mode = .idle(until: t0 + 1.0) }
        case .hop(var t, let awayDir):
            t += dt / 0.4
            bob = 4 * 26 * min(1, t) * (1 - min(1, t))
            yawTarget = -awayDir * 0.6
            if t >= 1 { mode = .walk(dir: awayDir, until: t0 + 1.6) } else { mode = .hop(t: t, awayDir: awayDir) }
        }
        topGuard(info)
        var driving = false
        switch mode { case .walk, .tour, .leave, .peekIn, .peekOut, .roam, .fall: driving = true; default: break }
        isDriving = driving && hypot(x - px0, feetY - py0) > 0.05
        if driving {
            let mx = x - px0, my = feetY - py0
            if abs(mx) < 60 && abs(my) < 60 {
                treadK += -(mx * cos(rot) + my * sin(rot))
            }
        }
        if case .drop = mode {} else { dropT0 = -1; dropIgnore = nil }
        if !direct {
            let step = 4 * dt
            yaw += max(-step, min(step, yawTarget - yaw))
        }
        var isDrop = false; if case .drop = mode { isDrop = true }
        let rs = (isDrop && abs(angDiff(rot, 0)) > 0.4 ? 9.0 : 5.0) * dt     // falling off the ceiling / a wall: flips feet-down fast
        let rd = angDiff(rotTarget, rot)
        let rotBefore = rot
        rot += max(-rs, min(rs, rd))
        if isDrop && rot != rotBefore {                                      // in the air it turns around its body centre, not its wheels
            let hh = spriteH / 2 - feetPad
            x += sin(rotBefore) * hh - sin(rot) * hh
            feetY += -cos(rotBefore) * hh + cos(rot) * hh
        }
        if rot > .pi { rot -= 2 * .pi } else if rot <= -.pi { rot += 2 * .pi }
    }
}

final class RobotView: NSView {
    var robot: Robot?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // the event's own location and timestamp (same clock as CACurrentMediaTime); fall back to "now"
    func where_(_ e: NSEvent) -> (CGPoint, Double) {
        let now = CACurrentMediaTime()
        let t = abs(e.timestamp - now) < 1.0 ? e.timestamp : now
        guard let w = e.window else { return (mouseCG(), t) }
        let s = w.convertPoint(toScreen: e.locationInWindow)
        return (CGPoint(x: s.x, y: screenInfo().h - s.y), t)
    }
    override func mouseDown(with event: NSEvent) { robot?.mouseDownOnRobot(where_(event).0) }
    override func mouseDragged(with event: NSEvent) { let (p, t) = where_(event); robot?.mouseDraggedOnRobot(p, at: t) }
    override func mouseUp(with event: NSEvent) { let (p, t) = where_(event); robot?.mouseUpOnRobot(p, at: t) }
}

final class FreePanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var panel: NSPanel!
    var layer = CALayer()
    var frames: [[CGImage]] = []
    var darkFrames: [[CGImage]] = []
    let robot = Robot()
    var timer: Timer?
    var lastTime = CACurrentMediaTime()
    var lastRefresh = 0.0
    var paused = false
    var statusItem: NSStatusItem!
    var pauseItem: NSMenuItem!
    var soundItem: NSMenuItem!
    var lastDebug = 0.0

    @objc func toggleSound() {
        SoundFX.shared.enabled.toggle()
        UserDefaults.standard.set(!SoundFX.shared.enabled, forKey: "soundsDisabled")
        soundItem.state = SoundFX.shared.enabled ? .on : .off
    }
    // test hook (testtools/dbcmd): quack | squeak | land | fall
    func startDebugHook() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.zhurakov.duckbuddy.debug"), object: nil, queue: .main) { [weak self] n in
            guard let self = self, let cmd = n.userInfo?["cmd"] as? String else { return }
            SoundFX.log("debug cmd \(cmd)")
            switch cmd {
            case "fall": if self.robot.downPoint == nil { self.robot.startFall() }
            default: sfx(cmd)
            }
        }
    }
    func writeDebug() {
        let r = robot, f = SoundFX.shared
        let m = String(describing: r.mode).components(separatedBy: "(").first ?? "?"
        let txt = String(format: "mode=%@ x=%.0f feetY=%.0f rot=%.2f topFixes=%d surface=%@\nsounds enabled=%d requested=%d played=%d counts=%@\n",
                         m, r.x, r.feetY, r.rot, r.topFixes, r.surfaceId ?? "nil",
                         f.enabled ? 1 : 0, f.requested, f.played, f.counts.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator: ","))
        try? txt.write(toFile: NSTemporaryDirectory() + "duckbuddy-debug.txt", atomically: true, encoding: .utf8)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        func loadSheet(_ name: String) -> [[CGImage]]? {
            guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
                  let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let sheet = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
            let rows = max(1, sheet.height / 176)
            var out: [[CGImage]] = []
            for r in 0..<rows {
                var row: [CGImage] = []
                for i in 0..<9 {
                    if let f = sheet.cropping(to: CGRect(x: i * 200, y: r * 176, width: 200, height: 176)) { row.append(f) }
                }
                if row.count == 9 { out.append(row) }
            }
            return out.isEmpty ? nil : out
        }
        guard let lit = loadSheet("duck-anim") ?? loadSheet("duck-motion") else {
            NSLog("sprite not found"); NSApp.terminate(nil); return
        }
        frames = lit
        darkFrames = lit
        panel = FreePanel(contentRect: NSRect(x: 0, y: 0, width: panelS, height: panelS),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let v = RobotView(frame: NSRect(x: 0, y: 0, width: panelS, height: panelS))
        v.robot = robot
        v.wantsLayer = true
        layer.bounds = CGRect(x: 0, y: 0, width: spriteW, height: spriteH)
        layer.position = CGPoint(x: panelS / 2, y: panelS / 2)
        layer.magnificationFilter = .linear
        layer.minificationFilter = .trilinear
        layer.contentsScale = 2
        layer.contentsGravity = .resize
        v.layer?.addSublayer(layer)
        panel.contentView = v
        panel.orderFrontRegardless()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // menu-bar icon: template robot (iconD), 20x18 pt with @1x/@2x reps; fallback to emoji
        var menuIcon: NSImage? = nil
        if let p1 = Bundle.main.path(forResource: "iconD", ofType: "png"),
           let p2 = Bundle.main.path(forResource: "iconD@2x", ofType: "png") {
            let img = NSImage(size: NSSize(width: 20, height: 18))
            for p in [p1, p2] {
                if let data = try? Data(contentsOf: URL(fileURLWithPath: p)), let rep = NSBitmapImageRep(data: data) {
                    rep.size = NSSize(width: 20, height: 18)
                    img.addRepresentation(rep)
                }
            }
            if !img.representations.isEmpty { menuIcon = img }
        }
        if let icon = menuIcon {
            icon.isTemplate = true
            icon.accessibilityDescription = "DuckBuddy"
            statusItem.button?.image = icon
            statusItem.button?.imagePosition = .imageOnly
            statusItem.button?.title = ""
        } else {
            statusItem.button?.title = "🦆"
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
        pauseItem.target = self
        menu.addItem(pauseItem)
        SoundFX.shared.enabled = !UserDefaults.standard.bool(forKey: "soundsDisabled")
        soundItem = NSMenuItem(title: "Sounds", action: #selector(toggleSound), keyEquivalent: "")
        soundItem.target = self
        soundItem.state = SoundFX.shared.enabled ? .on : .off
        menu.addItem(soundItem)
        menu.addItem(.separator())
        let about = NSMenuItem(title: "About DuckBuddy", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        let quit = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu

        if SoundFX.logEnabled { startDebugHook() }
        SoundFX.shared.load()
        // drop leftover keys from the removed music / chase / ball toggles
        for k in ["musicDanceDisabled", "chaseDisabled", "ballDisabled"] { UserDefaults.standard.removeObject(forKey: k) }
        SoundFX.log("launch, sounds enabled=\(SoundFX.shared.enabled)")
        robot.refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func step() {
        if paused { return }
        let t = CACurrentMediaTime()
        let dt = CGFloat(min(0.05, t - lastTime)); lastTime = t
        if t - lastRefresh > 0.12 { lastRefresh = t; robot.refresh() }
        robot.tick(dt)
        if SoundFX.logEnabled, t - lastDebug > 0.5 { lastDebug = t; writeDebug() }
        let H = screenInfo().h
        // body centre = contact point + sprite "up" vector * half height (screen coords, y down)
        let th = robot.rot
        let half = spriteH / 2 - feetPad
        let cx = robot.x + sin(th) * half
        let cy = robot.feetY - cos(th) * half - robot.bob
        panel.setFrameOrigin(NSPoint(x: (cx - panelS / 2).rounded(), y: (H - cy - panelS / 2).rounded()))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.setAffineTransform(CGAffineTransform(rotationAngle: -th))
        // the panel catches the mouse only while the cursor is over the robot (or while dragging)
        let overRobot = robot.hit(mouseCG()) || robot.downPoint != nil
        if panel.ignoresMouseEvents == overRobot { panel.ignoresMouseEvents = !overRobot }
        let ph = robot.animPhase % frames.count
        let yawI = robot.frameIndex
        if ph < frames.count, yawI < frames[ph].count { layer.contents = frames[ph][yawI] }
        CATransaction.commit()
    }

    @objc func togglePause() {
        paused.toggle()
        pauseItem.title = paused ? "Resume" : "Pause"
        if paused { panel.orderOut(nil) } else { panel.orderFrontRegardless(); lastTime = CACurrentMediaTime() }
    }
    @objc func quitApp() { NSApp.terminate(nil) }
    @objc func showAbout() {
        let alert = NSAlert()
        alert.messageText = "About DuckBuddy"
        alert.informativeText = "Ducky 3D model by Martin Woodward (octoprints), CC BY-NC 4.0, modified\n\nCommercial use of the model is not permitted."
        alert.addButton(withTitle: "View License")
        alert.addButton(withTitle: "OK")
        let r = alert.runModal()
        if r == .alertFirstButtonReturn, let url = URL(string: "https://creativecommons.org/licenses/by-nc/4.0/") {
            NSWorkspace.shared.open(url)
        }
    }
}

if CommandLine.arguments.contains("--selftest") {
    SoundFX.shared.suppressed = true          // no sounds (and no event log) in the self test
    SoundFX.logEnabled = false
    for s in fetchSurfaces() { print(s.id, "y=\(Int(s.y))", s.segs.map { "\(Int($0.0))-\(Int($0.1))" }) }
    // falling physics: release in the air and simulate at 60 fps (dt-based)
    func simDrop(_ rb: Robot, dt: CGFloat = 1.0 / 60) -> (t: CGFloat, landT: CGFloat) {
        var t: CGFloat = 0, landT: CGFloat = -1
        for _ in 0..<2000 {
            rb.tick(dt); t += dt
            if landT < 0, case .settle = rb.mode { landT = t }
            if case .idle = rb.mode { break }
        }
        return (t, landT)
    }
    func dropBot(x: CGFloat, y: CGFloat, surf: [Surface]) -> Robot {
        let b = Robot(); b.surfaces = surf; b.x = x; b.feetY = y; b.nextReact = 1e12; b.mode = .held; return b
    }
    let G = screenInfo().h - screenInfo().dockH
    let base = [Surface(id: "ground", y: G, originX: 0, segs: [(0, 1637)])]
    // 1) ~600 pt straight down: landing time ~ sqrt(2h/g) (0.6-0.8 s incl. one small bounce), lands on the ground
    let b1 = dropBot(x: 800, y: G - 600, surf: base); b1.release(throwV: .zero)
    var isDrop = false; if case .drop = b1.mode { isDrop = true }
    let (_, firstHit) = { () -> (CGFloat, CGFloat) in
        var t: CGFloat = 0
        while t < 5 { b1.tick(1.0 / 60); t += 1.0 / 60; if b1.feetY >= G - 0.01 { return (t, t) } }
        return (t, -1) }()
    let r1 = simDrop(b1)
    let f1 = isDrop && firstHit > 0.6 && firstHit < 0.8 && b1.surfaceId == "ground" && abs(b1.feetY - G) < 0.5 && abs(b1.x - 800) < 1
    print(String(format: "fall selftest 600pt: first impact %.2fs, settled after +%.2fs, surface=%@ -> %@", firstHit, r1.t, b1.surfaceId ?? "nil", f1 ? "OK" : "FAIL"))
    // 2) same with 30 fps timer (dt independence)
    let b2 = dropBot(x: 800, y: G - 600, surf: base); b2.release(throwV: .zero)
    var t2: CGFloat = 0; while t2 < 5 { b2.tick(1.0 / 30); t2 += 1.0 / 30; if b2.feetY >= G - 0.01 { break } }
    let f2 = abs(t2 - firstHit) < 0.06
    print(String(format: "fall selftest dt=1/30: first impact %.2fs -> %@", t2, f2 ? "OK" : "FAIL"))
    // 3) a window below: lands on its top edge, not on the ground
    let win = Surface(id: "wtest", y: G - 300, originX: 500, segs: [(500, 1100)])
    let b3 = dropBot(x: 800, y: G - 700, surf: base + [win]); b3.release(throwV: .zero); _ = simDrop(b3)
    let f3 = b3.surfaceId == "wtest" && abs(b3.feetY - win.y) < 0.5
    print("fall selftest window:", f3 ? "OK" : "FAIL", b3.surfaceId ?? "nil", Int(b3.feetY))
    // 4) a sideways throw keeps horizontal speed (drifts right while falling, lands on the ground)
    let b4 = dropBot(x: 600, y: G - 600, surf: base); b4.release(throwV: CGVector(dx: 600, dy: 0)); _ = simDrop(b4)
    let f4 = b4.x > 900 && b4.x < 1100 && b4.surfaceId == "ground"
    print("fall selftest throw:", f4 ? "OK" : "FAIL", "x=\(Int(b4.x))")
    // 5) released against the menu bar: old behaviour (drive to the nearest surface)
    let b5 = dropBot(x: 800, y: 80, surf: base); b5.release(throwV: .zero)
    var f5 = false; if case .drop = b5.mode { f5 = true }
    _ = simDrop(b5); f5 = f5 && b5.surfaceId == "ground"
    print("fall selftest near menubar falls for real:", f5 ? "OK" : "FAIL")
    // 6) click without moving still dances
    let b6 = dropBot(x: 400, y: 500, surf: [Surface(id: "test", y: 500, originX: 0, segs: [(0, 2000)])])
    b6.surfaceId = "test"; b6.mode = .idle(until: b6.now() + 100)
    b6.mouseDownOnRobot(CGPoint(x: 400, y: 460)); b6.mouseUpOnRobot(CGPoint(x: 400, y: 460))
    var f6 = false; if case .dance = b6.mode { f6 = true }
    print("click->dance selftest:", f6 ? "OK" : "FAIL")
    // 7) click on the robot, cursor moved > 5 pt without a drag event -> no dance
    let b7 = dropBot(x: 400, y: 500, surf: [Surface(id: "test", y: 500, originX: 0, segs: [(0, 2000)])])
    b7.surfaceId = "test"; b7.mode = .idle(until: b7.now() + 100)
    b7.mouseDownOnRobot(CGPoint(x: 400, y: 460)); b7.mouseUpOnRobot(CGPoint(x: 430, y: 460))
    var f7 = true; if case .dance = b7.mode { f7 = false }
    print("moved-up no dance selftest:", f7 ? "OK" : "FAIL")
    print("fall selftest:", f1 && f2 && f3 && f4 && f5 && f6 && f7 ? "OK" : "FAIL")
    // ---- throw velocity on synthetic cursor tracks ----
    typealias Smp = (t: Double, p: CGPoint)
    // straight move at `speed` pt/s for `dur` s sampled every `every` s, then still for `still` s; plus 60 fps timer samples
    func track(speed: Double, dur: Double, every: Double, still: Double = 0, timer: Bool = true) -> ([Smp], Double) {
        var s: [Smp] = []
        let pos = { (t: Double) -> CGPoint in CGPoint(x: 500 + speed * min(t, dur), y: 400) }
        var t = 0.0; while t <= dur + 1e-9 { s.append((t, pos(t))); t += every }
        if timer { var u = 0.003; while u <= dur + still { s.append((u, pos(u))); u += 1.0 / 60 } }
        let tUp = dur + still
        s.append((tUp, pos(tUp)))
        return (s.sorted { $0.t < $1.t }, tUp)
    }
    var tOK = true
    func chk(_ name: String, _ tr: ([Smp], Double), _ ok: (CGFloat) -> Bool) {
        let r = Robot.throwVelocity(samples: tr.0, tUp: tr.1)
        let good = ok(r.v.dx); tOK = tOK && good
        print(String(format: "throw selftest %-34@ vx=%6.0f (raw %6.0f, halt %3.0f ms) %@", name as NSString, r.v.dx, r.raw.dx, r.halt * 1000, good ? "OK" : "FAIL"))
    }
    chk("fast 1200 pt/s, events 8ms", track(speed: 1200, dur: 0.25, every: 0.008)) { abs($0 - 1200) < 60 }
    chk("very fast 3000 pt/s -> clamp", track(speed: 3000, dur: 0.2, every: 0.008)) { $0 == maxThrowVX }
    chk("fast left -900 pt/s", track(speed: -900, dur: 0.25, every: 0.008)) { abs($0 + 900) < 50 }
    chk("moderate 400 pt/s, events 16ms", track(speed: 400, dur: 0.4, every: 0.016)) { abs($0 - 400) < 25 }
    chk("slow smooth 200 pt/s", track(speed: 200, dur: 0.6, every: 0.016)) { abs($0 - 200) < 15 }
    chk("slow 120 pt/s (ramp, not zero)", track(speed: 120, dur: 0.6, every: 0.016)) { $0 > 50 && $0 < 120 }
    chk("drift 40 pt/s (dead zone)", track(speed: 40, dur: 0.6, every: 0.016)) { $0 == 0 }
    chk("moderate, pause 60ms before up", track(speed: 400, dur: 0.4, every: 0.016, still: 0.06)) { abs($0 - 400) < 40 }
    chk("moderate, pause 100ms before up", track(speed: 400, dur: 0.4, every: 0.016, still: 0.10)) { abs($0 - 400) < 40 }
    chk("moderate, pause 130ms before up", track(speed: 400, dur: 0.4, every: 0.016, still: 0.13)) { abs($0 - 400) < 40 }
    chk("stop 160ms before up", track(speed: 600, dur: 0.4, every: 0.016, still: 0.16)) { $0 == 0 }
    chk("stop 200ms before up", track(speed: 600, dur: 0.4, every: 0.016, still: 0.2)) { $0 == 0 }
    chk("stop 500ms before up", track(speed: 1200, dur: 0.3, every: 0.008, still: 0.5)) { $0 == 0 }
    chk("rare events 60ms, no timer", track(speed: 350, dur: 0.6, every: 0.06, timer: false)) { abs($0 - 350) < 30 }
    chk("rare events 60ms + timer", track(speed: 350, dur: 0.6, every: 0.06)) { abs($0 - 350) < 30 }
    chk("rbthrow-like: 8 ev/10ms after rest", { () -> ([Smp], Double) in
        var s: [Smp] = []; var u = 0.0
        while u < 0.6 { s.append((u, CGPoint(x: 500, y: 400))); u += 1.0 / 60 }
        for i in 1...8 { s.append((0.6 + Double(i) * 0.01, CGPoint(x: 500 + 300 * Double(i) / 8, y: 400))) }
        s.append((0.681, CGPoint(x: 800, y: 400))); return (s, 0.681) }()) { $0 == maxThrowVX }
    // jittery hand: 400 pt/s with +-3 pt noise and irregular event spacing
    chk("jittery 400 pt/s", { () -> ([Smp], Double) in
        var s: [Smp] = []; var t = 0.0; var g = UInt64(12345)
        func rnd() -> Double { g = g &* 6364136223846793005 &+ 1442695040888963407; return Double(g >> 33) / Double(1 << 31) }
        while t < 0.5 { s.append((t, CGPoint(x: 500 + 400 * t + (rnd() - 0.5) * 6, y: 400 + (rnd() - 0.5) * 6))); t += 0.008 + rnd() * 0.03 }
        s.append((0.5, CGPoint(x: 700, y: 400))); return (s, 0.5) }()) { abs($0 - 400) < 80 }
    print("throw selftest:", tOK ? "OK" : "FAIL")
    let cdt: CGFloat = 1.0 / 60
    // ---- top edge: never upright on / above the menu bar, always visible and grabbable ----
    var tOK2 = true
    func tres(_ name: String, _ ok: Bool, _ info: String = "") { tOK2 = tOK2 && ok; print("top selftest \(name):", ok ? "OK" : "FAIL", info) }
    let SI = screenInfo()
    let real = fetchSurfaces()
    let badS = real.filter { $0.id != "ground" && $0.y < SI.menuH + topClearance }
    tres("no floor under the menu bar (real windows)", badS.isEmpty && !real.contains { $0.id == "menubar" }, "surfaces=\(real.count) tooHigh=\(badS.map { $0.id })")
    func topBot() -> Robot { let b = Robot(); b.surfaces = base; b.simTime = 5000; b.nextReact = 1e12; b.mouseOverride = CGPoint(x: 1300, y: 600); return b }
    // 1) standing on a "floor" right under the menu bar (old menubar / too-high window): guard lets go, lands on the ground
    let g1 = topBot(); g1.surfaces = base + [Surface(id: "menubar", y: SI.menuH, originX: 0, segs: [(0, SI.w)])]
    g1.surfaceId = "menubar"; g1.x = 700; g1.feetY = SI.menuH; g1.mode = .walk(dir: 1, until: 1e12)
    var hidden1 = 0
    for _ in 0..<(6 * 60) { g1.simTime! += Double(cdt); g1.tick(cdt); if g1.bodyCenter().y < SI.menuH { hidden1 += 1 }; if g1.topFixes > 0 && g1.surfaceId != nil { break } }
    tres("upright on the menu bar -> falls to the ground", g1.topFixes == 1 && g1.surfaceId == "ground" && hidden1 < 15,
         "fixes=\(g1.topFixes) surface=\(g1.surfaceId ?? "nil") framesHidden=\(hidden1)")
    // 2) the duck refuses wall/ceiling tours: startTour never enters .tour and stays upright
    var tourInfo = "", tourGood = true
    for k in 0..<4 {
        let g = topBot(); g.x = k % 2 == 0 ? 300 : SI.w - 300; g.feetY = SI.menuH + 120; g.surfaceId = "ground"; g.mode = .idle(until: 1e12)
        g.startTour()
        var entered = false
        for _ in 0..<(2 * 60) {
            g.simTime! += Double(cdt); g.tick(cdt)
            if case .tour = g.mode { entered = true }
        }
        let ok = !entered && abs(g.rot) < 0.05 && g.feetY > SI.menuH + 40
        tourGood = tourGood && ok
        tourInfo += String(format: "[%d enteredTour=%@ rot=%.2f y=%.0f mode=%@] ", k, entered ? "yes" : "no", g.rot, g.feetY, String(describing: g.mode).components(separatedBy: "(").first ?? "?")
    }
    tres("startTour does not climb walls or the ceiling", tourGood, tourInfo)
    // 3) released / thrown up near the top: never ends up standing at the top
    var relInfo = "", relGood = true
    for (vx, vy) in [(CGFloat(0), CGFloat(0)), (300, -800), (-500, -1200)] {
        let g = topBot(); g.x = 800; g.feetY = SI.menuH + 50; g.mode = .held
        g.release(throwV: CGVector(dx: vx, dy: vy))
        var first: (String, CGFloat)? = nil
        for _ in 0..<(8 * 60) { g.simTime! += Double(cdt); g.tick(cdt); if first == nil, let id = g.surfaceId { first = (id, g.feetY) } }
        let ok = first?.0 == "ground" && (first?.1 ?? 0) - 76 >= SI.menuH && g.topFixes == 0
        relGood = relGood && ok; relInfo += "[\(Int(vx)),\(Int(vy)) -> \(first?.0 ?? "nil") y=\(Int(first?.1 ?? 0)) fixes=\(g.topFixes)] "
    }
    tres("released near the top -> lands below", relGood, relInfo)
    // 4) falls by itself are real falls: off the ceiling (mid-tour) it flips feet-down before landing; hop-down to a lower spot; back from a peek
    func runUntilSettled(_ g: Robot, _ maxF: Int, each: (() -> Void)? = nil) -> (CGFloat, CGFloat) {   // (time to first impact on the ground, max fall speed)
        var t: CGFloat = 0, touch: CGFloat = -1, py = g.feetY, vmax: CGFloat = 0
        for _ in 0..<maxF {
            g.simTime! += Double(cdt); g.tick(cdt); t += cdt
            vmax = max(vmax, (g.feetY - py) / cdt); py = g.feetY
            each?()
            if touch < 0, g.feetY >= G - 0.5 { touch = t }
            if touch >= 0, g.surfaceId != nil, case .idle = g.mode { break }
        }
        return (touch, vmax)
    }
    let gc = topBot(); gc.x = 300; gc.feetY = SI.menuH + 120; gc.surfaceId = nil; gc.rot = 0; gc.mode = .idle(until: 1e12)
    gc.startTour()
    var enteredTour = false
    if case .tour = gc.mode { enteredTour = true }
    gc.feetY = SI.menuH + 200; gc.rot = 0; gc.surfaceId = nil; gc.startFall()
    var minCY: CGFloat = 1e9, rotAtTouch: CGFloat = 9
    let (tc, vc) = runUntilSettled(gc, 400, each: { minCY = min(minCY, gc.bodyCenter().y); if rotAtTouch == 9, gc.feetY >= G - 0.5 { rotAtTouch = gc.rot } })
    let startY: CGFloat = SI.menuH + 200
    let ideal = sqrt(2 * max(40, G - startY) / gravity)
    tres("no ceiling walk; mid-height fall lands feet first", !enteredTour && tc > 0 && abs(tc - ideal) < 0.25 && vc > 1200 && abs(rotAtTouch) < 0.1 && minCY >= SI.menuH + 30 && gc.surfaceId == "ground",
         String(format: "enteredTour=%@ touchdown %.2fs (free fall %.2fs) maxSpeed %.0f pt/s rotAtTouch %.2f bodyTop>=%.0f", enteredTour ? "yes" : "no", tc, ideal, vc, rotAtTouch, minCY - 40))
    let gl = topBot(); let wl = Surface(id: "wl", y: G - 500, originX: 300, segs: [(300, 900)])
    gl.surfaces = base + [wl]; gl.surfaceId = "wl"; gl.x = 800; gl.feetY = wl.y; gl.mode = .idle(until: 1e12)
    gl.leapDown(to: CGPoint(x: 1100, y: G))
    let (tl, vl) = runUntilSettled(gl, 300)
    tres("hop down from a window", tl > 0.4 && tl < 0.9 && abs(gl.x - 1100) < 12 && gl.surfaceId == "ground" && vl > 1200,
         String(format: "touchdown %.2fs x=%.0f (target 1100) maxSpeed %.0f", tl, gl.x, vl))
    let gp = topBot(); gp.x = SI.w + 80; gp.feetY = SI.menuH + 300; gp.mode = .peekOut(t: 0.99, side: 1)
    let (tp, vp) = runUntilSettled(gp, 600)
    tres("back from a peek: drives in, falls", tp > 0 && gp.surfaceId == "ground" && vp > 1000, String(format: "touchdown %.2fs maxSpeed %.0f", tp, vp))
    print("top selftest:", tOK2 ? "OK" : "FAIL")
    exit(f1 && f2 && f3 && f4 && f5 && f6 && f7 && tOK && tOK2 ? 0 : 1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
