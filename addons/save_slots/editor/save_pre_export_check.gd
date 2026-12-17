@tool
extends EditorExportPlugin
## Pre-export CHECK (advisory only — it is not a gate). Runs Savestead's Project
## Check when you export and reports every problem loudly in the Output/Export log.
##
## Godot does not let an export plugin cancel an export, so this check can NEVER
## block a bad build from shipping: a project with errors still exports. The hard
## guarantee is at runtime instead: a build with protection ON and no keys refuses
## to save/load (SaveManager.protection_blocked). Keys are normally created
## automatically when the plugin loads in the editor.
##
## If this check reports errors, fix them (Savestead panel > Project Check lists
## them) and export again — but nothing here stops you from shipping anyway.

const Check = preload("res://addons/save_slots/editor/save_check.gd")
const Keys = preload("res://addons/save_slots/editor/save_keys.gd")


func _get_name() -> String:
	return "SavesteadPreExportCheck"


func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	# A debug export is a quick iteration loop, not a ship candidate —
	# running the full Project Check on every one of them froze it for no
	# benefit. Release exports still get the full check below.
	if _is_debug:
		return
	Keys.ensure_keys()  # safety net: keys normally already exist from the first editor start
	var checker := Check.new()
	checker.run()
	for r in checker.results:
		var d: Dictionary = r
		if str(d["level"]) == "error":
			push_error("Savestead pre-export check: %s %s" % [str(d["text"]), str(d.get("fix", ""))])
		elif str(d["level"]) == "warn":
			push_warning("Savestead pre-export check: %s %s" % [str(d["text"]), str(d.get("fix", ""))])
	if checker.count("error") > 0:
		push_error("Savestead pre-export check: %d error(s). This build is NOT ready to ship — but this check cannot stop the export (Godot's export API has no way to cancel it), so the export continues anyway. Fix them (Savestead panel > Project Check lists them) and export again." % checker.count("error"))
	elif checker.count("warn") > 0:
		push_warning("Savestead pre-export check: %d warning(s); the export continues." % checker.count("warn"))
	else:
		print("Savestead pre-export check: no problems found.")
