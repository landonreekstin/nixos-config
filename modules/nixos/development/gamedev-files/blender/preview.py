# ~/nixos-config/modules/nixos/development/gamedev-files/blender/preview.py
#
# Renders a model from several fixed angles so a Claude session can *look* at it.
# Run by the `blender-preview` wrapper in ../../gamedev.nix as
#   blender -b --factory-startup --python preview.py -- <file> <out dir> <views> <size> <engine>
# which then montages <out dir>/<view>.png into one contact sheet.
#
# Conventions it assumes (the blender-modeling skill's): Z-up, 1 unit = 1 m, the model
# faces -Y, origin at the base centre. "front" therefore looks at the model from -Y.
# Works with no display: EEVEE and Workbench render through EGL in background mode.

import math
import os
import sys

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
path, out_dir, views, size, engine = argv[0], argv[1], argv[2].split(","), int(argv[3]), argv[4]

ext = os.path.splitext(path)[1].lower()
if ext == ".blend":
    bpy.ops.wm.open_mainfile(filepath=path)
    # Keep only what the file shows; drop its own cameras and lights from the sheet.
    for o in list(bpy.context.scene.objects):
        if o.type in {"CAMERA", "LIGHT"}:
            o.hide_render = True
else:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    {".glb": bpy.ops.import_scene.gltf, ".gltf": bpy.ops.import_scene.gltf,
     ".obj": bpy.ops.wm.obj_import, ".fbx": bpy.ops.import_scene.fbx}[ext](filepath=path)

scene = bpy.context.scene
meshes = [o for o in scene.objects if o.type == "MESH" and not o.hide_render]
if not meshes:
    print("blender-preview: no visible mesh objects", file=sys.stderr)
    sys.exit(1)

lo = Vector((math.inf,) * 3)
hi = Vector((-math.inf,) * 3)
for o in meshes:
    for c in o.bound_box:
        w = o.matrix_world @ Vector(c)
        lo = Vector(map(min, lo, w))
        hi = Vector(map(max, hi, w))
centre = (lo + hi) / 2
radius = max((hi - lo).length / 2, 0.01)

# Ground: a 1 m checker so size can be read off the picture.
bpy.ops.mesh.primitive_plane_add(size=max(4.0, radius * 6), location=(centre.x, centre.y, lo.z - 0.001))
ground = bpy.context.object
gmat = bpy.data.materials.new("preview_ground")
gmat.use_nodes = True
nt = gmat.node_tree
checker = nt.nodes.new("ShaderNodeTexChecker")
checker.inputs["Scale"].default_value = ground.dimensions.x  # 1 square = 1 m (texture spans 0..1)
checker.inputs["Color1"].default_value = (0.55, 0.55, 0.55, 1)
checker.inputs["Color2"].default_value = (0.45, 0.45, 0.45, 1)
nt.links.new(checker.outputs["Color"], nt.nodes["Principled BSDF"].inputs["Base Color"])
ground.data.materials.append(gmat)

world = bpy.data.worlds.new("preview_world")
world.use_nodes = True
world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.18, 0.2, 0.23, 1)
world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.8
scene.world = world

sun = bpy.data.objects.new("preview_sun", bpy.data.lights.new("preview_sun", "SUN"))
sun.data.energy = 3.0
sun.rotation_euler = (math.radians(50), 0, math.radians(-35))
scene.collection.objects.link(sun)
# Fill from the other side, so no face of the model is lost in shadow.
fill = bpy.data.objects.new("preview_fill", bpy.data.lights.new("preview_fill", "SUN"))
fill.data.energy = 1.2
fill.data.use_shadow = False
fill.rotation_euler = (math.radians(60), 0, math.radians(145))
scene.collection.objects.link(fill)

cam = bpy.data.objects.new("preview_cam", bpy.data.cameras.new("preview_cam"))
cam.data.lens = 50
scene.collection.objects.link(cam)
scene.camera = cam

DIRS = {
    "front": Vector((0, -1, 0.15)),
    "back": Vector((0, 1, 0.15)),
    "left": Vector((-1, 0, 0.15)),
    "right": Vector((1, 0, 0.15)),
    "top": Vector((0, -0.001, 1)),
    "iso": Vector((1, -1, 0.8)),
    "iso_back": Vector((-1, 1, 0.8)),
}

scene.render.engine = {"eevee": "BLENDER_EEVEE", "workbench": "BLENDER_WORKBENCH", "cycles": "CYCLES"}[engine]
if engine == "cycles":
    scene.cycles.samples = 16
    scene.cycles.device = "CPU"
if engine == "workbench":
    scene.display.shading.color_type = "MATERIAL"
    scene.display.shading.show_shadows = True
scene.render.resolution_x = scene.render.resolution_y = size
scene.render.film_transparent = False
scene.view_settings.view_transform = "Standard"

# Distance that fits a sphere of `radius` in a 50 mm lens (36 mm sensor) with a margin.
fov = 2 * math.atan(36 / (2 * cam.data.lens))
dist = radius / math.sin(fov / 2) * 1.15
cam.data.clip_end = dist * 10

os.makedirs(out_dir, exist_ok=True)
for v in views:
    d = DIRS[v].normalized()
    cam.location = centre + d * dist
    cam.rotation_euler = (centre - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.render.filepath = os.path.join(out_dir, v + ".png")
    bpy.ops.render.render(write_still=True)
    print("blender-preview: rendered " + v)
