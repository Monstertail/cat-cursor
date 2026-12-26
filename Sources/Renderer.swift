import AppKit
import Metal
import QuartzCore

private let shaderSource = """
#include <metal_stdlib>
using namespace metal;
struct Prim { float4 a, b, sh, up, info; };
struct U { float4 view, headC, headF, headL, headU, fur, fur2, eye, pupil, outline, line, inner, acc, p1, p2, p3; };
struct V { float4 pos [[position]]; };
vertex V vs(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); V o; o.pos = float4(p * 2 - 1, 0, 1); return o; }

static float cross2(float2 a, float2 b) { return a.x * b.y - a.y * b.x; }
// Exact distance to a capsule whose ends have different radii.
static float cone(float2 p, float2 a, float2 b, float ra, float rb) {
    float2 ba = b - a; float l2 = dot(ba, ba), dr = ra - rb;
    if (l2 <= dr * dr + 1e-4) return min(length(p - a) - ra, length(p - b) - rb);
    float l = sqrt(l2); float2 d = ba / l, q = p - a; float2 w = float2(abs(cross2(d, q)), dot(d, q));
    float s = dr / l, c = sqrt(1 - s * s), k = dot(w, float2(-s, c));
    if (k < 0) return length(w) - ra;
    if (k > c * l) return length(w - float2(0, l)) - rb;
    return dot(w, float2(c, s)) - ra;
}
static float smin(float a, float b, float k) { if (k < .01) return min(a, b); float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * .25; }
static float cover(float d, float aa) { return clamp(.5 - d / aa, 0.0, 1.0); }
static float hash(float2 p) { return fract(sin(dot(p, float2(41.3, 289.1))) * 43758.5); }

// The eye apertures, metal plates and retaining strap share the head's coordinates.
static float maskEye(float2 q) {
    float x = q.x, y = q.y;
    float top = y - .207 - .32 * (x - .43);
    float bottom = -.157 + .09 * (x - .43) - y;
    return max(max(top, bottom), max(max(.133 - x - .11 * y, x + .16 * y - .744),
                                      max(.079 - x - y, x - y - .754) * .71));
}
static float3 faceplate(float3 fur, float3 localPos, float3 normal, float aa, float mouth, bool underHood) {
    float x = abs(localPos.x), y = localPos.y, z = localPos.z;
    float side = localPos.x, light = saturate(.50 - .58 * normal.x + .21 * normal.y);
    float3 ink = float3(.034, .051, .077), rim = float3(.24,.30,.34);
    float3 pearl = float3(.94,.99,1), sheen = float3(.62,.71,.76);
    float3 dark = float3(.12,.16,.205);
    float3 strap = mix(float3(.018,.18,.124),float3(.035,.42,.245), saturate(.5 + y * 3.0));
    float band = abs(y - .036) - .114;
    if (!underHood) {
        fur = mix(fur, ink, cover(band - .035, aa));
        fur = mix(fur, strap, cover(band, aa));
    }
    if (z <= .12) return fur;

    // Clipped temples and a tapered, articulated jaw.
    float jaw = .070 * saturate(mouth), j = y + jaw;
    float edge = max(max(x - .845, y - .776 + .042 * x), max(-j - .752, .36 - z));
    edge = max(edge, max((x + y - 1.15) * .707, (x - j - 1.108) * .707));
    edge = max(edge, max((x - .26 * j - .852) * .968, (x + .34 * y - .93) * .95));
    float3 result = mix(fur, ink, cover(edge - .069, aa));
    result = mix(result, mix(float3(.01,.30,.176),float3(.067,.61,.345),light), cover(edge - .050,aa*.73));
    result = mix(result, ink, cover(edge - .004, aa*.73));
    if (edge > .01) return result;

    float se = max(.004, aa * .76);
    float3 steel = mix(float3(.34,.418,.484),float3(.77,.841,.87),light);
    float ref = normal.x + normal.y * .33;
    steel += (.17 * cover(abs(ref + .25) - .125, .07) - .113 * cover(abs(ref - .32) - .16, .16));
    float3 face = steel;
    float brow = y - (.21 + .32 * (x - .43));
    float topFold = y - (.467 + x * .24);
    face *= 1.0 - .15 * cover(-topFold,se);
    face = mix(face, pearl, .6 * cover(abs(topFold) - .012, se));
    // Stepped cheek plates.
    float cheek = y + .24 - .22 * (x - .4);
    face = mix(face, steel * .71, cover(cheek, se));
    face = mix(face, pearl, .84 * cover(abs(cheek - .005) - .027, se));
    float fold = x - .278 + .52 * (y + .19);
    float panel = max(fold, y + .180);
    face = mix(face, ink, cover(panel - .035, se));
    face = mix(face, steel * 1.06, cover(panel, se));
    // Raised, angular brow and deep sockets.
    float socket = maskEye(float2(x,y));
    face = mix(face, mix(dark,pearl,saturate(.48 - brow * 5)),cover(socket - .079, se));
    face = mix(face, ink, cover(socket - .028, se));
    face = mix(face, float3(.008,.010,.014), cover(socket, se));
    float peak = max(abs(brow - .078) - .043, x - .742);
    face = mix(face, pearl, .91 * cover(peak, se));
    // Angular bridge terminating at the grille.
    float bridge = max(max(x - .115 + .19 * y, y - .356 + x * .62), -.325 + .35 * x - y);
    float3 ridge = mix(pearl, mix(rim,sheen,light*.42),smoothstep(-se,se,side));
    face = mix(face, dark, cover(bridge - .023,se));
    face = mix(face, ridge, cover(bridge,se));
    face = mix(face, pearl, .9 * cover(max(abs(side) - .018,bridge),se));
    // A recessed trapezoidal vent with five slots and a bevel.
    float gy = (y + .492 + .43 * jaw) / (1.0 + jaw * 3.1);
    float grille = max(abs(gy) - .124, x + gy * .21 - .366);
    face = mix(face, pearl, cover(grille - .058,se));
    face = mix(face, dark, cover(grille - .029,se));
    face = mix(face, float3(.035,.046,.056),cover(grille,se));
    float slot = abs(x - .147 * floor(x/.147 + .5)) - .042;
    face = mix(face, mix(sheen,pearl,light),cover(max(grille + .003,-slot),se*.84));
    // Domed temple and forehead rivets.
    float2 rivet = float2(x - .487, y - .445);
    float2 pin = float2(x - .574, y + .314);
    if (dot(pin,pin) < dot(rivet,rivet)) rivet = pin;
    float stud = length(rivet);
    face = mix(face, ink,cover(stud - .067,se));
    face = mix(face, mix(rim,pearl,saturate(.5 + 11*(rivet.y-rivet.x))),cover(stud - .042,se));
    // Narrow machined edge, lit from above left.
    float3 bevel = mix(dark,pearl,saturate(.4 + normal.y * .67 - normal.x * .65));
    result = mix(result, bevel,cover(edge + .028,se));
    return mix(result,face,cover(edge + .066,se));
}

// Signed distance to the rolled edge of the hood in head space.
static float hoodOpening(float3 q) {
    float x = abs(q.x), y = q.y;
    float temple = x - .782 + .30 * max(y, 0.0);
    float arch = y + .36 * x - .794;
    float jaw = -y + .41 * x - .792;
    float side = -smin(-temple, -arch, .16);
    return max(-smin(-side, -jaw, .20), .426 - q.z);
}
static float3 hoodFabric(float3 dye, float3 q, float3 N, float d, float aa, bool loose, float t) {
    float key = saturate(.52 + dot(N,float3(-.45,.63,.18)));
    float3 dark = dye * float3(.18,.285,.335);
    float3 light = min(dye * 1.28 + float3(.056,.057,.021),float3(1));
    float3 fabric = mix(dark, dye, .16 + .84 * key);
    if (loose) {
        float pleat = smoothstep(-.65,.9,N.y - .42*N.x);
        return mix(dark, dye, .19 + .54 * pleat + .14 * (1.0-t));
    }
    float dart = abs(q.x) + .35 * q.y;
    float rear = smoothstep(.0,.76,-q.z);
    fabric *= 1.0 - rear * .27 * cover(abs(dart - .54) - .062,.13);
    fabric = mix(fabric,dark,.28 * cover(abs(q.x)-.017,aa) * rear);
    float flap = abs(q.x) - .840 - .22 * q.y;
    fabric *= 1.0 - .45 * cover(abs(flap) - .043,.065) * smoothstep(.14,.65,-q.y);
    // Deep lining, rolled hem and narrow highlights on the arch.
    fabric = mix(fabric,dark, .66 * cover(d - .164,aa));
    fabric = mix(fabric,mix(dye * .80,light,key), cover(d-.123, aa));
    fabric = mix(fabric,mix(dark, dye * .13, .52),cover(d-.048,aa));
    return fabric;
}
static float3 capeFabric(float3 dye, float3 N, float u, float t, float up) {
    float side = abs(u);
    float light = saturate(dot(N, float3(-.41,.76,.35)) * .55 + .51);
    float pleat = side == .5 ? .85 : (side >= 1.49 ? .76 : 1.0);
    float3 dark = dye * float3(.20,.30,.35);
    float3 fold = mix(dark, dye, (.39 + .75 * light) * pleat);
    fold *= .84 + .18 * smoothstep(-.3,.8,up);
    fold += float3(.043,.061,.026) * smoothstep(.6,1.0,light);
    fold *= 1.0 - .31 * smoothstep(.93,.976,t);
    return fold;
}
static float3 clasp(float3 n, float aa) {
    float r = length(n.xy);
    float key = saturate(.58 + n.y * .61 - n.x * .48);
    float3 bronze = float3(.42,.21,.025), sun = float3(1,.805,.25);
    float3 gold = mix(bronze, sun, key);
    gold = mix(gold, float3(1,.96,.68),cover(length(n.xy-float2(-.29,.33))-.23,aa));
    gold = mix(gold,bronze,cover(abs(r-.67)-.073,aa));
    return mix(gold, float3(.085,.078,.031), cover(.895-r,aa));
}

static float3 silk(float3 dye, float u, float v) {
    // Softly faceted folds gather toward the neck. The hem follows UV space so
    // the piping stays attached as the trailing corners rise and fall.
    float angle = u * 13.7 + .43 * v + .56 * sin(4.8 * v + u * 1.75);
    float wave = cos(angle);
    float3 dark = dye * float3(.16,.32,.37);
    float3 lit = dye * 1.24 + float3(.05,.056,.018);
    float k = .52 + .21 * wave + .17 * sin(angle) + .08 * cos(6.1 * u) - .14 * v;
    float3 fabric = mix(dark, lit, k);
    fabric *= 1.0 - .17 * smoothstep(.71,1.0,-wave);
    float edge = min((1.0-u)*.80,1.0-v);
    fabric = mix(fabric, dark, cover(edge - .078,.028));
    fabric = mix(fabric, mix(dye,lit,k),cover(abs(edge-.045)-.018,.017));
    return fabric;
}

static float4 shade(float2 at, constant U &u, constant Prim *pr) {
    float s = u.view.x, aa = 1.3 / s;
    float2 p = float2(at.x, u.view.y - at.y) / s;
    int n = int(u.view.z);
    float D = 1e3, best = -1e4, nearest = 1e3, S = 1e3, dh = 1e3, headZ = -1e4, dl = 1e3, legZ = -1e4;
    float dEar = 1e3, dEar2 = 1e3, contact = 1e3; int win = 0, near = 0; float wt = 0, nt = 0; float3 nrm = float3(0, 0, 1);
    float2 tailEnd = float2(-1e3);
    float fabricEdge = 1e6, fabricU = 0;
    for (int i = 0; i < n; i++) {
        constant Prim &q = pr[i];
        if (q.info.x == 16) {
            float2 a = q.a.xy, b = q.b.xy, c = q.sh.xy;
            float2 extent = max(min(a,min(b,c))-p, p-max(a,max(b,c)));
            if (max(extent.x,extent.y) > u.p1.y + 4.0) continue;
            float det = cross2(b-a,c-a);
            if (abs(det) < .0001) continue;
            float2 bc = float2(cross2(p-a,c-a),cross2(b-a,p-a)) / det;
            float3 weights = float3(1.0-bc.x-bc.y, bc);
            if (min(weights.x,min(weights.y,weights.z)) >= -.00001) {
                float depth = dot(weights, float3(q.a.z,q.b.z,q.sh.z));
                D = min(D, -aa);
                if (depth > best) {
                    best = depth; win = i;
                    wt = dot(weights,q.up.xyz);
                    fabricU = dot(weights,float3(q.a.w,q.b.w,q.sh.w));
                }
            } else {
                float2 ab=b-a, ac=c-a, cb=b-c;
                float2 d0 = p-a-ab*saturate(dot(p-a,ab)/max(.0001,dot(ab,ab)));
                float2 d1 = p-a-ac*saturate(dot(p-a,ac)/max(.0001,dot(ac,ac)));
                float2 d2 = p-c-cb*saturate(dot(p-c,cb)/max(.0001,dot(cb,cb)));
                float dd = min(dot(d0,d0),min(dot(d1,d1),dot(d2,d2)));
                fabricEdge = min(fabricEdge, dd);
            }
            continue;
        }
        float d = cone(p, q.a.xy, q.b.xy, q.a.w, q.b.w);
        D = smin(D, d, q.up.w);
        float2 ba = q.b.xy - q.a.xy; float t = clamp(dot(p - q.a.xy, ba) / max(dot(ba, ba), 1e-3), 0.0, 1.0);
        float r = mix(q.a.w, q.b.w, t), z = mix(q.a.z, q.b.z, t);
        int part = int(q.info.x);
        if (part == 9 && q.info.z >= .999) tailEnd = q.b.xy;
        if (d < nearest) { nearest = d; near = i; nt = t; }
        if (d < 0) {
            float2 off = p - mix(q.a.xy, q.b.xy, t); float h = sqrt(max(r * r - dot(off, off), 0.0));
            float zz = z + h;
            if (zz > best) { best = zz; win = i; wt = t; nrm = float3(off, h) / r; }
        }
        if (part == 2) { if (d < dh) { dh = d; headZ = z; } }
        if ((part == 4 || part == 6) && d > 0 && d < dl) { dl = d; legZ = z; }
        if (part == 8) { if (q.info.w > 0) dEar = min(dEar, d); else dEar2 = min(dEar2, d); }
        // The shadow lies on the ground, so it is as squashed as the ground is.
        float2 gy = float2(1, 2.1); float ds = cone(p * gy, q.sh.xy * gy, q.sh.zw * gy, q.a.w * .85, q.b.w * .85);
        S = smin(S, ds, 6); if (part == 7) contact = min(contact, ds);
    }
    if (best < -9e3) { win = near; wt = nt; }
    constant Prim &w = pr[win];
    int part = int(w.info.x), pat = int(u.p1.x);
    float T = mix(w.info.y, w.info.z, wt), dorsal = dot(nrm, w.up.xyz);
    float3 vF = u.headF.xyz, vL = u.headL.xyz, vU = u.headU.xyz;
    float2 hq = (p - u.headC.xy) / u.headC.w; float hh = 1 - dot(hq, hq);
    float3 hv = float3(hq, sqrt(max(hh, 0.0)));
    float f = dot(hv, vF), l = dot(hv, vL), uu = dot(hv, vU);
    bool isHead = part == 2 || part == 12;

    float3 col = u.fur.rgb; float m = 0;
    if (part <= 9 || part == 12) {
        if (pat == 1) {
            float wv = .04 * sin(dorsal * 5);
            if (part == 0 || part == 1) { float b = abs(fract((T + (part == 1 ? .1 : 0.0) + wv) * 3.4) - .5) * 2; m = smoothstep(0.0, .12, b - mix(1.02, .60, clamp(dorsal * .75 + .55, 0.0, 1.0))); }
            else if (part == 9) { float b = abs(fract(T * 5.5) - .5) * 2; m = smoothstep(.0, .15, b - .5); }
            else if (part >= 3 && part <= 6) { float b = abs(fract(T * 4 + .2) - .5) * 2; m = smoothstep(.0, .15, b - .72) * step(.2, T); }
            else if (part == 2 && hh > 0) {
                float a = max(0.0, 1 - smoothstep(.35, .95, uu));
                for (int k = -1; k <= 1; k++) { float len = k == 0 ? .30 : .42; m = max(m, (1 - smoothstep(.03, .065, abs(l - k * .2))) * smoothstep(len, len + .08, uu)); }
                if (abs(l) > .72) m = max(m, 1 - smoothstep(.03, .06, min(abs(uu - .02), abs(uu + .24))));
                (void)a;
            }
        } else if (pat == 2) {
            if (part == 0) m = smoothstep(.12, .2, -dorsal - .1);
            if (part == 1) m = smoothstep(.0, .1, -dorsal - .15);
            if (part == 7) m = 1;
            if (part == 4 || part == 6) m = smoothstep(.72, .76, T);
            if (part == 9) m = smoothstep(.74, .76, T);
            if (part == 2 && hh > 0 && f > 0) m = max(smoothstep(.0, .06, .50 - length(float2(l * .95, uu + .52))), smoothstep(0.0, .03, .10 - abs(l) - max(0.0, uu) * .12) * step(uu, .7) * step(-.5, uu) * (u.p3.z == 1 ? 0.0 : 1.0));
            if (part == 12) m = step(dorsal, .25);
        } else if (pat == 3) {
            if (part == 0) m = step(.42, sin(T * 6.5 + 1.2) * .7 + dorsal * .75);
            if (part == 2 && hh > 0) m = step(.0, l * 1.1 + uu * .55 - .28 + .06 * sin(uu * 9));
            if (part == 8) m = w.info.w > 0 ? 1 : 0;
            if (part == 9) m = step(.35, T);
            if (part == 5) m = step(T, .3);
            if (u.p3.z == 4 && part == 8) m = 1;
        } else if (pat == 4) {
            if (part >= 7 && part <= 9) m = 1;
            if (part == 4 || part == 6) m = smoothstep(.45, 1.0, T);
            if (part == 2 && hh > 0) m = 1 - smoothstep(.45, .95, length(float2(l, uu + .22)) + (f < 0 ? 1.0 : 0.0));
            if (part == 12) m = 1;
        } else if (pat == 5) {
            float2 g = part == 2 ? float2(l, uu) * 2.6 + 7 : float2(T * 4 + part * 3.1, dorsal * 2.1 + 9);
            float2 c = floor(g), o = fract(g) - .5; float r = hash(c);
            m = r > .3 ? 1 - smoothstep(.2, .28, length(o - (r - .5) * .3)) : 0;
            if (part == 2 && f > .3 && uu < .25) m = 0;
            if (part == 7) m = 0;
        } else if (pat >= 6) {                                                 // hero suit
            if (part <= 1 || (part >= 3 && part <= 7)) m = 1;
            if (part == 2 && hh > 0 && f > 0) {
                float se = aa / u.headC.w;
                if (pat == 6) m = cover(max(abs(uu - .03) - .27 + .10 * abs(l) - .05 * smoothstep(.12, .0, abs(l)), abs(l) - .93), se * 1.5);   // eye mask
                else m = 1 - cover(length(float2(l * .92, uu + .62)) - .46, se * 1.5);                       // hood, open around the mouth
            } else if (part == 2 && pat == 7) m = 1;
            if (part == 2 && pat == 6 && hh > 0 && f <= 0) m = 1 - smoothstep(.08, .12, abs(uu - .03));       // the mask's band goes round
            if (part == 8 && pat == 7) m = 1;
        }
        col = mix(col, u.fur2.rgb, clamp(m, 0.0, 1.0));
        if (pat >= 6) {                                                        // boots and belt in the cape's colour
            float ac = part == 7 ? 1.0 : (part == 4 || part == 6) ? smoothstep(.70, .74, T) : part == 0 ? 1 - smoothstep(.055, .075, abs(T - .30)) : 0.0;
            col = mix(col, u.acc.rgb, ac);
        }
        if (u.p3.z == 1 && part == 7 && pat < 6) col = u.inner.rgb;                       // fox socks
        if (u.p3.z == 3 && part == 12) col = u.fur2.rgb;                       // bear muzzle
        if (part == 8 && u.p3.z != 4) {                                        // inside of the ear
            float d = w.info.w > 0 ? dEar : dEar2, low = u.p3.z == 3 ? 1.0 : smoothstep(.12, .5, T);
            col = mix(col, u.inner.rgb, cover(d + 2.9, aa * 2) * smoothstep(.15, .4, vF.z) * low);
        }
    } else if (part == 10) col = u.acc.rgb * mix(.86, 1.0, clamp(nrm.y + .7, 0.0, 1.0));
    else if (part == 11) col = float3(.985, .98, .96) * mix(.9, 1.0, clamp(nrm.y + .8, 0.0, 1.0));
    if (part == 11 && u.p2.z < 5 && u.p3.w == 1) col = float3(.95, .75, .25) * mix(.8, 1.05, clamp(nrm.y + .7, 0.0, 1.0));

    bool veil = u.headL.w > .5;
    float shimmer = u.headF.w;
    if (veil) {
        float3 frost = float3(.63,.921,1.0);
        float3 ocean = float3(.055,.23,.62);
        if (part == 9) {
            // Silver-blue gradient at the end of the white plume.
            float mark = T + .012*sin(dorsal*4 + T*3.4);
            col = mix(col, float3(.51,.827,1), smoothstep(.52,.985,mark));
        }
        if (part == 4 || part == 6) {
            col = mix(col, float3(.80,.927,1),smoothstep(.74,1.0,T));
        }
        if (part == 7) {
            col = mix(float3(.81,.928,1),float3(.98,.995,1),smoothstep(-.64,.92,nrm.y));
        }
        if (part == 10) {
            float h = saturate(.65 + .38*nrm.y - .31*nrm.x);
            col = mix(u.acc.rgb*.54, u.acc.rgb*1.30,h);
            col = mix(col, frost,cover(abs(nrm.y+.52)-.093,.22)*.69);
        }
        if (part == 15) {
            // Diamond-cut crystal in a silver setting.
            float radius=length(nrm.xy), e=aa/w.a.w;
            float2 q = nrm.xy;
            float diamond = abs(q.x) + abs(q.y)*.81;
            float3 gem = mix(float3(.06,.38,.84),float3(.24,.84,1),saturate(.5-.50*q.x+.42*q.y));
            gem = mix(gem, float3(.91,1,1),cover(diamond-.47,e));
            gem = mix(gem, float3(.95,.995,1),cover(abs(radius-.77)-.108,e));
            col = mix(gem,ocean,cover(.90-radius,e));
        }
        if (part == 2 && hh > 0 && f > 0) {
            float2 q = float2(abs(l),uu);
            float blush = 1.0 - smoothstep(.065,.209,length((q-float2(.56,-.28))*float2(.79,1.3)));
            col = mix(col,float3(1,.694,.786),blush*.6);
            float crystal = q.x + .72*abs(q.y-.493);
            col = mix(col,float3(.35,.76,1),cover(crystal-.109,aa/u.headC.w));
            col = mix(col,float3(.90,1,1),cover(crystal-.055,aa/u.headC.w));
        }
    }

    // Gently darker towards the ground, which gives light coats some volume
    col *= mix(float3(.945, .925, .90), float3(1), smoothstep(-3.0, -.6, (p.y - u.headC.y) / u.headC.w));

    // Soft crease where the head or a leg overlaps the body
    if (!isHead && part != 8 && part < 10 && headZ > best && dh > 0) col = mix(col, u.line.rgb, cover(abs(dh - .5) - .3, aa) * .85 * smoothstep(.12, .4, vF.z) * smoothstep(-.35, .75, dot(normalize(p - u.headC.xy), normalize(float2(-vF.x, -.45)))));
    if (part < 8 && !isHead && legZ + 2 > best && dl < 2) col = mix(col, u.line.rgb, cover(abs(dl - .4) - .25, aa) * .55);

    // The mask follows the head axes, including during turns and rolls.
    bool hooded = (int(u.p3.w) & 4) != 0;
    bool hasMask = (int(u.p3.w) & 2) != 0;
    float lip = -1;
    float3 cloth = col;
    if (hooded) {
        if (part == 13 || isHead) {
            float3 N = isHead ? hv : nrm;
            float3 localH = float3(l,uu,f);
            if (!isHead) localH = float3(dot(nrm,vL),dot(nrm,vU),dot(nrm,vF));
            lip = hoodOpening(localH);
            cloth = hoodFabric(u.acc.rgb, localH, N, lip, aa/u.headC.w, part == 13, T);
            if (!isHead || hh <= 0 || f <= 0) col = cloth;
            if (isHead && hh > 0 && f > 0) {
                // Retain the dimensions of the face under the larger hood.
                l *= 1.195; uu *= 1.195;
                f = sqrt(max(0.0, 1.0 - l*l - uu*uu));
            }
        }
        if (part == 14) col = capeFabric(u.acc.rgb, nrm, w.info.w, T, dorsal);
        if (part == 15) col = clasp(nrm, aa/w.a.w);
        if (part == 16) col = silk(u.acc.rgb, fabricU, wt);
    }
    bool crowned = (int(u.p3.w) & 8) != 0;
    if (crowned) {
        float3 garnet = float3(.35,.017,.092), scarlet = float3(.90,.039,.20);
        float3 rose = float3(1,.27,.35), gold = float3(1,.674,.268);
        float key = saturate(.54 + dot(nrm,float3(-.47,.48,.13)));
        if (part == 17) {
            col = mix(garnet,scarlet,key);
            col = mix(col,rose, .76*smoothstep(.49,.98,nrm.y));
            col = mix(col,gold,cover(abs(nrm.y+.49)-.12,aa*.5)*.85);
        }
        if ((isHead || part==17) && !hooded && !hasMask && hh>0 && f>.075) {
            float x = abs(l), y = uu, e = aa/u.headC.w;
            float3 metal = mix(garnet,scarlet,saturate(.66-.50*l+.24*y));
            float3 edge = mix(gold,float3(1,.94,.74),saturate(.30-l+.13*y));
            // Folded leaves frame a small faceted stone, above the brows.
            float arc = .33 + .54*x - .53*x*x;
            float wing = max(max(arc-y, y-(.735+.22*x-.524*x*x)), x-.878);
            float drop = max(max(.625-x, x-.876),max(y-.596,.134-y+abs(x-.773)*1.37));
            float silhouette = smin(wing,drop,.049);
            col = mix(col, garnet*.56, cover(silhouette-.044,e));
            col = mix(col, edge, cover(silhouette-.022,e*.83));
            col = mix(col, metal,cover(silhouette+.02,e*.92));
            float ridge = y-(.422+.565*x-.54*x*x);
            col = mix(col,rose,.79*cover(max(abs(ridge)-.022,wing+.02),e));
            float arcStone = abs(x-.394)+abs(y-.650)*.7;
            col = mix(col,edge,cover(arcStone-.06,e));
            float yy = y-.555;
            float diamond = x + abs(yy)*.68;
            float glow = 1.0-.5*length(float2(x,yy));
            float3 cut = (l<0 ? (yy>0 ? float3(1,.42,.49) : scarlet) : (yy>0 ? scarlet : garnet));
            col = mix(col, garnet*.53,cover(diamond-.242,e));
            col = mix(col,edge,cover(diamond-.208,e));
            col = mix(col,cut*glow,cover(diamond-.156,e*.85));
            col = mix(col,float3(1,.86,.77),cover(diamond-.070,e));
            col += rose * .22*exp(-20*diamond*diamond);
            float2 q = float2(x-.555, y+.306);
            float star = min(abs(q.x) + .35*abs(q.y),abs(q.y) + .35*abs(q.x));
            col = mix(col,float3(1,.56,.51),cover(star-.043,e));
        }
        if (part == 9) {
            float v = 1.0 - length(p-tailEnd)/72.0;
            col = mix(col,garnet,smoothstep(.405,.735,v));
            col = mix(col,scarlet,smoothstep(.625,.98,v));
            col = mix(col,float3(1,.62,.44),smoothstep(.891,.995,v));
        }
        if (!hooded && part == 14) col = capeFabric(u.acc.rgb, nrm, w.info.w, T, dorsal);
        if (!hooded && part == 16) {
            col = silk(u.acc.rgb, fabricU, wt);
            float edge = min((1.0-fabricU)*.8,1.0-wt);
            col = mix(col,gold,cover(abs(edge-.048)-.012,.025)*.96);
        }
        if (!hooded && part == 15) {
            // A warm crescent clasp on crimson enamel.
            float2 q = nrm.xy;
            float e = aa/w.a.w;
            col = mix(garnet,scarlet,key);
            col = mix(col,gold,cover(abs(length(q)-.781)-.107,e));
            float crescent = max(length(q)-.56,.46-length(q-float2(.197,.174)));
            col = mix(col,float3(1,.88,.57),cover(crescent,e*.67));
        }
    }
    bool masked = hasMask && isHead && hh > 0 && (!hooded || f > 0);
    if (masked) col = faceplate(col, float3(l, uu, f), hv, aa / u.headC.w, u.p2.x, hooded);
    if (hooded && isHead) col = mix(col, cloth, cover(-lip, aa/u.headC.w));

    // Face
    if (isHead && hh > 0 && f > 0) {
        float es = masked ? .198 * clamp(u.p2.w, .65, 1.16) : .245 * u.p2.w, ex = .43;
        float3 socket = col;
        float2 e = float2(abs(l) - ex, uu - .03) / es; float fw = max(aa / u.headC.w / es * 1.1 / max(.3, abs(f)), .02);
        if (abs(l) < 1) {
            int mode = int(u.p1.z); float open = u.p1.w;
            if (mode == 0 && open < .25) mode = 2;
            if (mode == 0) {
                float2 g = float2(e.x, e.y / mix(.4, 1.0, open)); float r = length(g);
                col = mix(col, u.eye.rgb, cover(r - 1, fw));
                col = mix(col, u.pupil.rgb, cover(r - u.p3.y, fw));
                float gl = u.p3.y > .8 ? .24 : .15;                              // a glint, on the same side in both eyes
                col = mix(col, float3(1), cover(length(g - float2(-.24, .30)) - gl, fw));
            } else if (mode == 3) {
                float r = length(e), a = atan2(e.y, e.x) / 6.28318 * (l > 0 ? 1 : -1);
                float sp = abs(fract(r * 2.1 - a - u.view.w * 1.5) - .5) * 2;
                col = mix(col, u.eye.rgb, cover(r - 1.05, fw) * smoothstep(.35, .6, sp));
            } else {
                float sg = mode == 1 ? 1 : -1; float2 g = float2(e.x, (e.y * sg + .45));
                float arc = max(abs(length(g) - 1) - .17, -(g.y - .25));
                float3 ec = dot(abs(u.eye.rgb - u.fur.rgb), float3(1)) > .5 && u.p3.y < .8 ? u.eye.rgb : u.pupil.rgb;
                if (dot(abs(ec - u.fur.rgb), float3(1)) < .3) ec = u.eye.rgb;
                col = mix(col, ec, cover(arc, fw));
            }
        }
        float fa = aa / u.headC.w * 1.2;
        if (masked) {
            float opening = maskEye(float2(abs(l), uu));
            col = mix(socket, col, cover(opening + .012, fa * .75));
        }
        if (u.headU.w > .5 && int(u.p1.z) == 0 && u.p1.w >= .25) {
            // Two luminous irises cast a small, slow pulse onto the steel sockets.
            float2 g = float2(e.x, e.y / mix(.32,1.0,u.p1.w));
            float r = length(g);
            float pulse = .94 + .06*sin(u.view.w*3.5);
            float halo = exp(-.45*dot(g,g));
            float3 base = u.eye.rgb;
            float3 mint = mix(base,float3(1),.74);
            float3 iris = mix(base, mint, 1 - smoothstep(.19,.94,r));
            float slit = length(float2(g.x*1.51,g.y*.78));
            iris = mix(iris,u.pupil.rgb,cover(slit-u.p3.y,fw*.84));
            float dotGlow = cover(length(g-float2(-.29,.35))-.16,fw*.93);
            iris = mix(iris,float3(1),dotGlow);
            float aperture = masked ? maskEye(float2(abs(l), uu)) : -.2;
            float3 lit = mix(socket, iris, cover(r-1.015,fw));
            lit += base * (1.0-smoothstep(.77,1.10,r)) * .105;
            lit += base * halo * .92 * smoothstep(.66,1.2,r);
            col = mix(socket,lit,cover(aperture+.005,fa));
            col += base * (.28*halo*pulse + .15*exp(-abs(aperture)*12)*halo) * smoothstep(.12,.63,slit);
        }
        if (veil && int(u.p1.z) == 0 && u.p1.w > .38) {
            // A small reflected point and a pool of blue at the bottom of each iris.
            float2 g = e / float2(1.0, mix(.4,1.0,u.p1.w));
            float edge = length(g);
            float spark = cover(length(g-float2(.24,-.26))-.087,fw*.86);
            col = mix(col, float3(.50,.90,1),spark*.85);
            col = mix(col, float3(.70,.966,1), saturate(-g.y)*cover(abs(edge-.83)-.114,fw)*.78);
            col = mix(col, float3(.02,.16,.48),cover(abs(edge-.972)-.044,fw)*.64);
        }
        if (!masked && u.p2.x > .03) {                                                     // open mouth
            float k = u.p2.x; float2 g = float2(l, uu + .42);
            float mth = max(length(g / float2(.20, .30 * k)) - 1, (g.y - .12 * k) / .2) * .2;
            col = mix(col, float3(.66, .13, .18), cover(mth, fa));
            col = mix(col, float3(.95, .50, .52), cover(max(mth, (length((g + float2(0, .22 * k)) / float2(.13, .12)) - 1) * .12), fa));
            float tooth = max(abs(abs(l) - .09) - .035 * clamp((g.y + .02) / (.12 * k) , 0.0, 1.0), -g.y - .02);
            col = mix(col, float3(1), cover(max(tooth, mth), fa) * step(.4, k));
        }
        if (u.p2.y >= 0) {                                                      // loading spinner on the forehead
            float2 g = float2(l, uu - .52); float r = length(g), a = atan2(g.x, g.y) / 6.28318;
            float cell = floor(a * 8 + .5), ca = cell / 8 * 6.28318; float2 c = float2(sin(ca), cos(ca)) * .155;
            float on = fract(cell / 8 - u.p2.y);
            float3 sc = dot(u.fur.rgb, float3(.33)) > .5 ? float3(.1) : float3(1);
            col = mix(col, sc, cover(length(g - c) - .036, fa) * mix(.15, 1.0, on * on) * step(r, .3));
        }
    }
    if (!hasMask && (u.p2.z > 0 || u.p3.z == 1 || u.p3.z == 4) && isHead && vF.z > -.25) { // nose, sits on the muzzle tip
        float reach = u.p3.z == 1 ? 1.34 : (u.p3.z == 4 ? 1.36 : (u.p3.z == 3 ? 1.12 : .97));
        float2 c = u.headC.xy + (vF.xy * reach - vU.xy * (reach > 1.05 ? .24 : .26)) * u.headC.w;
        float2 g = (p - c) / u.headC.w; float3 nc = reach > 1.05 ? float3(.1, .07, .07) : float3(.93, .50, .55);
        float w2 = (reach > 1.05 ? .15 : .085) * max(.55, abs(vF.z)), h2 = reach > 1.05 ? .11 : .06;
        col = mix(col, nc, cover((length(g / float2(w2, h2)) - 1) * h2, aa / u.headC.w));
    }

    float inside = cover(D, aa), ow = u.p1.y;
    D = min(D,sqrt(fabricEdge));
    float rim = cover(D - ow, aa);
    float shadow = u.p3.x * (.85 * smoothstep(9.0, -12.0, S) + .75 * smoothstep(8.0, -5.0, contact));
    float halo = .10 * smoothstep(ow + 3.5, ow, D);                             // keeps the white edge readable on white pages
    float4 c = float4(0, 0, 0, max(shadow, halo));
    c = c * (1 - rim) + float4(u.outline.rgb, 1) * rim;
    c = c * (1 - inside) + float4(col, 1) * inside;
    if (veil && shimmer > .001) {
        // Phase the body out with motion but keep its contour and the mouse dot visible.
        float a = smoothstep(.14,.95,shimmer);
        float band = fract((p.x - u.headC.x)*.006 + (p.y-u.headC.y)*.012 - u.view.w*.79);
        float wave = 1-smoothstep(.012,.084,abs(band-.50));
        float rimLight = 1-smoothstep(.0,3.6,-D);
        float visible = max(.245 + .34*wave, .77*rimLight);
        float3 blue = mix(float3(.09,.46,.99),float3(.63,.98,1),max(wave,rimLight*.71));
        c.rgb = mix(c.rgb,mix(c.rgb,blue*c.a,.50 + .35*rimLight),a);
        c *= mix(1.0,visible,a);
    }
    return c;
}
// Coat markings have hard edges, so pixels where the colour changes are drawn from four samples.
fragment float4 fs(V in [[stage_in]], constant U &u [[buffer(0)]], constant Prim *pr [[buffer(1)]]) {
    float4 c = shade(in.pos.xy, u, pr); float3 e = fwidth(c.rgb);
    if (max(e.x, max(e.y, e.z)) < .06) return c;
    return (shade(in.pos.xy + float2(-.125, -.375), u, pr) + shade(in.pos.xy + float2(.375, -.125), u, pr) + shade(in.pos.xy + float2(-.375, .125), u, pr) + shade(in.pos.xy + float2(.125, .375), u, pr)) * .25;
}
"""

