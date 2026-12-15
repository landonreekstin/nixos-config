# ~/nixos-config/modules/nixos/development/gamedev-files/blender/check.py
#
# `blender-check <file.glb|.gltf|.blend|.obj|.fbx>`: prints a JSON report on a game
# model: triangle counts, size, origin, transforms, mesh problems and materials glTF
# cannot export. Run by the `blender-check` wrapper in ../../gamedev.nix as
#   blender -b --factory-startup --python check.py -- <file>
# Exit status: 0 = no problems, 1 = problems listed under "problems", 2 = bad usage.

import json
import os
import sys

import bmesh
import bpy
from mathutils import Vector


def args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if len(argv) != 1:
        print("usage: blender-check <model file>", file=sys.stderr)
        sys.exit(2)
    return argv[0]


def load(path):
    ext = os.path.splitext(path)[1].lower()
    if ext == ".blend":
        bpy.ops.wm.open_mainfile(filepath=path)
        return
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if ext in (".glb", ".gltf"):
        bpy.ops.import_scene.gltf(filepath=path)
    elif ext == ".obj":
        bpy.ops.wm.obj_import(filepath=path)
    elif ext == ".fbx":
        bpy.ops.import_scene.fbx(filepath=path)
    else:
        print("blender-check: unsupported file type " + ext, file=sys.stderr)
        sys.exit(2)


# Node types the glTF exporter understands. Anything else in a material's tree is
# dropped on export (procedural textures must be baked to an image first).
GLTF_NODES = {
    "BSDF_PRINCIPLED", "OUTPUT_MATERIAL", "TEX_IMAGE", "NORMAL_MAP", "MIX_SHADER",
    "BSDF_TRANSPARENT", "EMISSION", "TEX_COORD", "UVMAP", "MAPPING", "SEPARATE_COLOR",
    "COMBINE_COLOR", "SEPARATE_RGB", "COMBINE_RGB", "VERTEX_COLOR", "ATTRIBUTE",
    "REROUTE", "GROUP", "GROUP_INPUT", "GROUP_OUTPUT", "MIX", "MIX_RGB", "MATH",
    "CLAMP", "INVERT", "GAMMA", "BSDF_DIFFUSE", "BSDF_GLOSSY", "HUE_SAT",
}


def mesh_report(obj, depsgraph, problems):
    ev = obj.evaluated_get(depsgraph)
    me = ev.to_mesh()
    bm = bmesh.new()
    bm.from_mesh(me)
    tris = sum(len(f.verts) - 2 for f in bm.faces)
    ngons = sum(1 for f in bm.faces if len(f.verts) > 4)
    non_manifold = sum(1 for e in bm.edges if not e.is_manifold and not e.is_boundary)
    boundary = sum(1 for e in bm.edges if e.is_boundary)
    loose = sum(1 for v in bm.verts if not v.link_edges)
    degenerate = sum(1 for f in bm.faces if f.calc_area() < 1e-8)
    # Inverted normals on a closed mesh: the signed volume comes out negative.
    volume = bm.calc_volume(signed=True) if boundary == 0 and non_manifold == 0 else None
    bm.free()
    uv = bool(me.uv_layers)
    ev.to_mesh_clear()

    name = obj.name
    if ngons:
        problems.append(f"{name}: {ngons} n-gons (triangulate or split; they export as fans)")
    if non_manifold:
        problems.append(f"{name}: {non_manifold} non-manifold edges")
    if loose:
        problems.append(f"{name}: {loose} loose vertices")
    if degenerate:
        problems.append(f"{name}: {degenerate} zero-area faces")
    if volume is not None and volume < 0:
        problems.append(f"{name}: normals point inward (recalculate outside)")
    if not uv:
        problems.append(f"{name}: no UV map")
    if obj.modifiers:
        problems.append(f"{name}: unapplied modifiers {[m.type for m in obj.modifiers]}")
    if any(abs(v - 1) > 1e-4 for v in obj.scale) or any(abs(v) > 1e-4 for v in obj.rotation_euler):
        problems.append(f"{name}: unapplied rotation/scale (apply transforms)")

    mats = []
    for slot in obj.material_slots:
        m = slot.material
        if m is None:
            problems.append(f"{name}: empty material slot")
            continue
        mats.append(m.name)
        if m.use_nodes and m.node_tree:
            bad = sorted({n.type for n in m.node_tree.nodes} - GLTF_NODES)
            if bad:
                problems.append(f"material {m.name}: nodes glTF will drop {bad} (bake to an image)")
    return {
        "triangles": tris,
        "boundary_edges": boundary,
        "uv": uv,
        "materials": mats,
        "modifiers": [m.type for m in obj.modifiers],
    }


def main():
    path = args()
    load(path)
    depsgraph = bpy.context.evaluated_depsgraph_get()
    problems = []
    objects = {}
    lo = Vector((float("inf"),) * 3)
    hi = Vector((float("-inf"),) * 3)
    total = 0
    for obj in bpy.context.scene.objects:
        entry = {"type": obj.type, "parent": obj.parent.name if obj.parent else None}
        if obj.type == "MESH":
            entry.update(mesh_report(obj, depsgraph, problems))
            total += entry["triangles"]
            olo = Vector((float("inf"),) * 3)
            ohi = Vector((float("-inf"),) * 3)
            for corner in obj.bound_box:
                w = obj.matrix_world @ Vector(corner)
                olo = Vector(map(min, olo, w))
                ohi = Vector(map(max, ohi, w))
            lo = Vector(map(min, lo, olo))
            hi = Vector(map(max, hi, ohi))
            # The object's own pivot: where Godot will place and rotate it from.
            origin = obj.matrix_world.translation
            base = Vector(((olo.x + ohi.x) / 2, (olo.y + ohi.y) / 2, olo.z))
            entry["origin"] = [round(v, 4) for v in origin]
            entry["origin_minus_own_base_centre"] = [round(v, 4) for v in origin - base]
            if obj.parent is None and (origin - base).length > 0.01 * max(max(ohi - olo), 1e-6):
                problems.append(f"{obj.name}: its origin is not at its base centre "
                                f"(off by {[round(v, 3) for v in origin - base]}; fine for a "
                                "hinge/axle pivot, say so in the brief)")
        elif obj.type == "ARMATURE":
            entry["bones"] = len(obj.data.bones)
        objects[obj.name] = entry

    report = {"file": os.path.abspath(path), "objects": objects, "triangles_total": total,
              "actions": [a.name for a in bpy.data.actions]}
    if total:
        size = hi - lo
        report["size_m"] = [round(v, 4) for v in size]
        report["bounds_min"] = [round(v, 4) for v in lo]
        report["bounds_max"] = [round(v, 4) for v in hi]
        # Blender is Z-up. A prop should stand on its origin: min Z at 0, centred in X/Y.
        centre = (lo + hi) / 2
        report["origin_offset_from_base_centre"] = [round(centre.x, 4), round(centre.y, 4), round(lo.z, 4)]
        if abs(lo.z) > 0.01 * max(size) or abs(centre.x) > 0.05 * max(size) or abs(centre.y) > 0.05 * max(size):
            problems.append("origin is not at the base centre (min Z should be 0, X/Y centred)")
    else:
        problems.append("no mesh objects")
    report["problems"] = problems
    print("BLENDER_CHECK_JSON " + json.dumps(report, indent=2))
    sys.exit(1 if problems else 0)


main()
