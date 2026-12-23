let fogShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct FogUniforms {
    /// The banks from the farthest to the nearest: how near each hangs, the height of the ground under it in points,
    /// how high it reaches over that, and how many points of it a tile of the noise covers.
    float4 banks[4];
    /// How thick each bank is.
    float4 thickness;
    float4 light;
    /// The colour of the farthest the picture shows; in w, how much of it there is, zero with no picture.
    float4 haze;
    float2 size;
    /// How far the wind has carried the fog, in points.
    float2 drift;
    float time;
    /// How far the fog has come in, and how opaque it shows.
    float presence;
    float shown;
    /// How much of the air's stirring shows, zero while it is still.
    float flow;
    /// The span of nearness of the things in the picture, and what is under it is the sky.
    float2 span;
    float sky;
    float amount;
    /// The light along the bottom of the picture, which the mist in front takes on.
    float4 tone;
};

struct AirUniforms {
    float2 size;
    float2 cells;
    /// The cursor's way over the step, from and to, and how fast it goes.
    float4 stroke;
    float2 stir;
    float cell;
    float dt;
    float wind;
    float pushes;
    float2 padding;
};

struct LedgeUniforms {
    /// The window's frame: left, bottom, right, top.
    float4 frame;
    float radius;
    float strength;
    float seed;
    float padding;
};

constexpr sampler clamped(filter::linear, address::clamp_to_edge);
constexpr sampler tiled(filter::linear, mip_filter::linear, address::repeat);

// MARK: - The noise

static uint scramble(uint x) {
    x ^= x >> 16; x *= 0x7feb352du;
    x ^= x >> 15; x *= 0x846ca68bu;
    return x ^ (x >> 16);
}

static float2 random2(int2 cell, int period, uint seed) {
    uint2 c = uint2((cell % period + period) % period);
    uint h = scramble(c.x + scramble(c.y + scramble(seed)));
    return float2(float(h & 0xffffu), float(h >> 16)) / 65535.0;
}

static float gradientNoise(float2 p, int period, uint seed) {
    int2 i = int2(floor(p));
    float2 f = fract(p);
    float2 w = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    float v[4];
    for (int k = 0; k < 4; k++) {
        int2 corner = int2(k & 1, k >> 1);
        float a = random2(i + corner, period, seed).x * 2.0 * M_PI_F;
        v[k] = dot(float2(cos(a), sin(a)), f - float2(corner));
    }
    return mix(mix(v[0], v[1], w.x), mix(v[2], v[3], w.x), w.y);
}

/// How near the nearest of the points scattered one to a cell is: round puffs.
static float puffs(float2 p, int period, uint seed) {
    int2 i = int2(floor(p));
    float2 f = fract(p);
    float nearest = 1.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 d = float2(x, y) + random2(i + int2(x, y), period, seed) - f;
            nearest = min(nearest, dot(d, d));
        }
    }
    return 1.0 - sqrt(nearest);
}

/// A tile of fog seen from the side: slow billows, folded by a slower noise, with rounder puffs in them.
static float billow(float2 uv, uint seed) {
    float2 fold = float2(gradientNoise(uv * 3.0, 3, seed + 11u), gradientNoise(uv * 3.0, 3, seed + 12u));
    float2 p = uv + fold * 0.09;
    float sum = 0.0, amplitude = 0.55;
    int period = 4;
    for (int octave = 0; octave < 6; octave++) {
        sum += amplitude * gradientNoise(p * float(period), period, seed + uint(octave));
        amplitude *= 0.52;
        period *= 2;
    }
    float round = puffs(p * 5.0, 5, seed + 21u) * 0.6 + puffs(p * 11.0, 11, seed + 22u) * 0.4;
    return saturate(0.42 + sum * 1.05 + (round - 0.55) * 0.42);
}

