import AppKit
import Metal
import QuartzCore

enum Power: String, Codable, CaseIterable, Identifiable {
    case none, lightning, fire, ice, quake, shadow, stars, flashbolt, veil, sigil
    var clickOnly: Bool { self == .flashbolt || self == .veil || self == .sigil }
    var id: String { rawValue }
    var label: String { L("power.\(rawValue)") }
}

/// One glowing or solid thing: a line between two points with a radius at each end.
struct Spark {
    var ab: SIMD4<Float>          // x, y, x, y
    var color: SIMD4<Float>
    var shape: SIMD4<Float>       // radius a, radius b, kind, turn
}
enum Glow: Float { case bolt = 0, flame, flake, star, ring, smoke, rock, core, field, ripple, sigil, ribbon }

/// What a hero leaves behind: lightning, flames, snow, stones, smoke or stars. Works in points, y up.
final class Powers {
    private struct Bit { var p: CGPoint, v: CGVector, age = 0.0, life: Double, r: CGFloat, grow: CGFloat, turn: CGFloat, spin: CGFloat, kind: Glow, color: SIMD4<Float>, fall: CGFloat = 0, floor: CGFloat = -.infinity }
    private struct Arc { var pts: [CGPoint], age = 0.0, life: Double, w: CGFloat, color: SIMD4<Float> }
    private var bits: [Bit] = [], arcs: [Arc] = [], trail: [(p: CGPoint, t: Double, on: Bool)] = [], clock = 0.0, owed: CGFloat = 0, nextIdle = 1.5, strands: [[CGFloat]] = [], strandAt = 0.0
    private var kind = Power.none
    var empty: Bool { bits.isEmpty && arcs.isEmpty && !trail.contains { $0.on } }
    func clear() { bits = []; arcs = []; trail = [] }

    private static func c(_ h: String, _ a: Float = 1) -> SIMD4<Float> { var x = NSColorCache.rgba(h); x.w = a; return x }
    private func r(_ a: CGFloat, _ b: CGFloat) -> CGFloat { .random(in: a...b) }

