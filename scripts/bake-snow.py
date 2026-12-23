"""Bakes the snow's grain: a tile of crumbs heaped on one another, seen from the front, that every drift is drawn with.

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -P scripts/bake-snow.py -- $PWD/core/assets/snow.png
    cwebp -lossless -z 9 -near_lossless 0 core/assets/snow.png -o site/assets/snow.webp

The apps carry the first, the site loads the second, a quarter of its size.

The tile repeats both ways. One unit is a point on the screen and a point is two pixels. Red is how much of a light from
the upper left reaches the snow, 1.25 at most, green how much of the sky's, and blue how far a crumb stands out among those
round it, from 3 units behind them to 3 before.
"""
import math
import sys
import tempfile

import bmesh
import bpy
import numpy as np

OUT = sys.argv[sys.argv.index('--') + 1]
WIDTH, HEIGHT, SCALE = 512, 128, 2
#: Toward the light, as the shaders have it: x right, y up, z to the viewer.
SUN = (-0.365, 0.73, 0.578)
rng = np.random.default_rng(12)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def crumb(k):
    """One grain of snow, about one across: a broken crystal, all flat faces and corners."""
    q = np.random.default_rng(100 + k)
    corners = q.normal(size=(11, 3))
    corners *= (q.uniform(0.40, 0.56, 11) / np.linalg.norm(corners, axis=1))[:, None]
    shape = bmesh.new()
    for corner in corners * (1, q.uniform(0.6, 1), q.uniform(0.5, 0.9)):
        shape.verts.new(corner)
    bmesh.ops.convex_hull(shape, input=shape.verts)
    mesh = bpy.data.meshes.new(f'crumb{k:02}')
    shape.to_mesh(mesh)
    mesh.materials.append(snow)
    crumbs.objects.link(bpy.data.objects.new(mesh.name, mesh))


def waves(x, y, lengths, count, q):
    """Bumps that repeat with the tile, about one high."""
    z = np.zeros_like(x)
    for _ in range(count):
        length, angle = q.uniform(*lengths), q.uniform(0, 2 * math.pi)
        i, j = round(WIDTH * math.cos(angle) / length), round(HEIGHT * math.sin(angle) / length)
        z += np.sin(2 * math.pi * (i * x / WIDTH + j * y / HEIGHT) + q.uniform(0, 6.3))
    return z / math.sqrt(count)


snow = bpy.data.materials.new('snow')
snow.use_nodes = True
nodes = snow.node_tree.nodes
bsdf = next(n for n in nodes if n.type == 'BSDF_PRINCIPLED')
bsdf.inputs['Base Color'].default_value = (0.93, 0.93, 0.93, 1)
bsdf.inputs['Roughness'].default_value = 0.38
bsdf.inputs['Specular IOR Level'].default_value = 0.35
crumbs = bpy.data.collections.new('crumbs')
KINDS = 14
for k in range(KINDS):
    crumb(k)

# Where each crumb lies: small ones everywhere, larger ones thinner on the ground, on a slope of ridges and hollows.
count = 150000
x, y = rng.uniform(0, WIDTH, count), rng.uniform(0, HEIGHT, count)
size = np.clip(rng.lognormal(math.log(1.8), 0.5, count), 1.0, 7.0)
q = np.random.default_rng(5)
# Ridges with hollows between them, as wind and settling leave: rounded lumps would look like cotton wool.
rise = 3.6 * waves(x, y, (34, 90), 24, q) - 3.0 * np.abs(waves(x, y, (18, 44), 30, q)) - 1.2 * np.abs(waves(x, y, (8, 16), 30, q))
z = rise + rng.uniform(-1.5, 0.4, count) - 0.32 * size
turn = rng.uniform(0, 2 * math.pi, (count, 3))
stretch = size[:, None] * rng.uniform(0.78, 1.22, (count, 3))
kind = rng.integers(0, KINDS, count)
# Again past every edge, for the tile to meet itself.
rows = [np.column_stack([x + i * WIDTH, y + j * HEIGHT, z]) for i in (-1, 0, 1) for j in (-1, 0, 1)]
place = np.concatenate(rows)
near = (place[:, 0] > -30) & (place[:, 0] < WIDTH + 30) & (place[:, 1] > -30) & (place[:, 1] < HEIGHT + 30)
points = bpy.data.meshes.new('heap')
points.from_pydata(place[near].tolist(), [], [])
for name, kind_of, values in (('turn', 'FLOAT_VECTOR', turn), ('stretch', 'FLOAT_VECTOR', stretch), ('kind', 'INT', kind)):
    values = np.concatenate([values] * 9)[near]
    data = points.attributes.new(name, kind_of, 'POINT').data
    data.foreach_set('vector' if kind_of == 'FLOAT_VECTOR' else 'value', values.ravel())
