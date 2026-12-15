# ~/nixos-config/modules/nixos/development/gamedev-files/blender/live.py
#
# Run by `blender-live` (../../gamedev.nix): turn on the Blender Lab MCP add-on for this
# window only. Not `--addons bl_ext.system.mcp`: that registers the add-on before its
# preferences entry exists, and the add-on's register() reads its auto-start setting
# from there (KeyError, and no bridge). default_set=True creates the entry first; then
# the preferences are marked clean so Blender doesn't auto-save the add-on as enabled
# into the user's own settings.

import addon_utils
import bpy

addon_utils.enable("bl_ext.system.mcp", default_set=True)
bpy.context.preferences.is_dirty = False