    /// `feet` is where the hero stands, `k` points per rig unit, `drift` moves everything (the preview runs on the spot).
    func step(_ dt: Double, _ power: Power, style s: Style, feet: CGPoint, k: CGFloat, act: Act, cue: Act?, paw: CGPoint, drift: CGVector = .zero, quiet: Bool = false) {
        if power != kind { clear(); kind = power }
        clock += dt
        let d = CGFloat(dt), main = Self.c(s.accent), second = Self.c(s.accessoryColor)
        for i in bits.indices {
            bits[i].age += dt; bits[i].v.dy -= bits[i].fall * k * d
            bits[i].p.x += (bits[i].v.dx + drift.dx) * d; bits[i].p.y += (bits[i].v.dy + drift.dy) * d
            if bits[i].fall > 0, bits[i].p.y < bits[i].floor { bits[i].p.y = bits[i].floor; bits[i].v.dy *= -0.35; bits[i].v.dx *= 0.6 }
            let f = CGFloat(exp(-2.2 * dt)); bits[i].v.dx *= f; if bits[i].fall == 0 { bits[i].v.dy *= f }
            bits[i].r += bits[i].grow * k * d; bits[i].turn += bits[i].spin * d
        }
        bits.removeAll { $0.age >= $0.life || $0.r <= 0 }
        for i in arcs.indices { arcs[i].age += dt; for j in arcs[i].pts.indices { arcs[i].pts[j].x += drift.dx * d; arcs[i].pts[j].y += drift.dy * d } }
        arcs.removeAll { $0.age >= $0.life }
        for i in trail.indices { trail[i].p.x += drift.dx * d; trail[i].p.y += drift.dy * d }
        trail.removeAll { clock - $0.t > 0.34 }
        guard power != .none, !quiet else { return }
        if power.clickOnly {
            if let cue, [.leftPaw, .rightPaw, .bothPaws].contains(cue) {
                // A press fires once. A held mouse, non-click cues and fast motion
                // never start a second burst. Keep repeated clicks bounded.
                let amount: CGFloat = cue == .bothPaws ? 1.12 : 1
                if power == .flashbolt { discharge(paw, k * amount, main) }
                else if power == .sigil { cast(at: paw, scale: k * amount, tint: main) }
                else { shield(feet, paw, k, main) }
                if arcs.count > 60 { arcs.removeFirst(arcs.count - 60) }
                if bits.count > 70 { bits.removeFirst(bits.count - 70) }
            }
            return
        }

        let last = trail.last?.p ?? feet, dx = feet.x - last.x, dy = feet.y - last.y, dist = hypot(dx, dy), speed = dist / max(d, 0.001) / k
        let fast = act == .run || (act == .drag || act == .walk) && speed > 170
        trail.append((feet, clock, fast))
        let body = CGPoint(x: feet.x, y: feet.y + 30 * k)

        if fast, power != .lightning, dist < 600 {
            owed += min(16, dist / k / (power == .fire ? 3.2 : power == .shadow ? 4.5 : 6) + 0.25)
            while owed >= 1 {
                owed -= 1; let u = r(0, 1), at = CGPoint(x: last.x + dx * u + r(-9, 9) * k, y: last.y + dy * u + r(8, 48) * k)
                switch power {
                case .fire: flame(at, k, main, second)
                case .ice:
                    if r(0, 1) < 0.55 { bits.append(Bit(p: at, v: CGVector(dx: r(-20, 20) * k, dy: r(-25, 15) * k), life: Double(r(0.6, 1.1)), r: r(3, 6.5) * k, grow: -1, turn: r(0, 3), spin: r(-2, 2), kind: .flake, color: main)) }
                    else { bits.append(Bit(p: CGPoint(x: at.x, y: feet.y + r(-2, 5) * k), v: .zero, life: 0.9, r: r(4, 8) * k, grow: -4, turn: 0, spin: 0, kind: .smoke, color: Self.c("EAF8FF", 0.55))) }
                case .quake:
                    if r(0, 1) < 0.35 { rock(CGPoint(x: at.x, y: feet.y + 3 * k), k, CGVector(dx: r(-60, 60) * k, dy: r(60, 150) * k), feet.y + r(-6, 4) * k, second) }
                    else { bits.append(Bit(p: CGPoint(x: at.x, y: feet.y + r(0, 6) * k), v: CGVector(dx: r(-14, 14) * k, dy: r(5, 24) * k), life: 0.55, r: r(4, 8) * k, grow: 12, turn: 0, spin: 0, kind: .smoke, color: Self.c("CBB79C", 0.5))) }
                case .shadow: smoke(at, k, main, second)
                case .stars: bits.append(Bit(p: at, v: CGVector(dx: r(-18, 18) * k, dy: r(-18, 18) * k), life: Double(r(0.5, 1)), r: r(6, 13) * k, grow: -7, turn: r(-0.4, 0.4), spin: r(-1, 1), kind: .star, color: r(0, 1) < 0.65 ? main : second))
                default: break
                }
            }
        }
        // Lightning: the path just run, redrawn with new kinks many times a second.
        if clock - strandAt > 0.045 { strandAt = clock; strands = (0..<4).map { _ in (0..<64).map { _ in r(-1, 1) } } }

        // Tapping lets the power out.
        if let cue, [.leftPaw, .rightPaw, .bothPaws].contains(cue) { burst(paw, k, main, second, big: cue == .bothPaws ? 1.5 : 1, floor: feet.y) }
        if cue == .meow || cue == .fall { burst(body, k, main, second, big: 1.3, floor: feet.y) }

        // Standing still, a little of it leaks out now and then.
        if act == .idle || act == .sit, clock > nextIdle {
            nextIdle = clock + Double(r(0.35, 1.1)); let side: CGFloat = Bool.random() ? 1 : -1, at = CGPoint(x: body.x + side * r(16, 34) * k, y: body.y + r(-18, 26) * k)
            switch power {
            case .lightning: arc(at, CGPoint(x: at.x + side * r(8, 20) * k, y: at.y + r(-20, 20) * k), 1 * k, 0.16, Bool.random() ? main : second, k)
            case .fire: flame(at, k * 0.7, main, second)
            case .ice: bits.append(Bit(p: CGPoint(x: at.x, y: at.y + 26 * k), v: CGVector(dx: r(-6, 6) * k, dy: -22 * k), life: 1.6, r: 4 * k, grow: -1.5, turn: 0, spin: 1, kind: .flake, color: main))
            case .shadow: smoke(CGPoint(x: at.x, y: feet.y + 6 * k), k * 0.8, main, second)
            case .stars: bits.append(Bit(p: at, v: CGVector(dx: 0, dy: 9 * k), life: 0.9, r: 9 * k, grow: -5, turn: 0, spin: 0.8, kind: .star, color: main))
            default: break
            }
        }
    }

