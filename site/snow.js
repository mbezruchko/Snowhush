(() => {
  // The same model and look as the app (SnowSimulation, SnowLayer, Shaders), ported to WebGL2.
  // Coordinates are CSS pixels with y pointing down; heights are measured up from each layer's bed.
  const COLUMN = 2;
  const REPOSE = 0.8;
  const ROUNDING = 0.15;
  const GRAVITY = 2500;
  const GRAIN_DRAG = 0.8;
  const CURSOR_RADIUS = 10;
  const CURSOR_OFFSET = [4, 8];
  const GROUND_DEPTH = 40;
  const LEDGE_DEPTH = 14;
  const THAW_DEPTH = 8;
  const LEDGE_THAW_DEPTH = 4;
  const THAW_RATE = 0.02;
  const THAW_TIME = 30;
  const THAW_BALANCE = 184;
  const THAW_EXPONENT = 0.74;
  // Snow builds up half again as fast as in the app, so a visitor sees a setting change the drift sooner;
  // it melts as much faster, so the drifts level off as high as in the app.
  const BUILDUP = 1.5;
  const DEPOSITION = 1.1 * BUILDUP;
  const MAX_GRAINS = 4000;
  const MAX_MOTES = 800;
  /// Fine snow thrown up as a drift is swept or falls apart: how much hangs in the air at most, how much joins it in a
  /// step, and pieces of it for each square point of snow thrown up.
  const MAX_DUST = 900;
  const DUST_AT_ONCE = 40;
  const DUST_SHARE = 0.22;
  const PHASE_WRAP = 20 * Math.PI;
  const GUST_SWEEP = 0.6;
  const GUST_LENGTH = 2.2;
  const GUST_WIND = 1000;
  // The snowfall is caught this long after the drifts, so it trails behind their powder.
  const GUST_LAG = 0.3;
  /// Flakes per million square points at 0, 25, 50, 75 and 100% Intensity, as in the app.
  const DENSITY = [0, 150, 380, 800, 1500];
  const density = intensity => {
    const at = Math.min(Math.max(intensity, 0), 1) * 4;
    const i = Math.min(Math.floor(at), 3);
    return DENSITY[i] + (DENSITY[i + 1] - DENSITY[i]) * (at - i);
  };
  const reduceMotion = matchMedia('(prefers-reduced-motion: reduce)');
  /// The light the app's simulation draws leaves, rain and petals in on the page's night.
  const ENGINE_NIGHT = [0.8, 0.77, 0.72];
  // Halloween, from October 30 until dawn on November 1 as in the app, or with ?halloween: pumpkins glow in the
  // street's drift and ghosts made of its snow rise out of it under the lamp.
  const halloweenTime = (() => {
    if (new URLSearchParams(location.search).has('halloween')) return true;
    const now = new Date();
    const month = now.getMonth() + 1;
    return month === 10 && now.getDate() >= 30 || month === 11 && now.getDate() === 1 && now.getHours() < 6;
  })();
  /// New Year, from December 1 until dawn on January 8 as in the app: only its row in the menu here.
  const newYearTime = (() => {
    const now = new Date();
    return !halloweenTime && (now.getMonth() === 11 || now.getMonth() === 0 && (now.getDate() < 8 || now.getDate() === 8 && now.getHours() < 6));
  })();
  const hint = document.querySelector('.hint');
  const hintText = hint?.textContent;

  /// The street's ghost: its size, and its life in seconds: heaping up, waving, holding its sign up and putting it
  /// back, settling into a heap, and the wait for the next one.
  const GHOST = { size: 84, rise: 1.4, wave: 1.7, sign: 4.9, settle: 11.8, gone: 13, rest: 5 };
  /// The app's sign is drawn for its ghosts, a little smaller than the street's.
  const SIGN_SCALE = GHOST.size / 66;
  const GHOST_REACH = Math.ceil(GHOST.size * 0.4 / COLUMN);

  /// How high a ghost stands above the drift as a share of its size: the heap's height, then the ghost's half.
  const ghostHeight = form => {
    const heap = 0.3 * smoothstep(0, 0.5, form);
    return heap + (0.425 - heap) * smoothstep(0.4, 1, form);
  };
  const ghostBulk = form => GHOST.size * GHOST.size * 0.04 * ghostHeight(form) / 0.425;

  const settings = {
    mode: 'snow', mixed: false, mix: ['autumn', 'snow'], intensity: 0.5, opacity: 1, halloween: halloweenTime, newYear: newYearTime, melt: true,
    // As the wind is set: how strong, from 0 to 1, and which way it blows, in degrees clockwise from straight up.
    wind: { strength: 0, direction: 90 }, windRandom: false,
    ground: true, dock: true, widgets: true, windows: true, wallpaper: false, selection: true, deep: true, behind: false, fullscreen: false, screenshots: false, performance: false, login: false, quit: false,
  };
  /// Whether snow settles anywhere: on the ground, the Dock, widgets, windows, the wallpaper or a selection.
  Object.defineProperty(settings, 'accumulate', { get: () => settings.ground || settings.dock || settings.widgets || settings.windows || settings.wallpaper || settings.selection });
  /// The kinds falling: the two mixed, or the one picked.
  const modesOf = () => settings.mixed ? settings.mix : [settings.mode];
  /// Snow alone falls: the page's own, with its ghosts on Halloween.
  const onlySnow = () => !settings.mixed && settings.mode === 'snow';

  const rand = (a, b) => a + Math.random() * (b - a);
  const smoothstep = (a, b, x) => {
    const t = Math.min(Math.max((x - a) / (b - a), 0), 1);
    return t * t * (3 - 2 * t);
  };

  // MARK: - Wind

  /// The menu's wind at full strength blows across this fast.
  const WIND_MAX = 150;
  const WANDER_PERIOD = 45;
  const wanderSeed = Math.random() * 1000;
  /// A number from 0 to 1 for `k` and `salt`, the same every time until the page is loaded again.
  const wanderUnit = (k, salt) => {
    const wave = Math.sin(k * 127.1 + salt * 311.7 + wanderSeed) * 43758.5453;
    return wave - Math.floor(wave);
  };
  const windVector = ({ strength, direction }) => [strength * Math.sin(direction * Math.PI / 180), strength * Math.cos(direction * Math.PI / 180)];

  /// The wind left to wander, as the app has it: every 45 seconds a new one eases in, mostly sideways, now a lull, now
  /// and then a gale, and it comes and goes a little in gusts all along.
  function wanderingWind(time) {
    const target = k => {
      const roll = wanderUnit(k, 0), more = wanderUnit(k, 1);
      const strength = roll < 0.2 ? 0.03 + 0.12 * more : roll < 0.75 ? 0.2 + 0.3 * more : 0.55 + 0.3 * more;
      const side = wanderUnit(Math.floor(k / 3), 2) < 0.5 ? 1 : -1;
      const angle = (90 + (wanderUnit(k, 3) < 0.8 ? 30 : 70) * (2 * wanderUnit(k, 4) - 1)) * Math.PI / 180;
      return [side * strength * Math.sin(angle), strength * Math.cos(angle)];
    };
    const k = Math.floor(time / WANDER_PERIOD);
    const from = target(k - 1), to = target(k);
    const t = Math.min(1, (time - k * WANDER_PERIOD) / (12 + 8 * wanderUnit(k, 5)));
    const ease = t * t * t * (t * (6 * t - 15) + 10);
    const gusts = 1 + 0.12 * Math.sin(time * 0.83) * Math.sin(time * 0.29 + 1.3);
    return [0, 1].map(axis => (from[axis] + (to[axis] - from[axis]) * ease) * gusts);
  }

  /// The wind blowing now: x to the right, y up, at most 1 long.
  const windNow = () => settings.windRandom ? wanderingWind(performance.now() / 1000) : windVector(settings.wind);

  // MARK: - Layers

  class Layer {
    constructor(depth, open) {
      this.depth = depth;
      this.open = open;
      this.x = 0;
      this.y = 0;
      this.h = new Float32Array(0);
      this.bed = new Float32Array(0);
      this.cap = new Float32Array(0);
      this.held = new Uint8Array(0);
      this.spill = [0, 0];
      this.parity = false;
      this.top = 0;
      this.bedDepth = 0;
      this.filled = false;
      this.phases = [rand(0, Math.PI * 2), rand(0, Math.PI * 2)];
    }

    get count() { return this.h.length; }
    get width() { return this.h.length * COLUMN; }

    place(x, y, width, radius = 0, exponent = 2.5) {
      const count = Math.max(4, Math.floor(width / COLUMN));
      if (count !== this.h.length) {
        // Stretched, not cropped: a window that reflows wider keeps its whole cap instead of a bare stretch at one end.
        const old = this.h;
        this.h = Float32Array.from({ length: count }, (_, i) => {
          if (old.length === 0) return 0;
          const at = (i + 0.5) * old.length / count - 0.5;
          const a = Math.max(0, Math.min(old.length - 1, Math.floor(at)));
          const b = Math.min(old.length - 1, a + 1);
          return old[a] + (old[b] - old[a]) * Math.max(0, Math.min(1, at - a));
        });
        this.held = new Uint8Array(count);
        this.cap = Float32Array.from({ length: count }, (_, i) => {
          const px = i * COLUMN;
          return this.depth * (0.95 + 0.12 * Math.sin(px * 0.0105 + this.phases[0]) + 0.07 * Math.sin(px * 0.037 + this.phases[1]));
        });
        this.data = new Float32Array(count * 2);
      }
      this.x = x + (width - count * COLUMN) / 2;
      this.y = y;
      const span = count * COLUMN;
      this.bed = Float32Array.from({ length: count }, (_, i) => {
        if (radius <= 0) return 0;
        const inset = Math.min((i + 0.5) * COLUMN, span - (i + 0.5) * COLUMN);
        if (inset >= radius) return 0;
        const u = 1 - inset / radius;
        return radius * (1 - Math.pow(Math.max(0, 1 - Math.pow(u, exponent)), 1 / exponent));
      });
      this.bedDepth = Math.max(0, ...this.bed);
      if (!this.filled) {
        this.filled = true;
        for (let i = 0; i < count; i++) this.h[i] = this.cap[i] * (this.open ? 0.55 : 0.5);
        this.refreshTop();
        for (let k = 0; k < 30; k++) this.relax(REPOSE);
        this.spill = [0, 0];
      }
      this.refreshTop();
    }

    index(x) {
      const i = Math.floor((x - this.x) / COLUMN);
      return i >= 0 && i < this.h.length ? i : -1;
    }

    clamped(x) {
      return Math.min(Math.max(Math.floor((x - this.x) / COLUMN), 0), this.h.length - 1);
    }

    centerX(i) { return this.x + (i + 0.5) * COLUMN; }
    floorY(i) { return this.y + this.bed[i]; }
    surface(i) { return this.y + this.bed[i] - this.h[i]; }
    fill(i) { return Math.max(0, 1 - this.h[i] / this.cap[i]); }

    deposit(area, x) {
      if (area <= 0) return 0;
      const center = Math.floor((x - this.x) / COLUMN);
      const amount = area / COLUMN;
      let missed = 0;
      for (const [offset, weight] of [[-2, 0.0625], [-1, 0.25], [0, 0.375], [1, 0.25], [2, 0.0625]]) {
        const i = center + offset;
        if (i >= 0 && i < this.h.length) this.h[i] += amount * weight;
        else missed += area * weight;
      }
      return missed;
    }

    clear() {
      this.h.fill(0);
      this.top = 0;
    }

    refreshTop() {
      let top = 0;
      for (let i = 0; i < this.h.length; i++) top = Math.max(top, this.h[i]);
      this.top = top;
    }

    // Slumps slopes steeper than the angle of repose and rounds crests, measured on the snow surface over the bed,
    // so snow slides off rounded corners. Open layers shed what slides past their ends into `spill`.
    relax(repose) {
      const n = this.h.length;
      if (n < 4 || this.top <= 0) return;
      const h = this.h, bed = this.bed, held = this.held;
      const limit = repose * COLUMN;
      const forwardFirst = this.parity;
      this.parity = !this.parity;
      for (let pass = 0; pass < 6; pass++) {
        const forward = (pass % 2 === 0) === forwardFirst;
        for (let k = 0; k < n - 1; k++) {
          const i = forward ? k : n - 2 - k;
          if (held[i] || held[i + 1]) continue;
          const difference = (h[i] - bed[i]) - (h[i + 1] - bed[i + 1]);
          if (difference > limit + 0.01) {
            const t = Math.min((difference - limit) * 0.5, h[i]);
            h[i] -= t;
            h[i + 1] += t;
          } else if (difference < -limit - 0.01) {
            const t = Math.min((-difference - limit) * 0.5, h[i + 1]);
            h[i] += t;
            h[i + 1] -= t;
          }
        }
        if (this.open) {
          if (!held[0] && h[0] > limit + 0.01) {
            const t = (h[0] - limit) * 0.5;
            h[0] -= t;
            this.spill[0] += t * COLUMN;
          }
          if (!held[n - 1] && h[n - 1] > limit + 0.01) {
            const t = (h[n - 1] - limit) * 0.5;
            h[n - 1] -= t;
            this.spill[1] += t * COLUMN;
          }
        }
      }
      // Pulls each slope toward its neighbours' average: rounds crests and notches, leaves even slopes alone.
      for (let i = 1; i < n - 2; i++) {
        if (held[i - 1] || held[i] || held[i + 1] || held[i + 2]) continue;
        const s0 = h[i - 1] - bed[i - 1], s1 = h[i] - bed[i], s2 = h[i + 1] - bed[i + 1], s3 = h[i + 2] - bed[i + 2];
        const kink = (s1 - s2) - 0.5 * ((s0 - s1) + (s2 - s3));
        if (Math.abs(kink) <= 0.02) continue;
        const t = kink > 0 ? Math.min(kink * ROUNDING, h[i]) : Math.max(kink * ROUNDING, -h[i + 1]);
        h[i] -= t;
        h[i + 1] += t;
      }
    }

    // Snow down to `floor` melts slowly; anything heaped above it settles back down over THAW_TIME seconds.
    thaw(dt, floor) {
      for (let i = 0; i < this.h.length; i++) {
        const height = this.h[i];
        if (height <= 0) continue;
        this.h[i] = height - Math.min(height, (THAW_RATE + Math.max(0, height - floor) / THAW_TIME) * dt);
      }
    }

    // Surface then bed, both measured up from the base, as the pile shader reads them.
    write() {
      const n = this.h.length, h = this.h, data = this.data;
      for (let i = 0; i < n; i++) {
        const left = h[Math.max(i - 1, 0)];
        const right = h[Math.min(i + 1, n - 1)];
        data[i] = -this.bed[i] + 0.25 * left + 0.5 * h[i] + 0.25 * right;
        data[n + i] = -this.bed[i];
      }
      return data;
    }
  }

  // MARK: - Shaders

  const LIGHT = `
    uniform vec3 uLamp;
    float lampCone(vec2 p) {
      float below = max(p.y - uLamp.y, 0.0);
      float across = abs(p.x - uLamp.x) / (30.0 + below * 0.5);
      float cone = (1.0 - smoothstep(0.6, 1.05, across)) / (1.0 + below / 700.0);
      vec2 d = p - uLamp.xy;
      float halo = exp(-dot(d, d) / 28000.0);
      return p.y < uLamp.y - 30.0 ? halo : min(1.0, cone + halo * 0.8);
    }
  `;

  // The pumpkins' candles, flickering: warm light on the snow around them.
  const CANDLES = `
    uniform vec4 uCandles[2];
    uniform float uCandleTime;
    float candleGlow(vec2 p) {
      float glow = 0.0;
      for (int k = 0; k < 2; k++) {
        vec2 d = p - uCandles[k].xy;
        float flicker = 0.86 + 0.08 * sin(uCandleTime * 11.0 + float(k) * 2.1) + 0.06 * sin(uCandleTime * 29.0 + float(k) * 4.3);
        glow += uCandles[k].z * flicker * exp(-dot(d, d) / 9000.0);
      }
      return glow;
    }
  `;

  // The tile of snow grains the drifts are drawn with, assets/snow.webp: at a point of it, how much of the light from the
  // upper left reaches the snow there, how much of the sky's, and how far a crumb there stands out, in points.
  const CRUMBS = `
    uniform highp sampler2D uSnow;
    vec3 crumbs(vec2 p) {
      vec3 t = textureLod(uSnow, vec2(p.x, -p.y) / vec2(512.0, 128.0), 0.0).rgb;
      return vec3(t.r * 1.25, t.g, t.b * 6.0 - 3.0);
    }
  `;

  const SPRITE_VERTEX = `#version 300 es
    in vec2 aPosition;
    in vec4 aLook;
    uniform vec2 uView;
    uniform float uScale;
    uniform float uTime;
    uniform int uNight;
    ${LIGHT}
    ${CANDLES}
    out float vAlpha;
    out float vSoft;
    out float vLight;
    out float vCandle;
    out float vGrow;
    out float vLump;
    out float vSpin;
    void main() {
      float candle = uNight == 1 ? candleGlow(aPosition) : 0.0;
      float light = max(uNight == 1 && uLamp.z > 0.5 ? lampCone(aPosition) : 0.0, candle * 0.6);
      vCandle = candle;
      // A lump's ragged edge reaches past its nominal size.
      float grow = (1.0 + 1.6 * light) * (aLook.w > 0.0 ? 1.3 : 1.0);
      float pixels = aLook.x * uScale;
      gl_Position = vec4(aPosition.x / uView.x * 2.0 - 1.0, 1.0 - aPosition.y / uView.y * 2.0, 0.0, 1.0);
      gl_PointSize = max(pixels * grow, 2.0);
      vAlpha = aLook.y * min(pixels / 2.0, 1.0);
      vSoft = aLook.z;
      vLight = light;
      vGrow = grow;
      vLump = aLook.w;
      vSpin = aLook.w > 0.0 ? uTime * (aLook.w - 0.5) * 9.0 + aLook.w * 40.0 : 0.0;
    }
  `;

  const SPRITE_FRAGMENT = `#version 300 es
    precision highp float;
    precision highp int;
    in float vAlpha;
    in float vSoft;
    in float vLight;
    in float vCandle;
    in float vGrow;
    in float vLump;
    in float vSpin;
    uniform int uNight;
    uniform vec3 uLamp;
    ${CRUMBS}
    out vec4 outColor;
    void main() {
      vec2 p = gl_PointCoord - 0.5;
      float r = length(p) * 2.0;
      float d = r * vGrow;
      float shading = 0.0;
      if (vLump > 0.0) {
        // A crumb of the drift it came from, six points of the tile across, tumbling.
        float c = cos(vSpin), s = sin(vSpin);
        // Point coordinates run down the page, the tile up.
        vec2 q = vec2(p.x, -p.y) * 2.0 * vGrow;
        vec3 crumb = crumbs(vec2(c * q.x - s * q.y, s * q.x + c * q.y) * 3.0 + vLump * vec2(487.0, 113.0));
        d /= 1.0 + clamp(crumb.z * 0.25, -0.2, 0.25);
        shading = clamp(dot(q, vec2(0.45, -0.6)) * 0.5 + (0.82 - crumb.y) * 0.6 + (0.47 - crumb.x) * 0.3, 0.0, 1.0);
      }
      float a = (1.0 - smoothstep(mix(0.6, 0.0, vSoft), 1.0, d)) * vAlpha;
      vec3 color = mix(vec3(0.965, 0.975, 0.995), vec3(0.62, 0.67, 0.77), clamp(smoothstep(0.35, 1.0, d) * 0.65 + shading, 0.0, 1.0));
      if (uNight == 1) {
        vec3 warm = mix(vec3(1.0, 0.9, 0.74), vec3(1.0, 0.6, 0.28), clamp(vCandle * 1.5, 0.0, 1.0));
        float ambient = uLamp.z > 0.5 ? 0.22 : 0.55;
        color = mix(color * vec3(0.82, 0.86, 0.94), warm, vLight * 0.8);
        a *= ambient + (1.0 - ambient) * vLight;
        float halo = 1.0 - smoothstep(0.0, 1.0, r);
        halo = halo * halo * vLight * 0.45 * vAlpha;
        vec3 premultiplied = color * a + warm * halo * (1.0 - a);
        float alpha = a + halo * (1.0 - a);
        if (alpha < 0.002) discard;
        outColor = vec4(premultiplied, alpha);
        return;
      }
      if (a < 0.002) discard;
      outColor = vec4(color * a, a);
    }
  `;

  const PILE_VERTEX = `#version 300 es
    uniform vec4 uRect;
    uniform vec2 uView;
    out vec2 vPoint;
    void main() {
      vec2 corner = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
      vec2 p = mix(uRect.xy, uRect.zw, corner);
      vPoint = p;
      gl_Position = vec4(p.x / uView.x * 2.0 - 1.0, 1.0 - p.y / uView.y * 2.0, 0.0, 1.0);
    }
  `;

  const PILE_FRAGMENT = `#version 300 es
    precision highp float;
    precision highp int;
    in vec2 vPoint;
    uniform sampler2D uHeights;
    uniform int uCount;
    uniform vec2 uOrigin;
    uniform float uScale;
    uniform float uTime;
    uniform float uWidth;
    uniform vec2 uView;
    // One for a drift along the bottom of the section, which lies behind the glass as at the bottom of a screen.
    uniform float uGlass;
    uniform int uNight;
    ${LIGHT}
    ${CANDLES}
    out vec4 outColor;

    float heightAt(int row, float x) {
      float f = x / ${COLUMN.toFixed(1)} - 0.5;
      float base = floor(f);
      int i = clamp(int(base), 0, uCount - 1);
      int j = min(i + 1, uCount - 1);
      return mix(texelFetch(uHeights, ivec2(i, row), 0).r, texelFetch(uHeights, ivec2(j, row), 0).r, clamp(f - base, 0.0, 1.0));
    }

    float hash(vec2 p) {
      p = fract(p * vec2(123.34, 456.21));
      p += dot(p, p + 45.32);
      return fract(p.x * p.y);
    }

    // Evener across the plane than hash(), which comes round again every hundred points or so: glints would show it.
    float scatter(vec2 p) {
      vec3 q = fract(p.xyx * 0.1031);
      q += dot(q, q.yzx + 33.33);
      return fract((q.x + q.y) * q.z);
    }

    ${CRUMBS}
    void main() {
      float x = vPoint.x - uOrigin.x;
      float y = uOrigin.y - vPoint.y;
      float level = heightAt(0, x);
      float bed = heightAt(1, x);
      vec2 at = vec2(x, y);
      float smoothDepth = level - y;
      float rough = smoothstep(1.0, 6.0, level - bed);
      // Crumbs stick out no more than 4 points, as far as the quad reaches over the highest snow.
      if (smoothDepth < -4.5) discard;
      vec3 crumb = vec3(0.47, 0.82, 0.0);
      if (rough > 0.0) {
        // The top of the drift along the bottom of the screen turns away from the viewer: toward its crest the crumbs
        // lie closer together. A slow sway up and down keeps the tile from being seen to repeat.
        vec2 lying = at;
        lying.y += 30.0 * sin(at.x * 0.0043) + (uGlass > 0.0 ? 3.0 * exp(-max(smoothDepth, 0.0) / 6.0) : 0.0);
        crumb = mix(crumb, crumbs(lying), rough);
      }
      // Snow ends in the crumbs themselves rather than a line; a mere dusting stays whole.
      float depth = smoothDepth + clamp(crumb.z * 1.3, -1.8, 2.2) * (1.0 - smoothstep(1.5, 5.0, smoothDepth));
      float coverage = clamp(depth * uScale * mix(1.0, 0.65, rough) + 0.5, 0.0, 1.0)
        * clamp((y - bed) * uScale + 0.5, 0.0, 1.0)
        * clamp((level - bed) / 0.75, 0.0, 1.0);
      if (coverage <= 0.0) discard;

      float slope = (heightAt(0, x + 2.0) - heightAt(0, x - 2.0)) * 0.25;
      float light = dot(normalize(vec2(-slope, 1.0)), normalize(vec2(-0.5, 1.0)));

      vec3 shadow = vec3(0.72, 0.78, 0.88);
      float shade = (1.0 - exp(-max(smoothDepth, 0.0) / 30.0)) * 0.32 + (1.0 - light) * 0.6 * exp(-max(smoothDepth, 0.0) / 5.0);
      float frame = 0.0;
      if (uGlass > 0.0) {
        // Its front rounds down toward the viewer, out of the light, and behind the glass the screen's frame shades
        // it along the bottom and in the corners.
        float front = smoothstep(0.0, 1.0, smoothDepth / max(level, 14.0));
        float side = min(vPoint.x, uView.x - vPoint.x);
        shade += 0.22 * front * rough;
        frame = (0.1 * front + 0.2 * exp(-y / 5.0) + 0.2 * exp(-side / 16.0)) * rough;
      }
      // The sky lights the hollows cold, the sun the crumbs' upper left sides a little warm, and through the thin crest
      // it shines right through.
      vec3 sky = shadow * shadow * vec3(0.72, 0.8, 0.92) * (0.3 + 0.7 * crumb.y) * (1.0 - 0.3 * shade);
      float sun = crumb.x * (1.0 - 0.9 * shade) + 0.12 * exp(-max(depth, 0.0) / 1.5);
      vec3 color = min(sqrt(sky + vec3(0.8, 0.735, 0.64) * sun), vec3(1.0)) * (1.0 - frame);

      // Crystals lying on it: some catch a little light, a few flash now and then.
      float seed = hash(floor(at * 0.5) + 31.7);
      float glint = smoothstep(0.985, 0.996, scatter(floor(at)));
      color = mix(color, vec3(1.0), glint * (0.35 + 0.65 * clamp(sun * 1.5, 0.0, 1.0)) * rough);
      float twinkle = 0.0;
      if (seed > 0.992) {
        twinkle = pow(clamp(sin(uTime * (0.6 + seed * 1.8) + seed * 90.0), 0.0, 1.0), 28.0) * exp(-depth / 7.0);
        color = mix(color, vec3(1.0), twinkle);
      }

      if (uNight == 1) {
        vec3 warm = vec3(1.0, 0.86, 0.66);
        if (uLamp.z > 0.5) {
          float spread = max(uWidth * 0.28, 300.0);
          float dx = (vPoint.x - uLamp.x) / spread;
          float pool = exp(-dx * dx) / (1.0 + max(vPoint.y - uLamp.y, 0.0) / 1400.0);
          color = color * (vec3(0.16, 0.18, 0.23) + warm * pool * 1.15) + twinkle * pool * 0.6;
        } else {
          color = color * vec3(0.42, 0.46, 0.54);
        }
        color += vec3(1.0, 0.56, 0.2) * candleGlow(vPoint) * 0.5 * (0.35 + 0.65 * exp(-depth / 12.0));
      }
      outColor = vec4(min(color, vec3(1.0)) * coverage, coverage);
    }
  `;

  // A ghost made of the drift's snow, as the app draws it: the drift heaps up and the heap takes the shape of a sheet
  // over a round head, with paws that wave or hold up a sign; it stands in the drift, merging into it, and is lit
  // as the drift is.
  const GHOST_VERTEX = `#version 300 es
    uniform vec2 uView;
    uniform vec2 uCenter;
    uniform float uSize;
    out vec2 vP;
    out vec2 vPoint;
    void main() {
      vec2 corner = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
      vP = corner - 0.5;
      vPoint = uCenter + vec2(vP.x, -vP.y) * uSize;
      gl_Position = vec4(vPoint.x / uView.x * 2.0 - 1.0, 1.0 - vPoint.y / uView.y * 2.0, 0.0, 1.0);
    }
  `;

  const GHOST_FRAGMENT = `#version 300 es
    precision highp float;
    precision highp int;
    in vec2 vP;
    in vec2 vPoint;
    uniform vec2 uCenter;
    uniform float uSize;
    uniform float uSeed;
    uniform float uForm;
    uniform float uEyes;
    uniform float uPaws;
    uniform float uHold;
    uniform float uWave;
    uniform float uTime;
    uniform float uWidth;
    uniform int uNight;
    uniform sampler2D uHeights;
    uniform int uCount;
    uniform vec2 uOrigin;
    ${LIGHT}
    ${CANDLES}
    out vec4 outColor;

    float heightAt(int row, float x) {
      float f = x / ${COLUMN.toFixed(1)} - 0.5;
      float base = floor(f);
      int i = clamp(int(base), 0, uCount - 1);
      int j = min(i + 1, uCount - 1);
      return mix(texelFetch(uHeights, ivec2(i, row), 0).r, texelFetch(uHeights, ivec2(j, row), 0).r, clamp(f - base, 0.0, 1.0));
    }

    // The drift's surface (row 0) or underside (row 1) under a point of the ghost, in its own coordinates, y up.
    float driftAt(int row, float x) {
      return (uCenter.y - uOrigin.y + heightAt(row, uCenter.x + x * uSize - uOrigin.x)) / uSize;
    }

    float hash(vec2 p) {
      p = fract(p * vec2(123.34, 456.21));
      p += dot(p, p + 45.32);
      return fract(p.x * p.y);
    }

    void main() {
      vec2 p = vP;
      float t = uTime + uSeed * 40.0;
      float heap = 0.3 * smoothstep(0.0, 0.5, uForm);
      float shaped = smoothstep(0.4, 1.0, uForm);
      vec2 q = vec2(p.x - sin(t * 1.2 + p.y * 3.5) * 0.02 * (0.22 - p.y) * shaped, p.y - uWave * 0.025 * sin(t * 6.0));
      float side = 0.17 + pow(max(0.22 - q.y, 0.0), 1.3) * 0.35;
      float sheet = q.y > 0.22 ? 0.17 - length(q - vec2(0.0, 0.22)) : side - abs(q.x);
      float ground = driftAt(0, p.x);
      float skirt = ground + 0.07 * (1.0 - smoothstep(0.0, 0.45, abs(p.x))) - p.y;
      float blend = max(0.05 - abs(sheet - skirt), 0.0) / 0.05;
      float formed = max(sheet, skirt) + blend * blend * 0.05 * 0.25;
      for (int h = 0; h < 2; h++) {
        float hand = h == 0 ? -1.0 : 1.0;
        float up = max(uPaws, uWave);
        float angle = mix(-1.35, 0.6 + 0.12 * sin(t * 9.0 + hand), uPaws);
        if (hand > 0.0) {
          angle = mix(angle, 0.35, uHold);
          up = max(up, uHold);
        }
        vec2 joint = vec2(hand * 0.17, 0.1);
        for (int k = 1; k <= 3; k++) {
          vec2 straight = vec2(hand * 0.17, 0.1) + vec2(hand * cos(angle), sin(angle)) * (0.057 * float(k));
          float x = hand * (0.17 + 0.07 * float(k));
          vec2 next = mix(straight, vec2(x, 0.12 + 0.045 * sin(t * 6.0 - x * 12.0)), uWave);
          vec2 bone = next - joint;
          float along = clamp(dot(q - joint, bone) / max(dot(bone, bone), 1e-5), 0.0, 1.0);
          float radius = 0.045 * (0.4 + 0.6 * up) * (1.0 - 0.08 * float(k - 1) - 0.08 * along);
          float paw = radius - length(q - joint - bone * along);
          float join = max(0.03 - abs(formed - paw), 0.0) / 0.03;
          formed = max(formed, paw) + join * join * 0.03 * 0.25;
          joint = next;
        }
      }
      float inside = mix(ground + heap * (1.0 - smoothstep(0.0, 0.34, abs(p.x))) - p.y, formed, shaped);
      float under = ground - p.y;
      float sunk = (1.0 - smoothstep(0.13, 0.2, under)) * (1.0 - smoothstep(0.25, 0.45, abs(p.x)))
        * smoothstep(0.0, 0.01, p.y - driftAt(1, p.x));
      float a = smoothstep(0.0, 0.02, inside) * max(1.0 - smoothstep(-0.015, 0.0, under), sunk);
      vec2 slope = vec2(dFdx(inside), dFdy(inside));
      if (a < 0.002) discard;

      float depth = max(inside, 0.0) * uSize;
      float lit = length(slope) > 0.0 ? dot(normalize(-slope), normalize(vec2(-0.5, 1.0))) : 1.0;
      float folds = (0.5 + 0.5 * sin(q.x / side * 7.5 + sin(q.y * 5.0 + t * 0.9) * 0.8)) * (1.0 - smoothstep(-0.2, 0.18, q.y)) * shaped;
      float shade = (1.0 - exp(-depth / 30.0)) * 0.32 + (1.0 - lit) * 0.6 * exp(-depth / 5.0) + folds * 0.18;
      vec3 surface = vec3(0.925, 0.94, 0.965);
      vec3 shadow = vec3(0.72, 0.78, 0.88);
      vec3 color = mix(surface, shadow, clamp(shade, 0.0, 1.0));
      color = mix(color, vec3(0.975, 0.982, 0.995), exp(-depth * 0.9) * 0.6);
      float below = max(under, 0.0) * uSize;
      vec3 drift = mix(surface, shadow, clamp((1.0 - exp(-below / 30.0)) * 0.32 + 0.064 * exp(-below / 5.0), 0.0, 1.0));
      color = mix(color, drift, smoothstep(0.0, 0.15 * uSize, below));
      color += (hash(floor(gl_FragCoord.xy)) - 0.5) * 0.02;

      if (uNight == 1) {
        vec3 warm = vec3(1.0, 0.86, 0.66);
        if (uLamp.z > 0.5) {
          float spread = max(uWidth * 0.28, 300.0);
          float dx = (vPoint.x - uLamp.x) / spread;
          float pool = exp(-dx * dx) / (1.0 + max(vPoint.y - uLamp.y, 0.0) / 1400.0);
          color = color * (vec3(0.16, 0.18, 0.23) + warm * pool * 1.15);
        } else {
          color = color * vec3(0.42, 0.46, 0.54);
        }
        color += vec3(1.0, 0.56, 0.2) * candleGlow(vPoint) * 0.5 * (0.35 + 0.65 * exp(-depth / 12.0));
      }

      float blink = step(fract(t * 0.29 + (1.0 + uSeed) * 7.0), 0.035);
      vec2 eye = vec2(0.03, 0.042 * (1.0 - 0.85 * blink));
      float eyes = 0.0;
      for (int k = 0; k < 2; k++) {
        vec2 e = q - vec2((k == 0 ? -1.0 : 1.0) * 0.065, 0.24);
        eyes = max(eyes, 1.0 - smoothstep(0.75, 1.0, length(e / eye)));
      }
      float mouth = uPaws > 0.05 ? 1.0 - smoothstep(0.75, 1.0, length((q - vec2(0.0, 0.135)) / (vec2(0.026, 0.036) * uPaws))) : 0.0;
      color = mix(color, vec3(0.04, 0.04, 0.06), max(eyes, mouth) * uEyes);
      outColor = vec4(min(color, vec3(1.0)) * a, a);
    }
  `;

  function program(gl, vertex, fragment) {
    const compile = (type, source) => {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(shader));
      return shader;
    };
    const p = gl.createProgram();
    gl.attachShader(p, compile(gl.VERTEX_SHADER, vertex));
    gl.attachShader(p, compile(gl.FRAGMENT_SHADER, fragment));
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
    const uniforms = {};
    for (let i = 0; i < gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i++) {
      const name = gl.getActiveUniform(p, i).name;
      uniforms[name] = gl.getUniformLocation(p, name);
    }
    return { program: p, uniforms };
  }

  const SNOW_UNIT = 1;

  let tile = null;
  function snowTile() {
    if (!tile) {
      const image = new Image();
      // Told apart by its number, as caches keep pictures for a week.
      image.src = 'assets/snow.webp?v=2';
      tile = image.decode().then(() => image);
    }
    return tile;
  }

  // MARK: - Scene

  // One snowy section of the page: flakes, loose grains, a drift along its bottom and a cap on every
  // [data-ledge] element in it. Night sections are lit by their street lamp, or faintly without one.
  class Scene {
    constructor(section) {
      this.section = section;
      this.night = section.dataset.scene === 'night';
      this.canvas = section.querySelector('canvas.snow');
      this.lightCanvas = section.querySelector('canvas.night-light');
      this.lamp = section.querySelector('.lamp-head');
      this.light = null;
      this.ground = new Layer(GROUND_DEPTH, false);
      this.ledges = [...section.querySelectorAll('[data-ledge]')].map(element => ({ element, layer: new Layer(LEDGE_DEPTH, true) }));
      this.haunted = false;
      this.boo = section.querySelector('.boo');
      this.candles = [];
      this.ghost = null;
      this.falling = null;
      this.flakes = [];
      this.grains = [];
      this.motes = [];
      this.dust = [];
      this.dustLeft = DUST_AT_ONCE;
      this.cursor = null;
      this.cursorVelocity = [0, 0];
      this.gust = null;
      this.menuWind = [0, 0];
      this.time = rand(0, 100);
      this.nextGhost = this.time + 2;
      this.visible = false;
      // Autumn Leaves, Rain and Cherry Blossom: the app's own simulation (engine.js), and when it is on its way out.
      this.engine = null;
      this.renderer = null;
      this.retiring = null;
      this.boxes = [];
      this.width = 0;
      this.height = 0;
      this.setUpGL();
    }

    setUpGL() {
      const gl = this.canvas.getContext('webgl2', { premultipliedAlpha: true, antialias: false });
      if (!gl) {
        this.canvas.hidden = true;
        return;
      }
      try {
        this.sprite = program(gl, SPRITE_VERTEX, SPRITE_FRAGMENT);
        this.pile = program(gl, PILE_VERTEX, PILE_FRAGMENT);
      } catch (error) {
        console.warn('Snowhush: snow disabled,', error);
        this.canvas.hidden = true;
        return;
      }
      this.gl = gl;
      this.setUpSnow();
      this.spriteBuffer = gl.createBuffer();
      this.spriteVAO = gl.createVertexArray();
      gl.bindVertexArray(this.spriteVAO);
      gl.bindBuffer(gl.ARRAY_BUFFER, this.spriteBuffer);
      const position = gl.getAttribLocation(this.sprite.program, 'aPosition');
      const look = gl.getAttribLocation(this.sprite.program, 'aLook');
      gl.enableVertexAttribArray(position);
      gl.vertexAttribPointer(position, 2, gl.FLOAT, false, 24, 0);
      gl.enableVertexAttribArray(look);
      gl.vertexAttribPointer(look, 4, gl.FLOAT, false, 24, 8);
      gl.bindVertexArray(null);
      this.pileVAO = gl.createVertexArray();
      this.textures = new Map();
      this.spriteData = new Float32Array(0);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    }

    /// The tile of snow grains, on its own texture unit, where the app's simulation finds it too. Smooth snow of the
    /// same shade stands in until it has loaded.
    setUpSnow() {
      const gl = this.gl;
      const texture = gl.createTexture();
      const fill = upload => {
        gl.activeTexture(gl.TEXTURE0 + SNOW_UNIT);
        gl.bindTexture(gl.TEXTURE_2D, texture);
        upload();
        gl.activeTexture(gl.TEXTURE0);
      };
      fill(() => {
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([96, 209, 128, 255]));
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      });
      snowTile().then(image => fill(() => {
        gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, gl.RGBA, gl.UNSIGNED_BYTE, image);
        gl.generateMipmap(gl.TEXTURE_2D);
        // Two pixels to a point, or one, as the page is drawn.
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_BASE_LEVEL, (window.devicePixelRatio || 1) < 1.5 ? 1 : 0);
      })).catch(error => console.warn('Snowhush: smooth snow,', error));
    }

    /// Pumpkins in the street's drift and a ghost rising out of it; turned off, the ghost pours back into the drift.
    haunt(on) {
      on = on && this.section.classList.contains('street') && Boolean(this.boo);
      if (on && this.gl && !this.ghostProgram) {
        try {
          this.ghostProgram = program(this.gl, GHOST_VERTEX, GHOST_FRAGMENT);
        } catch (error) {
          console.warn('Snowhush: no ghosts,', error);
        }
      }
      if (!on && this.ghost) {
        this.pourGhost(this.ghost, 0);
        this.ghost = null;
      }
      if (on && !this.haunted) this.nextGhost = this.time + 2;
      this.haunted = on;
      if (this.boo) this.boo.style.visibility = 'hidden';
      if (this.width) this.measure();
    }

    get layers() {
      return ledgesActive() ? [this.ground, ...this.ledges.map(ledge => ledge.layer)] : [this.ground];
    }

    measure() {
      const rect = this.section.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const first = this.width === 0;
      this.width = rect.width;
      this.height = rect.height;
      this.dpr = dpr;
      for (const canvas of [this.canvas, this.lightCanvas]) {
        if (!canvas) continue;
        canvas.width = Math.round(rect.width * dpr);
        canvas.height = Math.round(rect.height * dpr);
      }
      // Sunk a little below the edge so no sliver of background shows under the drift after rounding.
      this.ground.place(0, rect.height + 2, rect.width);
      this.boxes = this.ledges.map(({ element, layer }) => {
        const box = element.getBoundingClientRect();
        layer.place(box.left - rect.left, box.top - rect.top, box.width, Number(element.dataset.ledge), 2.5);
        return { x: box.left - rect.left, y: box.top - rect.top, w: box.width, h: box.height, radius: Number(element.dataset.ledge) };
      });
      if (this.engine && (this.engine.width !== rect.width || this.engine.height !== rect.height)) this.engine.resize(rect.width, rect.height);
      if (first) {
        const target = this.target();
        while (this.flakes.length < target) this.flakes.push(this.makeFlake(rand(-20, this.height)));
      }
      if (this.lamp) {
        const lamp = this.lamp.getBoundingClientRect();
        this.light = { x: lamp.left + lamp.width / 2 - rect.left, y: lamp.top + lamp.height * 0.66 - rect.top };
        if (this.lightCanvas) this.paintLight();
      }
      this.candles = [];
      if (this.haunted) {
        this.candles = [...this.section.querySelectorAll('.pumpkin')].map(element => {
          const box = element.getBoundingClientRect();
          return { x: box.left + box.width / 2 - rect.left, y: box.top + box.height * 0.6 - rect.top };
        });
      }
      this.draw();
    }

    target() {
      if (settings.quit || !onlySnow()) return 0;
      return Math.round(density(settings.intensity) * this.width * this.height / 1e6);
    }

    wind() {
      return this.breeze() + this.gustSpeed();
    }

    breeze() {
      const t = this.time;
      return 10 * Math.sin(t * 0.07) + 6 * Math.sin(t * 0.19 + 1.7) + 3 * Math.sin(t * 0.43 + 4.1) + this.menuWind[0] * WIND_MAX;
    }

    /// How much faster than in still air things fall in the menu's wind: an updraft holds them back, a downdraft drives them.
    fallScale() {
      const up = this.menuWind[1];
      return up > 0 ? 1 - 0.7 * up : 1 - 1.5 * up;
    }

    makeFlake(y) {
      const near = Math.random() < 0.02;
      const depth = near ? 1 : Math.pow(Math.random(), 1.6);
      const fall = near ? rand(75, 100) : 16 + depth * 50 + rand(0, 10);
      return {
        x: rand(-30, this.width + 30),
        y,
        vx: this.wind() * (0.35 + 0.65 * depth),
        vy: fall * this.fallScale(),
        fall,
        size: near ? rand(8, 13) : 1.4 + depth * 4.4 + rand(0, 1),
        depth,
        alpha: near ? 0.28 : 0.4 + depth * 0.5,
        soft: near ? 0.95 : 0.75 - depth * 0.45,
        phase: rand(0, PHASE_WRAP),
        swayRate: rand(0.5, 1.4),
        swayAmount: near ? rand(10, 20) : rand(4, 9) + depth * 10,
        settles: !near,
      };
    }

    paintLight() {
      const ctx = this.lightCanvas.getContext('2d');
      const { x, y } = this.light;
      ctx.setTransform(this.dpr, 0, 0, this.dpr, 0, 0);
      ctx.clearRect(0, 0, this.width, this.height);
      const halo = ctx.createRadialGradient(x, y, 0, x, y, 440);
      halo.addColorStop(0, 'rgba(255,214,150,0.30)');
      halo.addColorStop(0.35, 'rgba(255,214,150,0.10)');
      halo.addColorStop(1, 'rgba(255,214,150,0)');
      ctx.fillStyle = halo;
      ctx.fillRect(0, 0, this.width, this.height);
      const spread = 30 + (this.height - y) * 0.5;
      const beam = ctx.createLinearGradient(0, y, 0, this.height);
      beam.addColorStop(0, 'rgba(255,220,165,0.22)');
      beam.addColorStop(0.85, 'rgba(255,220,165,0.03)');
      beam.addColorStop(1, 'rgba(255,220,165,0)');
      ctx.filter = 'blur(16px)';
      ctx.fillStyle = beam;
      ctx.beginPath();
      ctx.moveTo(x - 26, y);
      ctx.lineTo(x + 26, y);
      ctx.lineTo(x + spread, this.height);
      ctx.lineTo(x - spread, this.height);
      ctx.closePath();
      ctx.fill();
      ctx.filter = 'none';
    }

    // MARK: Simulation

    step(dt, pointer) {
      this.time += dt;
      this.menuWind = windNow();
      this.trackCursor(pointer, dt);
      this.blow(dt);
      // Where each window's snow tops out: whatever is above can't land on it. Something landed raises it.
      for (const { layer } of this.ledges) layer.peak = layer.y - layer.h.reduce((top, h) => Math.max(top, h), 0);
      this.advanceFlakes(dt);
      this.advanceGrains(dt);
      this.advanceMotes(dt);
      this.advanceDust(dt);
      if (this.haunted) this.hauntStep();
      this.settle(dt);
      // No new snow falls until the gust has carried off the last flake, then the snowfall starts again from the top.
      const target = this.blowing ? 0 : this.target();
      // New flakes queue in a band one section high above the top, so a change in Intensity comes in from the top
      // at once and moves down the page as a front.
      while (this.flakes.length < target) this.flakes.push(this.makeFlake(-rand(0, this.height)));
      for (const layer of this.layers) layer.refreshTop();
      if (this.engine) {
        this.engine.windows(ledgesActive() ? this.boxes : [], dt);
        this.engine.wind(...this.menuWind);
        this.engine.step(dt, this.cursor);
        if (this.retiring !== null && this.time - this.retiring > 5) this.stopEngine();
      }
    }

    /// Starts the app's simulation for other kinds. From the snow, it starts empty: the page's snow blows away while
    /// the gust clears the way, and the other kinds fall from the top after it.
    startEngine(module, modes) {
      if (!this.gl) return;
      if (this.engine && this.retiring === null) {
        this.engine.switchTo(modes, reduceMotion.matches);
        return;
      }
      this.stopEngine();
      try {
        this.engine = new SnowhushEngine.Engine(module, this.width, this.height, 0, ['snow']);
        this.renderer ??= new SnowhushEngine.Renderer(this.gl, this.engine);
      } catch (error) {
        console.warn('Snowhush: no', modes.join(' and '), error);
        this.stopEngine();
        return;
      }
      this.engine.switchTo(modes, reduceMotion.matches);
      this.engine.windows(ledgesActive() ? this.boxes : [], 0);
      this.tuneEngine();
    }

    /// Back to the page's snow: what the app's simulation has on screen blows away, then it goes.
    retireEngine() {
      if (!this.engine || this.retiring !== null) return;
      this.retiring = this.time;
      this.engine.intensity(0);
      this.engine.blow(reduceMotion.matches);
    }

    stopEngine() {
      this.engine?.free();
      this.engine = null;
      this.retiring = null;
    }

    tuneEngine() {
      const engine = this.engine;
      if (!engine || this.retiring !== null) return;
      engine.intensity(settings.intensity);
      engine.opacity(settings.opacity);
      engine.accumulates(settings.accumulate);
      engine.ground(settings.ground);
      engine.thaws(settings.melt);
    }

    /// The highest snow surface crossed while falling from `from` to `to` at `x`.
    landing(x, from, to) {
      let hit = null;
      let highest = Infinity;
      if (ledgesActive()) {
        for (const { layer } of this.ledges) {
          if (to < layer.peak || from > layer.y + layer.bedDepth) continue;
          const i = layer.index(x);
          if (i < 0) continue;
          const surface = layer.surface(i);
          if (from <= layer.floorY(i) && to >= surface && surface < highest) {
            hit = { layer, i };
            highest = surface;
          }
        }
      }
      if (hit || !settings.ground) return hit;
      const i = this.ground.clamped(x);
      return to >= this.ground.surface(i) ? { layer: this.ground, i } : null;
    }

    advanceFlakes(dt) {
      const wind = this.breeze();
      const lift = this.fallScale();
      const follow = Math.min(1, dt * 1.2);
      const settle = Math.min(1, dt * 1.6);
      const target = this.blowing ? 0 : this.target();
      let wake = null;
      if (this.cursor) {
        let [wx, wy] = this.cursorVelocity;
        const speed = Math.hypot(wx, wy);
        if (speed > 500) {
          wx *= 500 / speed;
          wy *= 500 / speed;
        }
        if (speed > 20) wake = { x: this.cursor.x, y: this.cursor.y, vx: wx, vy: wy };
      }

      const flakes = this.flakes;
      for (let i = flakes.length - 1; i >= 0; i--) {
        const f = flakes[i];
        if (f.blown) {
          // The nearer the flake, the faster the gust seems to carry it.
          f.vx += (f.blown * GUST_WIND * (1.3 + 1.3 * f.depth) - f.vx) * Math.min(1, dt * 2.5);
        } else {
          f.vx += (wind * (0.35 + 0.65 * f.depth) - f.vx) * follow;
        }
        f.vy += (f.fall * lift - f.vy) * settle;
        if (wake) {
          const dx = f.x - wake.x, dy = f.y - wake.y;
          const distance = Math.hypot(dx, dy);
          if (distance < 80) {
            const falloff = 1 - distance / 80;
            const k = Math.min(1, falloff * falloff * 4 * dt);
            f.vx += (wake.vx - f.vx) * k;
            f.vy += (wake.vy - f.vy) * k;
          }
        }
        f.phase += f.swayRate * dt;
        if (f.phase > PHASE_WRAP) f.phase -= PHASE_WRAP;
        const sway = (Math.cos(f.phase) + 0.3 * Math.cos(f.phase * 2.3)) * f.swayAmount;
        const flutter = 1 + 0.12 * Math.sin(f.phase * 1.3);
        const from = f.y;
        f.x += (f.vx + sway) * dt;
        f.y += f.vy * flutter * dt;
        // Carried off by a gust, a flake leaves for good instead of coming round again.
        let gone = Boolean(f.blown) && (f.x < -30 || f.x > this.width + 30);
        if (f.x < -30) f.x += this.width + 60;
        else if (f.x > this.width + 30) f.x -= this.width + 60;

        if (!gone && f.settles && settings.accumulate && !f.blown) {
          const hit = this.landing(f.x, from, f.y);
          if (hit) {
            hit.layer.peak = -Infinity;
            const missed = hit.layer.deposit(f.size * f.size * DEPOSITION * hit.layer.fill(hit.i), f.x);
            this.dropPast(hit.layer, missed, f.x, 0);
            gone = true;
          }
        }
        if (f.y > this.height + f.size * 2) gone = true;
        if (!gone) continue;
        if (Math.random() * flakes.length < target) {
          flakes[i] = this.makeFlake(-rand(4, 40));
        } else {
          flakes[i] = flakes[flakes.length - 1];
          flakes.pop();
        }
      }
    }

    advanceGrains(dt) {
      const damping = Math.exp(-GRAIN_DRAG * dt);
      const grains = this.grains;
      for (let i = grains.length - 1; i >= 0; i--) {
        const g = grains[i];
        const from = g.y;
        if (g.blown) {
          // Light powder: the wind keeps it moving toward the edge it was blown to, and it barely sinks.
          g.vx += ((g.vx < 0 ? -GUST_WIND : GUST_WIND) * 1.6 - g.vx) * Math.min(1, dt * 2);
          g.vy += GRAVITY * 0.08 * dt;
        } else {
          g.vy += GRAVITY * dt;
          g.vx *= damping;
          g.vy *= damping;
        }
        g.x += g.vx * dt;
        g.y += g.vy * dt;
        let gone = g.x < -10 || g.x > this.width + 10 || g.y > this.height + 20;
        if (!gone && !g.blown && g.vy >= 0) {
          const hit = this.landing(g.x, from, g.y);
          if (hit) hit.layer.peak = -Infinity;
          if (hit && g.lump) {
            this.burst(g, hit.layer);
            gone = true;
          } else if (hit) {
            const missed = hit.layer.deposit(g.area, g.x);
            this.dropPast(hit.layer, missed, g.x, g.vx * 0.5);
            gone = true;
          }
        }
        if (gone) {
          grains[i] = grains[grains.length - 1];
          grains.pop();
        }
      }
    }

    advanceMotes(dt) {
      const damping = Math.exp(-3.2 * dt);
      const drift = this.wind() * 0.4;
      const motes = this.motes;
      for (let i = motes.length - 1; i >= 0; i--) {
        const m = motes[i];
        m.age += dt;
        if (m.age >= m.life) {
          motes[i] = motes[motes.length - 1];
          motes.pop();
          continue;
        }
        m.vy += 35 * dt;
        m.vx *= damping;
        m.vy *= damping;
        m.x += (m.vx + drift) * dt;
        m.y += m.vy * dt;
      }
    }

    /// Throws up dust where `area` of snow goes off at a speed, at most `most` pieces: mostly fine crystals, now and then
    /// a wisp of haze. `force` is how hard it is thrown; snow only pouring off an edge raises none.
    raiseDust(area, [x, y], [vx, vy], [sx, sy] = [2, 2], force = smoothstep(50, 340, Math.hypot(vx, vy)), most = 10) {
      // The more of it hangs there already, the less joins it, so there is always some to spare for what comes next.
      const expected = Math.min(area * DUST_SHARE * force, most) * (1 - this.dust.length / MAX_DUST);
      if (expected <= 0) return;
      const count = Math.min(Math.floor(expected + Math.random()), this.dustLeft, MAX_DUST - this.dust.length);
      this.dustLeft -= count;
      // The air stops the lightest at once however hard they are thrown.
      const speed = Math.hypot(vx, vy);
      const slowed = speed > 900 ? 900 / speed : 1;
      for (let k = 0; k < count; k++) {
        const haze = Math.random() < 0.08;
        const angle = rand(0, 2 * Math.PI);
        const burst = (24 + speed * slowed * 0.26) * Math.sqrt(Math.random());
        const carried = slowed * rand(0.1, 1);
        this.dust.push({
          x: x + rand(-sx, sx),
          y: y - rand(0, sy),
          vx: vx * carried + Math.cos(angle) * burst,
          vy: vy * carried - (Math.sin(angle) * 0.8 + 0.45) * burst,
          size: haze ? rand(12, 30) : 1.4 + 2.6 * Math.random() ** 3,
          alpha: haze ? rand(0.07, 0.15) : rand(0.6, 1),
          soft: haze ? 1 : 0.35,
          age: 0,
          life: haze ? rand(0.6, 1.3) : rand(0.6, 1.8),
          phase: rand(0, 2 * Math.PI),
        });
      }
    }

    /// Dust soon loses its speed, hangs and drifts down, melting into the air; it lands on nothing.
    advanceDust(dt) {
      this.dustLeft = DUST_AT_ONCE;
      const drift = this.breeze();
      const lift = this.fallScale();
      const dust = this.dust;
      for (let i = dust.length - 1; i >= 0; i--) {
        const d = dust[i];
        d.age += dt;
        if (d.age >= d.life) {
          dust[i] = dust[dust.length - 1];
          dust.pop();
          continue;
        }
        // The smaller, the sooner the air has it, and the slower it sinks.
        const weight = Math.min(d.size, 4);
        const hold = Math.min(1, dt * (6.5 - weight));
        d.phase += 3.1 * dt;
        d.vx += (drift + 26 * Math.sin(d.phase) - d.vx) * hold;
        d.vy += ((14 + 13 * weight) * lift - d.vy) * hold;
        d.x += d.vx * dt;
        d.y += d.vy * dt;
      }
    }

    /// A few columns at a time hold together as a lump; the rest pours off as powder.
    throwLump(area, [x, y]) {
      const pieces = Math.floor(area / 90) + 1;
      const share = area / pieces;
      for (let k = 0; k < pieces && this.grains.length < MAX_GRAINS; k++) {
        this.grains.push({
          x: x + rand(-2, 2),
          y: y + rand(-1, 1),
          // Lumps break away a moment before the powder around them, so a falling sheet comes apart.
          vx: rand(-25, 25),
          vy: rand(0, 80),
          area: share,
          size: Math.min(11, Math.sqrt(share) * 1.05),
          lump: rand(0.05, 1),
        });
      }
    }

    /// A lump hitting the snow: most of it packs in where it lands, a few crumbs hop off and a puff of powder rises.
    burst(lump, layer) {
      const impact = Math.max(0, lump.vy);
      const force = Math.min(Math.max(impact / 900, 0.35), 1.3);
      const crumbs = lump.area * 0.18;
      for (const spot of [-0.3, 0, 0.3]) {
        const x = lump.x + spot * lump.size;
        this.dropPast(layer, layer.deposit((lump.area - crumbs) / 3, x), x, lump.vx * 0.3);
      }
      const surface = layer.surface(layer.clamped(lump.x));
      this.raiseDust(lump.area * 0.5, [lump.x, surface], [lump.vx * 0.3, -impact * 0.25], [lump.size * 0.6, 3], force);
      this.release(crumbs, [lump.x, surface - 1], [lump.vx * 0.3, -impact * rand(0.08, 0.16)], [lump.size * 0.4, 1], 0.6);
      const count = Math.min(MAX_MOTES - this.motes.length, Math.floor(2 + lump.size * 0.6 * force));
      for (let k = 0; k < count; k++) {
        const angle = rand(0.15, Math.PI - 0.15);
        const speed = rand(25, 110) * force;
        this.motes.push({
          x: lump.x + rand(-0.5, 0.5) * lump.size,
          y: surface - rand(0, lump.size * 0.4),
          vx: Math.cos(angle) * speed * 1.4 + lump.vx * 0.2,
          vy: -Math.sin(angle) * speed * 0.6,
          size: rand(0.3, 0.6) * lump.size + 1,
          alpha: rand(0.1, 0.22),
          age: 0,
          life: rand(0.45, 0.9),
        });
      }
    }

    settle(dt) {
      // Melting nearly keeps pace with the snowfall, so heavier snowfall builds drifts only a little higher.
      const falling = density(settings.intensity);
      const meltPace = falling > 0 ? BUILDUP * (falling / THAW_BALANCE) ** THAW_EXPONENT : 1;
      for (const layer of this.layers) {
        const bare = layer === this.ground && !settings.ground;
        if (!settings.accumulate || settings.melt || bare) {
          const floor = !settings.accumulate || bare ? 0 : layer === this.ground ? THAW_DEPTH : LEDGE_THAW_DEPTH;
          layer.thaw(dt * meltPace, floor);
        }
        layer.relax(REPOSE);
        if (layer.spill[0] > 1.5) {
          this.release(layer.spill[0], this.edgePoint(layer, true), [-6, 15], [0.25, 1]);
          layer.spill[0] = 0;
        }
        if (layer.spill[1] > 1.5) {
          this.release(layer.spill[1], this.edgePoint(layer, false), [6, 15], [0.25, 1]);
          layer.spill[1] = 0;
        }
      }
    }

    release(area, [x, y], [vx, vy], [sx, sy] = [1, 1], scatter = 0) {
      if (area <= 0.02) return;
      const room = MAX_GRAINS - this.grains.length;
      if (room <= 0) {
        this.ground.deposit(area, x);
        return;
      }
      this.raiseDust(area, [x, y], [vx, vy], [sx, sy]);
      const count = Math.min(room, Math.max(1, Math.min(6, Math.floor(area / 3))));
      const share = area / count;
      for (let k = 0; k < count; k++) {
        const spread = 1 + rand(-scatter, scatter);
        this.grains.push({
          x: x + rand(-sx, sx),
          y: y - rand(0, sy),
          vx: vx * spread + rand(-12, 12) - 40 * scatter * rand(-1, 1),
          vy: vy * spread + rand(-8, 10),
          area: share,
          size: Math.min(5, Math.max(1.1, Math.sqrt(share) * 1.05)),
        });
      }
    }

    /// Snow that lands past the end of a ledge drops off that end instead.
    dropPast(layer, area, x, vx) {
      if (!layer.open || area <= 0.05) return;
      const left = x < layer.x + layer.width / 2;
      this.release(area, this.edgePoint(layer, left), [vx, 10], [0.25, 1]);
    }

    /// Just past the layer's end, at the height the snow reaches on the end column, which on a rounded corner lies down the curve.
    edgePoint(layer, left) {
      const end = left ? 0 : layer.count - 1;
      return [left ? layer.x - 0.75 : layer.x + layer.width + 0.75, layer.surface(end)];
    }

    /// Lets go of every window's snow at once: it falls as lumps and loose powder.
    shed() {
      for (const { layer } of this.ledges) {
        let start = 0;
        while (start < layer.count) {
          const end = Math.min(layer.count, start + Math.floor(rand(2, 7)));
          let area = 0, top = Infinity, bottom = -Infinity;
          for (let i = start; i < end; i++) {
            if (layer.h[i] <= 0.05) continue;
            area += layer.h[i] * COLUMN;
            top = Math.min(top, layer.surface(i));
            bottom = Math.max(bottom, layer.floorY(i));
          }
          // It comes away in a cloud of its own dust, all along the window, and draws the dust down after it.
          if (area > 0) {
            this.dustLeft = DUST_AT_ONCE;
            const most = DUST_AT_ONCE * 3 * (end - start) / layer.count;
            this.raiseDust(area * 0.6, [(layer.centerX(start) + layer.centerX(end - 1)) / 2, bottom], [0, 420], [(end - start) * COLUMN / 2, bottom - top], 0.8, most);
          }
          const cohesion = area > 14 ? rand(0.4, 0.7) : 0;
          for (let i = start; i < end; i++) {
            const h = layer.h[i];
            if (h > 0.05) this.release(h * COLUMN * (1 - cohesion), [layer.centerX(i), layer.floorY(i)], [0, 0], [COLUMN / 2, h], 0.25);
          }
          if (cohesion > 0) this.throwLump(area * cohesion, [(layer.centerX(start) + layer.centerX(end - 1)) / 2, (top + bottom) / 2]);
          start = end;
        }
        layer.clear();
      }
    }

    // MARK: Gust

    get blowing() {
      return this.gust !== null && !this.gust.calm;
    }

    gustSpeed() {
      if (!this.blowing) return 0;
      const age = this.time - this.gust.start;
      return this.gust.direction * GUST_WIND * smoothstep(0, 0.12, age) * (1 - smoothstep(0.9, GUST_LENGTH, age));
    }

    /// Where the gust's front is `age` seconds in, coming in from `margin` past the windward edge.
    /// It hits at full speed and eases off as it crosses.
    gustFront(age, direction, margin) {
      const t = Math.min(Math.max(age / GUST_SWEEP, 0), 1);
      const travel = (this.width + 2 * margin) * (1 - (1 - t) * (1 - t));
      return direction > 0 ? -margin + travel : this.width + margin - travel;
    }

    /// Clears all the snow: a gust in `direction` lifts it off the ground and the windows and blows it off the page.
    blowAway(direction) {
      this.gust = { start: this.time, direction: direction < 0 ? -1 : 1, calm: false };
    }

    blow(dt) {
      const gust = this.gust;
      if (!gust) return;
      const age = this.time - gust.start;
      if (age >= GUST_LENGTH && !this.flakes.some(f => f.blown)) {
        this.gust = null;
        return;
      }
      const margin = 40;
      const front = this.gustFront(age, gust.direction, margin);
      // Whatever the front has long passed is gone by now, however deep it was.
      const finish = age > GUST_SWEEP + 0.8;
      const trailing = this.gustFront(age - GUST_LAG, gust.direction, margin);
      for (const f of this.flakes) {
        // Each flake is caught a little further behind, so the snowfall doesn't go as one straight line.
        if (!f.blown && (finish || (trailing - f.x) * gust.direction > f.phase / PHASE_WRAP * 240)) f.blown = gust.direction;
      }
      for (const layer of this.layers) {
        let dust = 0;
        for (let i = 0; i < layer.count; i++) {
          const height = layer.h[i];
          if (height <= 0) continue;
          const x = layer.centerX(i);
          if ((front - x) * gust.direction <= 0) continue;
          const surface = layer.surface(i);
          const loss = finish ? height : Math.min(height, (height * 8 + 50) * dt);
          layer.h[i] = height - loss;
          dust += loss * COLUMN;
          while (dust >= 3.5) {
            this.lift(x, surface, gust.direction);
            dust -= 3.5;
          }
        }
      }
    }

    /// A pinch of snow torn off by the gust: a grain of powder, now and then with a faint puff around it.
    lift(x, y, direction) {
      if (this.grains.length >= MAX_GRAINS) return;
      this.grains.push({
        x: x + rand(-1, 1),
        y: y + rand(0, 3),
        vx: direction * rand(800, 1800),
        vy: -rand(60, 420),
        area: 0,
        size: rand(1.1, 2.6),
        blown: true,
      });
      if (Math.random() >= 0.35 || this.motes.length >= MAX_MOTES) return;
      this.motes.push({ x, y, vx: direction * rand(200, 600), vy: -rand(20, 120), size: rand(6, 14), alpha: rand(0.06, 0.14), age: 0, life: rand(0.6, 1.3) });
    }

    clear() {
      this.gust = null;
      this.flakes.length = 0;
      this.grains.length = 0;
      this.motes.length = 0;
      this.dust.length = 0;
      this.ground.clear();
      for (const { layer } of this.ledges) layer.clear();
    }

    // MARK: Cursor

    trackCursor(pointer, dt) {
      for (const { layer } of this.ledges) layer.held.fill(0);
      this.ground.held.fill(0);
      if (!pointer) {
        this.cursor = null;
        return;
      }
      const rect = this.canvas.getBoundingClientRect();
      const center = { x: pointer.x - rect.left + CURSOR_OFFSET[0], y: pointer.y - rect.top + CURSOR_OFFSET[1] };
      const previous = this.cursor;
      this.cursor = center;
      if (!previous) return;

      const dx = center.x - previous.x, dy = center.y - previous.y;
      const distance = Math.hypot(dx, dy);
      let vx = dx / Math.max(dt, 1 / 240), vy = dy / Math.max(dt, 1 / 240);
      const speed = Math.hypot(vx, vy);
      if (speed > 3000) {
        vx *= 3000 / speed;
        vy *= 3000 / speed;
      }
      this.cursorVelocity[0] += (vx - this.cursorVelocity[0]) * 0.5;
      this.cursorVelocity[1] += (vy - this.cursorVelocity[1]) * 0.5;

      const r = CURSOR_RADIUS;
      const top = Math.min(center.y, previous.y) - r, bottom = Math.max(center.y, previous.y) + r;
      const left = Math.min(center.x, previous.x) - r, right = Math.max(center.x, previous.x) + r;
      const touched = this.layers.filter(layer =>
        bottom >= layer.y - layer.top - 1 && top <= layer.y + layer.bedDepth
        && right >= layer.x && left <= layer.x + layer.width
        && (layer === this.ground || layer.top > 0.01));
      if (!touched.length) return;
      if (distance > 400) {
        for (const layer of touched) this.carve(layer, center, [0, 0], 0, true);
        return;
      }
      const steps = Math.floor(distance / (r * 0.5)) + 1;
      // Each stretch of the way throws up its own share of the dust, or the first would take it all.
      const spare = this.dustLeft;
      for (let s = 1; s <= steps; s++) {
        this.dustLeft = Math.floor(spare * s / steps) - Math.floor(spare * (s - 1) / steps);
        const p = { x: previous.x + dx * s / steps, y: previous.y + dy * s / steps };
        for (const layer of touched) this.carve(layer, p, [vx, vy], distance / steps, s === steps);
      }
    }

    carve(layer, center, velocity, travel, final) {
      const r = CURSOR_RADIUS;
      const lower = Math.max(0, Math.floor((center.x - r - layer.x) / COLUMN));
      const upper = Math.min(layer.count - 1, Math.floor((center.x + r - layer.x) / COLUMN));
      if (lower > upper) return;
      const local = layer.y - center.y;
      const speed = Math.hypot(velocity[0], velocity[1]);
      const sprayShare = smoothstep(60, 420, speed);
      let pushedLeft = 0, pushedRight = 0;

      for (let i = lower; i <= upper; i++) {
        const x = layer.centerX(i);
        const dx = x - center.x;
        const reach = r * r - dx * dx;
        if (reach <= 0) continue;
        const half = Math.sqrt(reach);
        const bedLevel = -layer.bed[i];
        const bottom = Math.max(0, local - half - bedLevel);
        const top = local + half - bedLevel;
        if (top <= bottom) continue;
        const h = layer.h[i];
        const buried = h > top;
        if (final && !buried && h >= bottom - 1) layer.held[i] = 1;
        if (h <= bottom + 0.01) continue;
        // A buried cursor only displaces the snow it sweeps through; the rest rests on top of it.
        const removed = buried ? (top - bottom) * Math.min(1, travel / (2 * r)) : h - bottom;
        if (removed <= 0.001) continue;
        layer.h[i] = Math.max(0, h - removed);
        const area = removed * COLUMN;
        const surface = layer.floorY(i) - (buried ? h - removed : h);
        const sprayed = sprayShare > 0 ? this.emit(area * sprayShare, [x, surface], center, velocity) : 0;
        const side = Math.abs(velocity[0]) > 40 ? velocity[0] : dx;
        if (side < 0) pushedLeft += area - sprayed;
        else pushedRight += area - sprayed;
      }
      for (const [area, x] of [[pushedLeft, center.x - r - COLUMN * 3], [pushedRight, center.x + r + COLUMN * 3]]) {
        if (area <= 0) continue;
        const missed = layer.deposit(area, x);
        this.dropPast(layer, missed, x, velocity[0] * 0.5);
      }
    }

    emit(area, [ox, oy], center, [vx, vy]) {
      if (area <= 0.6 || this.grains.length >= MAX_GRAINS) return 0;
      const count = Math.min(4, Math.floor(area / 1.6) + 1);
      const share = area / count;
      const speed = Math.hypot(vx, vy);
      const offX = ox - center.x, offY = oy - center.y;
      const length = Math.hypot(offX, offY);
      const outX = length > 0.001 ? offX / length : 0;
      const outY = length > 0.001 ? offY / length : -1;
      this.raiseDust(area, [ox, oy], [vx * 0.7 + outX * speed * 0.15, vy * 0.7 + outY * speed * 0.15]);
      for (let k = 0; k < count; k++) {
        const scale = rand(0.55, 1.25), push = speed * rand(0.05, 0.25);
        this.grains.push({
          x: ox + rand(-1, 1),
          y: oy - rand(0, 2),
          vx: vx * scale + outX * push + rand(-30, 30),
          vy: vy * scale + outY * push - speed * rand(0.02, 0.2) + rand(-40, 20),
          area: share,
          size: Math.min(4.2, Math.max(1.1, Math.sqrt(share) * 1.05)),
        });
      }
      return area;
    }

    // MARK: Drawing

    draw() {
      const gl = this.gl;
      if (!gl) return;
      if (this.engine && this.renderer && !settings.quit) {
        // Moonlit in the night sections, as the page's snow is away from its lamp.
        this.renderer.draw(this.engine, this.dpr, this.night ? ENGINE_NIGHT : [1, 1, 1], this.time % 1000);
      } else {
        gl.viewport(0, 0, this.canvas.width, this.canvas.height);
        gl.clearColor(0, 0, 0, 0);
        gl.clear(gl.COLOR_BUFFER_BIT);
      }
      if (settings.quit) return;
      const lamp = this.light ? [this.light.x, this.light.y, 1] : [0, 0, 0];
      const candles = new Float32Array(8);
      this.candles.slice(0, 2).forEach((candle, k) => candles.set([candle.x, candle.y, 1, 0], k * 4));

      gl.useProgram(this.pile.program);
      gl.bindVertexArray(this.pileVAO);
      const u = this.pile.uniforms;
      gl.uniform2f(u.uView, this.width, this.height);
      gl.uniform1f(u.uScale, this.dpr);
      gl.uniform1f(u.uTime, this.time % 1000);
      gl.uniform1f(u.uWidth, this.width);
      gl.uniform1i(u.uNight, this.night ? 1 : 0);
      gl.uniform3f(u.uLamp, ...lamp);
      gl.uniform4fv(u['uCandles[0]'], candles);
      gl.uniform1f(u.uCandleTime, this.time % 1000);
      gl.uniform1i(u.uHeights, 0);
      gl.uniform1i(u.uSnow, SNOW_UNIT);
      gl.activeTexture(gl.TEXTURE0);
      for (const layer of this.layers) {
        if (layer.top <= 0.05) continue;
        let texture = this.textures.get(layer);
        if (!texture) {
          texture = gl.createTexture();
          this.textures.set(layer, texture);
        }
        gl.bindTexture(gl.TEXTURE_2D, texture);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.R32F, layer.count, 2, 0, gl.RED, gl.FLOAT, layer.write());
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.uniform1i(u.uCount, layer.count);
        gl.uniform2f(u.uOrigin, layer.x, layer.y);
        gl.uniform1f(u.uGlass, layer === this.ground ? 1 : 0);
        gl.uniform4f(u.uRect, layer.x, layer.y - layer.top - 4, layer.x + layer.width, layer.y + layer.bedDepth);
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      }

      if (this.ghost) this.drawGhost(lamp, candles);
      if (this.haunted) this.placeSign();
      const total = this.flakes.length + this.grains.length + this.dust.length + this.motes.length;
      if (!total) return;
      if (this.spriteData.length < total * 6) this.spriteData = new Float32Array(Math.ceil(total * 1.5) * 6);
      const data = this.spriteData;
      let k = 0;
      for (const f of this.flakes) {
        data[k++] = f.x; data[k++] = f.y; data[k++] = f.size; data[k++] = f.alpha * settings.opacity; data[k++] = f.soft; data[k++] = 0;
      }
      for (const g of this.grains) {
        data[k++] = g.x; data[k++] = g.y; data[k++] = g.size;
        data[k++] = (g.lump ? 0.97 : g.blown ? 0.8 : 0.95) * settings.opacity; data[k++] = g.lump ? 0.2 : 0.3; data[k++] = g.lump || 0;
      }
      for (const d of this.dust) {
        const t = d.age / d.life;
        data[k++] = d.x; data[k++] = d.y; data[k++] = d.size * (1 + d.soft * t);
        data[k++] = d.alpha * Math.min(1, d.age / 0.04) * (1 - t) * (1 - t * t) * settings.opacity; data[k++] = d.soft; data[k++] = 0;
      }
      for (const m of this.motes) {
        const t = m.age / m.life;
        data[k++] = m.x; data[k++] = m.y; data[k++] = m.size * (1 + t);
        data[k++] = m.alpha * Math.min(1, m.age / 0.06) * Math.pow(1 - t, 1.5) * settings.opacity; data[k++] = 1; data[k++] = 0;
      }
      gl.useProgram(this.sprite.program);
      const s = this.sprite.uniforms;
      gl.uniform2f(s.uView, this.width, this.height);
      gl.uniform1f(s.uScale, this.dpr);
      gl.uniform1f(s.uTime, this.time % 1000);
      gl.uniform1i(s.uNight, this.night ? 1 : 0);
      gl.uniform1i(s.uSnow, SNOW_UNIT);
      gl.uniform3f(s.uLamp, ...lamp);
      gl.uniform4fv(s['uCandles[0]'], candles);
      gl.uniform1f(s.uCandleTime, this.time % 1000);
      gl.bindVertexArray(this.spriteVAO);
      gl.bindBuffer(gl.ARRAY_BUFFER, this.spriteBuffer);
      gl.bufferData(gl.ARRAY_BUFFER, data.subarray(0, k), gl.DYNAMIC_DRAW);
      gl.drawArrays(gl.POINTS, 0, total);
      gl.bindVertexArray(null);
    }
  }

  // MARK: - Halloween

  Object.assign(Scene.prototype, {
    /// The ghost at this moment: how far it has taken shape out of its heap, its eyes, its paws up saying boo, its
    /// right paw holding its sign, the wave along its paws, and how far its sign is up out of the snow.
    ghostLook(ghost) {
      const age = this.time - ghost.born;
      const pulse = (from, up, hold, down) =>
        age < from || age >= from + down ? 0 : age < from + hold ? smoothstep(from, from + up, age) : 1 - smoothstep(from + hold, from + down, age);
      const form = Math.min(smoothstep(0, GHOST.rise, age), 1 - smoothstep(GHOST.settle, GHOST.settle + 1.2, age));
      const since = this.time - ghost.booAt;
      return {
        form,
        eyes: smoothstep(0.85, 1, form),
        paws: since < 0 || since >= 1.3 ? 0 : since < 0.9 ? smoothstep(0, 0.2, since) : 1 - smoothstep(0.9, 1.3, since),
        hold: pulse(GHOST.sign, 0.25, 6.2, 6.7),
        wave: pulse(GHOST.wave, 0.3, 2.4, 2.8),
        signUp: pulse(GHOST.sign, 0.45, 6.1, 6.5),
      };
    },

    ghostPlace(ghost) {
      const ground = this.ground.surface(this.ground.clamped(ghost.x));
      return { ground, center: { x: ghost.x, y: ground - GHOST.size * 0.035 } };
    },

    ghostPaw(ghost, angle) {
      const { center } = this.ghostPlace(ghost);
      return { x: center.x + (0.17 + 0.17 * Math.cos(angle)) * GHOST.size, y: center.y - (0.1 + 0.17 * Math.sin(angle)) * GHOST.size };
    },

    /// Under the lamp a ghost heaps up out of the drift now and then; it says boo as the cursor comes near and
    /// crumbles back into snow at its touch.
    hauntStep() {
      // Blown away with the rest of the snow, or gone with the app.
      if (this.ghost && (this.blowing || settings.quit)) {
        this.ghost = null;
        this.nextGhost = this.time + 6;
      }
      const ghost = this.ghost;
      if (!ghost) {
        if (this.time >= this.nextGhost && !this.blowing && this.light) this.raiseGhost();
        return;
      }
      const look = this.ghostLook(ghost);
      const { ground, center } = this.ghostPlace(ghost);
      const tall = ghostHeight(look.form) * GHOST.size;
      const cursor = this.cursor;
      if (cursor && look.form > 0.3 && Math.abs(cursor.x - center.x) < GHOST.size * 0.3 && cursor.y < ground && cursor.y > ground - tall) {
        if (look.signUp > 0) this.falling = { from: this.ghostPaw(ghost, 0.35), at: this.time };
        this.crumbleGhost(ghost, ground, center, tall);
        this.ghost = null;
        this.nextGhost = this.time + 4;
        return;
      }
      if (cursor && look.form >= 1 && this.time - ghost.booAt > 2.5 && Math.hypot(cursor.x - center.x, cursor.y - center.y) < GHOST.size * 1.6) {
        ghost.booAt = this.time;
      }
      if (this.time - ghost.born >= GHOST.gone) {
        this.pourGhost(ghost, 0);
        this.ghost = null;
        this.nextGhost = this.time + GHOST.rest;
        return;
      }
      const bulk = ghostBulk(look.form);
      if (this.time - ghost.born > GHOST.settle) this.pourGhost(ghost, bulk);
      else this.gatherGhost(ghost, bulk);
    },

    /// A little left of the lamp, between the pumpkins, where its pool of light falls; the drift there is evened out first.
    raiseGhost() {
      const x = Math.min(Math.max(this.light.x - 120, GHOST.size), this.width - GHOST.size);
      const layer = this.ground;
      const column = layer.clamped(x);
      if (layer.h[column] < 6) {
        this.nextGhost = this.time + 2;
        return;
      }
      let total = 0, sum = 0;
      const weights = [];
      for (let j = Math.max(0, column - GHOST_REACH); j <= Math.min(layer.count - 1, column + GHOST_REACH); j++) {
        const weight = 1 - smoothstep(0.5, 1, Math.abs(j - column) / GHOST_REACH);
        weights.push([j, weight]);
        total += weight;
        sum += layer.h[j] * weight;
      }
      for (const [j, weight] of weights) layer.h[j] += (sum / total - layer.h[j]) * weight;
      this.ghost = { x, born: this.time, taken: 0, booAt: -10, seed: Math.random() };
    },

    /// Draws snow from the drift either side of the ghost into it, most from the middle of each stretch, so the drift
    /// dips without steps.
    gatherGhost(ghost, target) {
      const delta = target - ghost.taken;
      if (Math.abs(delta) <= 0.01) return;
      const layer = this.ground;
      const column = layer.clamped(ghost.x);
      const ring = [];
      for (let j = column - GHOST_REACH * 3; j <= column + GHOST_REACH * 3; j++) {
        const off = Math.abs(j - column);
        if (j >= 0 && j < layer.count && off > GHOST_REACH) ring.push([j, Math.sin((off - GHOST_REACH) / (GHOST_REACH * 2) * Math.PI)]);
      }
      const total = ring.reduce((sum, [, weight]) => sum + weight, 0) * COLUMN;
      for (const [j, weight] of ring) {
        const each = delta * weight / total;
        const change = delta > 0 ? Math.min(each, layer.h[j] * 0.5) : each;
        layer.h[j] -= change;
        ghost.taken += change * COLUMN;
      }
    },

    /// Lets the snow it holds beyond `keeping` down onto the drift where it stands, heaped up in the middle.
    pourGhost(ghost, keeping) {
      const amount = ghost.taken - keeping;
      if (amount <= 0.01) return;
      const layer = this.ground;
      const column = layer.clamped(ghost.x);
      const under = [];
      for (let j = Math.max(0, column - GHOST_REACH); j <= Math.min(layer.count - 1, column + GHOST_REACH); j++) {
        const off = (j - column) / GHOST_REACH;
        under.push([j, Math.max(0, 1 - off * off)]);
      }
      const total = under.reduce((sum, [, weight]) => sum + weight, 0) * COLUMN;
      for (const [j, weight] of under) layer.h[j] += amount * weight / total;
      ghost.taken = keeping;
    },

    /// The ghost bursts into the snow it was made of, which hops a little and falls back onto the drift, as the app's do.
    crumbleGhost(ghost, ground, center, tall) {
      const scale = GHOST.size / 66;
      let left = ghost.taken;
      while (left > 0.3 && this.grains.length < MAX_GRAINS) {
        const area = Math.min(left, rand(0.6, 1.6) * scale * scale);
        left -= area;
        const up = Math.random();
        const half = GHOST.size * (0.12 + 0.18 * (1 - up));
        this.grains.push({
          x: center.x + rand(-half, half),
          y: ground - up * tall,
          vx: rand(-40, 40) * scale,
          vy: rand(-90, 20) * scale,
          area,
          size: rand(1.2, 2.6) * scale,
          lump: 0,
        });
      }
      for (let n = 0; n < 10 && this.motes.length < MAX_MOTES; n++) {
        this.motes.push({
          x: center.x + rand(-0.25, 0.25) * GHOST.size,
          y: ground - Math.random() * tall,
          vx: rand(-60, 60) * scale,
          vy: rand(-60, 10) * scale,
          size: rand(8, 16) * scale,
          alpha: rand(0.08, 0.15),
          age: 0,
          life: rand(0.6, 1.3),
        });
      }
      ghost.taken = 0;
    },

    drawGhost(lamp, candles) {
      const gl = this.gl;
      const look = this.ghostLook(this.ghost);
      const texture = this.textures.get(this.ground);
      if (look.form <= 0 || !texture || !this.ghostProgram) return;
      const { center } = this.ghostPlace(this.ghost);
      const u = this.ghostProgram.uniforms;
      gl.useProgram(this.ghostProgram.program);
      gl.bindVertexArray(this.pileVAO);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.uniform1i(u.uHeights, 0);
      gl.uniform1i(u.uCount, this.ground.count);
      gl.uniform2f(u.uOrigin, this.ground.x, this.ground.y);
      gl.uniform2f(u.uView, this.width, this.height);
      gl.uniform2f(u.uCenter, center.x, center.y);
      gl.uniform1f(u.uSize, GHOST.size);
      gl.uniform1f(u.uSeed, this.ghost.seed);
      gl.uniform1f(u.uForm, look.form);
      gl.uniform1f(u.uEyes, look.eyes);
      gl.uniform1f(u.uPaws, look.paws);
      gl.uniform1f(u.uHold, look.hold);
      gl.uniform1f(u.uWave, look.wave);
      gl.uniform1f(u.uTime, this.time % 1000);
      gl.uniform1f(u.uWidth, this.width);
      gl.uniform1i(u.uNight, this.night ? 1 : 0);
      gl.uniform3f(u.uLamp, ...lamp);
      gl.uniform4fv(u['uCandles[0]'], candles);
      gl.uniform1f(u.uCandleTime, this.time % 1000);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
      gl.bindVertexArray(null);
    },

    /// The ghost's sign, behind the snow so it comes up out of the drift: held up in its raised paw, or tumbling back
    /// into the drift after the ghost crumbles.
    placeSign() {
      let foot = null;
      let angle = 0;
      if (this.ghost) {
        const look = this.ghostLook(this.ghost);
        if (look.signUp > 0) {
          const paw = this.ghostPaw(this.ghost, 0.35);
          foot = { x: paw.x, y: paw.y + (1 - look.signUp) * 100 * SIGN_SCALE };
          angle = -0.1 + 0.05 * Math.sin(this.time * 2.3 + this.ghost.seed * 5);
        }
      } else if (this.falling) {
        const since = this.time - this.falling.at;
        if (since < 1.5) {
          foot = { x: this.falling.from.x - 26 * since, y: this.falling.from.y - 70 * since + 450 * since * since };
          angle = -0.1 - 2.2 * since;
        } else {
          this.falling = null;
        }
      }
      if (!foot) {
        this.boo.style.visibility = 'hidden';
        return;
      }
      const w = 45 * SIGN_SCALE;
      const h = 52 * SIGN_SCALE;
      this.boo.style.width = `${w}px`;
      this.boo.style.visibility = 'visible';
      this.boo.style.transform = `translate(${foot.x - w / 2}px, ${foot.y - h}px) rotate(${-angle}rad)`;
    },
  });

  function ledgesActive() {
    return settings.windows && !settings.behind;
  }

  // MARK: - Page

  const grain = document.querySelectorAll('.grain');
  if (grain.length) {
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = 128;
    const ctx = canvas.getContext('2d');
    const image = ctx.createImageData(128, 128);
    for (let i = 0; i < image.data.length; i += 4) {
      const v = Math.random() * 255;
      image.data[i] = image.data[i + 1] = image.data[i + 2] = v;
      image.data[i + 3] = 255;
    }
    ctx.putImageData(image, 0, 0);
    const texture = `url(${canvas.toDataURL()})`;
    grain.forEach(element => { element.style.backgroundImage = texture; });
  }

  const scenes = [...document.querySelectorAll('[data-scene]')].map(section => new Scene(section));
  let pointer = null;
  let running = false;
  let last = 0;

  function frame(now) {
    const dt = last ? Math.min((now - last) / 1000, 0.05) : 1 / 60;
    last = now;
    let active = false;
    for (const scene of scenes) {
      if (!scene.visible || !scene.gl) continue;
      scene.step(dt, pointer);
      scene.draw();
      active = true;
    }
    if (settings.windRandom) drawWindPads();
    if (active && !document.hidden && !reduceMotion.matches) {
      requestAnimationFrame(frame);
    } else {
      running = false;
      last = 0;
    }
  }

  function wake() {
    if (running || reduceMotion.matches || document.hidden) return;
    running = true;
    last = 0;
    requestAnimationFrame(frame);
  }

  // The demo menu keeps the room it takes with every row shown and its tallest one unfolded, so unfolding a row or switching the
  // mode never resizes its section, which would move the drift and everything below.
  function reserveMenuRoom() {
    for (const demo of document.querySelectorAll('.menu-demo')) {
      const folded = [...demo.querySelectorAll('[data-fold]')].map(fold => document.getElementById(fold.getAttribute('aria-controls')));
      const rows = [...demo.querySelectorAll('.menu-item')];
      const were = [...folded, ...rows].map(element => [element, element.hidden]);
      for (const row of rows) row.hidden = false;
      demo.style.minHeight = '';
      // Only one row is unfolded at a time.
      const height = Math.max(...folded.map(open => {
        for (const element of folded) element.hidden = element !== open;
        return demo.offsetHeight;
      }));
      for (const [element, hidden] of were) element.hidden = hidden;
      demo.style.minHeight = `${height}px`;
    }
  }

  function measureAll() {
    reserveMenuRoom();
    for (const scene of scenes) scene.measure();
  }

  let pendingMeasure = 0;
  const resizeObserver = new ResizeObserver(() => {
    cancelAnimationFrame(pendingMeasure);
    pendingMeasure = requestAnimationFrame(measureAll);
  });
  const visibility = new IntersectionObserver(entries => {
    for (const entry of entries) {
      const scene = scenes.find(s => s.section === entry.target);
      if (scene) scene.visible = entry.isIntersecting;
    }
    wake();
  });
  for (const scene of scenes) {
    resizeObserver.observe(scene.section);
    visibility.observe(scene.section);
  }

  // MARK: - Menu

  const MODE_ORDER = ['snow', 'autumn', 'rain', 'blossom'];
  const KIND_NAMES = { snow: 'Snow', autumn: 'Leaves', rain: 'Rain', blossom: 'Petals' };
  /// The menu's names for what falls: "Snow and Leaves".
  const names = modes => modes.map(mode => KIND_NAMES[mode]).join(' and ');
  let engineModule = null;

  /// Picks a kind; mixed, a third kind picked takes the place of the one picked before the other. Whether anything changed.
  function pickMode(mode) {
    if (settings.mixed) {
      if (settings.mix.includes(mode)) return false;
      settings.mix = [settings.mix[1], mode];
    } else if (mode === settings.mode) {
      return false;
    }
    settings.mode = mode;
    return true;
  }

  /// Mixed, the kind picked last falls along with the one picked before it; unmixed, it falls alone.
  function toggleMixed() {
    settings.mixed = !settings.mixed;
    if (settings.mixed) {
      const other = settings.mix.includes(settings.mode) ? settings.mix.find(mode => mode !== settings.mode) : settings.mix[1];
      settings.mix = [other ?? (settings.mode === 'snow' ? 'autumn' : 'snow'), settings.mode];
    }
    return true;
  }

  /// Other kinds fall, as `change` picks them: the page's own snow alone, or the app's simulation for anything else,
  /// loaded the first time.
  async function changeModes(change) {
    const wasSnow = onlySnow();
    if (!change()) return;
    reflectHalloween();
    if (onlySnow()) {
      scenes.forEach(scene => scene.retireEngine());
    } else {
      if (!engineModule) {
        const wanted = modesOf().join();
        try {
          engineModule = await SnowhushEngine.load();
        } catch (error) {
          console.warn('Snowhush: modes unavailable,', error);
          settings.mode = 'snow';
          settings.mixed = false;
          reflectHalloween();
          reflect();
          return;
        }
        if (modesOf().join() !== wanted) return;
      }
      if (wasSnow) clearSnow();
      syncEngines();
    }
    reflect();
    wake();
  }

  /// Keeps each scene's simulation in step with the menu: gone while quit, there for anything but the snow alone.
  function syncEngines() {
    for (const scene of scenes) {
      if (settings.quit) {
        scene.stopEngine();
      } else if (!onlySnow() && engineModule) {
        scene.startEngine(engineModule, modesOf());
      }
      scene.tuneEngine();
    }
  }

  /// Opens a submenu beside its menu, on the side with room as macOS does, or under its item when neither side has.
  function openSubmenu(trigger) {
    const submenu = document.getElementById(trigger.getAttribute('aria-controls'));
    if (!submenu || !submenu.hidden) return;
    closeSubmenus(trigger.closest('[data-snow-menu]'));
    submenu.classList.remove('left', 'inline');
    submenu.style.top = '';
    submenu.hidden = false;
    trigger.setAttribute('aria-expanded', 'true');
    const bounds = trigger.closest('[data-scene]').getBoundingClientRect();
    const menu = trigger.closest('.menu').getBoundingClientRect();
    const width = submenu.offsetWidth;
    if (menu.right + 10 + width > bounds.right - 12) {
      submenu.classList.add(menu.left - 10 - width >= bounds.left + 12 ? 'left' : 'inline');
    }
    if (!submenu.classList.contains('inline')) {
      const over = submenu.getBoundingClientRect().bottom - (bounds.bottom - 16);
      if (over > 0) submenu.style.top = `${-6 - over}px`;
    }
  }

  function closeSubmenus(menu) {
    for (const trigger of menu.querySelectorAll('[aria-haspopup][aria-expanded="true"]')) {
      trigger.setAttribute('aria-expanded', 'false');
      document.getElementById(trigger.getAttribute('aria-controls')).hidden = true;
    }
  }

  /// Halloween haunts the snow only, as in the app.
  function reflectHalloween() {
    const on = settings.halloween && onlySnow();
    document.documentElement.classList.toggle('halloween', on);
    if (hint) hint.textContent = on ? 'Try it: scare the ghost.' : hintText;
    scenes.forEach(scene => {
      if (scene.haunted !== on) scene.haunt(on);
    });
  }

  /// Raising Intensity fills the band above the top; lowering it thins that queue, so the change shows at the top at once.
  function thinAbove() {
    for (const scene of scenes) {
      const target = scene.target();
      const flakes = scene.flakes;
      if (flakes.length <= target) continue;
      const keep = target / flakes.length;
      for (let i = flakes.length - 1; i >= 0; i--) {
        if (flakes[i].y < 0 && Math.random() >= keep) {
          flakes[i] = flakes[flakes.length - 1];
          flakes.pop();
        }
      }
    }
  }

  function percent(value) {
    return value <= 0 ? 'Off' : `${Math.round(value * 100)}%`;
  }

  for (const menu of document.querySelectorAll('[data-snow-menu]')) {
    menu.addEventListener('pointerover', event => {
      if (event.pointerType !== 'mouse') return;
      const item = event.target.closest('.menu-item, .menu-slider, .menu-pad');
      if (!item || item.closest('.submenu')) return;
      if (item.matches('[aria-haspopup]')) openSubmenu(item);
      else closeSubmenus(menu);
    });

    menu.addEventListener('keydown', event => {
      const trigger = event.target.closest('[aria-haspopup]');
      if (trigger && event.key === 'ArrowRight') {
        event.preventDefault();
        openSubmenu(trigger);
        document.getElementById(trigger.getAttribute('aria-controls')).querySelector('.menu-item')?.focus();
      } else if (event.key === 'Escape' || event.key === 'ArrowLeft' && event.target.closest('.submenu')) {
        const open = event.target.closest('.menu-group')?.querySelector('[aria-haspopup]');
        closeSubmenus(menu);
        open?.focus();
      }
    });

    menu.addEventListener('input', event => {
      const input = event.target.closest('[data-slider]');
      if (!input) return;
      const value = Number(input.value);
      settings[input.dataset.slider] = value;
      settings.quit = false;
      if (input.dataset.slider === 'intensity') thinAbove();
      syncEngines();
      reflect();
      scenes.forEach(scene => scene.draw());
      wake();
    });

    menu.addEventListener('click', event => {
      const item = event.target.closest('.menu-item');
      if (!item || item.getAttribute('aria-disabled') === 'true') return;
      if (item.matches('[data-fold]')) {
        const open = item.getAttribute('aria-expanded') !== 'true';
        item.setAttribute('aria-expanded', String(open));
        document.getElementById(item.getAttribute('aria-controls')).hidden = !open;
        for (const other of menu.querySelectorAll('[data-fold][aria-expanded="true"]')) {
          if (other === item) continue;
          other.setAttribute('aria-expanded', 'false');
          document.getElementById(other.getAttribute('aria-controls')).hidden = true;
        }
        drawWindPads();
        return;
      }
      if (item.matches('[aria-haspopup]')) {
        openSubmenu(item);
        return;
      }
      const ledgesBefore = ledgesActive();
      if (item.dataset.mode) {
        // Mixed, the kinds are checkboxes and picking one leaves the menu open for the other.
        if (!settings.mixed) closeSubmenus(menu);
        settings.quit = false;
        changeModes(() => pickMode(item.dataset.mode));
      } else if (item.dataset.toggle === 'mixed') {
        settings.quit = false;
        changeModes(toggleMixed);
      } else if (item.dataset.toggle === 'halloween') {
        settings.halloween = !settings.halloween;
        if (settings.halloween) settings.newYear = false;
        reflectHalloween();
        closeSubmenus(menu);
      } else if (item.dataset.toggle === 'newYear') {
        // Turning it on puts Halloween away, as in the app.
        settings.newYear = !settings.newYear;
        if (settings.newYear) settings.halloween = false;
        reflectHalloween();
        closeSubmenus(menu);
      } else if (item.dataset.toggle) {
        settings[item.dataset.toggle] = !settings[item.dataset.toggle];
      }
      if (item.dataset.action === 'quit') {
        settings.quit = true;
        scenes.forEach(scene => scene.clear());
      } else {
        settings.quit = false;
      }
      if (item.dataset.action) closeSubmenus(menu);
      if (item.dataset.action === 'clear') clearSnow();
      if (item.dataset.action === 'windReset') setWind({ strength: 0, direction: 90 });
      if (ledgesBefore && !ledgesActive()) scenes.forEach(scene => scene.shed());
      document.body.classList.toggle('snow-behind', settings.behind);
      syncEngines();
      reflect();
      scenes.forEach(scene => scene.draw());
      wake();
      if (item.dataset.toggle === 'screenshots') capture();
    });

    document.addEventListener('pointerdown', event => {
      if (!menu.contains(event.target)) closeSubmenus(menu);
    });
  }

  // MARK: - Wind pad

  const PAD_HANDLE = 11;

  /// Blows as set from now on, however it wandered before.
  function setWind(wind) {
    settings.wind = wind;
    settings.windRandom = false;
    settings.quit = false;
    reflect();
    wake();
  }

  function windSummary({ strength, direction }) {
    if (strength <= 0) return 'Calm';
    return `${Math.round(strength * 100)}% ${'↑↗→↘↓↙←↖'[Math.floor((direction + 22.5) / 45) % 8]}`;
  }

  /// How far full strength reaches from the middle of the pad, across and up and down.
  const padReach = pad => [pad.clientWidth / 2 - PAD_HANDLE - 5, pad.clientHeight / 2 - PAD_HANDLE - 5];

  /// The dots, and an arrow out from the middle along the wind to where the pad puts its strength.
  function drawWindPads() {
    const [x, y] = windNow();
    const strength = Math.hypot(x, y);
    for (const pad of document.querySelectorAll('[data-wind-pad]')) {
      if (!pad.firstChild) pad.innerHTML = '<svg aria-hidden="true"></svg>';
      const width = pad.clientWidth, height = pad.clientHeight;
      if (!width) continue;
      const [across, down] = padReach(pad);
      const columns = Math.max(1, Math.round(across / (down / 3)));
      let marks = '';
      for (let i = -columns; i <= columns; i++) {
        for (let j = -3; j <= 3; j++) marks += `<circle cx="${width / 2 + i * across / columns}" cy="${height / 2 + j * down / 3}" r="1.5" opacity="0.3"/>`;
      }
      const share = Math.max(Math.abs(x) / across, Math.abs(y) / down);
      const out = share > 0 ? strength / share : 0;
      const dx = x * out, dy = -y * out;
      const length = Math.hypot(dx, dy);
      let arrow = '<circle r="3.5"/>';
      if (length > 0.5) {
        const head = Math.min(9, length * 0.7), wing = head * 0.62;
        const ax = dx / length, ay = dy / length;
        const bx = dx - ax * head, by = dy - ay * head;
        arrow = `<path d="M0 0L${bx + ax} ${by + ay}" stroke="currentColor" stroke-width="3" stroke-linecap="round"/>`
          + `<path d="M${dx} ${dy}L${bx - ay * wing} ${by + ax * wing}L${bx + ay * wing} ${by - ax * wing}Z" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/>`;
      }
      const svg = pad.firstChild;
      svg.setAttribute('viewBox', `0 0 ${width} ${height}`);
      svg.setAttribute('fill', 'currentColor');
      svg.innerHTML = `${marks}<g transform="translate(${width / 2} ${height / 2})"><circle cx="${dx}" cy="${dy}" r="${PAD_HANDLE}" opacity="${pad.classList.contains('dragging') ? 0.28 : 0.16}"/>${arrow}</g>`;
    }
  }

  for (const pad of document.querySelectorAll('[data-wind-pad]')) {
    /// Strength in steps of 5%, calm near the middle, the direction caught on the eight compass points near one.
    const follow = event => {
      const box = pad.getBoundingClientRect();
      const [across, down] = padReach(pad);
      const x = event.clientX - box.left - box.width / 2, y = box.top + box.height / 2 - event.clientY;
      const strength = Math.round(Math.min(Math.max(Math.abs(x) / across, Math.abs(y) / down), 1) * 20) / 20;
      if (strength < 0.1) {
        setWind({ strength: 0, direction: settings.wind.direction });
        return;
      }
      let direction = Math.atan2(x, y) * 180 / Math.PI;
      const compass = Math.round(direction / 45) * 45;
      direction = Math.abs(direction - compass) < 5 ? compass : Math.round(direction);
      setWind({ strength, direction: (direction + 360) % 360 });
    };
    pad.addEventListener('pointerdown', event => {
      if (event.button !== 0) return;
      pad.setPointerCapture(event.pointerId);
      pad.classList.add('dragging');
      follow(event);
    });
    pad.addEventListener('pointermove', event => {
      if (pad.classList.contains('dragging')) follow(event);
    });
    const release = () => {
      pad.classList.remove('dragging');
      drawWindPads();
    };
    pad.addEventListener('pointerup', release);
    pad.addEventListener('pointercancel', release);
    pad.addEventListener('dblclick', () => setWind({ strength: 0, direction: 90 }));
    // Up and down change how strong it blows, left and right which way.
    pad.addEventListener('keydown', event => {
      const stronger = { ArrowUp: 1, ArrowDown: -1 }[event.key] ?? 0, turn = { ArrowRight: 45, ArrowLeft: -45 }[event.key] ?? 0;
      if (!stronger && !turn) return;
      event.preventDefault();
      const { strength, direction } = settings.wind;
      setWind({ strength: Math.min(Math.max(Math.round(strength * 20 + stronger) / 20, 0), 1), direction: (direction + turn + 360) % 360 });
    });
  }

  /// Blows the snow off every scene in the way the breeze blows; with reduced motion the drifts just go.
  function clearSnow() {
    scenes.forEach(scene => {
      if (scene.retiring === null) scene.engine?.blow(reduceMotion.matches);
    });
    if (reduceMotion.matches) {
      for (const scene of scenes) {
        scene.ground.clear();
        for (const { layer } of scene.ledges) layer.clear();
      }
      return;
    }
    const direction = scenes[0]?.breeze() < 0 ? -1 : 1;
    scenes.forEach(scene => scene.blowAway(direction));
  }

  // MARK: - Screenshot

  let shownCapture = null;

  /// Floats a screenshot of the page in the corner, as macOS does: with the snow in it only when Show in Screenshots is on.
  function capture() {
    shownCapture?.remove();
    const width = Math.min(240, innerWidth * 0.42);
    const scale = width / innerWidth;
    const frame = document.createElement('div');
    frame.className = 'capture';
    frame.setAttribute('aria-hidden', 'true');
    frame.inert = true;
    frame.style.width = `${width}px`;
    frame.style.height = `${innerHeight * scale}px`;
    const stage = document.createElement('div');
    stage.className = 'capture-stage';
    stage.style.width = `${innerWidth}px`;
    stage.style.height = `${innerHeight}px`;
    stage.style.transform = `scale(${scale})`;

    for (const block of document.querySelectorAll('body > header, body > main, body > footer')) {
      const rect = block.getBoundingClientRect();
      if (rect.bottom <= 0 || rect.top >= innerHeight) continue;
      const copy = block.cloneNode(true);
      for (const element of [copy, ...copy.querySelectorAll('[id], .reveal')]) {
        element.removeAttribute('id');
        element.classList.remove('reveal');
      }
      Object.assign(copy.style, { position: 'absolute', left: `${rect.left}px`, top: `${rect.top}px`, width: `${rect.width}px`, margin: '0' });
      const originals = block.querySelectorAll('canvas');
      copy.querySelectorAll('canvas').forEach((target, i) => {
        const source = originals[i];
        const scene = scenes.find(s => s.canvas === source);
        if (scene) {
          if (!settings.screenshots) {
            target.remove();
            return;
          }
          // A WebGL canvas can only be read right after it's drawn.
          scene.draw();
        }
        target.width = source.width;
        target.height = source.height;
        target.getContext('2d').drawImage(source, 0, 0);
      });
      stage.append(copy);
    }

    frame.append(stage);
    document.body.append(frame);
    shownCapture = frame;
    setTimeout(() => {
      if (reduceMotion.matches) {
        frame.remove();
        return;
      }
      frame.classList.add('leaving');
      frame.addEventListener('animationend', () => frame.remove(), { once: true });
    }, 3600);
  }

  function reflect() {
    for (const input of document.querySelectorAll('[data-snow-menu] [data-slider]')) {
      const value = settings[input.dataset.slider];
      if (Number(input.value) !== value) input.value = String(value);
      const min = Number(input.min), max = Number(input.max);
      input.style.setProperty('--at', String((value - min) / (max - min)));
      input.setAttribute('aria-valuetext', percent(value));
      const output = input.parentElement.querySelector('output');
      if (output) output.textContent = percent(value);
      for (const shown of document.querySelectorAll(`[data-snow-menu] [data-value="${input.dataset.slider}"]`)) shown.textContent = percent(value);
    }
    const falling = MODE_ORDER.filter(mode => modesOf().includes(mode));
    // Rain neither heaps up nor lies about to clear away.
    const heaps = falling.filter(mode => mode !== 'rain');
    const titles = {
      melt: heaps.includes('snow') ? 'Melt Snow' : heaps.join() === 'blossom' ? 'Wilt Petals' : 'Wither Leaves',
      clear: `Clear ${names(heaps)}`,
    };
    for (const item of document.querySelectorAll('[data-snow-menu] .menu-item')) {
      if (item.dataset.mode) {
        item.setAttribute('role', settings.mixed ? 'menuitemcheckbox' : 'menuitemradio');
        item.setAttribute('aria-checked', String(!settings.quit && falling.includes(item.dataset.mode)));
      }
      const name = titles[item.dataset.toggle] ?? titles[item.dataset.action];
      if (name) item.textContent = name;
      // Rain splashes on the ground whatever Ground says.
      if (['ground', 'melt'].includes(item.dataset.toggle) || item.dataset.action === 'clear') item.hidden = heaps.length === 0;
      if (['halloween', 'newYear'].includes(item.dataset.toggle)) item.setAttribute('aria-disabled', String(!onlySnow()));
      if (item.dataset.toggle) item.setAttribute('aria-checked', String(settings[item.dataset.toggle]));
      if (item.dataset.toggle === 'melt') item.setAttribute('aria-disabled', String(!settings.accumulate));
      if (item.dataset.toggle === 'fullscreen') item.setAttribute('aria-disabled', String(settings.behind));
      if (item.dataset.action === 'windReset') item.setAttribute('aria-disabled', String(!settings.windRandom && settings.wind.strength <= 0));
      if (item.dataset.toggle === 'windows') item.setAttribute('aria-disabled', String(settings.behind));
    }
    const blowing = settings.windRandom ? 'Random' : windSummary(settings.wind);
    for (const element of document.querySelectorAll('[data-snow-menu] [data-wind]')) element.textContent = blowing;
    for (const pad of document.querySelectorAll('[data-wind-pad]')) {
      pad.setAttribute('aria-valuenow', String(Math.round(settings.wind.strength * 100)));
      pad.setAttribute('aria-valuetext', blowing);
    }
    drawWindPads();
    const tiles = [...document.querySelectorAll('[data-snow-menu] .menu-tile')].filter(tile => !tile.hidden);
    const lit = tiles.filter(tile => settings[tile.dataset.toggle]);
    // Some on, the row shows their icons rather than their names, which would widen the menu.
    const words = lit.length === tiles.length ? 'All' : lit.length ? null : 'Off';
    for (const element of document.querySelectorAll('[data-snow-menu] [data-summary]')) {
      if (words) element.textContent = words;
      else element.replaceChildren(...lit.map(tile => tile.querySelector('svg').cloneNode(true)));
      element.setAttribute('aria-label', words ?? lit.map(tile => tile.textContent).join(', '));
    }
  }

  addEventListener('pointermove', event => { pointer = { x: event.clientX, y: event.clientY }; }, { passive: true });
  document.documentElement.addEventListener('pointerleave', () => { pointer = null; });
  addEventListener('blur', () => { pointer = null; });
  document.addEventListener('visibilitychange', wake);
  reduceMotion.addEventListener('change', () => (reduceMotion.matches ? scenes.forEach(scene => scene.draw()) : wake()));
  document.fonts?.ready.then(measureAll);
  reflect();
  reflectHalloween();
  measureAll();
})();
