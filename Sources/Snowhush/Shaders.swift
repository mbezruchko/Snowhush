let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Uniforms {
    float2 viewSize;
    float scale;
    float time;
    float columnWidth;
    int columnCount;
    float pileTop;
    int occluderCount;
    float2 origin;
    float pileBottom;
    float autumn;
    float blossom;
    float wilt;
    float4 light;
    float4 shadowTint;
    float4 rim;
    float4 lantern;
    float4 shake;
    float4 pumpkins[3];
    float fog;
};

struct FogUniforms {
    float4 dock;
    float2 extent;
    float2 cells;
    float2 cursor;
    float2 stir;
    float2 dockMotion;
    float cell;
    float shadeCell;
    float dt;
    float time;
    float wind;
    float level;
    float windows;
    float resetA;
    float resetB;
    float phase;
    float fill;
    float tile;
    float tileColumns;
    float dockRadius;
    float tileRows;
    float targetMass;
};

struct Sprite {
    float2 position;
    float2 velocity;
    float size;
    float alpha;
    float soft;
    float tintAmount;
    float tintRed;
    float tintGreen;
    float tintBlue;
    float lump;
    float ghost;
    float ground;
    float eyes;
    float form;
    float paws;
    float hold;
    float armAngle;
    float wave;
    float dab;
    float anger;
    float leaf;
    float turn;
    float flip;
    float turnSpeed;
    float flipSpeed;
    float rain;
    float petal;
};

struct SpriteOut {
    float4 position;
    float pointSize;
    float alpha;
    float soft;
    float4 tint;
    float3 light;
    float2 streak;
    float radius;
    float lump;
    float spin;
    float warm;
    float ghost;
    float ground;
    float eyes;
    float form;
    float size;
    float paws;
    float hold;
    float armAngle;
    float wave;
    float dab;
    float anger;
    float leaf;
    float turn;
    float flip;
    float reach;
    float turnSmear;
    float flipSmear;
    float samples;
    float rain;
    float petal;
    /// For a drop running down the glass, the share of it from its head back that is its smear over the exposure.
    float blur;
};

/// What a sprite hands from its vertex to its fragments, packed in fours: Intel and AMD GPUs link at most 32 varyings,
/// counting the position, the point size and the point coordinate, and a lone float takes a whole one.
struct SpriteVaryings {
    float4 position [[position]];
    float pointSize [[point_size]];
    float4 tint;
    float4 lightAlpha;
    float4 streakSoftRadius;
    float4 a;
    float4 b;
    float4 c;
    float4 d;
    float4 e;
    float4 f;
};

static SpriteVaryings pack(SpriteOut o) {
    SpriteVaryings v;
    v.position = o.position;
    v.pointSize = o.pointSize;
    v.tint = o.tint;
    v.lightAlpha = float4(o.light, o.alpha);
    v.streakSoftRadius = float4(o.streak, o.soft, o.radius);
    v.a = float4(o.lump, o.spin, o.warm, o.ghost);
    v.b = float4(o.ground, o.eyes, o.form, o.size);
    v.c = float4(o.paws, o.hold, o.armAngle, o.wave);
    v.d = float4(o.dab, o.anger, o.leaf, o.turn);
    v.e = float4(o.flip, o.reach, o.turnSmear, o.flipSmear);
    v.f = float4(o.samples, o.rain, o.petal, o.blur);
    return v;
}

static SpriteOut unpack(SpriteVaryings v) {
    SpriteOut o;
    o.position = v.position;
    o.pointSize = v.pointSize;
    o.tint = v.tint;
    o.light = v.lightAlpha.xyz;
    o.alpha = v.lightAlpha.w;
    o.streak = v.streakSoftRadius.xy;
    o.soft = v.streakSoftRadius.z;
    o.radius = v.streakSoftRadius.w;
    o.lump = v.a.x; o.spin = v.a.y; o.warm = v.a.z; o.ghost = v.a.w;
    o.ground = v.b.x; o.eyes = v.b.y; o.form = v.b.z; o.size = v.b.w;
    o.paws = v.c.x; o.hold = v.c.y; o.armAngle = v.c.z; o.wave = v.c.w;
    o.dab = v.d.x; o.anger = v.d.y; o.leaf = v.d.z; o.turn = v.d.w;
    o.flip = v.e.x; o.reach = v.e.y; o.turnSmear = v.e.z; o.flipSmear = v.e.w;
    o.samples = v.f.x; o.rain = v.f.y; o.petal = v.f.z; o.blur = v.f.w;
    return o;
}

constant float3 candle = float3(1.0, 0.62, 0.26);

static float hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

\(leafShapesSource)

static float noise(float x) {
    float i = floor(x);
    float f = fract(x);
    return mix(hash(float2(i, 0.0)), hash(float2(i + 1.0, 0.0)), f * f * (3.0 - 2.0 * f));
}

/// Golden, amber, orange, rust or brown, a little lighter or darker.
static float3 leafColor(float seed) {
    float k = fract(seed * 7.13);
    float3 c = k < 0.3 ? float3(0.97, 0.78, 0.22)
        : k < 0.55 ? float3(0.95, 0.56, 0.13)
        : k < 0.75 ? float3(0.86, 0.36, 0.11)
        : k < 0.9 ? float3(0.72, 0.2, 0.09)
        : float3(0.58, 0.38, 0.17);
    return c * (0.86 + 0.24 * fract(seed * 31.7));
}

/// Blush, soft pink, pink or nearly white, a little lighter or darker.
static float3 petalColor(float seed) {
    // A digitized flower's colour half way out along its petals, a little lighter or darker.
    return PETAL_RINGS[petalTone(seed) * 3 + 1] * (0.94 + 0.08 * fract(seed * 31.7));
}

/// The tan a fallen petal turns as it withers.
static float3 withered(float seed) {
    return float3(0.78, 0.6, 0.49) * (0.86 + 0.18 * fract(seed * 17.3));
}

/// Fallen leaves lying every which way, `petals` of them petals and only `density` of them there at all: the topmost
/// at each point shows, the gaps between them in shadow. Alpha is one where a leaf lies, zero in a gap.
static float4 litterAt(float2 point, float petals, float wilt, float density) {
    // The grid holds still across a heap: it changes only where the heap turns from mostly leaves to mostly petals.
    float spacing = petals > 0.5 ? 4.6 : 6.5;
    float2 cell = floor(point / spacing);
    float top = -1.0;
    float rim = 0.0;
    bool petal = petals > 0.5;
    float3 color = mix(float3(0.34, 0.19, 0.08), float3(0.86, 0.68, 0.74), petals);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            for (int k = 0; k < 3; k++) {
                float2 c = cell + float2(i, j) + float(k) * 0.37;
                if (hash(c + 13.7) >= density) continue;
                bool p = hash(c + 17.3) < petals;
                float2 d = point - (cell + float2(i, j) + float2(hash(c + 7.1), hash(c + 3.3))) * spacing;
                float angle = hash(c + 11.7) * 6.2832;
                float2 q = float2(cos(angle) * d.x + sin(angle) * d.y, -sin(angle) * d.x + cos(angle) * d.y);
                float size = p ? 3.2 + 1.6 * hash(c + 2.9) : 3.8 + 2.4 * hash(c + 2.9);
                float t = q.x / size;
                float inside = (1.0 - t * t) * size * 0.62 - abs(q.y);
                // A leaf is one of those cut from photos, in its own colours from the middle out. Most cells' leaves
                // lie too far off to cover this point: a glance at the distance spares looking their outlines up.
                int kind = 0;
                float2 l = float2(0.0, 0.0);
                float reach = 1.0;
                if (!p) {
                    inside = -1.0;
                    if (dot(q, q) < size * size * LEAF_BOUND) {
                        kind = leafKind(hash(c + 0.5));
                        l = q / size - float2(LEAF_FRAME[kind].x, 0.0);
                        float far = length(l);
                        if (far < LEAF_EXTENT[kind].x) {
                            reach = leafReach(kind, atan2(l.y, l.x));
                            inside = (reach - far) * size;
                        }
                    }
                }
                float z = hash(c + 5.9);
                if (inside > 0.0 && z > top) {
                    top = z;
                    rim = inside;
                    petal = p;
                    float outward = saturate(length(l) / max(reach, 1e-3));
                    float3 middle = LEAF_RINGS[kind * 3], halfway = LEAF_RINGS[kind * 3 + 1], edge = LEAF_RINGS[kind * 3 + 2];
                    float3 leaf = (outward < 0.5 ? mix(middle, halfway, outward * 2.0) : mix(halfway, edge, outward * 2.0 - 1.0))
                        * (0.86 + 0.26 * fract(hash(c + 0.5) * 31.7));
                    color = p ? petalColor(hash(c + 0.5)) : leaf;
                    // Petals that have lain a while are withering.
                    if (p && hash(c + 9.1) < 0.35 * wilt) color = mix(color, withered(hash(c + 0.5)), 0.3 + 0.6 * hash(c + 4.4));
                }
            }
        }
    }
    return float4(color * (petal ? 0.8 + 0.2 * smoothstep(0.0, 0.3, rim) : 0.7 + 0.3 * smoothstep(0.0, 0.7, rim)), top >= 0.0 ? 1.0 : 0.0);
}

static float3 litter(float2 point, float blossom, float wilt) {
    return litterAt(point, blossom, wilt, 1.0).rgb;
}

/// A cherry blossom petal, as `leafAt` draws a leaf: narrow at its base, broadest near its rounded tip, which is
/// notched in the middle, and pinker toward the base.
static float4 petalAt(float2 r, float seed, float flip, float alpha, float3 light, float warm, float wither) {
    float t = (r.x + 0.9) / 1.8;
    float width = 0.84 * (0.9 + 0.2 * fract(seed * 5.3));
    float halfWidth = width * pow(saturate(t), 0.5) * sqrt(saturate(1.0 - pow(saturate(t), 5.0)));
    // Its tip, from one of the petals digitized from photos, notched, uneven, a little lopsided: how far it reaches
    // from the petal's base in each direction, as it was measured from the middle of its flower.
    float2 fromBase = r - float2(-0.9, 0.0);
    float tip = 1.8 * petalEdge(petalShape(seed), atan2(fromBase.y, fromBase.x) / 0.55) - length(fromBase);
    float inside = min(min(halfWidth - abs(r.y), tip), t * 0.5);
    float edge = max(fwidth(inside), 1e-4);
    float a = smoothstep(-edge, edge, inside) * alpha;
    int tone = petalTone(seed);
    float3 color = t < 0.5 ? mix(PETAL_RINGS[tone * 3], PETAL_RINGS[tone * 3 + 1], saturate(t * 2.0))
                         : mix(PETAL_RINGS[tone * 3 + 1], PETAL_RINGS[tone * 3 + 2], saturate(t * 2.0 - 1.0));
    color *= 0.94 + 0.08 * fract(seed * 31.7);
    color *= 0.9 + 0.1 * smoothstep(0.0, 0.12, inside);
    // Its fine veins show only where the petal is drawn big enough to hold them; small, they only blur it.
    float detail = smoothstep(0.03, 0.012, edge);
    float vein = 0.5 + 0.5 * cos(atan2(r.y, r.x + 0.9) * 26.0);
    color *= 1.0 - 0.035 * vein * smoothstep(0.1, 0.5, t) * detail;
    // A slightly darker line a pixel wide all round: the outline reads crisp however small the petal.
    color = mix(color, color * 0.86, 1.0 - smoothstep(edge * 0.6, edge * 1.6, inside));
    // Withering, it browns from its edges in.
    float rim = 1.0 - smoothstep(0.0, 0.35, inside);
    color = mix(color, withered(seed) * (0.85 + 0.15 * smoothstep(0.0, 0.2, inside)), saturate(wither * (0.6 + rim)) * 0.9);
    if (flip < 0.0) color = mix(color, float3(0.98, 0.9, 0.92), 0.25) * 0.94;
    // Turned to the light for a moment as it tumbles, the thin petal glows pink with the daylight through it.
    float through = pow(saturate((-flip - 0.75) / 0.25), 2.0) * (1.0 - wither) * dot(light, float3(0.333));
    color = mix(color, float3(1.0, 0.6, 0.76), through * 0.5) * (1.0 + 0.12 * through);
    color *= (0.86 + 0.14 * abs(flip)) * mix(float3(1.0), light, 0.4);
    color = mix(color, candle, warm * 0.45);
    return float4(color * a, a);
}