    private func discharge(_ p: CGPoint, _ k: CGFloat, _ dye: SIMD4<Float>) {
        let seed = r(0, 2 * .pi)
        // Start a few points from the target to leave the click marker clear.
        for ray in 0..<7 {
            let angle = seed + CGFloat(ray) * 2 * .pi / 7 + r(-0.17, 0.17)
            let reach = k * (ray % 2 == 0 ? r(59, 78) : r(37, 58))
            let dx = cos(angle), dy = sin(angle)
            let lifetime = Double(r(0.235,0.36))
            let hue = ray % 2 == 0 ? dye : SIMD4(dye.x * 0.46, dye.y * 0.76, dye.z * 0.68, 1)
            func loc(_ d: CGFloat, _ h: CGFloat) -> CGPoint {
                CGPoint(x: p.x + d * dx - h * dy, y: p.y + (d * dy + h * dx) * 0.89)
            }
            let sign: CGFloat = Bool.random() ? 1 : -1
            var nodes = [loc(5 * k,0)]
            for (i, v) in [CGFloat(0.27),0.43,0.57,0.71,1].enumerated() {
                let d = (v + r(-0.047,0.047)) * reach
                let zig = (i % 2 == 0 ? sign : -sign) * r(0.041,0.135) * reach
                nodes.append(loc(d, zig))
            }
            arcs.append(Arc(pts:nodes,life:lifetime,w:2.15*k,color:hue))
            if ray % 2 == 0 {
                let arm = loc(reach * 0.72, -sign * reach * r(0.28,0.51))
                arcs.append(Arc(pts:[nodes[2],loc(reach * 0.48, -sign * reach * 0.23),
                                     loc(reach * 0.59,-sign * reach * 0.20),arm], life:lifetime*0.86,w:1.15*k,color:dye))
                bits.append(Bit(p:nodes.last!,v:CGVector(dx:dx*25*k,dy:dy*25*k),life:lifetime,r:5.6*k,grow:-9,turn:angle,spin:3,kind:.star,color:dye))
            }
        }
        bits.append(Bit(p:p,v:.zero,life:0.29,r:6*k,grow:115,turn:0,spin:0,kind:.ripple,color:dye))
    }

    private func cast(at p: CGPoint, scale k: CGFloat, tint: SIMD4<Float>) {
        // One rotating seal, two rising arcs, and isolated sparks. Keep the
        // center transparent so the actual click point is always identifiable.
        bits.removeAll { $0.kind == .sigil || $0.kind == .ribbon }
        let outset = r(-0.28,0.28)
        bits.append(Bit(p:p,v:.zero,life:0.68,r:37*k,grow:52,turn:outset,spin:1.46,kind:.sigil,color:tint))
        let high = CGPoint(x:p.x, y:p.y+20*k)
        bits.append(Bit(p:high,v:CGVector(dx:0,dy:20*k),life:0.55,r:53*k,grow:46,turn:outset,spin:3.55,kind:.ribbon,color:tint))
        for i in 0..<12 {
            let angle = CGFloat(i) * .pi / 6 + outset
            let a = cos(angle), b = sin(angle)
            let d = r(26,45)*k
            let q = CGPoint(x:p.x+a*d, y:p.y+0.51*b*d)
            let v = CGVector(dx:a*r(28,93)*k,dy:(b*48+r(28,100))*k)
            let c = i % 4 == 0 ? Self.c("FFB17F") : tint
            bits.append(Bit(p:q,v:v,life:Double(r(0.34,0.71)),r:r(4.8,10)*k,grow:-8,turn:angle,spin:2.1,kind:.star,color:c))
        }
    }

    private func shield(_ feet: CGPoint, _ p: CGPoint, _ k: CGFloat, _ dye: SIMD4<Float>) {
        let center = CGPoint(x:feet.x + max(-10*k,min(10*k,(p.x-feet.x)*0.35)),y:feet.y + 37*k)
        // One rising bubble and a short ripple at the contact point.
        bits.removeAll { $0.kind == .field }
        bits.append(Bit(p:center,v:.zero,life:0.68,r:48*k,grow:39,turn:0,spin:0.84,kind:.field,color:dye))
        bits.append(Bit(p:p,v:.zero,life:0.41,r:5*k,grow:84,turn:0,spin:0,kind:.ripple,color:dye))
        for i in 0..<9 {
            let g = CGFloat(i) * .pi * 2 / 9 + r(-0.13,0.13)
            let dx = cos(g), dy = sin(g)
            let a = CGPoint(x:center.x+dx*50*k, y:center.y+dy*50*k)
            let c = i % 2 == 0 ? dye : Self.c("6989FF")
            bits.append(Bit(p:a,v:CGVector(dx:dx*74*k,dy:dy*74*k),life:Double(r(0.36,0.73)),r:r(4,9)*k,grow:-7,turn:r(-0.31,0.31),spin:1.3,kind:.star,color:c))
        }
    }