heap = bpy.data.objects.new('heap', points)
scene.collection.objects.link(heap)

# Under them all, so that no gap shows through.
bpy.ops.mesh.primitive_plane_add(size=4 * WIDTH, location=(WIDTH / 2, HEIGHT / 2, -13))
bpy.context.object.data.materials.append(snow)

tree = bpy.data.node_groups.new('strew', 'GeometryNodeTree')
tree.interface.new_socket('Geometry', in_out='INPUT', socket_type='NodeSocketGeometry')
tree.interface.new_socket('Geometry', in_out='OUTPUT', socket_type='NodeSocketGeometry')


def attribute(name, kind_of):
    node = tree.nodes.new('GeometryNodeInputNamedAttribute')
    node.data_type = kind_of
    node.inputs['Name'].default_value = name
    return next(s for s in node.outputs if s.enabled and s.name == 'Attribute')


into, out = tree.nodes.new('NodeGroupInput'), tree.nodes.new('NodeGroupOutput')
pick = tree.nodes.new('GeometryNodeCollectionInfo')
pick.inputs['Collection'].default_value = crumbs
pick.inputs['Separate Children'].default_value = True
pick.inputs['Reset Children'].default_value = True
strew = tree.nodes.new('GeometryNodeInstanceOnPoints')
strew.inputs['Pick Instance'].default_value = True
link = tree.links.new
link(into.outputs[0], strew.inputs['Points'])
link(pick.outputs[0], strew.inputs['Instance'])
link(attribute('kind', 'INT'), strew.inputs['Instance Index'])
link(attribute('turn', 'FLOAT_VECTOR'), strew.inputs['Rotation'])
link(attribute('stretch', 'FLOAT_VECTOR'), strew.inputs['Scale'])
link(strew.outputs[0], out.inputs[0])
heap.modifiers.new('strew', 'NODES').node_group = tree

camera = bpy.data.objects.new('camera', bpy.data.cameras.new('camera'))
camera.data.type = 'ORTHO'
camera.data.ortho_scale = WIDTH
camera.data.clip_end = 200
camera.location = (WIDTH / 2, HEIGHT / 2, 100)
scene.collection.objects.link(camera)
scene.camera = camera

sun = bpy.data.objects.new('sun', bpy.data.lights.new('sun', 'SUN'))
sun.data.angle = math.radians(14)
from mathutils import Vector  # noqa: E402
sun.rotation_euler = Vector(SUN).to_track_quat('Z', 'Y').to_euler()
scene.collection.objects.link(sun)
world = bpy.data.worlds.new('sky')
world.use_nodes = True
sky = next(n for n in world.node_tree.nodes if n.type == 'BACKGROUND')
sky.inputs['Color'].default_value = (1, 1, 1, 1)
scene.world = world

scene.render.engine = 'CYCLES'
preferences = bpy.context.preferences.addons['cycles'].preferences
preferences.compute_device_type = 'METAL'
preferences.get_devices()
for device in preferences.devices:
    device.use = True