/// Lays `top` over `under`, both premultiplied.
static float4 over(float4 top, float4 under) {
    return top + under * (1.0 - top.a);
}

/// A cherry blossom petal tumbling about its length, `r` running along it from base to tip and across it on the screen.
/// It curves across like a spoon: turned edge on it shows as a bowed sliver, and turned further, the inside of the
/// curve. `sense` is which way it is tumbling, and so which way the curve bows.
static float4 curledPetalAt(float2 r, float seed, float turn, float flip, float sense, float alpha, float3 light, float warm, float wither) {
    const float curl = 0.35;
    float c = flip >= 0.0 ? max(flip, 0.2) : min(flip, -0.2);
    float s = sense * sqrt(saturate(1.0 - c * c));
    // The point `y` across the petal shows at y c - curl y² s: find the points that show here. Every pixel works
    // through both, masking what misses, so the edges' smoothing sees its neighbours alike.
    float A = curl * s;
    float disc = c * c - 4.0 * A * r.y;
    float root = sqrt(max(disc, 0.0));
    float2 ys = abs(A) > 1e-4 ? float2(c + root, c - root) / (2.0 * A) : float2(r.y / c, 1e3);
    float2 depth = ys * s + curl * ys * ys * c;
    ys = depth.y > depth.x ? ys.yx : ys;
    float4 color = float4(0.0);
    for (int i = 0; i < 2; i++) {
        float y = ys[i];
        // Which side of the petal shows there, and how squarely.
        float facing = clamp(c - 2.0 * curl * y * s, -1.0, 1.0);
        float hit = step(0.0, disc) * step(abs(y), 1.2);
        float4 piece = petalAt(float2(r.x, y), seed, facing, alpha, light, warm, wither);
        // The side turned to the light is brighter, the other in shade, and the light moves over it as it tumbles;
        // lit from behind, the thin petal glows pink.
        float across = -2.0 * curl * y * c - s;
        float3 normal = normalize(float3(across * float2(-sin(turn), cos(turn)), c - 2.0 * curl * y * s));
        float lit = dot(normal.z >= 0.0 ? normal : -normal, normalize(float3(-0.35, 0.75, 0.55)));
        piece.rgb *= mix(float3(0.88, 0.78, 0.86), float3(1.06, 1.04, 1.05), saturate(lit));
        piece.rgb = mix(piece.rgb, float3(1.0, 0.62, 0.78) * piece.a, saturate(-lit) * 0.3);
        color = over(color, piece * hit);
    }
    return color;
}

/// One side of a whole cherry blossom's cup, at `uv` across it: a petal, or on its face the deep pink heart, pink stamens
/// and orange anthers, on its back the calyx; lit by how the cup there turns to the light.
static float4 blossomAt(float2 uv, float3 normal, float seed, float spin, float nz, float alpha, float3 light, float warm, float wither) {
    float2 l = float2(cos(spin) * uv.x + sin(spin) * uv.y, -sin(spin) * uv.x + cos(spin) * uv.y);
    float a = atan2(l.y, l.x);
    float k = round(a / 1.2566);
    float2 q = float2(cos(k * 1.2566) * l.x + sin(k * 1.2566) * l.y, -sin(k * 1.2566) * l.x + cos(k * 1.2566) * l.y);
    float front = normal.z >= 0.0 ? 1.0 : -1.0;
    float4 color = petalAt((q - float2(0.5, 0.0)) * float2(2.5, 2.0), seed, front * abs(nz), alpha, light, warm, wither);
    float facing = dot(normal * front, normalize(float3(-0.35, 0.75, 0.55)));
    // Deep in the cup, round the heart, little light reaches; where light comes through from behind, it glows.
    color.rgb *= (0.74 + 0.36 * saturate(facing)) * (0.82 + 0.18 * smoothstep(0.1, 0.55, length(uv)));
    color.rgb = mix(color.rgb, float3(1.0, 0.62, 0.78) * color.a, saturate(-facing) * 0.35);

    float d = length(l);
    float edge = max(fwidth(d), 1e-4);
    float3 lit = (0.86 + 0.14 * abs(nz)) * mix(float3(1.0), light, 0.4);
    if (front > 0.0) {
        float ray = cos(a * 16.0 + seed * 13.0);
        float stamens = smoothstep(0.75, 1.0, ray) * smoothstep(0.38, 0.3, d) * smoothstep(0.06, 0.1, d) * 0.7 * alpha;
        color = over(float4(mix(float3(0.93, 0.46, 0.62), float3(0.66, 0.42, 0.36), wither) * lit * stamens, stamens), color);
        float tip = 0.3 + 0.1 * fract(sin(floor(a * 16.0 / 6.2832 + 0.5) * 12.9898 + seed * 78.2) * 43758.5);
        float anthers = smoothstep(0.92, 1.0, ray) * smoothstep(0.05, 0.02, abs(d - tip)) * alpha;
        color = over(float4(mix(float3(0.97, 0.62, 0.22), float3(0.66, 0.5, 0.32), wither) * lit * anthers, anthers), color);
    }
    float heart = smoothstep(edge, -edge, d - (front > 0.0 ? 0.1 : 0.14)) * alpha;
    float3 middle = front > 0.0 ? mix(float3(0.78, 0.2, 0.42), float3(0.55, 0.3, 0.26), wither) : float3(0.5, 0.18, 0.2);
    return over(float4(mix(middle * lit, candle, warm * 0.45) * heart, heart), color);
}

/// A whole cherry blossom on its stalk, `p` running across it from -1 to 1. Its five petals curve up into a cup,
/// tilted so its face looks `face` toward us, below zero away, with the face's normal pointing `direction` on the
/// screen; `spin` turns it about that normal. Through the gaps between the near petals the far side of the cup shows.
static float4 flowerAt(float2 p, float seed, float spin, float face, float direction, float alpha, float3 light, float warm, float wither) {
    float nz = face >= 0.0 ? max(face, 0.12) : min(face, -0.12);
    float side = sqrt(saturate(1.0 - nz * nz));
    float2 along = float2(cos(direction), sin(direction));
    float2 across = float2(-along.y, along.x);
    float3 n = float3(along * side, nz);
    float3 e1 = float3(across, 0.0);
    float3 e2 = float3(-nz * along, side);
    float3 lit = (0.86 + 0.14 * abs(nz)) * mix(float3(1.0), light, 0.4);

    // Where the line of sight here meets the cup, nearest first: its height above the face's plane is `cup` times
    // the square of how far out from the middle it is.
    const float cup = 0.42;
    float s = dot(p, along);
    float u = dot(p, across);
    float A = cup * side * side;
    float B = -(2.0 * cup * nz * s * side + nz);
    float C = cup * (u * u + nz * nz * s * s) - side * s;
    // Every pixel works through both, masking what misses, so the edges' smoothing sees its neighbours alike.
    float disc = B * B - 4.0 * A * C;
    float root = sqrt(max(disc, 0.0));
    float2 ts = A > 1e-4 ? float2(-B + root, -B - root) / (2.0 * A) : float2(-C / B, 1e3);
    float4 color = float4(0.0);
    for (int i = 0; i < 2; i++) {
        float2 uv = float2(u, -nz * s + side * ts[i]);
        float3 normal = normalize(-2.0 * cup * uv.x * e1 - 2.0 * cup * uv.y * e2 + n);
        float hit = step(0.0, disc) * step(dot(uv, uv), 1.0);
        color = over(color, blossomAt(uv, normal, seed, spin, nz, alpha, light, warm, wither) * hit);
    }

    // The stalk runs back from the calyx, bending a little: behind the flower while its face is toward us.
    float2 end = -n.xy * 0.75 + across * 0.08;
    float2 bend = -n.xy * 0.4;
    float stalk = 1e3;
    float2 previous = float2(0.0);
    for (int i = 1; i <= 4; i++) {
        float t = float(i) / 4.0;
        float2 knot = 2.0 * t * (1.0 - t) * bend + t * t * end;
        float2 segment = knot - previous;
        float h = saturate(dot(p - previous, segment) / max(dot(segment, segment), 1e-6));
        stalk = min(stalk, length(p - previous - segment * h));
        previous = knot;
    }
    float stalkEdge = max(fwidth(stalk), 1e-4);
    float stem = smoothstep(0.06 + stalkEdge, 0.06 - stalkEdge, stalk) * alpha * smoothstep(0.02, 0.15, length(end));
    float4 stalkColor = float4(mix(mix(float3(0.66, 0.24, 0.28), float3(0.5, 0.34, 0.26), wither) * lit, candle, warm * 0.45) * stem, stem);
    return nz > 0.0 ? over(color, stalkColor) : over(stalkColor, color);
}

static float leafNoise(float2 x) {
    float2 i = floor(x), f = fract(x);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + float2(1.0, 0.0)), u.x), mix(hash(i + float2(0.0, 1.0)), hash(i + float2(1.0, 1.0)), u.x), u.y);
}