    private func flame(_ p: CGPoint, _ k: CGFloat, _ a: SIMD4<Float>, _ b: SIMD4<Float>) { bits.append(Bit(p: p, v: CGVector(dx: r(-14, 14) * k, dy: r(28, 85) * k), life: Double(r(0.3, 0.62)), r: r(9, 17) * k, grow: -20, turn: 0, spin: 0, kind: .flame, color: r(0, 1) < 0.6 ? a : b)) }
    private func smoke(_ p: CGPoint, _ k: CGFloat, _ a: SIMD4<Float>, _ b: SIMD4<Float>) { var c = r(0, 1) < 0.7 ? b : a; c.w = 0.55; bits.append(Bit(p: p, v: CGVector(dx: r(-16, 16) * k, dy: r(2, 26) * k), life: Double(r(0.5, 0.95)), r: r(9, 16) * k, grow: 12, turn: r(0, 6), spin: r(-2, 2), kind: .smoke, color: c)) }
    private func rock(_ p: CGPoint, _ k: CGFloat, _ v: CGVector, _ floor: CGFloat, _ c: SIMD4<Float>) { bits.append(Bit(p: p, v: v, life: Double(r(0.55, 0.9)), r: r(4, 8) * k, grow: -1, turn: r(0, 6), spin: r(-9, 9), kind: .rock, color: Self.c("8B7B6B"), fall: 620, floor: floor)) }
    private func arc(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat, _ life: Double, _ c: SIMD4<Float>, _ k: CGFloat) {
        let n = 7, dx = b.x - a.x, dy = b.y - a.y, l = max(hypot(dx, dy), 1)
        arcs.append(Arc(pts: (0...n).map { i in let u = CGFloat(i) / CGFloat(n), j = i == 0 || i == n ? 0 : r(-1, 1) * min(9 * k, l * 0.2); return CGPoint(x: a.x + dx * u - dy / l * j, y: a.y + dy * u + dx / l * j) }, life: life, w: w, color: c))
    }
    private func burst(_ p: CGPoint, _ k: CGFloat, _ a: SIMD4<Float>, _ b: SIMD4<Float>, big: CGFloat, floor: CGFloat) {
        func around(_ n: Int, _ f: (CGFloat, Int) -> Void) { let off = r(0, 6); for i in 0..<n { f(off + CGFloat(i) / CGFloat(n) * 2 * .pi + r(-0.2, 0.2), i) } }
        switch kind {
        case .lightning:
            around(Int(7 * big)) { g, i in let l = r(26, 52) * k * big; arc(p, CGPoint(x: p.x + cos(g) * l, y: p.y + sin(g) * l * 0.75), 1.5 * k, Double(r(0.14, 0.3)), i % 2 == 0 ? a : b, k) }
            bits.append(Bit(p: p, v: .zero, life: 0.22, r: 6 * k, grow: 130 * big, turn: 0, spin: 0, kind: .ring, color: a))
        case .fire: around(Int(16 * big)) { g, _ in flame(p, k, a, b); bits[bits.count - 1].v = CGVector(dx: cos(g) * r(50, 130) * k * big, dy: sin(g) * r(30, 80) * k * big + 35 * k) }
        case .ice:
            around(Int(8 * big)) { g, _ in let l = r(16, 30) * k * big; arcs.append(Arc(pts: [p, CGPoint(x: p.x + cos(g) * l, y: p.y + sin(g) * l * 0.7)], life: 0.4, w: 2.6 * k, color: a)) }
            around(Int(8 * big)) { g, _ in bits.append(Bit(p: p, v: CGVector(dx: cos(g) * r(40, 110) * k, dy: sin(g) * r(30, 80) * k + 20 * k), life: 0.75, r: r(4, 7) * k, grow: -3, turn: 0, spin: r(-4, 4), kind: .flake, color: a)) }
        case .quake:
            for i in 0..<2 { bits.append(Bit(p: p, v: .zero, age: 0, life: 0.42 + Double(i) * 0.14, r: (4 + CGFloat(i) * -2) * k + 1, grow: (120 - CGFloat(i) * 35) * big, turn: 0, spin: 0, kind: .ring, color: i == 0 ? a : b)) }
            around(Int(9 * big)) { g, _ in rock(p, k, CGVector(dx: cos(g) * r(50, 130) * k, dy: r(110, 230) * k * big), floor + r(-10, 4) * k, b) }
        case .shadow: around(Int(12 * big)) { g, _ in smoke(p, k, a, b); bits[bits.count - 1].v = CGVector(dx: cos(g) * r(40, 100) * k * big, dy: sin(g) * r(25, 60) * k * big) }
        case .stars: around(Int(12 * big)) { g, i in bits.append(Bit(p: p, v: CGVector(dx: cos(g) * r(60, 150) * k * big, dy: sin(g) * r(50, 110) * k * big), life: Double(r(0.45, 0.8)), r: r(8, 15) * k, grow: -9, turn: r(-0.5, 0.5), spin: r(-2, 2), kind: .star, color: i % 3 == 0 ? b : a)) }
        case .none, .flashbolt, .veil, .sigil: break
        }
    }