scene.cycles.device = 'GPU'
scene.cycles.samples = 96
scene.cycles.use_denoising = False
scene.cycles.max_bounces = 8
scene.cycles.diffuse_bounces = 8
scene.render.resolution_x, scene.render.resolution_y = WIDTH * SCALE, HEIGHT * SCALE
scene.view_settings.view_transform = 'Raw'
scene.render.image_settings.file_format = 'OPEN_EXR'
scene.render.image_settings.color_depth = '32'
scene.view_layers[0].use_pass_z = True


def shot(name, sunlight, skylight):
    sun.data.energy = sunlight
    sky.inputs['Strength'].default_value = skylight
    scene.render.filepath = f'{tempfile.gettempdir()}/snow-{name}.exr'
    bpy.ops.render.render(write_still=True)
    image = bpy.data.images.load(scene.render.filepath)
    image.colorspace_settings.name = 'Non-Color'
    pixels = np.empty(len(image.pixels), np.float32)
    image.pixels.foreach_get(pixels)
    return pixels.reshape(HEIGHT * SCALE, WIDTH * SCALE, -1)[::-1, :, 0]


lit, open_sky = shot('sun', math.pi, 0), shot('sky', 0, 1)
# The height, drawn as a colour by a material that glows with it.
for node in list(nodes):
    nodes.remove(node)
glow, where, split = nodes.new('ShaderNodeEmission'), nodes.new('ShaderNodeNewGeometry'), nodes.new('ShaderNodeSeparateXYZ')
end = nodes.new('ShaderNodeOutputMaterial')
snow.node_tree.links.new(where.outputs['Position'], split.inputs[0])
shift = nodes.new('ShaderNodeMath')
shift.inputs[1].default_value = 50
snow.node_tree.links.new(split.outputs['Z'], shift.inputs[0])
snow.node_tree.links.new(shift.outputs[0], glow.inputs['Color'])
snow.node_tree.links.new(glow.outputs[0], end.inputs['Surface'])
scene.cycles.samples = 32
stands = shot('height', 0, 0) - 50


def crisp(a):
    """Its edges drawn out a little, for they soften again as a screen's snow is stretched over a denser display."""
    blurred = a
    for axis in (0, 1):
        blurred = (np.roll(blurred, 1, axis) + 2 * blurred + np.roll(blurred, -1, axis)) / 4
        blurred = (np.roll(blurred, 2, axis) + 2 * blurred + np.roll(blurred, -2, axis)) / 4
    return a + 0.5 * (a - blurred)


def soft(a, reach):
    """Blurred over about `reach` units, on a tile that repeats."""
    turns = np.hypot(np.fft.fftfreq(a.shape[0])[:, None], np.fft.fftfreq(a.shape[1])) * SCALE
    return np.fft.ifft2(np.fft.fft2(a) * np.exp(-2 * (math.pi * reach * turns) ** 2)).real


def packed(a, mean):
    """Light passes from grain to grain within the snow and evens them out, while the slopes keep their shade."""
    slopes = soft(a, 1.6)
    a = slopes + 0.55 * (a - slopes)
    return a * mean / a.mean()


tile = np.ones((HEIGHT * SCALE, WIDTH * SCALE, 4), np.float32)
tile[..., 0], tile[..., 1], tile[..., 2] = packed(crisp(lit), 0.47) / 1.25, packed(crisp(open_sky), 0.82), (soft(stands, 0.6) - soft(stands, 3)) / 6 + 0.5
for k, name in enumerate(('sun', 'sky', 'height')):
    print(name, 'mean', tile[..., k].mean().round(3), 'percentiles', np.percentile(tile[..., k], [0, 1, 25, 50, 75, 99, 100]).round(3))
image = bpy.data.images.new('tile', WIDTH * SCALE, HEIGHT * SCALE, alpha=False)
image.colorspace_settings.name = 'Non-Color'
image.pixels.foreach_set(np.clip(tile, 0, 1)[::-1].ravel())
image.file_format = 'PNG'
image.filepath_raw = OUT
image.save()