/// Two tiles of fog in one texture, each with how much of the light from above comes through to every spot of it:
/// worked out once, as the shaders are built.
kernel void fogBake(texture2d<float, access::write> out [[texture(0)]], uint2 gid [[thread_position_in_grid]]) {
    float size = float(out.get_width());
    float2 uv = (float2(gid) + 0.5) / size;
    float4 value;
    for (uint tile = 0; tile < 2; tile++) {
        uint seed = 100u * (tile + 1u);
        float here = billow(uv, seed);
        float over = 0.0;
        for (int k = 1; k <= 5; k++) {
            float far = float(k) * float(k) * 0.0045;
            over += max(billow(uv + float2(-0.35, 1.0) * far, seed) - 0.3, 0.0) * (1.0 - float(k) / 7.0);
        }
        value[2 * tile] = here;
        value[2 * tile + 1] = saturate(exp(-over * 1.5) * 1.35 - 0.12);
    }
    // Noise under the last bit keeps eight of them from showing as contours.
    float2 grain = random2(int2(gid), 4096, 7u) + random2(int2(gid), 4096, 8u) - 1.0;
    out.write(value + float4(grain, grain.yx) * 0.5 / 255.0, gid);
}

// MARK: - The air

/// The air on its grid: how fast it goes, how far it has carried the fog from where it would hang (xy) and how much
/// fog is left there (z). It is only worked out while something stirs it.
static float2 cellCenter(uint2 gid, constant AirUniforms &a) { return (float2(gid) + 0.5) * a.cell; }

static float2 airAt(texture2d<float, access::read> air, int2 at) {
    int2 last = int2(air.get_width(), air.get_height()) - 1;
    return air.read(uint2(clamp(at, int2(0), last))).xy;
}

static float curlAt(texture2d<float, access::read> air, int2 at) {
    return 0.5 * ((airAt(air, at + int2(1, 0)).y - airAt(air, at - int2(1, 0)).y) - (airAt(air, at + int2(0, 1)).x - airAt(air, at - int2(0, 1)).x));
}

static float besideStroke(float2 p, float4 stroke) {
    float2 along = stroke.zw - stroke.xy, from = p - stroke.xy;
    float t = saturate(dot(from, along) / max(dot(along, along), 0.001));
    return length(from - along * t);
}

static float outsideBox(float2 p, float4 box, float radius) {
    float2 extent = (box.zw - box.xy) * 0.5;
    radius = min(radius, min(extent.x, extent.y));
    float2 d = abs(p - (box.xy + box.zw) * 0.5) - (extent - radius);
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0) - radius;
}