    /// Everything to draw, furthest back first.
    func sparks(_ s: Style, k: CGFloat) -> [Spark] {
        var out: [Spark] = [], cores: [Spark] = []; let main = Self.c(s.accent), second = Self.c(s.accessoryColor)
        func seg(_ a: CGPoint, _ b: CGPoint, _ ra: CGFloat, _ rb: CGFloat, _ c: SIMD4<Float>, _ kind: Glow, _ turn: CGFloat = 0) { out.append(Spark(ab: SIMD4(Float(a.x), Float(a.y), Float(b.x), Float(b.y)), color: c, shape: SIMD4(Float(ra), Float(rb), kind.rawValue, Float(turn))))
            if kind == .bolt { var q = out[out.count - 1]; q.shape.z = Glow.core.rawValue; cores.append(q) } }      // white middles go on last, so they never break at a kink
        if kind == .lightning, trail.count > 2, strands.count == 4 {
            // Points along the path at even distances, so the kinks are the same size at every speed.
            var path: [(CGPoint, Double)] = [], carry: CGFloat = 0; let gap = 13 * k
            for i in stride(from: trail.count - 1, to: 0, by: -1) where trail[i].on {
                let a = trail[i].p, b = trail[i - 1].p, l = hypot(b.x - a.x, b.y - a.y); guard l > 0.01, l < 900 else { continue }
                while carry <= l, path.count < 62 { let u = carry / l; path.append((CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u), clock - trail[i].t)); carry += gap }
                carry -= l
            }
            if path.count > 1 {
                for (n, high) in [CGFloat(50), 34, 20, 8].enumerated() {
                    func at(_ i: Int) -> CGPoint { let j = strands[n][i], out = min(1, CGFloat(i) / 3); return CGPoint(x: path[i].0.x + strands[(n + 1) % 4][i] * 6 * k * out, y: path[i].0.y + (high + j * 11 * out) * k) }
                    for i in 0..<(path.count - 1) {
                        let f = CGFloat(max(0, 1 - path[i].1 / 0.34)), g = CGFloat(max(0, 1 - path[i + 1].1 / 0.34)); guard f > 0.02 else { break }
                        var c = n % 2 == 0 ? main : second; c.w = Float(min(1, f * 1.6))
                        let w: CGFloat = n == 1 ? 3 : 2; seg(at(i), at(i + 1), w * k * f, w * k * g, c, .bolt)
                        if i > 1, abs(strands[(n + 2) % 4][i]) > 0.86 { let q = at(i); seg(q, CGPoint(x: q.x + strands[n][i + 1] * 18 * k, y: q.y + strands[(n + 3) % 4][i] * 20 * k), 1.1 * k * f, 0.3 * k, c, .bolt) }
                    }
                }
            }
        }
        for b in bits {
            let u = CGFloat(b.age / b.life); var c = b.color; c.w *= Float(min(1, (1 - u) * (b.kind == .smoke ? 1.2 : 2.2)))
            seg(b.p, b.p, b.r, b.r, c, b.kind, b.turn)
        }
        for a in arcs { let f = CGFloat(1 - a.age / a.life); var c = a.color; c.w = Float(min(1, f * 1.8)); for i in 0..<(a.pts.count - 1) { let n = CGFloat(a.pts.count - 1); seg(a.pts[i], a.pts[i + 1], a.w * (1 - CGFloat(i) / n * 0.8), a.w * (1 - CGFloat(i + 1) / n * 0.8), c, .bolt) } }
        return out + cores
    }
}

