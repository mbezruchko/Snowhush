// The tile of snow grains from core/assets/snow.png, repeating.
uniform sampler2D snow;

/// The tile at a point of it: how much of the light from the upper left reaches the snow there, about 0.47 on the whole,
/// how much of the sky's, about 0.82, and how far a crumb there stands out, in points.
vec3 crumbs(vec2 p) {
    vec3 t = textureLod(snow, vec2(p.x, -p.y) / vec2(512.0, 128.0), 0.0).rgb;
    return vec3(t.r * 1.25, t.g, t.b * 6.0 - 3.0);
}