/// Swirls are kept from blurring away on the coarse grid, then the cursor and the windows on the move drag the air
/// along with them.
kernel void fogForce(texture2d<float, access::read> air [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                     constant AirUniforms &a [[buffer(0)]], constant float4 *pushes [[buffer(1)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    int2 at = int2(gid);
    float2 p = cellCenter(gid, a);
    float2 u = air.read(gid).xy;
    float curl = curlAt(air, at);
    float2 slope = float2(abs(curlAt(air, at + int2(1, 0))) - abs(curlAt(air, at - int2(1, 0))),
                          abs(curlAt(air, at + int2(0, 1))) - abs(curlAt(air, at - int2(0, 1))));
    float steep = length(slope);
    if (steep > 0.01) u += float2(slope.y, -slope.x) / steep * curl * min(6.0 * a.dt, 0.35);
    float away = besideStroke(p, a.stroke);
    u += (a.stir - u) * exp(-away * away / (2.0 * 26.0 * 26.0)) * min(1.0, a.dt * 16.0) * step(1.0, dot(a.stir, a.stir));
    for (int k = 0; k < int(a.pushes); k++) {
        float edge = outsideBox(p, pushes[2 * k], 12.0);
        u += (pushes[2 * k + 1].xy * 0.75 - u) * smoothstep(26.0, 0.0, edge) * min(1.0, a.dt * 12.0);
    }
    float speed = length(u);
    out.write(float4(speed > 700.0 ? u * 700.0 / speed : u, 0.0, 0.0), gid);
}

kernel void fogDivergence(texture2d<float, access::read> air [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    int2 at = int2(gid);
    float d = airAt(air, at + int2(1, 0)).x - airAt(air, at - int2(1, 0)).x + airAt(air, at + int2(0, 1)).y - airAt(air, at - int2(0, 1)).y;
    out.write(float4(0.5 * d), gid);
}

/// One sweep toward the pressure that keeps the air from piling up; it is what turns a push into a pair of swirls.
kernel void fogPressure(texture2d<float, access::read> pressure [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                        texture2d<float, access::read> divergence [[texture(2)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    int2 at = int2(gid);
    float around = airAt(pressure, at + int2(1, 0)).x + airAt(pressure, at - int2(1, 0)).x + airAt(pressure, at + int2(0, 1)).x + airAt(pressure, at - int2(0, 1)).x;
    out.write(float4((around - divergence.read(gid).x) * 0.25), gid);
}

/// Takes the pressure's push out of the air, and carries the air and the fog in it along. The fog swept aside closes in
/// again, and what was carried off drifts back to where it hung.
kernel void fogCarry(texture2d<float, access::sample> air [[texture(0)]], texture2d<float, access::read> pressure [[texture(1)]],
                     texture2d<float, access::write> airOut [[texture(2)]], texture2d<float, access::sample> fog [[texture(3)]],
                     texture2d<float, access::write> fogOut [[texture(4)]], constant AirUniforms &a [[buffer(0)]],
                     constant float4 *pushes [[buffer(1)]], uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= airOut.get_width() || gid.y >= airOut.get_height()) return;
    int2 at = int2(gid);
    float2 p = cellCenter(gid, a);
    float2 extent = a.cells * a.cell;
    float2 slope = 0.5 * float2(airAt(pressure, at + int2(1, 0)).x - airAt(pressure, at - int2(1, 0)).x,
                                airAt(pressure, at + int2(0, 1)).x - airAt(pressure, at - int2(0, 1)).x);
    float2 u = air.sample(clamped, p / extent).xy - slope;
    float2 back = (p - u * a.dt) / extent;
    float2 carried = air.sample(clamped, back).xy - slope;
    airOut.write(float4(carried * exp(-a.dt / 1.5), 0.0, 0.0), gid);

    // Spreading a little into the air around, the fog folds into soft swirls rather than hard creases.
    float2 cell = 1.0 / a.cells;
    float3 around = 0.25 * (fog.sample(clamped, back + float2(cell.x, 0.0)).xyz + fog.sample(clamped, back - float2(cell.x, 0.0)).xyz
                            + fog.sample(clamped, back + float2(0.0, cell.y)).xyz + fog.sample(clamped, back - float2(0.0, cell.y)).xyz);
    float3 state = mix(fog.sample(clamped, back).xyz, around, 1.0 - exp(-a.dt * 9.0));
    state.xy = (state.xy + u * a.dt) * exp(-a.dt / 4.5);
    float2 offset = state.xy;
    float far = length(offset);
    if (far > 150.0) state.xy *= 150.0 / far;
    // A quick stroke cuts a clear path and heaps the fog up along its sides.
    float quick = saturate(length(a.stir) / 260.0);
    float away = besideStroke(p, a.stroke);
    float path = exp(-away * away / (2.0 * 24.0 * 24.0));
    float sides = exp(-(away - 62.0) * (away - 62.0) / (2.0 * 20.0 * 20.0));
    state.z += (sides * 0.55 * (1.5 - state.z) - path * 1.0 * state.z) * quick * min(1.0, a.dt * 9.0);
    for (int k = 0; k < int(a.pushes); k++) {
        float quicker = saturate(length(pushes[2 * k + 1].xy) / 500.0);
        float edge = outsideBox(p, pushes[2 * k], 12.0), heap = pushes[2 * k + 1].z;
        state.z -= smoothstep(20.0, 0.0, edge) * state.z * max(quicker * min(1.0, a.dt * 5.0), step(heap, -0.5) * min(1.0, a.dt * 14.0));
        // Pushed out of the way it gathers in a roll around.
        if (heap > 0.0) state.z += smoothstep(90.0, 20.0, edge) * smoothstep(-6.0, 10.0, edge) * max(1.8 - state.z, 0.0) * heap * min(1.0, a.dt * 10.0);
    }
    state.z = 1.0 + (state.z - 1.0) * exp(-a.dt / 3.2);
    fogOut.write(float4(state, 0.0), gid);
}

// MARK: - The fog in the picture

struct FogOut {
    float4 position [[position]];
    /// In points from the screen's bottom left.
    float2 point;
};

/// A part of the screen, in points: left, bottom, right, top.
vertex FogOut fogVertex(uint vid [[vertex_id]], constant FogUniforms &f [[buffer(0)]], constant float4 &rect [[buffer(1)]]) {
    float2 corner = float2(vid & 1, vid >> 1);
    FogOut out;
    out.point = mix(rect.xy, rect.zw, corner);
    out.position = float4(out.point / f.size * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

/// The fog comes in from both sides, a ragged front of it, and leaves thinning everywhere.
static float arrived(float2 p, float ragged, constant FogUniforms &f) {
    float inward = 1.0 - abs(p.x / f.size.x * 2.0 - 1.0);
    return smoothstep(0.0, 0.55, f.presence * 1.75 - inward * 0.9 - (1.0 - ragged) * 0.3) * smoothstep(0.0, 0.3, f.presence);
}

struct Banks {
    /// How much fog each bank puts in the way.
    float4 depth [[color(0)]];
    /// How much light reaches it.
    float4 lit [[color(1)]];
};

/// The four banks of fog, one behind another, each as if nothing stood before it: at a quarter of the screen's points,
/// as no billow is finer. The two tiles of the noise slide over each other, so the billows form and come apart.
fragment Banks fogBanks(FogOut in [[stage_in]], constant FogUniforms &f [[buffer(0)]], texture2d<float> noise [[texture(0)]],
                        texture2d<float> air [[texture(1)]]) {
    float2 p = in.point;
    float3 state = f.flow > 0.0 ? mix(float3(0.0, 0.0, 1.0), air.sample(clamped, p / f.size).xyz, f.flow) : float3(0.0, 0.0, 1.0);
    Banks out;
    for (int k = 0; k < 4; k++) {
        float4 bank = f.banks[k];
        float near = bank.x;
        float2 q = p - state.xy * (0.35 + 0.65 * near) - f.drift * (0.25 + 0.75 * near);
        // Well over its tops there is none of it.
        // What the air has carried up or down takes the fog's tops along.
        float over = (p.y - state.y * 0.8 * (0.35 + 0.65 * near) - bank.y) / bank.z;
        if (over > 3.6 || over < -7.5) { out.depth[k] = 0.0; out.lit[k] = 1.0; continue; }
        q = q / bank.w * float2(0.62, 1.0) + float2(0.37, 0.61) * float(k);
        float detail = max(log2(1300.0 / bank.w), 0.0);
        float t = f.time * (0.0035 + 0.0025 * near);
        float2 a = noise.sample(tiled, q + float2(t, t * 0.35), level(detail)).rg;
        float2 b = noise.sample(tiled, q * 1.13 + float2(-t * 0.8, t * 0.5) + 0.43, level(detail)).ba;
        float fine = noise.sample(tiled, q * 3.6 + float2(-t * 2.2, t * 1.6), level(detail + 1.5)).r;
        float n = (a.x + b.x) * 0.5 + (fine - 0.42) * 0.22;
        // Its top is heaved up and down by the billows; below the ground it hangs over, nearer ground hides it.
        float h = over - (n - 0.42) * 2.6;
        float body = exp(-pow(max(h, 0.0), 1.35)) * smoothstep(-6.0, -1.0, h) * smoothstep(3.6, 2.8, over);
        float torn = smoothstep(0.27, 0.72, n);
        torn = torn * torn * (0.55 + 0.45 * torn);
        out.depth[k] = f.thickness[k] * body * mix(0.08, 1.7, torn) * arrived(p, n, f) * mix(1.0, state.z, 0.45 + 0.55 * near);
        // Light comes from above: the tops catch it, the deep of the fog is in its own shade.
        out.lit[k] = saturate(smoothstep(0.1, 0.85, (a.y + b.y) * 0.5) * 0.72 + (fine - 0.42) * 0.3 + 0.36 * saturate(h * 0.45 + 0.35));
    }
    return out;
}

static float dither(float2 pixel) {
    uint h = scramble(uint(pixel.x) + scramble(uint(pixel.y)));
    return (float(h & 0xffffu) + float(h >> 16) - 65535.0) / 65535.0 * 0.6 / 255.0;
}

/// The banks laid over the wallpaper, each hidden by whatever in the picture is nearer than it, and lit as the picture
/// is there. `relief` holds how near things are in its alpha.
fragment float4 fogInPicture(FogOut in [[stage_in]], constant FogUniforms &f [[buffer(0)]],
                             texture2d<float> depths [[texture(0)]], texture2d<float> lights [[texture(1)]],
                             texture2d<float> relief [[texture(2)]], texture2d<float> glow [[texture(3)]]) {
    float2 uv = in.point / f.size;
    float4 depth = depths.sample(clamped, float2(uv.x, 1.0 - uv.y));
    if (max(max(depth.x, depth.y), max(depth.z, depth.w)) < 0.002) return float4(0.0);
    float4 lit = lights.sample(clamped, float2(uv.x, 1.0 - uv.y));
    float2 down = float2(uv.x, 1.0 - uv.y);
    float near = 0.0;
    float sky = 1.0;
    float3 air = f.light.rgb * float3(0.74, 0.77, 0.81);
    if (f.haze.w > 0.0) {
        float raw = relief.sample(clamped, down, level(0.0)).a;
        near = saturate((raw - f.span.x) / max(f.span.y - f.span.x, 0.01));
        sky = smoothstep(f.sky + 0.03, f.sky - 0.01, raw);
        air = f.light.rgb * mix(air, glow.sample(clamped, down).rgb, 0.8);
    } else if (f.tone.w > 0.0) {
        // Without the picture's depth, only its colours.
        air = f.light.rgb * mix(air, glow.sample(clamped, down).rgb, 0.75);
    }
    float3 color = float3(0.0);
    float alpha = 0.0;
    for (int k = 0; k < 4; k++) {
        float at = f.banks[k].x;
        // What stands well behind a bank has all of it in front, what stands in it part of it.
        float before = mix(1.0, smoothstep(at + 0.1, at - 0.1, near), f.haze.w);
        float a = 1.0 - exp(-depth[k] * before);
        float3 tint = mix(air, f.haze.rgb * f.light.rgb, f.haze.w * (1.0 - at) * 0.45);
        float3 shade = tint * mix(float3(0.55, 0.59, 0.65), float3(1.18, 1.15, 1.10), lit[k]);
        color = color * (1.0 - a) + shade * a;
        alpha = alpha + a * (1.0 - alpha);
    }
    // Over the open sky there is nothing for the farthest of it to hang on.
    float shown = f.shown * mix(1.0, 0.72, sky * f.haze.w);
    color = min(color, float3(alpha));
    return max(float4(color, alpha) * shown + dither(in.position.xy) * step(0.004, alpha), 0.0);
}

// MARK: - The mist

/// A breath of mist right in front, along the very bottom of the screen and over whatever is there: thin enough to read
/// through, and gone where the cursor has just been.
fragment float4 mistFragment(FogOut in [[stage_in]], constant FogUniforms &f [[buffer(0)]], constant float &height [[buffer(1)]],
                             texture2d<float> noise [[texture(0)]], texture2d<float> air [[texture(1)]]) {
    float2 p = in.point;
    float3 state = f.flow > 0.0 ? mix(float3(0.0, 0.0, 1.0), air.sample(clamped, p / f.size).xyz, f.flow) : float3(0.0, 0.0, 1.0);
    float2 q = (p - state.xy - f.drift * 1.25) / 520.0 * float2(0.6, 1.3);
    float t = f.time * 0.006;
    float2 a = noise.sample(tiled, q + float2(t, 0.2)).rg;
    float2 b = noise.sample(tiled, q * 2.1 + float2(-t, t * 0.6)).ba;
    float n = a.x * 0.6 + b.x * 0.4;
    float h = (p.y - state.y * 0.9) / 19.0 - (n - 0.42) * 2.2;
    float alpha = 0.17 * exp(-pow(max(h, 0.0), 1.6)) * smoothstep(0.24, 0.66, n) * smoothstep(height, height * 0.5, p.y);
    alpha *= (0.4 + 0.6 * f.amount) * min(state.z, 1.7) * arrived(p, n, f) * f.shown;
    float3 shade = min(f.light.rgb * f.tone.rgb * mix(float3(0.70, 0.74, 0.81), float3(1.08, 1.08, 1.07), saturate(a.y * 0.7 + 0.3)), 1.0);
    return max(float4(shade * alpha, alpha) + dither(in.position.xy) * step(0.004, alpha), 0.0);
}

struct LedgeOut {
    float4 position [[position]];
    float2 point;
};

/// How far round a window its mist reaches, in points.
constant float ledgeReach = 56.0;
constant float ledgePour = 150.0;

vertex LedgeOut ledgeVertex(uint vid [[vertex_id]], constant FogUniforms &f [[buffer(0)]], constant LedgeUniforms &l [[buffer(1)]]) {
    float2 corner = float2(vid & 1, vid >> 1);
    float bottom = max(l.frame.w - ledgePour, l.frame.y);
    LedgeOut out;
    out.point = mix(float2(l.frame.x - ledgeReach, bottom), float2(l.frame.z + ledgeReach, l.frame.w + ledgeReach), corner);
    out.position = float4(out.point / f.size * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

/// Mist lying on a window: it creeps along the top edge, spills round the corners and pours down the sides, thinning as
/// it goes. It is drawn over the fog in the wallpaper, behind every window: none of it is ever on one.
fragment float4 ledgeFragment(LedgeOut in [[stage_in]], constant FogUniforms &f [[buffer(0)]], constant LedgeUniforms &l [[buffer(1)]],
                              texture2d<float> noise [[texture(0)]], texture2d<float> air [[texture(1)]]) {
    float2 p = in.point;
    float off = outsideBox(p, l.frame, l.radius);
    if (off < -4.0) return float4(0.0);
    float3 state = f.flow > 0.0 ? mix(float3(0.0, 0.0, 1.0), air.sample(clamped, p / f.size).xyz, f.flow) : float3(0.0, 0.0, 1.0);
    // Along the way the mist takes: over the top to the nearer end, then down the side.
    float middle = (l.frame.x + l.frame.z) * 0.5;
    float side = p.x < middle ? -1.0 : 1.0;
    float beyond = max(side * (p.x - (side < 0.0 ? l.frame.x + l.radius : l.frame.z - l.radius)), 0.0);
    float fallen = max(l.frame.w - l.radius * 0.3 - p.y, 0.0);
    float along = p.x + side * (max(beyond, fallen) - beyond);
    float2 q = (float2(along - f.drift.x * 0.8, off - fallen * 0.1) - state.xy * 0.8) / 300.0 * float2(0.7, 1.35) + float2(l.seed, l.seed * 1.7);
    float2 a = noise.sample(tiled, q + float2(0.0, f.time * 0.004)).rg;
    float2 b = noise.sample(tiled, q * 2.3 - float2(f.time * 0.006, f.time * 0.011)).ba;
    float n = a.x * 0.62 + b.x * 0.38;
    float reach = 8.0 + 13.0 * f.amount;
    float h = max(off, 0.0) / reach - (n - 0.46) * 4.2;
    float pour = exp(-fallen / 48.0) * smoothstep(0.0, 24.0, l.frame.w - max(l.frame.w - ledgePour, l.frame.y) - fallen);
    float wisps = smoothstep(0.34, 0.68, n);
    float alpha = 0.8 * exp(-pow(max(h, 0.0), 1.7)) * wisps * pour;
    alpha *= smoothstep(ledgeReach, ledgeReach * 0.55, off);
    alpha *= (0.4 + 0.6 * f.amount) * state.z * arrived(p, n, f) * l.strength * f.shown;
    float3 shade = min(f.light.rgb * f.tone.rgb * mix(float3(0.66, 0.70, 0.79), float3(1.08, 1.08, 1.07), saturate(a.y * 0.6 + 0.4)), 1.0);
    return max(float4(shade * alpha, alpha) + dither(in.position.xy) * step(0.004, alpha), 0.0);
}
"""