private let sparkShader = """
#include <metal_stdlib>
using namespace metal;
struct S { float4 ab, color, shape; };
struct V { float4 pos [[position]]; float2 p; float4 color [[flat]]; float4 ab [[flat]]; float4 shape [[flat]]; };
vertex V vs(uint v [[vertex_id]], uint i [[instance_id]], constant S *s [[buffer(0)]], constant float4 &view [[buffer(1)]]) {
    S q = s[i]; float2 a = q.ab.xy, b = q.ab.zw, d = b - a; float l = length(d); d = l > .001 ? d / l : float2(1, 0);
    float r = max(q.shape.x, q.shape.y), pad = q.shape.z == 0 ? r * 4 + 3 : r * 1.5 + 2;
    float2 c = float2(v & 1 ? 1 : -1, v & 2 ? 1 : -1), p = (c.x > 0 ? b : a) + d * c.x * pad + float2(-d.y, d.x) * c.y * pad;
    V o; o.pos = float4((p - view.xy) / view.zw * 2 - 1, 0, 1); o.p = p; o.color = q.color; o.ab = q.ab; o.shape = q.shape; return o;
}
fragment float4 fs(V in [[stage_in]]) {
    float2 a = in.ab.xy, b = in.ab.zw, p = in.p; float aa = length(fwidth(p)) * .7, r = in.shape.x, A = in.color.a; float3 col = in.color.rgb; int kind = int(in.shape.z);
    if (kind == 0) {                                            // lightning: white core, coloured edge, soft glow
        float2 ba = b - a; float t = clamp(dot(p - a, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0), w = mix(in.shape.x, in.shape.y, t), d = length(p - a - ba * t);
        float edge = clamp(.5 - (d - w * 1.25 - .5) / aa, 0.0, 1.0), glow = .34 * exp(-d * d / (w * w * 5 + 2)) * step(.05, w);
        float al = max(edge, glow) * A; return float4(col * al, al);
    }
    if (kind == 7) { float2 ba = b - a; float t = clamp(dot(p - a, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0), al = clamp(.5 - (length(p - a - ba * t) - mix(in.shape.x, in.shape.y, t) * .55) / aa, 0.0, 1.0) * A; return float4(al); }
    float2 q = (p - a) / max(r, .01); float e = aa / max(r, .01), cs = cos(in.shape.w), sn = sin(in.shape.w); float2 g = float2(q.x * cs + q.y * sn, -q.x * sn + q.y * cs);
    if (kind == 10) {
        // A foreshortened rotating seal with a second, counter-rotating ring.
        float2 z = float2(q.x,q.y*1.94);
        float R=length(z), angle=atan2(z.y,z.x);
        float a0=angle-in.shape.w;
        float phase=angle+in.shape.w*.64;
        float2 k=float2(cos(a0),sin(a0))*R;
        float outer=abs(R-.94);
        float inner=abs(R-.68);
        float band=min(outer,inner);
        float dashes=max(abs(R-.816)-.035,(abs(fract(phase*4.4563384)-.5)-.124)*.16);
        float2 diag=abs(k);
        float square=abs(max(diag.x,diag.y)-.481);
        float cross=abs((diag.x+diag.y)*.707107-.481);
        float lines=min(min(square,cross),band);
        float sector = fract(a0*1.27323954+.5)-.5;
        float2 rhomb = float2(sector * .60, R-.809);
        float glyph=abs(abs(rhomb.x)+.675*abs(rhomb.y)-.082);
        lines=min(lines,min(glyph,dashes+.014));
        float mask = smoothstep(.16,.33,R);
        float source = saturate(.5 - (lines-.013)/max(e,.0001));
        float bloom = .46*exp(-lines*lines*395) + .16*exp(-powr(abs(R-.75)*3.0,2.0));
        float3 ruby = mix(col*.78,float3(1,.35,.23),.5+.5*cos(4.0*angle));
        float3 hue=mix(col,ruby,.77*source);
        float3 full = mix(hue,float3(1,.91,.79),source*.83);
        float a1 = saturate(.99*source+bloom) * A * mask;
        return float4(full*a1,a1);
    }
    if (kind == 11) {
        // Two tapering wisps that curl upward outside the seal.
        float2 k = float2(abs(q.x),q.y+.05);
        float a0=atan2(k.y,k.x), R=length(k), t=in.shape.w;
        float u = saturate((a0+.52)*.63);
        float d=abs(R - (.84 + .1*sin(4*a0-t*2.7) - .26*u));
        float r1=abs(R-(.78 + .13*sin(4*a0-t*2.7+.57)-.20*u));
        float thin=min(d,r1+.011);
        float gate=smoothstep(-.62,-.36,a0)*(1-smoothstep(.49,.97,a0));
        float weight=saturate(.5-(thin-.024*(1-u))/e);
        float cloud=.50*exp(-thin*thin*173)+.20*exp(-thin*thin*27);
        float intensity=saturate(weight+cloud)*A*gate;
        return float4(mix(col,float3(1,.71,.63),weight*.71)*intensity,intensity);
    }
    if (kind == 8) {
        // A translucent dome with a double rim, grazing reflections and a sweep.
        float R = length(q);
        float light = saturate(.48 + dot(q, float2(-.46,.53)));
        float3 glass = mix(float3(.085,.27,.92),col,.17 + .81*light);
        float edge = 1 - smoothstep(1.0 - e, 1.0 + e, R);
        float shell = smoothstep(.48,.99,R);
        float ring = saturate(.5 - (abs(R-.974)-.020)/e);
        float inner = saturate(.5 - (abs(R-.903)-.009)/e);
        float flash = smoothstep(.35,.96,dot(g, float2(-.77,.638)));
        float sweep = smoothstep(.84,.99,dot(g,float2(.94,-.34)));
        float glare = saturate(.5-(abs(R-.855)-.033)/e) * flash;
        float halo = .29 * exp(-powr(abs(R-1.0)*12.0,2.0));
        float a0 = (.064 + .19*shell + .28*shell*shell*shell) * edge;
        float al = max(max(a0,halo), max(.92 * ring,max(.52*inner,glare))) * A;
        float3 lit = mix(glass,float3(.88,1,1),saturate(.40*ring+.5*sweep+glare+.4*flash*shell));
        return float4(lit*al,al);
    }
    if (kind == 9) {
        float d = abs(length(q)-.88);
        float al = A * (.66*saturate(.5-(d-.033)/e) + .24*exp(-d*d*135));
        return float4(col*al,al);
    }
    if (kind == 1) {                                            // flame: a drop with a hot middle
        float d = length(float2(q.x * (1 + max(0.0, q.y) * .55), q.y * (q.y > 0 ? .78 : 1.0)));
        float al = smoothstep(1.0, .72, d) * A; return float4(mix(col, float3(1, .96, .72), smoothstep(.62, .1, length(q + float2(0, .22)))) * al, al);
    }
    if (kind == 2) {                                            // snowflake: six arms with a dark enough edge for white pages
        float an = atan2(g.y, g.x), s6 = 3.14159 / 3; an = abs(fract(an / s6 + .5) - .5) * s6; float2 h = length(g) * float2(cos(an), sin(an));
        float d = max(h.y - .09, h.x - 1); float2 n = h - float2(.52, 0); d = min(d, max(abs(n.y - n.x * 1.0) - .09, max(n.x - .26, -n.x))); 
        float in1 = clamp(.5 - d / e, 0.0, 1.0), rim = clamp(.5 - (d - .13) / e, 0.0, 1.0) * .85; float al = max(in1, rim) * A; return float4(mix(col, float3(1), in1) * al, al);
    }
    if (kind == 3) {                                            // four-pointed star
        float2 h = abs(g); float d = (sqrt(h.x) + sqrt(h.y)) - 1; float al = clamp(.5 - d / (e * 1.5 + .02), 0.0, 1.0), glow = .25 * exp(-dot(g, g) * 5); 
        float k = max(al, glow) * A; return float4(mix(col, float3(1), smoothstep(-.35, -.75, d)) * k, k);
    }
    if (kind == 4) {                                            // ring on the ground
        float2 h = float2(q.x, q.y / .5); float d = abs(length(h) - .86) - .09; float al = clamp(.5 - d / (e * 1.6), 0.0, 1.0) * A * .9; return float4(col * al, al);
    }
    if (kind == 5) {                                            // smoke
        float d = min(length(g - float2(.25, .1)) / .72, min(length(g + float2(.32, -.08)) / .62, length(g + float2(0, .28)) / .66)); float al = smoothstep(1.0, .55, d) * A; return float4(col * al, al);
    }
    float d = max(max(abs(g.x), abs(g.y)), (abs(g.x) + abs(g.y)) * .72) - .8;  float inn = clamp(.5 - (d + .16) / e, 0.0, 1.0), all = clamp(.5 - d / e, 0.0, 1.0) * A;   // stone
    return float4(mix(float3(.98, .97, .95), col * (q.y > 0 ? 1.12 : .85), inn) * all, all);
}
"""

