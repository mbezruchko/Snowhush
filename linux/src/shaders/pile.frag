#version 300 es
// pileFragment from windows/src/shaders.hlsl. The heights come in a texture 4096 wide instead of a buffer.
precision highp float;
precision highp int;
precision highp sampler2D;

uniform vec2 viewSize;
uniform float scale;
uniform float time;
uniform float columnWidth;
uniform int columnCount;
uniform int occluderCount;
uniform vec2 origin;
uniform int heightOffset;
uniform vec4 light;
uniform vec4 shadowTint;
// The colour the snow's surface glows, and how much.
uniform vec4 rim;
// The cursor's candle: where it is, how far it reaches and how bright it is.
uniform vec4 lantern;
// The pumpkins' candles: where each burns, how far its light reaches and how bright it is.
uniform vec4 pumpkins[3];
// The New Year's garland round the tree's foot, or the fireworks' bursts: where each light is, how far it reaches and
// how bright it is; and its colour.
uniform vec4 garland[3];
uniform vec4 garlandColors[3];
uniform vec4 occluders[16];
uniform sampler2D heights;
// The panel's rectangle, left, bottom, right, top: the snow lying behind it doesn't show.
uniform vec4 panel;
// One while fallen leaves wither away.
uniform float wilt;
// How far along its window the heap has drifted since it came, as the window's left edge was dragged under it.
uniform float drift;
// One for the drift along the very bottom of the display.
uniform float behindGlass;

in vec2 vLocal;

out vec4 fragment;

const vec3 candle = vec3(1.0, 0.62, 0.26);

float fetch(int i) {
    return texelFetch(heights, ivec2(i % 4096, i / 4096), 0).r;
}

float heightAt(int start, float x) {
    float f = x / columnWidth - 0.5;
    float base = floor(f);
    int i = clamp(int(base), 0, columnCount - 1);
    int j = min(i + 1, columnCount - 1);
    return mix(fetch(start + i), fetch(start + j), clamp(f - base, 0.0, 1.0));
}

