# Modelling techniques for game assets (Blender 5.1, bpy)

Checked against Blender 5.1.1. When unsure of an API, ask the MCP's `search_api_docs`
before guessing.

## Pitfalls that cost the most time

- **`bpy.ops.object.transform_apply` defaults `location`, `rotation` and `scale` all to
  True.** `transform_apply(scale=True)` also bakes the location into the mesh and moves
  the origin to the world origin, so a later rotation pivots around (0,0,0). Always pass
  all three explicitly.
- Most `bpy.ops` act on the **selection and active object**, not on a variable. After
  `primitive_*_add` the new object is selected and active. Before an operator on a
  specific object, use `bpy.ops.object.select_all(action="DESELECT")`, then
  `obj.select_set(True)` and `bpy.context.view_layer.objects.active = obj`. Prefer
  `bmesh` and data-API calls, which need no selection.
- Edit-mode operators (`bpy.ops.mesh.*`, `bpy.ops.uv.*`) need `mode_set(mode="EDIT")`
  and leave the mesh data stale until you go back to OBJECT mode.
- `bpy.ops.wm.read_factory_settings(use_empty=True)` gives a truly empty scene. Run it
  first, which is what makes the script repeatable.
- Units: `primitive_cube_add(size=1)` is 1 m edge to edge. `size=2` is the default.
- Colours in `default_value` are **linear** RGB(A). sRGB hex `#6b4022` is roughly
  linear `(0.147, 0.051, 0.016)`. Convert with `c = (v/255) ** 2.2`.
- Overlapping joined boxes leave doubled vertices. Clean up with
  `bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)`.

## Building geometry

- **Primitives + join**: `primitive_cube_add / cylinder_add(vertices=8..16) /
  uv_sphere_add / cone_add / torus_add`. Set `scale`, apply it, `object.join()`.
  Low vertex counts on cylinders (6–12) are the low-poly look.
- **bmesh** for anything procedural:
  ```python
  bm = bmesh.new()
  bmesh.ops.create_cube(bm, size=1.0)
  bmesh.ops.create_cone(bm, cap_ends=True, segments=8, radius1=0.3, radius2=0.0, depth=1.0)
  geom = bmesh.ops.extrude_face_region(bm, geom=faces)["geom"]
  bmesh.ops.translate(bm, vec=(0, 0, 0.2), verts=[v for v in geom if isinstance(v, bmesh.types.BMVert)])
  bmesh.ops.inset_region(bm, faces=faces, thickness=0.02, depth=-0.01)
  bmesh.ops.bevel(bm, geom=edges, offset=0.01, segments=1, affect="EDGES")
  bm.to_mesh(mesh); bm.free()
  ```
- **Modifiers**, then apply them (`bpy.ops.object.modifier_apply(modifier=name)` with the
  object active):
  - Mirror (`use_axis`, `use_clip`, `use_mirror_merge`) for symmetric models: build the
    +X half only.
  - Bevel: `width`, `segments=1`, `limit_method="ANGLE"`. Catches light, so silhouettes
    read.
  - Solidify: thickness for planes (cloth, leaves, thin walls).
  - Array: `count`, `relative_offset_displace` or `use_constant_offset` for planks,
    fences, stairs.
  - Boolean: `operation="DIFFERENCE"`, `solver="MANIFOLD"` (fast, needs closed meshes)
    or `"EXACT"`, for windows, doors and cuts.
    Delete the cutter afterwards, and check for non-manifold edges.
  - Weld: merges doubles non-destructively.
  - Decimate (`decimate_type="COLLAPSE"`, `ratio`) for LODs.
- **Shading**: `bpy.ops.object.shade_flat()` for faceted low-poly.
  `bpy.ops.object.shade_smooth_by_angle(angle=math.radians(30))` for smooth with hard
  edges (it sets sharp edges in the mesh; no modifier left over).
  `shade_auto_smooth` adds a "Smooth by Angle" geometry-nodes **modifier**, which then
  has to be applied. Avoid it.
- **Normals**: `bmesh.ops.recalc_face_normals(bm, faces=bm.faces)` after building.
  `blender-check` flags a closed mesh whose normals point inward.
- **Triangulate** n-gons (`bmesh.ops.triangulate`). glTF stores triangles anyway, and
  doing it yourself makes the count you check the count you ship.

## Materials that survive glTF

