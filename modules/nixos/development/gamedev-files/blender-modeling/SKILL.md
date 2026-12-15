---
name: blender-modeling
description: >-
  Make 3D models for a game with Blender, autonomously: a brief, a bpy build script
  that is the model's source, a .glb export for Godot/three.js, and a check-and-look loop
  (blender-check, blender-preview renders read back as images) before calling it done.
  Also drives a live Blender window or a headless Blender through the `blender` MCP
  server. Use for any 3D model, mesh, prop, building, vehicle, character, low-poly asset,
  .blend/.glb/.gltf file, rig or animation for a 3D game, or "open/use Blender".
---

# Blender modelling for games

Blender 5.1 is on PATH with these helpers (all from nixos-config, nothing to install):

| Command | What it does |
|---|---|
| `blender -b --factory-startup --python X.py -- args` | Run a build script with no window. The normal way to make a model. |
| `blender-check <file>` | JSON report: triangles, size in metres, origin, unapplied transforms, n-gons, non-manifold edges, inverted normals, missing UVs, materials glTF can't export. Exit 0 clean, 1 problems, 2 error. |
| `blender-preview <file> <out.png> [--views front,right,top,iso] [--size 384] [--engine eevee\|workbench\|cycles]` | Renders the model from fixed angles on a 1 m checker floor into one labelled contact sheet. Works with no display. Open the PNG with the Read tool. |
| `blender-bridge [file.blend]` | A headless Blender holding the MCP bridge open: a persistent scene for the `blender` MCP tools. Start it with `run_in_background`. |
| `blender-live [file.blend]` | Blender's window with the MCP bridge running, for the user to watch or help. **Don't start it yourself**: give the user the command (Blaney: `play-on-desktop <user> blender-live …`). |

The `blender` MCP server (Blender Lab's official one) is loaded in this session. If its
tools are missing from `/mcp`, the session wasn't started from the gamedev dev shell.

## The workflow

### 1. Brief first
Write `docs/models/<name>.md` before any geometry. It holds:
- what the model is for and where it's seen from (top-down camera? first person?)
- its size in metres. Players are about 1.8 m tall; doors 2.1 m; a table 0.75 m.
- a triangle budget (prop 300–2k, hero prop 2–8k, character 3–15k, unless the project says otherwise)
- the style, taken from the project's `docs/style.md` (read it), with the palette as
  numbers, and the silhouette that has to read at gameplay distance
- animation needs (none / rigid parts / skeleton) and collision needs.

For art direction (consistent style across assets, palettes, readability), also read
`gamedev:create-game-assets` and its `references/three-d-pipeline.md`.

### 2. The script is the source of truth
Each model is one Python script, `assets/models/src/<name>.py`, that builds it **from an
empty scene** and exports it:

```
blender -b --factory-startup --python assets/models/src/<name>.py -- --out assets/models/<name>.glb
```

- The script must be deterministic (seed any randomness) and self-contained: no imports
  from other project files, no `/nix/store` paths, and no starting from a `.blend`.
- Parameters (sizes, counts, palette) go at the top as named constants, copied from the
  brief.
- Commit the script **and** the `.glb`. A `.blend` (`--blend path`) is optional, for a
  human to open. `*.blend1` is git-ignored.
- `references/example-crate.py` is a complete worked example of this shape. Copy its
  skeleton (`reset`, `material`, `build`, `main`).

Why: a script can be diffed, reviewed and re-run, and any fix lands in it. Clicking
around in Blender (or MCP edits) leaves stray nodes and silently changes unrelated
values; a rebuilt-from-scratch model can't carry those.

### 3. Conventions (Godot-ready)
- 1 Blender unit = 1 m. Blender is Z-up; the glTF exporter converts to Y-up.
- **The model faces -Y in Blender.** After export that is +Z, which is glTF's front
  and Godot's `Vector3.MODEL_FRONT`. `blender-preview`'s "front" view looks from -Y.
- Origin at the base centre (min Z = 0, centred in X/Y) unless the brief says otherwise
  (a door hinges at its edge, a wheel at its axle).
- Apply rotation and scale before export; apply or remove all modifiers.
- Meaningful names for objects, meshes and materials. They become Godot node and
  resource names.
- Export: `bpy.ops.export_scene.gltf(filepath=..., export_format="GLB", export_apply=True, export_yup=True)`.

### 4. Check, look, fix (required before saying a model is done)
1. `blender-check assets/models/<name>.glb`. Fix every problem it lists, or write in
   the brief why it's intended (e.g. an open-backed wall piece has boundary edges). It
   checks the size against nothing; **you** compare `size_m` with the brief.
2. `blender-preview assets/models/<name>.glb screenshots/<name>.png`, then Read the
   PNG. Compare it with the brief: silhouette, proportions against the 1 m checker,
   colours, which way it faces. Use `--views iso,iso_back,left,back` to see the rest.
3. Iterate in the script. Re-run the build, check and preview after each change.
4. Put it in the game: instance the `.glb` in a Godot scene and take a screenshot the
   way the workspace CLAUDE.md's "Checking that it works" shows. Scale, facing and
   materials must look right in the engine, not only in Blender.

If the same step fails 3 times, stop and report what you tried, instead of looping.

## Modelling techniques
Read `references/techniques.md` when building. It covers bmesh and primitives,
modifiers to apply (mirror, bevel, solidify, array, boolean, weld), flat palette
materials, UVs, baking, LODs, Godot import suffixes, and rigs/animations into glTF. It
also lists the bpy pitfalls that cost the most time, such as `transform_apply`.

## Using the MCP server
The MCP is for **looking and experimenting**. Whatever works goes back into the script.

- **No window (autonomous):** start `blender-bridge` (optionally with a `.blend`) in the
  background. Then:
  - `get_objects_summary`, `get_object_detail_summary`: what's in the scene
  - `execute_blender_code`: run bpy. Assign a JSON-able dict to `result` to get data
    back. In background mode, code must finish synchronously.
  - `render_thumbnail_to_path`, `render_viewport_to_path`: images to Read
  - `search_api_docs`, `get_python_api_docs`, `search_manual_docs`: Blender's own
    API reference and manual for this exact version. **Look an API up before guessing
    it.**
  Kill the bridge when done.
- **No bridge at all:** the `*_for_cli` tools (`execute_blender_code_for_cli`,
  `get_blendfile_summary_*_for_cli`) open a `.blend` in a fresh background Blender per
  call.
- **Live window** (the user ran `blender-live`): the screenshot tools
  (`get_screenshot_of_window_as_image`, `..._of_area_as_image`) show what they see, and
  `jump_to_*` tools navigate their view. It is their scene:
  - Touch only what they asked about. Don't "tidy" other objects, materials or node
    trees.
  - Before a big change, save a checkpoint:
    `bpy.ops.wm.save_as_mainfile(filepath=..., copy=True)`, or ask them to save.
  - Report what you changed, by name.

The add-on blocks `sys.exit()` and quitting Blender from executed code.