final class Renderer {
    static let shared = Renderer()
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipe: MTLRenderPipelineState

    private init() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { fatalError("Metal is not available on this Mac") }
        device = d; queue = q
        do {
            let lib = try d.makeLibrary(source: shaderSource, options: nil)
            let pd = MTLRenderPipelineDescriptor()
            pd.vertexFunction = lib.makeFunction(name: "vs"); pd.fragmentFunction = lib.makeFunction(name: "fs")
            pd.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipe = try d.makeRenderPipelineState(descriptor: pd)
        } catch { fatalError("Shader: \(error)") }
    }

    private func encode(_ f: RigFrame, to tex: MTLTexture, scale: Float, offset: V2 = V2()) -> MTLCommandBuffer? {
        guard let cb = queue.makeCommandBuffer() else { return nil }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = tex; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .store
        guard let e = cb.makeRenderCommandEncoder(descriptor: rp) else { return nil }
        var u = f.u, prims = f.prims
        u.view.x = scale; u.view.y = Float(tex.height)
        if offset != V2() {
            for i in prims.indices {
                prims[i].a.x -= offset.x; prims[i].a.y -= offset.y; prims[i].b.x -= offset.x; prims[i].b.y -= offset.y
                if prims[i].info.x == Part.fabric.rawValue {
                    prims[i].sh -= SIMD4(offset.x, offset.y, 0, 0)
                } else {
                    prims[i].sh -= SIMD4(offset.x, offset.y, offset.x, offset.y)
                }
            }
            u.headC.x -= offset.x; u.headC.y -= offset.y
        }
        e.setRenderPipelineState(pipe)
        e.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        let buf = device.makeBuffer(bytes: prims, length: MemoryLayout<Prim>.stride * prims.count, options: .storageModeShared)
        e.setFragmentBuffer(buf, offset: 0, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        return cb
    }

    func draw(_ f: RigFrame, in layer: CAMetalLayer) {
        guard layer.drawableSize.width > 1, let dr = layer.nextDrawable(),
              let cb = encode(f, to: dr.texture, scale: Float(layer.drawableSize.width) / canvasW) else { return }
        cb.present(dr); cb.commit()
    }

    /// Still picture. `crop` is in canvas units (origin bottom left).
    func image(_ f: RigFrame, crop: CGRect, scale: CGFloat) -> CGImage? {
        let w = Int(crop.width * scale), h = Int(crop.height * scale)
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        td.usage = [.renderTarget, .shaderRead]
        td.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let tex = device.makeTexture(descriptor: td), let cb = encode(f, to: tex, scale: Float(scale), offset: V2(Float(crop.minX), Float(crop.minY))) else { return nil }
        if td.storageMode == .managed, let b = cb.makeBlitCommandEncoder() { b.synchronize(resource: tex); b.endEncoding() }
        cb.commit(); cb.waitUntilCompleted()
        var data = [UInt8](repeating: 0, count: w * h * 4)
        tex.getBytes(&data, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let p = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