glTF exports only **Principled BSDF** inputs (base colour, metallic, roughness, normal,
emission, alpha), image textures plugged into them, and vertex colours. Procedural
textures (Noise, Voronoi, Wave, ColorRamp chains, and so on) are **dropped**.
`blender-check` lists them.

For game assets, in order of preference:
1. **Flat palette**: one material per colour, base colour only. Cheapest; the classic
   low-poly look. Keep the count low (≤ 4–6 per model).
2. **Palette texture**: one small image (e.g. 16×16 swatches) and UVs scaled into each
   swatch. One material, one draw call per model. Make the image with Pillow or
   `bpy.data.images.new`, then save it next to the `.glb` or pack it.
3. **Vertex colours**: `mesh.color_attributes.new("Col", "BYTE_COLOR", "CORNER")`. The
   material must use it (Color Attribute node into Base Color), or export with
   `export_vertex_color="ACTIVE"`.
4. **Baked detail**: build a procedural material, then bake it with Cycles
   (`scene.render.engine = "CYCLES"`, an Image Texture node selected as the active bake
   target, `bpy.ops.object.bake(type="DIFFUSE", pass_filter={"COLOR"})`, or
   `type="AO"`). Then rewire the material to the baked image. Needs UVs with no
   overlaps.

Alpha: `material.surface_render_method = "DITHERED"` or `"BLENDED"`, with Alpha wired.
Godot reads glTF alphaMode.

## UVs
Needed for any image texture or bake, and `blender-check` asks for them everywhere (Godot
lightmaps want UV2: `mesh.uv_layers.new(name="UV2")` + a non-overlapping unwrap).
- Quick: Edit mode, select all, `bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.02)`.
- Boxy props: `bpy.ops.uv.cube_project(cube_size=1.0)`.
- Palette texture: unwrap, then scale each material's islands into its swatch, or set
  all UVs of a face set to the swatch centre.

## LODs
Duplicate the finished mesh, add Decimate (`ratio` 0.5, 0.25), apply, and name the copies
`<name>_lod1`, `<name>_lod2`. Godot also generates LODs on import (on by default), so make
hand LODs only when that falls short.

## Godot import hints (object-name suffixes)
Godot 4 reads these from node names in the `.glb`:
- `-col` / `-convcol`: keep the mesh and add a trimesh or convex collision body.
- `-colonly` / `-convcolonly`: this mesh **is** the collision shape and is not drawn.
  Build a few simple boxes named `<name>-colonly` instead of colliding with detailed
  geometry.
- `-rigid`: a RigidBody3D. `-navmesh`: navigation mesh. `-noimp`: skip on import.
- Animation names ending in `-loop` (or `-cycle`) import looping.

## Rigid-part animation (doors, turrets, wheels)
Parent the parts to empties or to each other with their origins at the pivots, then
keyframe:
```python
obj.rotation_euler = (0, 0, 0); obj.keyframe_insert("rotation_euler", frame=1)
obj.rotation_euler = (0, 0, math.radians(90)); obj.keyframe_insert("rotation_euler", frame=24)
obj.animation_data.action.name = "door_open"
```
Each action becomes a glTF animation. Export with `export_animation_mode="ACTIONS"`. The
scene fps (`scene.render.fps`) sets the timing.

## Skeletal (characters)
- Armature: `bpy.data.armatures.new`, then edit bones in EDIT mode (`arm.edit_bones.new`,
  `head`/`tail`/`parent`). Name bones `.L`/`.R` for symmetry.
- Skin: parent the mesh with automatic weights. With the mesh and the armature selected
  and the armature active, run `bpy.ops.object.parent_set(type="ARMATURE_AUTO")`. Check
  the deformation by posing and previewing.
- One action per move (`idle`, `walk-loop`, `attack`). Push each to an NLA track, or set
  `export_animation_mode="ACTIONS"` and keep a fake user (`action.use_fake_user = True`).
- Keep bone count low (≤ 30 for a simple humanoid). Apply scale on the armature and mesh
  **before** skinning.
- Verify in Godot: the AnimationPlayer in the imported scene lists every action, and
  the screenshot shows a posed frame.

## Export reference
```python
bpy.ops.export_scene.gltf(
    filepath=out, export_format="GLB",
    export_apply=True,          # apply modifiers
    export_yup=True,            # Blender Z-up -> glTF Y-up
    use_selection=False,        # whole scene; the script built only this model
    export_animations=True, export_animation_mode="ACTIONS",
)
```
Godot 4 imports `.glb` natively: drop it under the project, and it becomes a scene to
instance.
