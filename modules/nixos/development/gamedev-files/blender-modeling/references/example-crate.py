# assets/models/src/crate.py: a worked example of the blender-modeling skill's script
# shape. Builds a 1 m low-poly wooden crate from an empty scene and exports it.
#
#   blender -b --factory-startup --python assets/models/src/crate.py -- \
#       --out assets/models/crate.glb [--blend assets/models/crate.blend]
#
# Everything the model needs is in this file: no store paths, no other .blend.

import argparse
import sys

import bmesh
import bpy

# ---- parameters (the brief, in numbers) -------------------------------------------
SIZE = 1.0          # metres, outer edge
PLANK = 0.06        # frame plank width
INSET = 0.02        # how far the panels sit behind the frame
BEVEL = 0.008
PALETTE = {         # linear RGB; from docs/style.md
    "wood": (0.42, 0.25, 0.12, 1.0),
    "wood_dark": (0.22, 0.12, 0.06, 1.0),
}


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument("--out", required=True)
    p.add_argument("--blend")
    return p.parse_args(argv)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.unit_settings.system = "METRIC"


def material(name, rgba, roughness=0.8):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = rgba
    bsdf.inputs["Roughness"].default_value = roughness
    return m


def box(name, size, loc, mat):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    o = bpy.context.object
    o.name = o.data.name = name
    o.scale = size
    # transform_apply defaults ALL of location/rotation/scale to True: name each one.
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    o.data.materials.append(mat)
    return o


def build():
    wood = material("crate_wood", PALETTE["wood"])
    dark = material("crate_frame", PALETTE["wood_dark"])
    h = SIZE / 2
    parts = [box("panels", (SIZE - 2 * INSET,) * 3, (0, 0, h), wood)]
    # 12 frame planks along the cube's edges.
    for axis in range(3):
        for a in (-1, 1):
            for b in (-1, 1):
                size = [PLANK] * 3
                size[axis] = SIZE
                loc = [0.0, 0.0, 0.0]
                others = [i for i in range(3) if i != axis]
                loc[others[0]] = a * (h - PLANK / 2)
                loc[others[1]] = b * (h - PLANK / 2)
                loc[2] += h
                parts.append(box(f"plank_{axis}{a}{b}", size, loc, dark))
    # One diagonal brace on the front face (-Y), so front reads differently from the side.
    # Rotated 45 degrees, a bar of length L spans L/sqrt(2) (+ its width): fit it inside
    # the frame.
    brace_len = (SIZE - 2 * PLANK) * 2 ** 0.5 - PLANK
    brace = box("brace", (brace_len, PLANK * 0.6, PLANK), (0, -h + PLANK * 0.3, h), dark)
    brace.rotation_euler.y = 0.785
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)
    parts.append(brace)

    bpy.ops.object.select_all(action="DESELECT")
    for p in parts:
        p.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    bpy.ops.object.join()
    crate = bpy.context.object
    crate.name = crate.data.name = "crate"
    # The join kept the panel box's origin (its centre, 0.5 m up). Bake the location into
    # the mesh so the origin is the world origin: the base centre, where Godot pivots it.
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    bev = crate.modifiers.new("bevel", "BEVEL")
    bev.width = BEVEL
    bev.segments = 1
    bev.limit_method = "ANGLE"
    bpy.ops.object.modifier_apply(modifier=bev.name)

    # Overlapping boxes: merge doubles, then triangulate so the export is exactly what
    # blender-check counted.
    bm = bmesh.new()
    bm.from_mesh(crate.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(crate.data)
    bm.free()

    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=1.15, island_margin=0.02)
    bpy.ops.object.mode_set(mode="OBJECT")
    bpy.ops.object.shade_flat()
    return crate


def main():
    args = parse_args()
    reset()
    build()
    if args.blend:
        bpy.ops.wm.save_as_mainfile(filepath=args.blend)
    bpy.ops.export_scene.gltf(filepath=args.out, export_format="GLB", export_apply=True,
                              export_yup=True)
    print("built " + args.out)


main()