/// One side of a leaf at `q` in its own coordinates, tip toward +x, its outline smoothed over `edge`, `pixel` of it to
/// a pixel: the blade of a leaf cut from a photo, its colour from the photo's, mottled, darker at the edge and along its
/// veins; `facing` below zero shows its paler back.
static float4 bladeAt(float2 q, float seed, int kind, float facing, float alpha, float edge, float pixel) {
    float4 frame = LEAF_FRAME[kind];
    float2 d = q - float2(frame.x, 0.0);
    float dist = length(d);
    float stalk = 0.03 - max(abs(q.y), max(frame.y - 0.3 - q.x, q.x - frame.x));
    // Past the blade's furthest reach only the stalk can show there: its outline isn't looked up.
    if (dist > LEAF_EXTENT[kind].x + edge && stalk < -edge) return float4(0.0);
    float reach = leafReach(kind, atan2(d.y, d.x));
    float inside = reach - dist;
    float shape = max(inside, stalk);
    float a = smoothstep(-edge, edge, shape) * alpha;
    if (a <= 0.0) return float4(0.0);

    float t = saturate(dist / max(reach, 1e-3));
    float3 middle = LEAF_RINGS[kind * 3], halfway = LEAF_RINGS[kind * 3 + 1], rim = LEAF_RINGS[kind * 3 + 2];
    float3 color = t < 0.5 ? mix(middle, halfway, t * 2.0) : mix(halfway, rim, t * 2.0 - 1.0);
    color *= 0.86 + 0.26 * fract(seed * 31.7);
    // Mottling and freckles show only where the leaf is drawn big enough to hold them; at the size it shows on the
    // desktop, a pixel or two across a freckle, they only blur it, and aren't worked out at all.
    float detail = smoothstep(0.03, 0.012, pixel);
    if (detail > 0.0) {
        color *= 1.0 + detail * (0.2 * leafNoise(q * 7.0 + seed * 41.0) - 0.1);
        float2 cell = floor(q * 16.0 + seed * 9.0);
        float freckle = step(0.93, hash(cell + 3.1)) * smoothstep(0.32, 0.12, length(fract(q * 16.0 + seed * 9.0) - 0.5));
        color = mix(color, color * 0.55, freckle * 0.6 * detail);
    }
    color = mix(color, color * 0.6, (1.0 - smoothstep(0.0, 0.05, inside)) * 0.45);
    // A darker line a pixel wide all round: the outline reads crisp however small the leaf.
    color = mix(color, color * 0.84, 1.0 - smoothstep(pixel * 0.6, pixel * 1.6, inside));

    // The veins: the midrib, then those spreading from the base to a palmate leaf's lobes, or branching off a
    // pinnate leaf's midrib toward its edge. Never thinner than a pixel, or they only smudge.
    float width = max(0.012 + 0.012 * (1.0 - t), pixel * 0.8);
    float vein = (1.0 - smoothstep(width * 0.5, width, abs(q.y))) * step(frame.y, q.x) * step(q.x, frame.x + LEAF_EXTENT[kind].y * 0.92);
    if (frame.z > 0.5) {
        float phase = (d.x - abs(d.y) * 0.85) * 7.0;
        float lateral = 1.0 - smoothstep(0.0, 0.07, abs(fract(phase + 0.5) - 0.5));
        vein = max(vein, lateral * 0.7 * smoothstep(0.02, 0.05, abs(q.y)) * smoothstep(0.0, 0.08, inside));
    } else {
        for (int k = 0; k < 6; k++) {
            float2 dir = LEAF_VEINS[kind * 6 + k];
            if (dir.x == 0.0 && dir.y == 0.0) break;
            float along = dot(d, dir);
            float off = abs(d.x * dir.y - d.y * dir.x);
            float w = max(0.008 + 0.012 * (1.0 - saturate(along / 0.8)), pixel * 0.9);
            vein = max(vein, (1.0 - smoothstep(w * 0.5, w, off)) * step(0.0, along) * smoothstep(0.0, 0.1, inside));
        }
    }
    float3 veined = facing >= 0.0 ? color * 0.72 : color * 1.12;
    color = mix(color, veined, vein * 0.6);
    // A touch more colour than the photos have, so the leaf holds its own against the wallpaper.
    float grey = dot(color, float3(0.3, 0.59, 0.11));
    color = mix(float3(grey, grey, grey), color, 1.15);
    // The back is paler and duller.
    if (facing < 0.0) color = mix(color, float3(0.8, 0.72, 0.56) * dot(color, float3(0.33, 0.33, 0.33)) * 1.6, 0.35);
    return float4(color * a, a);
}

/// A leaf tumbling about its length, curved across like a dry leaf: turned edge on it shows as a bowed sliver, turned
/// further, the inside of the curve, lit where it turns to the light. 
static float4 curledLeafAt(float2 r, float seed, float turn, float flip, float sense, float alpha, float3 light, float warm) {
    const float curl = 0.22;
    // A pixel's size here, taken before any branch, where every pixel of a block has its neighbours'.
    float px = max(0.5 * (fwidth(r.x) + fwidth(r.y)), 1e-4);
    int kind = leafKind(seed);
    float c = flip >= 0.0 ? max(flip, 0.2) : min(flip, -0.2);
    float s = sense * sqrt(saturate(1.0 - c * c));
    float A = curl * s;
    float disc = c * c - 4.0 * A * r.y;
    float root = sqrt(max(disc, 0.0));
    float2 ys = abs(A) > 1e-4 ? float2(c + root, c - root) / (2.0 * A) : float2(r.y / c, 1e3);
    float2 depth = ys * s + curl * ys * ys * c;
    ys = depth.y > depth.x ? ys.yx : ys;
    float4 color = float4(0.0);
    for (int i = 0; i < 2; i++) {
        float y = i == 0 ? ys.x : ys.y;
        float hit = step(0.0, disc) * step(abs(y), 1.2);
        // The far side of the curve shows only through what the near side leaves uncovered.
        if (hit <= 0.0 || color.a >= 0.999) continue;
        float facing = clamp(c - 2.0 * curl * y * s, -1.0, 1.0);
        float edge = px * (0.6 + 0.6 / max(abs(facing), 0.2));
        float4 piece = bladeAt(float2(r.x, y), seed, kind, facing, alpha, edge, px);
        if (piece.a <= 0.0) continue;
        float across = -2.0 * curl * y * c - s;
        float3 normal = normalize(float3(across * float2(-sin(turn), cos(turn)), c - 2.0 * curl * y * s));
        float lit = dot(normal.z >= 0.0 ? normal : -normal, normalize(float3(-0.35, 0.75, 0.55)));
        piece.rgb *= mix(0.72, 1.08, saturate(lit));
        // Lit from behind, the thin blade glows in its own colour.
        piece.rgb = mix(piece.rgb, piece.rgb * 1.35, saturate(-lit) * 0.3);
        piece.rgb *= mix(float3(1.0, 1.0, 1.0), light, 0.4);
        piece.rgb = mix(piece.rgb, candle * piece.a, warm * 0.45);
        color = over(color, piece);
    }
    return color;
}

/// A leaf at one moment, `p` running across it from -0.5 to 0.5: its colour, premultiplied.
static float4 leafAt(float2 p, float seed, float turn, float flip, float alpha, float3 light, float warm, float blossom, float wither,
                     float direction, float sense) {
    if (blossom > 0.5 && fract(seed * 23.3) < 0.035) return flowerAt(p * 2.0, seed, turn, flip, direction, alpha, light, warm, wither);
    float2 r = float2(cos(turn) * p.x + sin(turn) * p.y, -sin(turn) * p.x + cos(turn) * p.y) * 2.0;
    if (blossom > 0.5) return curledPetalAt(r, seed, turn, flip, sense, alpha, light, warm, wither);
    return curledLeafAt(r, seed, turn, flip, sense, alpha, light, warm);
}

static float flicker(float time, float seed) {
    return 0.86 + 0.08 * sin(time * 11.0 + seed * 2.1) + 0.06 * sin(time * 29.0 + 1.3 + seed * 4.3);
}

/// How much candlelight reaches a point: the cursor's, and the pumpkins' in the snow.
static float candlelight(constant Uniforms &u, float2 point) {
    float2 d = point - u.lantern.xy;
    float glow = u.lantern.w * flicker(u.time, 0.0) * exp(-dot(d, d) / (u.lantern.z * u.lantern.z));
    for (int k = 0; k < 3; k++) {
        float4 pumpkin = u.pumpkins[k];
        if (pumpkin.w <= 0.0) continue;
        float2 e = point - pumpkin.xy;
        glow += pumpkin.w * flicker(u.time, float(k + 1)) * exp(-dot(e, e) / (pumpkin.z * pumpkin.z));
    }
    return min(glow, 1.0);
}

/// A drop hanging under an edge, in radii of the drop, from where it clings. Up to one along, it fills: a small one is
/// a flat cap under the edge, and the more water it holds the further it sags, its sides straightening, its foot
/// round. Where it meets the edge it flares out into it, as water wetting the edge does. From one to two it lets go,
/// stretching down for an instant before it falls. Its width and height radii, and how far below the edge its middle is.
static float3 hangingShape(float along) {
    float fill = saturate(along), pull = saturate(along - 1.0);
    float2 axes = float2(mix(1.2, 0.9, fill) * (1.0 - 0.15 * pull), mix(0.6, 1.25, fill) * (1.0 + 0.5 * pull));
    return float3(axes, -axes.y * mix(0.15, 0.8, fill) - 0.3 * pull);
}

/// How far it flares out into the edge.
static float hangingFlare(float along) {
    return mix(0.8, 0.6, saturate(along));
}

/// How far above and below where it clings it reaches.
static float2 hangingReach(float along) {
    float3 shape = hangingShape(along);
    return float2(0.05, shape.z - shape.y);
}