final class SparkRenderer {
    static let shared = SparkRenderer()
    private let queue: MTLCommandQueue, pipe: MTLRenderPipelineState
    private init() {
        let d = Renderer.shared.device
        do {
            let lib = try d.makeLibrary(source: sparkShader, options: nil), pd = MTLRenderPipelineDescriptor()
            pd.vertexFunction = lib.makeFunction(name: "vs"); pd.fragmentFunction = lib.makeFunction(name: "fs")
            let c = pd.colorAttachments[0]!; c.pixelFormat = .bgra8Unorm; c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            pipe = try d.makeRenderPipelineState(descriptor: pd); queue = d.makeCommandQueue()!
        } catch { fatalError("Spark shader: \(error)") }
    }
    /// `view` is the part of the world that the picture shows.
    func encode(_ s: [Spark], _ view: CGRect, to tex: MTLTexture) -> MTLCommandBuffer? {
        let rp = MTLRenderPassDescriptor(); rp.colorAttachments[0].texture = tex; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); rp.colorAttachments[0].storeAction = .store
        guard let cb = queue.makeCommandBuffer(), let e = cb.makeRenderCommandEncoder(descriptor: rp) else { return nil }
        if !s.isEmpty, let b = Renderer.shared.device.makeBuffer(bytes: s, length: MemoryLayout<Spark>.stride * s.count, options: .storageModeShared) {
            var v = SIMD4<Float>(Float(view.minX), Float(view.minY), Float(view.width), Float(view.height))
            e.setRenderPipelineState(pipe); e.setVertexBuffer(b, offset: 0, index: 0); e.setVertexBytes(&v, length: 16, index: 1)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: s.count)
        }
        e.endEncoding(); return cb
    }
    func draw(_ s: [Spark], _ view: CGRect, in layer: CAMetalLayer) { guard layer.drawableSize.width > 1, let dr = layer.nextDrawable(), let cb = encode(s, view, to: dr.texture) else { return }; cb.present(dr); cb.commit() }
    func image(_ s: [Spark], _ view: CGRect, scale: CGFloat) -> CGImage? {
        let d = Renderer.shared.device, w = Int(view.width * scale), h = Int(view.height * scale), td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]; td.storageMode = d.hasUnifiedMemory ? .shared : .managed
        guard let t = d.makeTexture(descriptor: td), let cb = encode(s, view, to: t) else { return nil }
        if td.storageMode == .managed, let b = cb.makeBlitCommandEncoder() { b.synchronize(resource: t); b.endEncoding() }
        cb.commit(); cb.waitUntilCompleted(); var data = [UInt8](repeating: 0, count: w * h * 4); t.getBytes(&data, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return CGDataProvider(data: Data(data) as CFData).flatMap { CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) }
    }
}

