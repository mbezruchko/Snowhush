# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "pillow", "scipy"]
# ///
"""Bakes the wallpaper of the menu's scene: mountains over a wooded valley, by day and by night.

    uv run scripts/bake-scene.py core/assets

Writes scene-day.jpg and scene-night.jpg, bare, and over them scene-day-snow.png and scene-night-snow.png: the snow alone,
see-through where there is none, which the menu tints for leaves and petals. A point is two pixels.
"""
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, map_coordinates, zoom

OUT = Path(sys.argv[1])
#: The scene in points, and how many samples go to a point each way.
WIDTH, HEIGHT, SAMPLES = 368, 250, 6
#: The land, in metres across and cells across.
LAND, CELLS = 9000.0, 4096
CELL = LAND / CELLS
rng = np.random.default_rng(11)


def noise(period, seed):
    """Smooth noise over the land from -1 to 1, a lattice of `period` cells to a side."""
    lattice = np.random.default_rng(seed).uniform(-1, 1, (period + 5, period + 5)).astype(np.float32)
    at = np.linspace(1, period + 1, CELLS, dtype=np.float32)
    rows = map_coordinates(lattice, np.meshgrid(at, np.arange(period + 5), indexing='ij'), order=3)
    return map_coordinates(rows, np.meshgrid(np.arange(CELLS), at, indexing='ij'), order=3).astype(np.float32)


def land():
    """Heights: ridges rising with the distance, a valley before them, worn by gullies."""
    z = np.linspace(0, 1, CELLS, dtype=np.float32)[:, None]
    x = np.linspace(-1, 1, CELLS, dtype=np.float32)[None, :]
    height, weight, scale, period = 0, 1, 1.0, 6
    for k in range(9):
        ridge = 1 - np.abs(noise(period, 40 + k)) * 1.7
        ridge = np.clip(ridge, 0, 1) ** 1.25
        height = height + ridge * scale * weight
        weight = np.clip(ridge * 1.35, 0.15, 1)
        scale *= 0.44
        period = int(period * 2.05)
    rise = np.clip((z - 0.22) / 0.5, 0, 1)
    rise = rise * rise * (3 - 2 * rise)
    hills = 150 * noise(9, 90) + 60 * noise(22, 91)
    near = 210 * np.exp(-((z - 0.13) / 0.07) ** 2) * (0.55 - 0.75 * x)
    return (120 + hills * (0.35 + 0.65 * rise) + near + rise * (height * 760 - 250)).astype(np.float32)


def slope(height):
    dz, dx = np.gradient(height, CELL)
    return dx, dz