float hash(vec2 p) {
    p = fract(p * vec2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

#include "leaves.glsl"

float noise(float x) {
    float i = floor(x);
    float f = fract(x);
    return mix(hash(vec2(i, 0.0)), hash(vec2(i + 1.0, 0.0)), f * f * (3.0 - 2.0 * f));
}

/// Blush, soft pink, pink or nearly white, a little lighter or darker.
vec3 petalColor(float seed) {
    // A digitized flower's colour half way out along its petals, a little lighter or darker.
    return PETAL_RINGS[petalTone(seed) * 3 + 1] * (0.94 + 0.08 * fract(seed * 31.7));
}

/// The tan a fallen petal turns as it withers.
vec3 withered(float seed) {
    return vec3(0.78, 0.6, 0.49) * (0.86 + 0.18 * fract(seed * 17.3));
}

#include "litter.glsl"

float flicker(float t, float seed) {
    return 0.86 + 0.08 * sin(t * 11.0 + seed * 2.1) + 0.06 * sin(t * 29.0 + 1.3 + seed * 4.3);
}

/// The New Year's garland's light on the snow round the tree's foot.
vec3 garlandGlow(vec2 point) {
    vec3 sum = vec3(0.0);
    for (int k = 0; k < 3; k++) {
        vec4 bulb = garland[k];
        if (bulb.w <= 0.0) continue;
        vec2 d = point - bulb.xy;
        sum += garlandColors[k].rgb * (bulb.w * exp(-dot(d, d) / (bulb.z * bulb.z)));
    }
    return sum;
}

/// How much candlelight reaches a point: the cursor's, and the pumpkins' in the snow.
float candlelight(vec2 point) {
    vec2 d = point - lantern.xy;
    float glow = lantern.w * flicker(time, 0.0) * exp(-dot(d, d) / (lantern.z * lantern.z));
    for (int k = 0; k < 3; k++) {
        vec4 pumpkin = pumpkins[k];
        if (pumpkin.w <= 0.0) continue;
        vec2 e = point - pumpkin.xy;
        glow += pumpkin.w * flicker(time, float(k + 1)) * exp(-dot(e, e) / (pumpkin.z * pumpkin.z));
    }
    return min(glow, 1.0);
}

/// Evener across the plane than `hash`, which comes round again every hundred points or so: glints would show it.
float scatter(vec2 p) {
    vec3 q = fract(p.xyx * 0.1031);
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

#include "crumbs.glsl"

void main() {
    vec2 world = vLocal + origin;
    if (world.x >= panel.x && world.x < panel.z && world.y >= panel.y && world.y < panel.w) discard;
    for (int k = 0; k < 16; k++) {
        if (k >= occluderCount) break;
        vec4 o = occluders[k];
        if (world.x >= o.x && world.x < o.z && world.y >= o.y && world.y < o.w) discard;
    }

    float x = vLocal.x;
    // Where along the heap itself: it stays put as the window's left edge is dragged under it.
    vec2 grain = vec2(x - drift, vLocal.y);
    float level = heightAt(heightOffset, x);
    float bed = heightAt(heightOffset + columnCount, x);
    // How much of the heap is leaves, and how much of those petals: snow and leaves fallen together lie mixed.
    float leaves = heightAt(heightOffset + 2 * columnCount, x);
    float petals = heightAt(heightOffset + 3 * columnCount, x);
    // The leaves on top are drawn one by one, the heap under them as a mass with a ragged top; a leaf or two lie on their own.
    if (leaves > 0.0) {
        level -= 2.5 * leaves;
        level += (noise(grain.x * 0.4) - 0.5) * 2.4 * clamp((level - bed) / 4.0, 0.0, 1.0) * leaves;
    }
    float smoothDepth = level - vLocal.y;
    float rough = (1.0 - leaves) * smoothstep(1.0, 6.0, level - bed);
    // Crumbs stick out no more than 4 points, as far as the quad reaches over the highest snow.
    if (smoothDepth < -4.5) discard;
    vec3 crumb = vec3(0.47, 0.82, 0.0);
    if (rough > 0.0) {
        // The top of the drift along the bottom of the screen turns away from the viewer: toward its crest the crumbs
        // lie closer together. A slow sway up and down keeps the tile from being seen to repeat.
        vec2 lying = grain;
        lying.y += 30.0 * sin(grain.x * 0.0043) + (behindGlass > 0.0 ? 3.0 * exp(-max(smoothDepth, 0.0) / 6.0) : 0.0);
        crumb = mix(crumb, crumbs(lying), rough);
    }
    // Snow ends in the crumbs themselves rather than a line; a mere dusting stays whole.
    float depth = smoothDepth + clamp(crumb.z * 1.3, -1.8, 2.2) * (1.0 - smoothstep(1.5, 5.0, smoothDepth));
    float coverage = clamp(depth * scale * mix(1.0, 0.65, rough) + 0.5, 0.0, 1.0)
        * clamp((vLocal.y - bed) * scale + 0.5, 0.0, 1.0)
        * clamp((level - bed) / 0.75, 0.0, 1.0);
    if (coverage <= 0.0) discard;

    float slope = (heightAt(heightOffset, x + 2.0) - heightAt(heightOffset, x - 2.0)) * 0.25;
    float lit = dot(normalize(vec2(-slope, 1.0)), normalize(vec2(-0.5, 1.0)));

    vec3 color = vec3(0.0);
    if (leaves < 1.0) {
        vec3 shadow = mix(vec3(0.72, 0.78, 0.88), shadowTint.rgb, shadowTint.a);
        float shade = (1.0 - exp(-max(smoothDepth, 0.0) / 30.0)) * 0.32 + (1.0 - lit) * 0.6 * exp(-max(smoothDepth, 0.0) / 5.0);
        float frame = 0.0;
        if (behindGlass > 0.0) {
            // Its front rounds down toward the viewer, out of the light, and behind the glass the screen's frame shades
            // it along the bottom and in the corners.
            float front = smoothstep(0.0, 1.0, smoothDepth / max(level, 14.0));
            float side = min(world.x, viewSize.x - world.x);
            shade += 0.22 * front * rough;
            frame = (0.1 * front + 0.2 * exp(-vLocal.y / 5.0) + 0.2 * exp(-side / 16.0)) * rough;
        }
        // The further the shadows lean toward a colour, the gentler, or white snow would look stained with it.
        vec2 reached = mix(crumb.xy, vec2(0.47, 0.82), 0.5 * shadowTint.a);
        // The sky lights the hollows cold, the sun the crumbs' upper left sides a little warm, and through the thin crest
        // it shines right through.
        vec3 sky = shadow * shadow * mix(vec3(0.72, 0.8, 0.92), vec3(0.86), shadowTint.a) * (0.3 + 0.7 * reached.y) * (1.0 - 0.3 * shade);
        float sun = reached.x * (1.0 - 0.9 * shade) + 0.12 * exp(-max(depth, 0.0) / 1.5);
        color = min(sqrt(sky + mix(vec3(0.8, 0.735, 0.64), vec3(0.76), shadowTint.a) * sun), vec3(1.0)) * (1.0 - frame);

        // Crystals lying on it: some catch a little light, a few flash now and then.
        float seed = hash(floor(grain * 0.5) + 31.7);
        float glint = smoothstep(0.985, 0.996, scatter(floor(grain)));
        color = mix(color, vec3(1.0), glint * (0.35 + 0.65 * clamp(sun * 1.5, 0.0, 1.0)) * rough);
        if (seed > 0.992) {
            float twinkle = pow(clamp(sin(time * (0.6 + seed * 1.8) + seed * 90.0), 0.0, 1.0), 28.0);
            color = mix(color, vec3(1.0), twinkle * exp(-depth / 7.0));
        }
    }
    // Where leaves are, a leaf shows where one lies; mostly leaves, the gaps between them are the heap's shadow too.
    float leafy = 0.0;
    if (leaves > 0.0) {
        vec4 fallen = litterAt(grain, petals, leaves);
        leafy = max(fallen.a, smoothstep(0.55, 0.95, leaves));
        // Deeper in the heap the leaves lie in shadow.
        vec3 deep = mix(vec3(0.62, 0.54, 0.5), vec3(0.8, 0.66, 0.72), petals);
        vec3 leaf = mix(fallen.rgb, fallen.rgb * deep, clamp(1.0 - exp(-depth / 18.0), 0.0, 1.0) * 0.6) * (0.84 + 0.2 * lit);
        color = mix(color, leaf, leafy);
    }

    // Night dims fallen leaves without draining their colour.
    color *= mix(light.rgb, mix(vec3(1.0), light.rgb, 0.4), leafy);
    color = mix(color, rim.rgb, rim.a * exp(-depth / 2.5) * (1.0 - leafy));
    color = mix(color, candle, candlelight(world) * (0.35 + 0.65 * exp(-depth / 14.0)) * 0.55);
    color += garlandGlow(world) * (0.35 + 0.65 * exp(-depth / 14.0)) * (1.0 - leafy);
    fragment = vec4(color * coverage, coverage);
}