static SpriteOut sprite(uint vid, const device Sprite *sprites, constant Uniforms &u) {
    Sprite s = sprites[vid];
    if (s.leaf != 0.0) {
        SpriteOut out;
        // About a 1/40 s exposure: at 30 frames a second a falling leaf smears most of the way to where the next
        // frame shows it, so it glides instead of hopping. The sprite sits midway along the smear.
        float exposure = 0.024;
        float pixels = max(s.size * u.scale, 2.0);
        float2 travel = s.velocity * exposure;
        float extent = pixels + length(travel) * u.scale;
        out.position = float4((s.position - travel * 0.5 + u.shake.xy) / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
        out.pointSize = extent;
        out.reach = extent / pixels;
        out.streak = travel / max(s.size, 0.001);
        out.turnSmear = s.turnSpeed * exposure;
        out.flipSmear = s.flipSpeed * exposure;
        // Enough moments along the smear that no copy of the leaf stands apart from the next.
        float motion = length(travel) * u.scale + (abs(out.turnSmear) + abs(out.flipSmear)) * pixels * 0.5;
        out.samples = clamp(ceil(motion / 1.2), 1.0, 8.0);
        out.alpha = s.alpha;
        out.light = u.light.rgb;
        out.warm = candlelight(u, s.position);
        out.leaf = s.leaf;
        out.petal = s.petal;
        out.tint = float4(0.0, 0.0, 0.0, s.tintAmount);
        out.armAngle = s.armAngle;
        out.turn = s.turn;
        out.flip = s.flip;
        out.ghost = 0.0;
        out.rain = 0.0;
        return out;
    }
    if (s.rain > 4.5) {
        // A piece of the film a running drop leaves behind: `velocity` from one end to the other, `size` wide.
        SpriteOut out;
        float pixels = max(s.size * u.scale, 1.0);
        float2 piece = s.velocity * u.scale;
        float extent = length(piece) + pixels + 2.0;
        out.position = float4((s.position + u.shake.xy) / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
        out.pointSize = extent;
        out.streak = piece / extent;
        out.radius = pixels / extent * 0.5;
        out.alpha = s.alpha;
        out.soft = 0.0;
        out.light = u.light.rgb;
        out.warm = 0.0;
        out.ghost = 0.0;
        out.leaf = 0.0;
        out.lump = 0.0;
        out.rain = s.rain;
        out.size = pixels;
        out.blur = 0.0;
        return out;
    }
    if (s.rain != 0.0) {
        SpriteOut out;
        float pixels = max(s.size * u.scale, 1.5);
        // A raindrop in the air shows as the whole streak it draws over a 1/35 s exposure, the sprite at its head;
        // a drop on the glass draws out a tail behind it as it runs, and smears back along its path over a 1/40 s
        // exposure, as a leaf does, so a fast one glides instead of hopping.
        bool glass = s.rain > 1.5;
        float speed = length(s.velocity);
        float tail = min(speed * 0.08, s.size * 0.9);
        float smear = speed * 0.024;
        float2 travel = !glass ? s.velocity * 0.028 : speed > 0.0 ? -s.velocity / speed * (tail + smear) : float2(0.0);
        float2 streak = travel * u.scale;
        // A running drop or a bead reaches past its outline into the field the glass is drawn from.
        float reach = s.rain > 1.5 && s.rain < 2.5 ? 2.2 : glass ? 1.4 : 1.0;
        float extent = max(pixels * reach + length(streak) + (glass ? 2.0 : 0.0), 2.0);
        float2 center = s.position - (glass ? -travel : travel) * 0.5;
        // A drop hanging under an edge clings at `position`; `soft` is how far along it is, as `hangingAt` reads it.
        if (s.rain > 2.5 && s.rain < 3.5) {
            float2 reach = hangingReach(s.soft) * pixels * 0.5;
            float3 shape = hangingShape(s.soft);
            extent = max(reach.x - reach.y, 2.0 * (shape.x + 1.5 * hangingFlare(s.soft)) * pixels * 0.5) + 4.0;
            center = s.position + float2(0.0, (reach.x + reach.y) * 0.5) / u.scale;
            streak = float2(s.soft * extent, 0.0);
        }
        out.position = float4((center + u.shake.xy) / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
        out.pointSize = extent;
        out.streak = streak / extent;
        out.radius = pixels / extent * 0.5;
        out.alpha = s.alpha * min(pixels / 1.5, 1.0);
        out.soft = s.soft;
        out.light = u.light.rgb;
        out.warm = 0.0;
        out.ghost = 0.0;
        out.leaf = 0.0;
        out.rain = s.rain;
        out.size = pixels;
        out.blur = glass && tail + smear > 0.0 ? smear / (tail + smear) : 0.0;
        // A drop on the glass: its outline's seed, how it has turned as it ran, how far it bulges forward, held back,
        // and how far it is squashed or stretched.
        out.lump = s.lump;
        out.turn = s.turn;
        out.tint = float4(0.0, 0.0, 0.0, s.tintAmount);
        out.turnSmear = s.turnSpeed;
        return out;
    }
    float pixels = s.size * u.scale;
    // About a 1/55 s exposure, capped so even the fastest grain stays a short smear and never reads as rain.
    float2 travel = s.velocity * 0.018;
    float smear = min(length(travel), s.size * (s.lump > 0.0 ? 1.2 : 2.2));
    float2 streak = smear > 0.25 ? normalize(travel) * smear * u.scale : float2(0.0);
    // A lump's ragged edge reaches past its nominal size.
    float reach = s.lump > 0.0 ? 1.3 : 1.0;
    float extent = max(pixels * reach + length(streak), 2.0);
    SpriteOut out;
    out.position = float4((s.position + u.shake.xy) / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
    out.pointSize = extent;
    out.streak = streak / extent;
    out.radius = pixels / extent * 0.5;
    // A streak spreads the same flake over more pixels, so each is fainter.
    out.alpha = s.alpha * min(pixels / 2.0, 1.0) * pixels / max(pixels + length(streak) * 0.6, 0.001);
    out.soft = s.soft;
    out.tint = float4(s.tintRed, s.tintGreen, s.tintBlue, s.tintAmount);
    out.light = u.light.rgb;
    out.lump = s.lump;
    out.spin = s.lump > 0.0 ? u.time * (s.lump - 0.5) * 9.0 + s.lump * 40.0 : 0.0;
    out.warm = candlelight(u, s.position);
    out.ghost = s.ghost;
    if (s.ghost > 0.0) {
        out.spin = u.time + s.ghost * 40.0;
        out.ground = (s.ground - s.position.y) / max(s.size, 0.001);
        out.eyes = s.eyes;
        out.form = s.form;
        out.size = s.size;
        out.paws = s.paws;
        out.hold = s.hold;
        out.armAngle = s.armAngle;
        out.wave = s.wave;
        out.dab = s.dab;
        out.anger = s.anger;
    }
    out.leaf = 0.0;
    out.rain = 0.0;
    return out;
}

vertex SpriteVaryings spriteVertex(uint vid [[vertex_id]],
                                   const device Sprite *sprites [[buffer(0)]],
                                   constant Uniforms &u [[buffer(1)]]) {
    return pack(sprite(vid, sprites, u));
}

/// Rain, premultiplied: a streak or splash of water in the air, or a drop on the glass.
/// A drop in the air works as a ball lens: what is above it, the lit window it hangs from, shows upside down in its
/// lower part, and what is below, darker, in its upper part; the light catches its outline only where it curves
/// away underneath, and glints near its top.
static float4 hangingAt(SpriteOut in, float2 p) {
    float radius = in.radius;
    float along = in.streak.x;
    float3 shape = hangingShape(along);
    float2 reach = hangingReach(along);
    float2 q = p / radius + float2(0.0, (reach.x + reach.y) * 0.5);
    float2 e = (q - float2(0.0, shape.z)) / shape.xy;
    float squareness = mix(2.0, 2.6, saturate(along));
    float head = (pow(pow(abs(e.x), squareness) + pow(abs(e.y), squareness), 1.0 / squareness) - 1.0) * min(shape.x, shape.y);
    // The edge itself, everything above where it clings: the drop runs into it in a smooth hollow curve, and nothing
    // of it shows above.
    float k = hangingFlare(along);
    float above = 0.05 - q.y;
    float h = saturate(0.5 + 0.5 * (above - head) / k);
    float flared = mix(above, head, h) - k * h * (1.0 - h);
    float body = max(flared, q.y - 0.05) + 1.0;
    float d = body;
    float aa = fwidth(d) * 1.2;
    float inside = 1.0 - smoothstep(1.0 - aa, 1.0, d);
    if (inside < 0.002) return float4(0.0);
    float rim = smoothstep(0.45, 1.0, body);
    float tiny = 1.0 - smoothstep(3.0, 9.0, in.size);
    float darkA = 0.07 + 0.38 * rim * (0.55 + 0.45 * saturate(-e.y)) + 0.22 * tiny;
    float crescent = (1.0 - smoothstep(0.55, 0.92, length(e))) * smoothstep(-0.05, -0.7, e.y) * smoothstep(0.75, 0.2, abs(e.x)) * 0.5;
    float glint = exp(-dot(e - float2(-0.3, 0.38), e - float2(-0.3, 0.38)) / 0.035) * 0.95;
    float sheen = smoothstep(0.7, 0.97, body) * 0.22 * mix(0.3, 1.0, smoothstep(0.2, -0.6, e.y));
    float lightA = saturate(crescent + glint + sheen);
    float3 dark = float3(0.03, 0.04, 0.06);
    float3 bright = float3(0.93, 0.96, 1.0) * in.light;
    float a = (darkA + lightA - darkA * lightA) * inside * in.alpha;
    float3 premultiplied = (dark * darkA * (1.0 - lightA) + bright * lightA) * inside * in.alpha;
    return float4(premultiplied, a);
}

/// A drop on the glass works as a little lens: darker toward its rim, most of all along its foot, where it bends the
/// light from above into a bright crescent, and a glint near its top. Its head leads, at `head`; the tail it draws out
/// behind it as it runs, `length` long along `axis`, narrows away.
/// How far a drop's outline reaches, at the angle whose cosine and sine from the way it runs are `c` and `s`: never
/// quite round, its edge held to the glass in places, bulging forward while it is held back, and squashed or stretched
/// for a moment after a jolt.
static float outline(SpriteOut in, float c, float s) {
    if (in.lump == 0.0) return 1.0;
    float a = atan2(s, c);
    float seed = in.lump * 6.2832;
    float wobble = 0.07 * cos(2.0 * a + seed * 3.0 + in.turn) + 0.045 * cos(3.0 * a + seed * 7.0 - in.turn * 1.3);
    return 1.0 + wobble + in.tint.w * max(c, 0.0) * max(c, 0.0) + in.turnSmear * cos(2.0 * a);
}

static float smoothUnion(float a, float b, float k) {
    float h = saturate(0.5 + 0.5 * (b - a) / k);
    return mix(b, a, h) - k * h * (1.0 - h);
}

/// How far out a drop on the glass `p` is, from its middle at zero to its outline at one: its head, round but for its
/// outline's quirks, and the tail it draws out behind it as it runs, `length` long along `axis`.
static float dropDistance(SpriteOut in, float2 p, float2 head, float2 axis, float length) {
    float along = length > 0.001 ? clamp(dot(p - head, axis) / length, 0.0, 1.0) : 0.0;
    float width = in.radius * mix(1.0, 0.3, along);
    float2 r = (p - head) / max(in.radius, 0.001);
    float reach = metal::length(r);
    float c = reach > 0.0 ? dot(r, -axis) / reach : 1.0;
    float s = reach > 0.0 ? (r.x * axis.y - r.y * axis.x) / reach : 0.0;
    float body = reach / outline(in, c, s);
    return along > 0.0 ? smoothUnion(body, metal::length(p - head - axis * along * length) / max(width, 0.001), 0.2) : body;
}

static float4 glassDropAt(SpriteOut in, float2 p, float2 head, float2 axis, float length) {
    float along = length > 0.001 ? clamp(dot(p - head, axis) / length, 0.0, 1.0) : 0.0;
    float width = in.radius * mix(1.0, 0.3, along);
    float d = dropDistance(in, p, head, axis, length);
    // Smoothed over a pixel, worked out from its size: it is drawn several times over in a loop.
    float aa = 1.2 / max(width / max(in.radius, 0.001) * in.size * 0.5, 0.5);
    float inside = 1.0 - smoothstep(1.0 - aa, 1.0, d);
    if (inside < 0.002) return float4(0.0);
    float2 q = (p - head) / max(in.radius, 0.001);
    float rim = smoothstep(0.45, 1.0, d);
    // A bead only a few pixels across shows mostly as its dark rim and its glint; drawn as faint as a big drop, a
    // trail of them would vanish.
    float tiny = 1.0 - smoothstep(3.0, 9.0, in.size);
    // Spray is finer still: its glint shows on a dark window, its rim hardly on a light one.
    float rimmed = in.rain > 3.5 ? 0.4 : 1.0;
    float darkA = (0.07 + 0.38 * rim * (0.55 + 0.45 * saturate(-q.y)) + 0.22 * tiny) * (1.0 - along * 0.5) * rimmed;
    float crescent = (1.0 - smoothstep(0.55, 0.92, d)) * smoothstep(-0.05, -0.7, q.y) * smoothstep(0.75, 0.2, abs(q.x)) * 0.5;
    float glint = exp(-dot(q - float2(-0.3, 0.38), q - float2(-0.3, 0.38)) / 0.035) * 0.95;
    float lightA = saturate(crescent * (1.0 - along) + glint);
    float3 dark = float3(0.03, 0.04, 0.06);
    float3 bright = float3(0.93, 0.96, 1.0) * in.light;
    float a = (darkA + lightA - darkA * lightA) * inside * in.alpha;
    float3 premultiplied = (dark * darkA * (1.0 - lightA) + bright * lightA) * inside * in.alpha;
    return float4(premultiplied, a);
}

/// The film of water a running drop leaves on the glass: all but clear, but for its edges, where it bends the light,
/// and a sheen along the side the light comes from. A piece ends square, so where one meets the next nothing doubles.
static float4 filmAt(SpriteOut in, float2 p) {
    float2 half_ = in.streak * 0.5;
    float reach = length(half_);
    float2 axis = reach > 0.0 ? half_ / reach : float2(0.0, -1.0);
    if (abs(dot(p, axis)) > reach) return float4(0.0);
    float side = dot(p, float2(-axis.y, axis.x)) / max(in.radius, 0.001);
    float d = abs(side);
    float aa = 1.2 / max(in.size * 0.5, 0.5);
    float inside = 1.0 - smoothstep(1.0 - aa, 1.0, d);
    if (inside < 0.002) return float4(0.0);
    float darkA = 0.04 + 0.16 * smoothstep(0.5, 1.0, d);
    float sheen = 0.22 * exp(-(side + 0.6) * (side + 0.6) / 0.05);
    float lightA = saturate(0.06 * (1.0 - d * d) + sheen);
    float3 dark = float3(0.03, 0.04, 0.06);
    float3 bright = float3(0.93, 0.96, 1.0) * in.light;
    float a = (darkA + lightA - darkA * lightA) * inside * in.alpha;
    float3 premultiplied = (dark * darkA * (1.0 - lightA) + bright * lightA) * inside * in.alpha;
    return float4(premultiplied, a);
}

static float4 rainAt(SpriteOut in, float2 p) {
    if (in.rain > 4.5) return filmAt(in, p);
    if (in.rain > 2.5 && in.rain < 3.5) return hangingAt(in, p);
    float2 half_ = in.streak * 0.5;
    float span = dot(half_, half_);
    if (in.rain < 1.5) {
        // Water in the air shows what is brightest around it: a bright thread against a dark backdrop, a darker one
        // against a light one. Not knowing which is behind it, a raindrop is drawn as both, a bright core in a grey
        // sheath, faint and brightest at its head.
        float t = span > 0.0 ? clamp(dot(p, half_) / span, -1.0, 1.0) : 0.0;
        float r = length(p - half_ * t) / max(in.radius, 0.001);
        float head = span > 0.0 ? 0.25 + 0.75 * pow(t * 0.5 + 0.5, 2.0) : 1.0;
        float strength = in.alpha * head;
        float sheath = (1.0 - smoothstep(mix(0.5, 0.0, in.soft), 1.15, r)) * strength;
        float core = (1.0 - smoothstep(0.0, 0.7, r)) * strength;
        float a = sheath + core - sheath * core;
        if (a < 0.002) return float4(0.0);
        float3 dark = float3(0.22, 0.26, 0.32);
        float3 bright = float3(0.86, 0.9, 0.97) * in.light;
        return float4(dark * sheath * (1.0 - core) + bright * core, a);
    }
    // A running drop or a bead is drawn with the glass, from the field.
    if (in.rain < 2.5) return float4(0.0);
    // The drop at every moment of the exposure, from where it is back to where it was, each with its tail.
    float2 axis = span > 0.0 ? half_ / sqrt(span) : float2(0.0, 1.0);
    float total = 2.0 * sqrt(span);
    float smear = total * in.blur;
    float extent = in.size / max(2.0 * in.radius, 0.001);
    // Close enough together that its glint draws a line rather than a row of dots.
    int moments = clamp(int(ceil(smear * extent / 0.75)), 1, 16);
    float4 sum = float4(0.0);
    for (int k = 0; k < moments; k++) {
        float back = moments > 1 ? float(k) / float(moments - 1) : 0.0;
        sum += glassDropAt(in, p, -half_ + axis * smear * back, axis, total - smear);
    }
    return sum / float(moments);
}

/// A running drop or a bead as a smooth bump in the field the glass is drawn from, reaching half as far again as its
/// outline: where drops come close, their bumps add up and they run together into one, as water does. The bump is the
/// field's first channel, and the bump times how big the drop is, how high the water stands, its second.
fragment half2 fieldFragment(SpriteVaryings v [[stage_in]], float2 coord [[point_coord]], constant Uniforms &u [[buffer(1)]]) {
    SpriteOut in = unpack(v);
    if (in.rain < 1.5 || in.rain > 2.5) discard_fragment();
    float2 p = float2(coord.x - 0.5, 0.5 - coord.y);
    float2 half_ = in.streak * 0.5;
    float span = dot(half_, half_);
    float2 axis = span > 0.0 ? half_ / sqrt(span) : float2(0.0, 1.0);
    float total = 2.0 * sqrt(span);
    float smear = total * in.blur;
    float extent = in.size / max(2.0 * in.radius, 0.001);
    int moments = clamp(int(ceil(smear * extent / 0.75)), 1, 16);
    float bump = 0.0;
    for (int k = 0; k < moments; k++) {
        float back = moments > 1 ? float(k) / float(moments - 1) : 0.0;
        float d = dropDistance(in, p, -half_ + axis * smear * back, axis, total - smear);
        float q = saturate(1.0 - d * d / 2.25);
        bump += q * q;
    }
    bump *= in.alpha / float(moments);
    if (bump < 0.001) discard_fragment();
    return half2(bump, bump * in.size * 0.5 / u.scale);
}

struct GlassOut {
    float4 position [[position]];
};

vertex GlassOut glassVertex(uint vid [[vertex_id]]) {
    float2 p = float2(float((vid << 1) & 2), float(vid & 2));
    GlassOut out;
    out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

/// The drops on the glass and their beads, drawn from the field they make together as Liquid Glass is drawn: all but
/// clear inside, lit along the rim on the side the light comes from and faintly on the other, a glint near the top, a
/// faint crescent of light gathered at the foot, and a soft shadow just below.
fragment float4 glassFragment(GlassOut in [[stage_in]], texture2d<half, access::read> field [[texture(0)]], constant Uniforms &u [[buffer(1)]]) {
    // The field at a lone drop's outline: a bump reaches 1.5 times as far, and (1 - 1/1.5²)² is about this.
    const float threshold = 0.3086;
    int2 size = int2(field.get_width(), field.get_height());
    int2 c = int2(in.position.xy);
    float f = float(field.read(uint2(c)).r);
    float edge = max(fwidth(f), 0.002);
    float above = float(field.read(uint2(clamp(c - int2(0, max(1, int(2.0 * u.scale + 0.5))), int2(0), size - 1))).r);
    if (max(f, above) < threshold * 0.55) discard_fragment();

    float gl = float(field.read(uint2(clamp(c - int2(1, 0), int2(0), size - 1))).g);
    float gr = float(field.read(uint2(clamp(c + int2(1, 0), int2(0), size - 1))).g);
    float gu = float(field.read(uint2(clamp(c - int2(0, 1), int2(0), size - 1))).g);
    float gd = float(field.read(uint2(clamp(c + int2(0, 1), int2(0), size - 1))).g);
    // Screen space, y down: the slope points away from the drop's crest, toward its rim.
    float2 slope = -float2(gr - gl, gd - gu) * 0.5 * u.scale * 1.1;
    float3 n = normalize(float3(slope, 1.0));
    float2 light = normalize(float2(-0.55, -0.83));
    float tilt = saturate(length(n.xy) / 0.72);
    float side = dot(n.xy, light) / 0.72;

    float mask = smoothstep(threshold - edge, threshold + edge, f);
    float shadow = smoothstep(threshold * 0.55, threshold * 1.2, above) * (1.0 - mask) * 0.1;
    float rim = smoothstep(0.62, 1.0, tilt);
    float rimLight = rim * (0.1 + 0.6 * pow(saturate(side), 1.5) + 0.3 * pow(saturate(-side), 1.5));
    float3 h = normalize(float3(light * 0.5, 0.87));
    float specular = pow(saturate(dot(n, h)), 80.0) * 0.8;
    float crescent = 0.16 * saturate(-side) * smoothstep(0.25, 0.8, tilt) * (1.0 - rim);
    // Its rim bends the darker world around it in, most of all along its foot.
    float shade = 0.04 + 0.32 * rim * rim * (0.6 + 0.4 * saturate(-side));

    float glow = (rimLight + specular + crescent + 0.01) * mask;
    float alpha = shade * mask + shadow;
    return float4(float3(0.95, 0.975, 1.0) * u.light.rgb * min(glow, 1.0), alpha);
}

static float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    float a = hash(i);
    float b = hash(i + float2(1.0, 0.0));
    float c = hash(i + float2(0.0, 1.0));
    float d = hash(i + float2(1.0, 1.0));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

static float fbm(float2 p, int octaves) {
    float sum = 0.0;
    float amplitude = 0.5;
    float total = 0.0;
    for (int i = 0; i < octaves; i++) {
        sum += amplitude * valueNoise(p);
        total += amplitude;
        p = p * 2.03 + float2(17.1, 9.3);
        amplitude *= 0.5;
    }
    return sum / total;
}

/// How much of the fog the screen would hold at a height with nothing stirring it: thickest along the very bottom,
/// thinning away the higher up, and reaching higher the more fog is asked for.
static float fogRest(float y, float level) {
    float reach = 15.0 + 30.0 * level;
    return exp(-max(y - 8.0, 0.0) / reach) * (0.7 + 0.3 * level);
}

/// The air's slow stirring of its own: the curl of a drifting noise, so it neither gathers nor thins the fog.
static float2 fogBreath(float2 p, float time) {
    float2 q = p / 340.0 + float2(time * 0.021, time * 0.013);
    float e = 0.02;
    float dy = fbm(q + float2(0.0, e), 2) - fbm(q - float2(0.0, e), 2);
    float dx = fbm(q + float2(e, 0.0), 2) - fbm(q - float2(e, 0.0), 2);
    return float2(dy, -dx) / (2.0 * e);
}

constexpr sampler fogSampler(filter::linear, address::clamp_to_edge, coord::normalized);

static float2 fogPoint(uint2 gid, constant FogUniforms &f) { return (float2(gid) + 0.5) * f.cell; }

static int2 fogClamp(int2 at, constant FogUniforms &f) { return clamp(at, int2(0), int2(f.cells) - 1); }

/// How far `p` is outside a box with rounded corners, left, bottom, right, top; negative inside.
static float fogRoundBox(float2 p, float4 box, float radius) {
    float2 extent = (box.zw - box.xy) * 0.5;
    radius = min(radius, min(extent.x, extent.y));
    float2 d = abs(p - (box.xy + box.zw) * 0.5) - (extent - radius);
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - radius;
}

/// How far `p` is outside the Dock's shelf, or a long way with no Dock out.
static float fogDockEdge(float2 p, constant FogUniforms &f) {
    return f.dock.w > f.dock.y ? fogRoundBox(p, f.dock, f.dockRadius) : 1.0e5;
}

/// Whether the cell is solid: past the screen's bottom or top. Past the sides the air flows freely. The Dock is no
/// wall: the fog lies on under it, out of sight, so its sliding in and out neither makes nor takes any.
static bool fogSolid(int2 at, constant FogUniforms &f) {
    return at.y < 0 || at.y >= int(f.cells.y);
}

/// Marks the tiles of the screen that hold any fog, one thread a tile, for the haze to be drawn over those alone.
kernel void fogTiles(texture2d<float, access::read> density [[texture(0)]], constant FogUniforms &f [[buffer(0)]],
                     device uint *tiles [[buffer(2)]], device float *sums [[buffer(3)]], uint2 gid [[thread_position_in_grid]]) {
    uint columns = uint(f.tileColumns);
    if (gid.x >= columns || gid.y >= uint(f.tileRows)) return;
    int span = int(f.tile / f.cell);
    int2 from = int2(gid) * span;
    int2 to = min(from + span, int2(f.cells));
    bool any = false;
    float sum = 0.0;
    for (int y = max(from.y - 1, 0); y < min(to.y + 1, int(f.cells.y)); y++) {
        for (int x = max(from.x - 1, 0); x < min(to.x + 1, int(f.cells.x)); x++) {
            float rho = density.read(uint2(x, y)).r;
            any = any || rho > 0.002;
            if (x >= from.x && x < to.x && y >= from.y && y < to.y) sum += rho;
        }
    }
    tiles[gid.y * columns + gid.x] = any ? 1u : 0u;
    sums[gid.y * columns + gid.x] = sum;
}

/// Adds up how much fog there is, for the next step to keep it to its budget: the Dock, the cursor and the windows
/// move the fog about, they neither make nor take any.
kernel void fogBudget(constant FogUniforms &f [[buffer(0)]], device const float *sums [[buffer(3)]], device float *budget [[buffer(4)]],
                      uint gid [[thread_position_in_grid]]) {
    if (gid != 0) return;
    int count = int(f.tileColumns) * int(f.tileRows);
    float total = 0.0;
    for (int i = 0; i < count; i++) total += sums[i];
    budget[0] = total;
}

/// How the window over `p` is being moved, if one is: the fog hangs in front of the windows, so a still window
/// leaves the air alone, and a moving one sweeps it along.
static float2 fogPush(float2 p, constant FogUniforms &f, constant float4 *windows) {
    int count = int(f.windows);
    for (int i = 0; i < count; i++) {
        float4 w = windows[2 * i];
        float2 motion = windows[2 * i + 1].xy;
        if (dot(motion, motion) > 1.0 && p.x > w.x - 12.0 && p.x < w.z + 12.0 && p.y > w.y - 12.0 && p.y < w.w + 12.0) return motion;
    }
    return float2(0.0);
}

/// Carries the air's velocity along with the air and pushes on it: the breeze the air follows, more slowly where
/// the fog is thick and heavy; the fog's weight, sinking where it is thicker; the air's own slow stirring; and the
/// cursor, which drags the air near it along. Inside a window the air moves with the window.
kernel void fogAdvect(texture2d<float, access::sample> velocity [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                      texture2d<float, access::sample> density [[texture(2)]], constant FogUniforms &f [[buffer(0)]],
                      constant float4 *windows [[buffer(1)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    if (f.fill > 0.5) { out.write(float4(0.0), gid); return; }
    float2 p = fogPoint(gid, f);
    float2 push = fogPush(p, f, windows);
    float2 v = velocity.read(gid).xy;
    float2 back = p - v * f.dt;
    float2 u = velocity.sample(fogSampler, back / f.extent).xy;
    float rho = density.sample(fogSampler, p / f.extent).r;

    float settle = 1.0 - exp(-f.dt / 9.0);
    u.x += (f.wind * (1.0 - 0.55 * saturate(rho)) - u.x) * settle;
    u.y -= 6.0 * rho * f.dt;
    u += fogBreath(p, f.time) * 2.2 * f.dt;
    float2 away = p - f.cursor;
    float reach = exp(-dot(away, away) / (2.0 * 24.0 * 24.0));
    u += (f.stir * 0.45 - u) * reach * min(1.0, f.dt * 8.0);
    if (dot(push, push) > 0.0) u += (push * 0.6 - u) * min(1.0, f.dt * 6.0);
    // The Dock sliding up spreads the fog near it out past its ends, along the ground only, the more the nearer its
    // ends. Sliding down it leaves the fog to settle back on its own: drawn in, the two sides would meet over the
    // middle and heap up there.
    float lift = clamp(f.dockMotion.y, 0.0, 400.0);
    float curling = 0.0;
    if (f.dock.z > f.dock.x) {
        float halfWidth = (f.dock.z - f.dock.x) * 0.5;
        float center = (f.dock.x + f.dock.z) * 0.5;
        float side = p.x < center ? -1.0 : 1.0;
        // Off each end the fog swept out rolls over as it runs into the still air, its bottom running outward.
        float2 eye = float2(side < 0.0 ? f.dock.x - 15.0 : f.dock.z + 15.0, 32.0);
        float2 r = p - eye;
        float roll = exp(-dot(r, r) / (2.0 * 42.0 * 42.0));
        curling = exp(-dot(r, r) / (2.0 * 90.0 * 90.0)) * saturate(lift / 60.0);
        if (lift > 5.0) {
            float along = (p.x - center) / halfWidth;
            float near = 1.0 - saturate(max(fogDockEdge(p, f), 0.0) / 60.0);
            u.x += (clamp(along, -1.0, 1.0) * lift * 0.7 - u.x) * near * min(1.0, f.dt * 10.0);
            float2 swirl = side * float2(-r.y, r.x) / 42.0 * lift * 0.9;
            u += (swirl - u) * roll * min(1.0, f.dt * 8.0);
        }
    }
    // Heavy, cold fog lies in a stable layer: it flows along the ground readily and resists being lifted. Only the
    // cursor's stirring and the rolls off the Dock's ends turn it over.
    if (u.y > 0.0) u.y *= mix(exp(-f.dt / 0.2), 1.0, max(reach, curling * 0.85));
    u *= exp(-f.dt / 3.0);
    float speed = length(u);
    if (speed > 300.0) u *= 300.0 / speed;
    out.write(float4(u, 0.0, 0.0), gid);
}

kernel void fogDivergence(texture2d<float, access::read> velocity [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                          constant FogUniforms &f [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    int2 at = int2(gid);
    float l = velocity.read(uint2(fogClamp(at + int2(-1, 0), f))).x;
    float r = velocity.read(uint2(fogClamp(at + int2(1, 0), f))).x;
    float b = at.y > 0 ? velocity.read(uint2(at + int2(0, -1))).y : 0.0;
    float t = at.y + 1 < int(f.cells.y) ? velocity.read(uint2(at + int2(0, 1))).y : 0.0;
    out.write(float4(((r - l) + (t - b)) * 0.5 / f.cell), gid);
}

/// One Jacobi sweep of the pressure, which keeps the air from gathering or thinning: next to a solid the pressure
/// is the cell's own.
kernel void fogPressure(texture2d<float, access::read> pressure [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                        texture2d<float, access::read> divergence [[texture(2)]], constant FogUniforms &f [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    int2 at = int2(gid);
    if (f.fill > 0.5 || fogSolid(at, f)) { out.write(float4(0.0), gid); return; }
    float c = pressure.read(gid).r;
    float l = fogSolid(at + int2(-1, 0), f) ? c : pressure.read(uint2(fogClamp(at + int2(-1, 0), f))).r;
    float r = fogSolid(at + int2(1, 0), f) ? c : pressure.read(uint2(fogClamp(at + int2(1, 0), f))).r;
    float b = fogSolid(at + int2(0, -1), f) ? c : pressure.read(uint2(fogClamp(at + int2(0, -1), f))).r;
    float t = fogSolid(at + int2(0, 1), f) ? c : pressure.read(uint2(fogClamp(at + int2(0, 1), f))).r;
    float d = divergence.read(gid).r;
    out.write(float4((l + r + b + t - d * f.cell * f.cell) * 0.25), gid);
}

/// Takes the pressure's push out of the velocity, keeping the air from flowing through the screen's bottom or top,
/// then carries the fog along with the air, and the coordinates its detail is drawn with, so the detail flows too.
/// Left alone, the fog comes back to its resting layer: quickly where it is thin, slowly where the air has heaped it.
kernel void fogCarry(texture2d<float, access::read> velocity [[texture(0)]], texture2d<float, access::read> pressure [[texture(1)]],
                     texture2d<float, access::write> velocityOut [[texture(2)]], texture2d<float, access::sample> density [[texture(3)]],
                     texture2d<float, access::write> densityOut [[texture(4)]], texture2d<float, access::sample> coords [[texture(5)]],
                     texture2d<float, access::write> coordsOut [[texture(6)]], constant FogUniforms &f [[buffer(0)]],
                     device const float *budget [[buffer(4)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= densityOut.get_width() || gid.y >= densityOut.get_height()) return;
    int2 at = int2(gid);
    float2 p = fogPoint(gid, f);
    float own = pressure.read(gid).r;
    bool sl = fogSolid(at + int2(-1, 0), f), sr = fogSolid(at + int2(1, 0), f);
    bool sb = fogSolid(at + int2(0, -1), f), st = fogSolid(at + int2(0, 1), f);
    float l = sl ? own : pressure.read(uint2(fogClamp(at + int2(-1, 0), f))).r;
    float r = sr ? own : pressure.read(uint2(fogClamp(at + int2(1, 0), f))).r;
    float b = sb ? own : pressure.read(uint2(fogClamp(at + int2(0, -1), f))).r;
    float t = st ? own : pressure.read(uint2(fogClamp(at + int2(0, 1), f))).r;
    float2 u = velocity.read(gid).xy - float2(r - l, t - b) * 0.5 / f.cell;
    if (sb) u.y = max(u.y, 0.0);
    if (st) u.y = min(u.y, 0.0);
    velocityOut.write(float4(u, 0.0, 0.0), gid);

    float rest = fogRest(p.y, f.level);
    if (f.fill > 0.5) {
        densityOut.write(float4(rest), gid);
        coordsOut.write(float4(0.0), gid);
        return;
    }
    float2 back = (p - u * f.dt) / f.extent;
    float rho = density.sample(fogSampler, back).r;
    // The fog spreads into the air around it a little, which softens the rolls into fog rather than smoke.
    float2 step = 1.0 / f.cells;
    float around = (density.sample(fogSampler, back + float2(step.x, 0.0)).r + density.sample(fogSampler, back - float2(step.x, 0.0)).r
                    + density.sample(fogSampler, back + float2(0.0, step.y)).r + density.sample(fogSampler, back - float2(0.0, step.y)).r) * 0.25;
    rho = mix(rho, around, 1.0 - exp(-f.dt / 2.5));
    // Heavy fog slumps back into its resting layer, as much of it as there is: what was swept aside or lifted settles
    // where it should lie, the faster the higher it was carried, without any being made or lost. Apart from that the
    // fog comes slowly back to its budget.
    float ratio = clamp(budget[0] / max(f.targetMass, 1.0), 0.5, 2.0);
    float high = saturate((p.y - 40.0) / 120.0);
    rho += (rest * ratio - rho) * (1.0 - exp(-f.dt / mix(8.0, 1.5, high)));
    rho += rest * (1.0 - ratio) * (1.0 - exp(-f.dt / 15.0));
    densityOut.write(float4(clamp(rho, 0.0, 1.5)), gid);
    // The detail's coordinates are kept as how far they have been carried from the cell, which half floats hold
    // finely enough; carried along, they shift by the step just taken.
    float4 c = coords.sample(fogSampler, back) - float4(u, u) * f.dt;
    if (f.resetA > 0.5) c.xy = 0.0;
    if (f.resetB > 0.5) c.zw = 0.0;
    coordsOut.write(c, gid);
}

/// Shades the fog from its density: billows and finer wisps drawn into it along the coordinates the air carries,
/// so they flow with it, and the fog thickening as light does through it, never quite to white.
kernel void fogShade(texture2d<float, access::sample> density [[texture(0)]], texture2d<float, access::sample> coords [[texture(1)]],
                     texture2d<float, access::write> out [[texture(2)]], constant FogUniforms &f [[buffer(0)]],
                     constant float4 *windows [[buffer(1)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    float2 p = (float2(gid) + 0.5) * f.shadeCell;
    float2 uv = p / f.extent;
    float rho = density.sample(fogSampler, uv).r;
    if (rho < 0.002) { out.write(float4(0.0), gid); return; }
    float4 c = coords.sample(fogSampler, uv) + float4(p, p);
    float billowA = fbm(c.xy / 230.0 + 3.7, 2);
    float billowB = fbm(c.zw / 230.0 + 3.7, 2);
    float wispA = fbm(c.xy / 70.0, 3);
    float wispB = fbm(c.zw / 70.0, 3);
    float billow = mix(billowA, billowB, f.phase);
    float wisp = mix(wispA, wispB, f.phase);
    float thick = rho * (0.6 + 0.8 * billow) * (0.55 + 0.9 * wisp);
    float alpha = 1.0 - exp(-thick * 1.9);
    // In front of a window the fog shows thinner, so what the window shows stays readable through it.
    int count = int(f.windows);
    float over = 0.0;
    for (int i = 0; i < count; i++) {
        over = max(over, smoothstep(6.0, -6.0, fogRoundBox(p, windows[2 * i], windows[2 * i + 1].z)));
    }
    if (f.dock.w > f.dock.y) alpha *= smoothstep(-3.0, 3.0, fogRoundBox(p, f.dock, f.dockRadius));
    out.write(float4(alpha * (1.0 - 0.45 * over)), gid);
}

/// One tile of the screen for the haze, or nothing where the tile holds no fog.
vertex GlassOut hazeVertex(uint vid [[vertex_id]], uint iid [[instance_id]], constant FogUniforms &f [[buffer(2)]],
                           device const uint *tiles [[buffer(3)]]) {
    GlassOut out;
    if (tiles[iid] == 0) { out.position = float4(-3.0, -3.0, 0.0, 1.0); return out; }
    uint columns = uint(f.tileColumns);
    float2 corner = float2(float(iid % columns), float(iid / columns)) * f.tile;
    float2 unit = float2(float((vid == 1 || vid == 2 || vid == 4) ? 1 : 0), float((vid >= 2 && vid != 3) ? 1 : 0));
    float2 p = (corner + unit * f.tile) / f.extent * 2.0 - 1.0;
    out.position = float4(p, 0.0, 1.0);
    return out;
}

/// The fog stretched over the frame, lit as the snow is, a little noise keeping its soft gradients from banding.
fragment float4 hazeFragment(GlassOut in [[stage_in]], texture2d<float> fog [[texture(0)]], constant Uniforms &u [[buffer(1)]]) {
    constexpr sampler stretched(filter::linear, address::clamp_to_edge);
    float2 at = in.position.xy / (u.viewSize * u.scale);
    at.y = 1.0 - at.y;
    float alpha = saturate(fog.sample(stretched, at).r * 0.8 * u.fog + (hash(in.position.xy) - 0.5) / 255.0);
    return float4(float3(0.87, 0.9, 0.94) * u.light.rgb * alpha, alpha);
}

fragment float4 spriteFragment(SpriteVaryings v [[stage_in]], float2 coord [[point_coord]], constant Uniforms &u [[buffer(1)]]) {
    SpriteOut in = unpack(v);
    // Point coordinates run down the screen; velocities run up.
    float2 p = float2(coord.x - 0.5, 0.5 - coord.y);
    if (in.rain != 0.0) {
        float4 water = rainAt(in, p);
        if (water.a < 0.002) discard_fragment();
        return water;
    }
    if (in.leaf != 0.0) {
        // The leaf over the exposure, from where it was to where it is now, turning and tumbling on the way.
        int n = int(in.samples);
        float4 sum = float4(0.0);
        for (int k = 0; k < n; k++) {
            float along = (float(k) + 0.5) / float(n) - 0.5;
            float back = along - 0.5;
            sum += leafAt(p * in.reach - in.streak * along, in.leaf, in.turn + in.turnSmear * back,
                          clamp(in.flip + in.flipSmear * back, -1.0, 1.0), in.alpha, in.light, in.warm, in.petal, in.tint.a, in.armAngle,
                          in.flipSmear > 0.0 ? -1.0 : 1.0);
        }
        sum /= float(n);
        if (sum.a < 0.002) discard_fragment();
        return sum;
    }
    if (in.ghost > 0.0) {
        // Snow from the drift heaps up and takes the ghost's shape: a sheet over a tall round head that flares
        // into swaying folds and runs into the drift through a skirt of snow.
        float t = in.spin;
        float heap = 0.3 * smoothstep(0.0, 0.5, in.form);
        float shaped = smoothstep(0.4, 1.0, in.form);
        // A wave passing through its middle bobs it up and down; a dab ducks it a little.
        float2 q = float2(p.x - sin(t * 1.2 + p.y * 3.5) * 0.02 * (0.22 - p.y) * shaped, p.y - in.wave * 0.025 * sin(t * 6.0));
        q += in.dab * float2(0.015, 0.02);
        // A cross one shakes with rage, and throws its whole body into a throw: back as it winds up, forward as it lets go.
        q.x += in.anger * shaped * 0.01 * sin(t * 57.0);
        float lean = in.anger * in.hold * clamp((in.armAngle - 0.5) / 1.25, -0.6, 1.0);
        q.x += lean * 0.14 * max(q.y - in.ground, 0.0);
        float side = 0.17 + pow(max(0.22 - q.y, 0.0), 1.3) * 0.35;
        float sheet = q.y > 0.22 ? 0.17 - length(q - float2(0.0, 0.22)) : side - abs(q.x);
        float skirt = in.ground + 0.07 * smoothstep(0.45, 0.0, abs(p.x)) - p.y;
        float blend = max(0.05 - abs(sheet - skirt), 0.0) / 0.05;
        float formed = max(sheet, skirt) + blend * blend * 0.05 * 0.25;
        // Paws hang tucked into its sides until it throws them up to say boo, holds one out for a sign or a throw,
        // spreads both for a wave that runs in at one paw, through its shoulders and out at the other, or dabs:
        // one paw flung up and out, the other bent across its face.
        float cover = 0.0;
        for (float hand = -1.0; hand <= 1.0; hand += 2.0) {
            float up = max(max(in.paws, in.wave), in.dab);
            float angle = mix(-1.35, 0.6 + 0.12 * sin(t * 9.0 + hand), in.paws);
            if (hand > 0.0) {
                angle = mix(angle, in.armAngle, in.hold);
                up = max(up, in.hold);
            }
            float2 joint = float2(hand * 0.17, 0.1);
            for (int k = 1; k <= 3; k++) {
                float2 straight = float2(hand * 0.17, 0.1) + float2(hand * cos(angle), sin(angle)) * (0.057 * float(k));
                float x = hand * (0.17 + 0.07 * float(k));
                float2 next = mix(straight, float2(x, 0.12 + 0.045 * sin(t * 6.0 - x * 12.0)), in.wave);
                float2 dabbed = hand > 0.0 ? float2(0.17, 0.1) + float2(cos(0.75), sin(0.75)) * (0.06 * float(k))
                    : k == 1 ? float2(-0.1, 0.17) : k == 2 ? float2(-0.02, 0.24) : float2(0.07, 0.3);
                next = mix(next, dabbed, in.dab);
                float2 bone = next - joint;
                float along = saturate(dot(q - joint, bone) / max(dot(bone, bone), 1e-5));
                float radius = 0.045 * (0.4 + 0.6 * up) * (1.0 - 0.08 * float(k - 1) - 0.08 * along);
                float paw = radius - length(q - joint - bone * along);
                if (hand < 0.0) cover = max(cover, smoothstep(-0.005, 0.005, paw) * in.dab);
                float join = max(0.03 - abs(formed - paw), 0.0) / 0.03;
                formed = max(formed, paw) + join * join * 0.03 * 0.25;
                joint = next;
            }
        }
        float inside = mix(in.ground + heap * smoothstep(0.34, 0.0, abs(p.x)) - p.y, formed, shaped);
        // Its middle reaches down into the drift, hiding the drift's bright edge where the two meet, and fades out
        // lower down and to the sides.
        float under = in.ground - p.y;
        float sunk = (1.0 - smoothstep(0.05, 0.11, under)) * smoothstep(0.45, 0.25, abs(p.x));
        float a = smoothstep(0.0, 0.02, inside) * max(1.0 - smoothstep(-0.015, 0.0, under), sunk);
        if (a < 0.002) discard_fragment();

        // Lit as the drifts are: bright at its surface, shaded deeper in and on the sides turned from the light.
        float depth = max(inside, 0.0) * in.size;
        float2 slope = float2(dfdx(inside), -dfdy(inside));
        float lit = length(slope) > 0.0 ? dot(normalize(-slope), normalize(float2(-0.5, 1.0))) : 1.0;
        float folds = (0.5 + 0.5 * sin(q.x / side * 7.5 + sin(q.y * 5.0 + t * 0.9) * 0.8)) * smoothstep(0.18, -0.2, q.y) * shaped;
        float shade = (1.0 - exp(-depth / 30.0)) * 0.32 + (1.0 - lit) * 0.6 * exp(-depth / 5.0) + folds * 0.18;
        float3 shadow = mix(float3(0.72, 0.78, 0.88), u.shadowTint.rgb, u.shadowTint.a);
        float3 surface = mix(float3(0.925, 0.94, 0.965), min(u.shadowTint.rgb * 1.18, float3(1.0)), u.shadowTint.a * 0.2);
        float3 color = mix(surface, shadow, saturate(shade));
        color = mix(color, float3(0.975, 0.982, 0.995), exp(-depth * 0.9) * 0.6);
        // Down in the drift it takes on the drift's own colour at that depth, so no seam shows where it fades.
        float below = max(under, 0.0) * in.size;
        float3 drift = mix(surface, shadow, saturate((1.0 - exp(-below / 30.0)) * 0.32 + 0.064 * exp(-below / 5.0)));
        color = mix(color, mix(drift, float3(0.975, 0.982, 0.995), exp(-below * 0.9) * 0.6), smoothstep(1.0, 4.0, below));
        if (u.autumn > 0.5) {
            float2 world = float2(in.position.x / u.scale, u.viewSize.y - in.position.y / u.scale);
            color = litter(world, u.blossom, u.wilt) * (1.0 - saturate(shade) * 0.6);
        }
        color += (hash(floor(in.position.xy)) - 0.5) * 0.02;
        float glint = u.autumn > 0.5 ? 0.0 : hash(floor(in.position.xy * 0.5) + 31.7);
        if (glint > 0.992) {
            float twinkle = pow(saturate(sin(u.time * (0.6 + glint * 1.8) + glint * 90.0)), 28.0);
            color = mix(color, float3(1.0), twinkle * exp(-depth / 7.0));
        }
        color *= u.autumn > 0.5 ? mix(float3(1.0), u.light.rgb, 0.4) : u.light.rgb;
        color = mix(color, u.rim.rgb, u.rim.a * exp(-depth / 2.5) * (1.0 - u.autumn));
        color = mix(color, candle, in.warm * (0.35 + 0.65 * exp(-depth / 14.0)) * 0.55);

        // Two dark hollows for eyes, blinking now and then; a cross one glares under brows slanting down inward.
        float blink = step(fract(t * 0.29 + in.ghost * 7.0), 0.035) * (1.0 - in.anger);
        float2 eye = float2(0.03, 0.042 * (1.0 - 0.85 * blink));
        float eyes = 0.0;
        for (float s = -1.0; s <= 1.0; s += 2.0) {
            float2 e = q - float2(s * 0.065, 0.24);
            float glare = mix(1.0, smoothstep(0.004, -0.004, e.y - (0.006 + 0.7 * s * e.x)), in.anger);
            eyes = max(eyes, (1.0 - smoothstep(0.75, 1.0, length(e / eye))) * glare);
            float2 from = float2(s * 0.02, 0.266), to = float2(s * 0.105, 0.302);
            float2 brow = to - from;
            float along = saturate(dot(q - from, brow) / dot(brow, brow));
            eyes = max(eyes, (1.0 - smoothstep(0.008, 0.013, length(q - from - brow * along))) * in.anger);
        }
        // Embers glowing in its eyes, and a toothy scowl.
        float embers = 0.0;
        for (float s = -1.0; s <= 1.0; s += 2.0) {
            embers = max(embers, 1.0 - smoothstep(0.008, 0.016, length(q - float2(s * 0.062, 0.232))));
        }
        float2 m = q - float2(0.0, 0.152);
        float scowl = (1.0 - smoothstep(0.0, 0.006, max(abs(m.x) - 0.05, abs(m.y) - 0.016 - 0.006 * cos(m.x * 20.0)))) * in.anger;
        float teeth = step(0.016 - 0.016 * abs(fract(m.x * 25.0) * 2.0 - 1.0), m.y + 0.004) + step(m.y - 0.004, -0.016 + 0.016 * abs(fract(m.x * 25.0 + 0.5) * 2.0 - 1.0));
        eyes = max(eyes, scowl * (1.0 - saturate(teeth)));
        eyes *= in.eyes * (1.0 - cover);
        embers *= in.anger * in.eyes;
        float mouth = in.paws > 0.05 ? 1.0 - smoothstep(0.75, 1.0, length((q - float2(0.0, 0.135)) / (float2(0.026, 0.036) * in.paws))) : 0.0;
        color = mix(color, float3(0.06, 0.06, 0.09), max(eyes, mouth * in.eyes));
        color = mix(color, float3(1.0, 0.38, 0.1) * (0.85 + 0.15 * sin(t * 13.0)), embers);
        return float4(color * a, a);
    }
    float2 half_ = in.streak * 0.5;
    float span = dot(half_, half_);
    float t = span > 0.0 ? clamp(dot(p, half_) / span, -1.0, 1.0) : 0.0;
    float2 d = p - half_ * t;
    float r = length(d) / max(in.radius, 0.001);
    float shading = 0.0;
    if (in.lump > 0.0) {
        float angle = atan2(d.y, d.x) + in.spin;
        r /= 1.0 + 0.14 * sin(3.0 * angle) + 0.08 * sin(5.0 * angle + in.lump * 21.0) + 0.05 * sin(2.0 * angle + in.lump * 9.0);
        shading = saturate(dot(d / max(in.radius, 0.001), float2(0.45, -0.6))) * 0.4;
    }
    // Brighter at the head, where the flake is now, than at the tail, where it was.
    float head = span > 0.0 ? 0.15 + 0.85 * pow(t * 0.5 + 0.5, 1.5) : 1.0;
    float a = (1.0 - smoothstep(mix(0.6, 0.0, in.soft), 1.0, r)) * in.alpha * head;
    if (a < 0.002) discard_fragment();
    float3 core = float3(0.965, 0.975, 0.995);
    float3 rim = float3(0.62, 0.67, 0.77);
    float3 color = mix(core, rim, saturate(smoothstep(0.35, 1.0, r) * 0.65 + shading));
    color = mix(color, in.tint.rgb, in.tint.a) * in.light;
    color = mix(color, candle, in.warm * 0.7);
    a = min(1.0, a * (1.0 + in.warm * 0.8));
    return float4(color * a, a);
}

struct PileOut {
    float4 position [[position]];
    float2 point;
};

vertex PileOut pileVertex(uint vid [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
    float2 corner = float2(float(vid & 1), float(vid >> 1));
    float2 p = float2(corner.x * float(u.columnCount) * u.columnWidth, mix(u.pileBottom, u.pileTop, corner.y));
    PileOut out;
    out.position = float4((p + u.origin + u.shake.xy) / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
    out.point = p;
    return out;
}

static float heightAt(const device float *h, constant Uniforms &u, float x) {
    float f = x / u.columnWidth - 0.5;
    float base = floor(f);
    int i = clamp(int(base), 0, u.columnCount - 1);
    int j = min(i + 1, u.columnCount - 1);
    return mix(h[i], h[j], saturate(f - base));
}

fragment float4 pileFragment(PileOut in [[stage_in]],
                             const device float *heights [[buffer(0)]],
                             constant Uniforms &u [[buffer(1)]],
                             constant float4 *occluders [[buffer(2)]]) {
    float2 world = in.point + u.origin;
    for (int k = 0; k < u.occluderCount; k++) {
        float4 o = occluders[k];
        if (world.x >= o.x && world.x < o.z && world.y >= o.y && world.y < o.w) discard_fragment();
    }

    float x = in.point.x;
    // Where along the heap itself: it stays put as the window's left edge is dragged under it.
    float2 grain = float2(x - u.shake.z, in.point.y);
    float level = heightAt(heights, u, x);
    float bed = heightAt(heights + u.columnCount, u, x);
    // How much of the heap is leaves, and how much of those petals: snow and leaves fallen together lie mixed.
    float leaves = heightAt(heights + 2 * u.columnCount, u, x);
    float petals = heightAt(heights + 3 * u.columnCount, u, x);
    // The leaves on top are drawn one by one, the heap under them as a mass with a ragged top; a leaf or two lie on their own.
    if (leaves > 0.0) {
        level -= 2.5 * leaves;
        level += (noise(grain.x * 0.4) - 0.5) * 2.4 * saturate((level - bed) / 4.0) * leaves;
    }
    float depth = level - in.point.y;
    float coverage = saturate(depth * u.scale + 0.5)
        * saturate((in.point.y - bed) * u.scale + 0.5)
        * saturate((level - bed) / 0.75);
    if (coverage <= 0.0) discard_fragment();

    float slope = (heightAt(heights, u, x + 2.0) - heightAt(heights, u, x - 2.0)) * 0.25;
    float light = dot(normalize(float2(-slope, 1.0)), normalize(float2(-0.5, 1.0)));

    float3 color = float3(0.0);
    if (leaves < 1.0) {
        float3 shadow = mix(float3(0.72, 0.78, 0.88), u.shadowTint.rgb, u.shadowTint.a);
        float3 surface = mix(float3(0.925, 0.94, 0.965), min(u.shadowTint.rgb * 1.18, float3(1.0)), u.shadowTint.a * 0.2);
        float shade = (1.0 - exp(-depth / 30.0)) * 0.32 + (1.0 - light) * 0.6 * exp(-depth / 5.0);
        color = mix(surface, shadow, saturate(shade));
        color = mix(color, float3(0.975, 0.982, 0.995), exp(-depth * 0.9) * 0.6);
        color += (hash(floor(in.position.xy)) - 0.5) * 0.02;

        float seed = hash(floor(in.position.xy * 0.5) + 31.7);
        if (seed > 0.992) {
            float twinkle = pow(saturate(sin(u.time * (0.6 + seed * 1.8) + seed * 90.0)), 28.0);
            color = mix(color, float3(1.0), twinkle * exp(-depth / 7.0));
        }
    }
    // Where leaves are, a leaf shows where one lies; mostly leaves, the gaps between them are the heap's shadow too.
    float leafy = 0.0;
    if (leaves > 0.0) {
        float4 litter = litterAt(grain, petals, u.wilt, leaves);
        leafy = max(litter.a, smoothstep(0.55, 0.95, leaves));
        // Deeper in the heap the leaves lie in shadow.
        float3 deep = mix(float3(0.62, 0.54, 0.5), float3(0.8, 0.66, 0.72), petals);
        float3 leaf = mix(litter.rgb, litter.rgb * deep, saturate(1.0 - exp(-depth / 18.0)) * 0.6) * (0.84 + 0.2 * light);
        color = mix(color, leaf, leafy);
    }

    // Night dims fallen leaves without draining their colour.
    color *= mix(u.light.rgb, mix(float3(1.0), u.light.rgb, 0.4), leafy);
    color = mix(color, u.rim.rgb, u.rim.a * exp(-depth / 2.5) * (1.0 - leafy));
    color = mix(color, candle, candlelight(u, world) * (0.35 + 0.65 * exp(-depth / 14.0)) * 0.55);
    return float4(color * coverage, coverage);
}

struct SignUniforms {
    float2 anchor;
    float2 size;
    float angle;
    float ground;
};

struct SignOut {
    float4 position [[position]];
    float2 uv;
    float2 world;
};

vertex SignOut signVertex(uint vid [[vertex_id]], constant SignUniforms &s [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
    float2 corner = float2(float(vid & 1), float(vid >> 1));
    float2 local = float2((corner.x - 0.5) * s.size.x, corner.y * s.size.y);
    float2 world = s.anchor + float2(local.x * cos(s.angle) - local.y * sin(s.angle), local.x * sin(s.angle) + local.y * cos(s.angle));
    SignOut out;
    out.position = float4((world + u.shake.xy) / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(corner.x, 1.0 - corner.y);
    out.world = world;
    return out;
}

fragment float4 signFragment(SignOut in [[stage_in]], texture2d<float> picture [[texture(0)]],
                             constant SignUniforms &s [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float4 color = picture.sample(linear, in.uv);
    // It comes up out of the snow: nothing shows below the drift's surface.
    color *= smoothstep(s.ground - 1.0, s.ground + 1.0, in.world.y);
    // The moonlight only half dims it, so it stays orange.
    color.rgb *= mix(float3(1.0), u.light.rgb, 0.5);
    color.rgb = mix(color.rgb, candle * color.a, candlelight(u, in.world) * 0.3);
    return color;
}

struct PumpkinUniforms {
    float2 anchor;
    float width;
    float seed;
};

struct PumpkinOut {
    float4 position [[position]];
    float2 uv;
    float2 world;
};

constant float2 pumpkinShape = float2(1.0, 0.82);
constant float2 pumpkinCandle = float2(0.5, 0.45);

/// A quad reaching past the pumpkin on every side but the bottom, for its glow.
vertex PumpkinOut pumpkinVertex(uint vid [[vertex_id]], constant PumpkinUniforms &p [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
    float2 corner = float2(float(vid & 1), float(vid >> 1));
    float2 uv = float2(mix(-0.6, 1.6, corner.x), mix(0.0, 1.8, corner.y));
    float2 world = p.anchor + (uv - float2(0.5, 0.0)) * pumpkinShape * p.width;
    PumpkinOut out;
    out.position = float4((world + u.shake.xy) / u.viewSize * 2.0 - 1.0, 0.0, 1.0);
    out.uv = float2(uv.x, 1.0 - uv.y);
    out.world = world;
    return out;
}

fragment float4 pumpkinFragment(PumpkinOut in [[stage_in]], texture2d<float> shell [[texture(0)]], texture2d<float> face [[texture(1)]],
                                constant PumpkinUniforms &p [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
    constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_zero);
    float flame = flicker(u.time, p.seed + 1.0);
    float4 body = shell.sample(smooth, in.uv);
    float4 fire = face.sample(smooth, in.uv);
    body.rgb *= mix(float3(1.0), u.light.rgb, 0.5);
    fire.rgb *= 0.8 + 0.25 * flame;
    float4 color = fire + body * (1.0 - fire.a);
    // At night it glows into the dark around it.
    float2 d = (in.world - (p.anchor + (pumpkinCandle - float2(0.5, 0.0)) * pumpkinShape * p.width)) / (p.width * 0.45);
    float halo = u.lantern.w * 0.3 * flame * exp(-dot(d, d));
    return color + float4(candle * halo, halo) * (1.0 - color.a);
}
"""