def wood(height):
    """Firs on what isn't too steep or too high: how tall each stands over the cells round it."""
    dx, dz = slope(gaussian_filter(height, 3))
    steep = np.hypot(dx, dz)
    line = 560 + 130 * noise(30, 7)
    room = np.clip((line - height) / 160, 0, 1) * np.clip((1.0 - steep) / 0.3, 0, 1) * np.clip(noise(40, 8) * 1.6 + 1.05, 0, 1)
    step = 5
    grid = np.arange(CELLS, dtype=np.float32)
    gx, gz = np.meshgrid(grid, grid)
    tall = np.zeros_like(height)
    side = CELLS // step + 3
    jx, jz, size, keep = (np.random.default_rng(s).random((side, side), dtype=np.float32) for s in (1, 2, 3, 4))
    for ox in (-1, 0, 1):
        for oz in (-1, 0, 1):
            cx, cz = (gx // step).astype(int) + ox, (gz // step).astype(int) + oz
            cx, cz = np.clip(cx, 0, side - 1), np.clip(cz, 0, side - 1)
            px, pz = (cx + jx[cz, cx]) * step, (cz + jz[cz, cx]) * step
            tree = 13 + 15 * size[cz, cx]
            there = room[np.clip(pz, 0, CELLS - 1).astype(int), np.clip(px, 0, CELLS - 1).astype(int)] > keep[cz, cx]
            tall = np.maximum(tall, there * tree * (1 - np.hypot(gx - px, gz - pz) / (1.6 + 1.5 * size[cz, cx])))
    return np.clip(tall, 0, None)


def shadow(height, sun):
    """How much of the sun reaches each cell, soft at the edges."""
    lit = np.ones_like(height)
    side = np.hypot(sun[0], sun[2])
    ux, uz, up = sun[0] / side, sun[2] / side, sun[1] / side
    far = 3.0
    while far < 900:
        moved = map_shift(height, uz * far, ux * far)
        lit = np.minimum(lit, np.clip(1 - (moved - height - up * far * CELL) / (2 + 0.05 * far * CELL), 0, 1))
        far *= 1.13
    return lit


def map_shift(a, dz, dx):
    iz, ix = int(round(dz)), int(round(dx))
    z = np.clip(np.arange(CELLS) + iz, 0, CELLS - 1)
    x = np.clip(np.arange(CELLS) + ix, 0, CELLS - 1)
    return a[z][:, x]


def look(height):
    """For every sample of the picture the cell of land it sees, or NaN for sky, and how far off that is."""
    wide, high = WIDTH * SAMPLES, HEIGHT * SAMPLES
    focal = wide / 2 / np.tan(np.radians(31))
    horizon = high * 0.57
    eye = np.array([LAND / 2, 520.0, 60.0])
    depths = 260 * (LAND / 260 * 0.985) ** np.linspace(0, 1, 3200)
    across = (np.arange(wide) + 0.5 - wide / 2) / focal
    x = eye[0] + depths[:, None] * across[None, :]
    z = np.repeat((eye[2] + depths)[:, None], wide, 1)
    seen = map_coordinates(height, [z / CELL, x / CELL], order=1, mode='nearest')
    row = horizon - (seen - eye[1]) / depths[:, None] * focal
    top = np.minimum.accumulate(row, 0)
    where = np.full((high, wide), np.nan, np.float32)
    rows = np.arange(high) + 0.5
    for c in range(wide):
        k = np.searchsorted(-top[:, c], -rows)
        inside = k < len(depths)
        j = np.clip(k, 1, len(depths) - 1)
        a, b = top[j - 1, c], top[j, c]
        t = np.clip((a - rows) / np.maximum(a - b, 1e-3), 0, 1)
        where[:, c] = np.where(inside, depths[j - 1] + (depths[j] - depths[j - 1]) * t, np.nan)
    return where, across, eye, horizon, focal


def fbm(x, y, seed):
    total, scale = 0, 1.0
    lattice = np.random.default_rng(seed).uniform(-1, 1, (256, 256)).astype(np.float32)
    for k in range(6):
        total = total + scale * map_coordinates(lattice, [y * 2**k, x * 2**k], order=3, mode='wrap')
        scale *= 0.52
    return total


def smooth(a, lo, hi):
    t = np.clip((a - lo) / (hi - lo), 0, 1)
    return t * t * (3 - 2 * t)


def rgb(*c):
    return np.array(c, np.float32)


def paint(night, ground, trees, where, across, eye, horizon, focal):
    high, wide = where.shape
    height = ground + trees
    sun = rgb(-0.70, 0.46, -0.30) if not night else rgb(-0.62, 0.56, -0.28)
    sun = sun / np.linalg.norm(sun)
    direct, ambient = (rgb(2.35, 1.95, 1.50), rgb(0.27, 0.38, 0.58)) if not night else (rgb(0.46, 0.60, 0.92), rgb(0.050, 0.080, 0.150))
    haze = rgb(0.36, 0.49, 0.68) if not night else rgb(0.050, 0.092, 0.185)

    # The sky.
    up = np.clip((horizon - (np.arange(high) + 0.5)) / focal, 0, None)[:, None]
    zenith = rgb(0.045, 0.125, 0.31) if not night else rgb(0.006, 0.014, 0.042)
    low = rgb(0.42, 0.56, 0.74) if not night else rgb(0.055, 0.10, 0.20)
    t = np.clip(up / 0.52, 0, 1)[..., None] ** 0.62
    sky = low * (1 - t) + zenith * t
    sky = np.broadcast_to(sky, (high, wide, 3)).copy()
    plane = 1 / (up + 0.09)
    cloud = fbm(across[None, :] * plane * 2.1 + 9, np.broadcast_to(plane * 1.5 + 3, (high, wide)), 5)
    cover = smooth(cloud, 0.12, 1.2)[..., None] * smooth(up, 0.02, 0.16)[..., None] * (0.5 if not night else 0.40)
    sky = sky * (1 - cover) + (rgb(0.74, 0.77, 0.84) if not night else rgb(0.075, 0.105, 0.18)) * cover
    if night:
        stars = np.zeros((high, wide), np.float32)
        for _ in range(260):
            r, c = rng.integers(0, int(horizon)), rng.integers(0, wide)
            stars[r, c] = rng.random() ** 4 * 34 + 3
        stars = gaussian_filter(stars, SAMPLES * 0.23) * smooth(up, 0.05, 0.3)
        sky += (stars[..., None] * (1 - cover) * rgb(0.9, 0.95, 1.0)) * 0.6

    # The land.
    hit = ~np.isnan(where)
    far = np.where(hit, where, 1000.0)
    x, z = (eye[0] + far * across[None, :]) / CELL, (eye[2] + far) / CELL

    def at(a):
        return map_coordinates(a, [z, x], order=1, mode='nearest')

    dx, dz = slope(height)
    gx, gz = slope(gaussian_filter(ground, 1.2))
    lit = shadow(height, sun)
    open_sky = np.clip(1 - (gaussian_filter(height, 14) - height) / 60, 0.25, 1.15)
    n = np.stack([-at(dx), np.ones_like(far), -at(dz)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    m = np.stack([-at(gx), np.ones_like(far), -at(gz)], -1)
    m /= np.linalg.norm(m, axis=-1, keepdims=True)
    tree = smooth(at(trees), 1.0, 5.0)
    alt, flat = at(ground), m[..., 1]
    grain = at(noise(900, 21))
    rock = rgb(0.118, 0.112, 0.110) * (1 + 0.28 * grain[..., None])
    grass = rgb(0.115, 0.135, 0.060) * (1 + 0.25 * grain[..., None])
    grassy = (smooth(flat, 0.66, 0.84) * (1 - smooth(alt, 560, 900)))[..., None]
    bare = rock * (1 - grassy) + grass * grassy
    fir = rgb(0.030, 0.052, 0.030) * (1 + 0.35 * grain[..., None])
    bare = bare * (1 - tree[..., None]) + fir * tree[..., None]

    # Snow lies where it isn't steep, thicker higher up, and on the firs' tops.
    lies = smooth(flat + 0.10 * grain, 0.36, 0.56) * smooth(alt + 120 * at(noise(60, 33)), 40, 420)
    on_firs = smooth(at(trees), 2.5, 11.0) * smooth(alt, 20, 330) * 0.85
    snow = lies * (1 - tree) + on_firs * tree

    sunny = (np.clip((n * sun).sum(-1), 0, 1) * at(lit))[..., None]
    softer = (np.clip((0.55 * n + 0.45 * m) @ sun, 0, 1) * at(lit))[..., None]
    dome = (at(open_sky) * (0.55 + 0.45 * n[..., 1]))[..., None]
    fog = (1 - np.exp(-(far / 15000) ** 1.3 - np.clip((300 - at(height)) / 300, 0, 1) * smooth(far, 1200, 4200) * 0.8))[..., None]
    land_ = bare * (direct * sunny + ambient * dome) * (1 - fog) + haze * fog
    white = rgb(0.86, 0.88, 0.92) * (direct * softer * 0.95 + ambient * dome * 1.5) * (1 - 0.7 * fog) + haze * 0.7 * fog
    picture = np.where(hit[..., None], land_, sky)
    return picture, white, np.where(hit, snow, 0)


def small(a):
    s = SAMPLES // 2
    return a.reshape(a.shape[0] // s, s, a.shape[1] // s, s, -1).mean((1, 3))


def tone(a):
    a = a * (2.51 * a + 0.03) / (a * (2.43 * a + 0.59) + 0.14)
    return np.clip(np.where(a <= 0.0031308, a * 12.92, 1.055 * np.clip(a, 1e-6, None) ** (1 / 2.4) - 0.055), 0, 1)


ground = land()
trees = wood(ground)
view = look(ground + trees)


def bake(name):
    picture, white, snow = paint(name == 'night', ground, trees, *view)
    base, cover = small(tone(picture)), small(snow[..., None])
    # Averaged by how much snow each sample has, so bare ground doesn't darken its edge.
    snowy = small(tone(white) * snow[..., None]) / np.maximum(cover, 1e-4)
    Image.fromarray((base * 255 + 0.5).astype(np.uint8)).save(OUT / f'scene-{name}.jpg', quality=90, subsampling=0)
    layer = np.concatenate([np.clip(snowy, 0, 1), cover], -1)
    layer[cover[..., 0] < 0.01] = 0
    Image.fromarray((layer * 255 + 0.5).astype(np.uint8), 'RGBA').save(OUT / f'scene-{name}-snow.png', optimize=True)


with ThreadPoolExecutor() as both:
    list(both.map(bake, ('day', 'night')))