final class SparkView: NSView {
    let metal = CAMetalLayer()
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true
        metal.device = Renderer.shared.device; metal.pixelFormat = .bgra8Unorm; metal.isOpaque = false; metal.framebufferOnly = true; metal.allowsNextDrawableTimeout = true; metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull()]; layer!.addSublayer(metal)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    func show(_ s: [Spark], _ view: CGRect) {
        let k = window?.backingScaleFactor ?? 2, z = CGSize(width: bounds.width * k, height: bounds.height * k)
        if metal.frame != bounds || metal.drawableSize != z { CATransaction.begin(); CATransaction.setDisableActions(true); metal.frame = bounds; metal.contentsScale = k; metal.drawableSize = z; CATransaction.commit() }
        SparkRenderer.shared.draw(s, view, in: metal)
    }
}

/// The see-through window behind the hero that shows the trail. It covers one screen, and is only there while something is visible.
final class PowerLayer {
    let powers = Powers()
    private let win = overlayWindow(CGSize(width: 100, height: 100), level: 2000), view = SparkView(frame: .zero)
    private(set) var showing = false
    private var clickBounds = CGRect.null
    init() { win.contentView = view }
    var windowNumber: Int { win.windowNumber }
    func step(_ dt: Double, _ s: Style, _ f: Follower, sample: MouseSample, k: CGFloat, alpha: CGFloat) {
        let a = f.anim, h = CGFloat(a.heading), paw = CGPoint(x: f.pos.x + cos(h) * 33 * k, y: f.pos.y + sin(h) * 33 * 0.42 * k)
        let click = s.power.clickOnly
        let press = click ? sample.press : f.cue
        let at = click ? sample.p : paw
        powers.step(dt, s.animal == .picture ? .none : s.power, style: s, feet: f.pos, k: k, act: a.act,
                    cue: press, paw: at, quiet: alpha < 0.5 && !(click && press != nil))
        if powers.empty { clickBounds = .null; if showing { showing = false; win.orderOut(nil) }; return }
        let focus = click && s.power != .veil ? at : f.pos
        guard let scr = NSScreen.screens.first(where: { $0.frame.contains(focus) }) ?? (showing ? nil : NSScreen.main) else { return }
        // Keep short bursts local, even with a large Retina display.
        var viewport = scr.frame
        if click {
            if press != nil {
                let radius = max(84, 112*k)
                var box = CGRect(x: at.x-radius, y: at.y-radius, width: 2*radius, height: 2*radius)
                if s.power == .veil {
                    let target = CGRect(x: f.pos.x-radius, y: f.pos.y+37*k-radius, width: 2*radius, height: 2*radius)
                    box = box.union(target)
                }
                clickBounds = clickBounds.union(box.integral)
            }
            let area = clickBounds.intersection(scr.frame)
            if !area.isEmpty { viewport = area }
        } else { clickBounds = .null }
        if win.frame != viewport { win.setFrame(viewport, display: false) }
        win.alphaValue = alpha; view.show(powers.sparks(s, k: k), viewport)
        if !showing { showing = true; win.orderFrontRegardless() }
    }
    func hide() { powers.clear(); clickBounds = .null; showing = false; win.orderOut(nil) }
}
