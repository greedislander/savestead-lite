@tool
extends RefCounted
## "Check project": finds the usual setup mistakes before you press Play (the ones that otherwise fail
## silently). It reads your scenes WITHOUT opening them. Results: [{level, text, scene}] where level
## is "error", "warn", "info" or "ok".

const Util = preload("res://addons/save_slots/save_util.gd")
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
const Keys = preload("res://addons/save_slots/editor/save_keys.gd")
const SaveIds = preload("res://addons/save_slots/core/save_ids.gd")
const UuidTool = preload("res://addons/save_slots/editor/save_uuid_tool.gd")
## Same scene limit as the UUID tool: the two tools must agree, or a
## project could pass Project Check while the UUID scan still had
## scenes to report on, and vice versa.
const MAX_SCENES := 2000
const COLLISION_TYPES := ["CollisionShape2D", "CollisionPolygon2D", "CollisionShape3D", "CollisionPolygon3D"]

var results: Array = []
## Every flag name found in the scenes and settings: flag -> true (used by "Collect flags").
var flags_found := {}

var _paths: PackedStringArray = []
## Parsed scenes cached by file mtime, shared by every Check instance
## in the editor session (like plugin.gd:_scan_cache). Re-parsing every
## PackedScene on every filesystem change (debounce 0.65s) would freeze
## a large project repeatedly. Unchanged scenes are served from this
## cache; a changed mtime re-parses. Bounded: the cache is
## cleared once it passes MAX_CACHED_SCENES entries. Note the usual mtime
## caveat: a file rewritten within the same second keeps its cached parse.
static var _scene_cache := {}
const MAX_CACHED_SCENES := 2000
var _declared := PackedStringArray()
var _scan_limited := false
## Scene files run() scans directly. _check_instanced only follows instances
## into scenes NOT in this set, so a sub-scene's findings are reported once
## (by its own direct scan), never once per scene that instances it.
var _scanned_paths := {}
## Global Save Ids (global_scope nodes) seen so far: save_id -> first scene that
## used it. A global id is one shared key across ALL scenes, so the same id in
## two scenes would make two different nodes overwrite each other.
var _global_save_ids := {}


func _add(level: String, text: String, scene := "", fix := "") -> void:
	results.append({"level": level, "text": text, "scene": scene, "fix": fix})


func _setting(key: String, default: Variant) -> Variant:
	return Cfg.get_value(key, default)


func count(level: String) -> int:
	var n := 0
	for r in results:
		if (r as Dictionary)["level"] == level:
			n += 1
	return n


## Collect flag names only, without running the whole Project Check.
## "Collect flags" must not run run() (settings + every scene check + the UUID
## scan) just to learn the flag names. This walks the same scenes and notes
## the same flags, but adds no findings and never touches the UUID tool.
## Returns the flag names found (sorted). _collect_only suppresses the
## "not declared" warnings _note_flag would otherwise add.
var _collect_only := false


func collect_flags(roots: PackedStringArray = PackedStringArray(["res://"])) -> PackedStringArray:
	results = []
	flags_found = {}
	_paths = PackedStringArray()
	_global_save_ids = {}
	_declared = Util.declared_flags()
	_scan_limited = false
	for root in roots:
		_find_scenes(root)
	_collect_only = true
	var completion: Variant = _setting("completion_flags", PackedStringArray())
	for f in PackedStringArray(completion):
		_note_flag(str(f), "", "Completion flags")
	for path in _paths:
		var nodes := _read_scene(path)
		if nodes.is_empty():
			continue
		for n in nodes:
			var props: Dictionary = (n as Dictionary).get("props", {})
			if _is(n, "save_flag_setter.gd") or _is(n, "save_flag_watcher.gd"):
				_note_flag(str(props.get("flag", "")), path, "")
			elif _is(n, "save_one_shot.gd"):
				_note_flag(str(props.get("flag_id", "")), path, "")
				for f in PackedStringArray(props.get("also_set_flags", PackedStringArray())):
					_note_flag(str(f), path, "")
	_collect_only = false
	var out := PackedStringArray(flags_found.keys())
	out.sort()
	return out


func run() -> Array:
	results = []
	flags_found = {}
	_paths = PackedStringArray()
	_global_save_ids = {}
	_declared = Util.declared_flags()
	_scan_limited = false
	_find_scenes("res://")
	_scanned_paths = {}
	for p in _paths:
		_scanned_paths[p] = true
	if _scan_limited:
		_add("warn", "Project Check stopped after %d scenes. Some scenes were not inspected, so results are incomplete." % MAX_SCENES, "", "Split the project into smaller scene folders or inspect the remaining scenes manually. This limit prevents a large project scan from freezing the editor.")
	var info := {"save_buttons": 0, "save_points": 0, "folder_buttons": 0}
	_check_settings()
	for path in _paths:
		_check_scene(path, info)
	_check_overall(info)
	_check_uuid_duplicates()
	if count("error") == 0 and count("warn") == 0:
		_add("ok", "No problems found in %d scenes." % _paths.size())
	return results


# ---------------------------------------------------------------- scenes

func _find_scenes(dir: String, depth := 0) -> void:
	if _paths.size() >= MAX_SCENES:
		_scan_limited = true
		return
	# depth-capped and symlinked folders are not followed —
	# a link cycle (or a link out of the project) recursed the
	# scan until the stack overflowed / scanned foreign trees.
	if depth > 32:
		_scan_limited = true
		return
	var probe := DirAccess.open(dir)
	for d in DirAccess.get_directories_at(dir):
		if probe != null and probe.is_link(d):
			continue
		if d.begins_with(".") or (dir == "res://" and (d == "addons" or d == "savestead_demo")):
			continue
		var subdir := dir.path_join(d)
		# Internal generated folders such as UUID recovery backups carry Godot's
		# .gdignore marker and are not project scenes to diagnose.
		if FileAccess.file_exists(subdir.path_join(".gdignore")):
			continue
		_find_scenes(subdir, depth + 1)
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".tscn") or f.ends_with(".scn"):
			if _paths.size() >= MAX_SCENES:
				_scan_limited = true
				return
			_paths.append(dir.path_join(f))


## Nodes of a scene as plain dictionaries: {path, type, groups, props, script, instance}.
## Served from the shared mtime cache when the file has not changed.
func _read_scene(path: String) -> Array:
	var mtime := int(FileAccess.get_modified_time(path))
	if mtime > 0 and _scene_cache.has(path):
		var entry: Dictionary = _scene_cache[path]
		if int(entry.get("mtime", -1)) == mtime:
			return entry["nodes"]
	var out: Array = []
	var ps := ResourceLoader.load(path, "PackedScene") as PackedScene
	if ps == null:
		return out
	var st := ps.get_state()
	for i in st.get_node_count():
		var n := {"path": str(st.get_node_path(i)), "type": str(st.get_node_type(i)),
			"groups": st.get_node_groups(i), "props": {}, "script": "", "instance": ""}
		var inst := st.get_node_instance(i)
		if inst != null:
			n["instance"] = inst.resource_path
		for j in st.get_node_property_count(i):
			var pn := str(st.get_node_property_name(i, j))
			var val: Variant = st.get_node_property_value(i, j)
			if pn == "script":
				if val is Script:
					n["script"] = (val as Script).resource_path
			else:
				(n["props"] as Dictionary)[pn] = val
		out.append(n)
	if mtime > 0:
		if _scene_cache.size() >= MAX_CACHED_SCENES:
			_scene_cache.clear()
		_scene_cache[path] = {"mtime": mtime, "nodes": out}
	return out


## The scene file currently open in the editor, or "" outside the editor
## (plain runs, tests) or when no scene is open. Project Check reads
## scene files from disk; an inspector edit that has not been saved yet
## lives only in memory, so the edited scene is checked from its LIVE
## nodes (see _live_scene_nodes) instead of the file — otherwise an
## unsaved typo would only surface after a save. Cross-scene UUID
## duplicates still come from the disk scan (_check_uuid_duplicates),
## so a copied UUID only shows there after a save.
static func _edited_scene_path() -> String:
	if not Engine.is_editor_hint() or not Engine.has_singleton("EditorInterface"):
		return ""
	var root: Node = Engine.get_singleton("EditorInterface").call("get_edited_scene_root")
	if root == null:
		return ""
	return str(root.get_scene_file_path())


## Nodes of the currently edited scene as the same dictionaries
## _read_scene builds from disk: {path, type, groups, props, script,
## instance}. Only nodes owned by the edited scene root are included —
## nodes inside an instanced sub-scene belong to that scene's file and
## are still checked from disk by _check_instanced. Paths match the
## SceneState form: "." for the root, "./Player" for a child. Props are
## the stored ones (PROPERTY_USAGE_STORAGE), which is what the scene
## file would carry.
func _live_scene_nodes() -> Array:
	var root: Node = Engine.get_singleton("EditorInterface").call("get_edited_scene_root")
	if root == null:
		return []
	var out: Array = []
	_collect_live_nodes(root, root, out)
	return out


func _collect_live_nodes(node: Node, root: Node, out: Array) -> void:
	var path := "." if node == root else "./" + str(root.get_path_to(node))
	var script_path := ""
	var sc: Script = node.get_script()
	if sc != null:
		script_path = str(sc.resource_path)
	var inst := ""
	if node != root and str(node.get_scene_file_path()) != "":
		inst = str(node.get_scene_file_path())
	var props := {}
	for p in node.get_property_list():
		var pname := str(p["name"])
		if pname == "script":
			continue
		if (int(p["usage"]) & PROPERTY_USAGE_STORAGE) != 0:
			props[pname] = node.get(pname)
	out.append({"path": path, "type": node.get_class(), "groups": node.get_groups(), "props": props, "script": script_path, "instance": inst})
	for c in node.get_children():
		if c.owner != root:
			continue
		_collect_live_nodes(c, root, out)


static func _parent_of(path: String) -> String:
	if path == ".":
		return ""
	var i := path.rfind("/")
	return "." if i < 0 else path.substr(0, i)


static func _is(n: Dictionary, script_file: String) -> bool:
	return str(n["script"]).ends_with("/" + script_file)


## Follow instanced child scenes so a SavePoint's collision can be supplied by a reusable scene.
func _scene_has_collision(path: String, depth: int) -> bool:
	if depth > 6 or path == "":
		return false
	for n in _read_scene(path):
		var node_type := str(n["type"])
		var props: Dictionary = n.get("props", {})
		if node_type in ["CollisionShape2D", "CollisionShape3D"] and props.get("shape", null) != null:
			return true
		if node_type in ["CollisionPolygon2D", "CollisionPolygon3D"]:
			var polygon: Variant = props.get("polygon", PackedVector2Array())
			if polygon is PackedVector2Array or polygon is PackedVector3Array:
				if polygon.size() >= 3:
					return true
		var instance_path := str(n.get("instance", ""))
		if instance_path != "" and _scene_has_collision(instance_path, depth + 1):
			return true
	return false


func _scene_has_script(path: String, files: Array, depth: int) -> bool:
	if depth > 4 or path == "":
		return false
	for n in _read_scene(path):
		for f in files:
			if _is(n, str(f)):
				return true
		if str(n["instance"]) != "" and _scene_has_script(str(n["instance"]), files, depth + 1):
			return true
	return false


# ---------------------------------------------------------------- settings

func _check_settings() -> void:
	for key in ["quick_save_action", "quick_load_action"]:
		# the fallback is the default action name, not "" —
		# the plugin creates these actions on first enable, so a fresh
		# project has them; a missing one is a real error, not a default.
		var default_action := "savestead_quick_save" if key == "quick_save_action" else "savestead_quick_load"
		var action := str(_setting(key, default_action))
		if action != "" and not ProjectSettings.has_setting("input/" + action) and not InputMap.has_action(action):
			_add("error", "The action '%s' (Project Settings > General > Savestead) does not exist in Project Settings > Input Map." % action, "", "Pick another action from the dropdown, or clear it to turn the shortcut off.")
	var qs := str(_setting("quick_save_action", "savestead_quick_save"))
	var ql := str(_setting("quick_load_action", "savestead_quick_load"))
	if qs != "" and qs == ql:
		_add("error", "Quick save and quick load use the same action ('%s'). Pressing it would do both." % qs, "", "Choose two different Input Map actions in Project Settings > General > Savestead.")
	var completion: Variant = _setting("completion_flags", PackedStringArray())
	for f in PackedStringArray(completion):
		_note_flag(str(f), "", "Completion flags")
	if int(_setting("storage_mode", 0)) != 0:
		_add("warn", "Savestead Lite saves on this computer only; the storage_mode value left in this project is ignored (cloud/Steam sync is a Full-edition feature).", "", "Remove the stale storage_mode setting, or upgrade to the Full edition for cloud sync.")
	var backups := int(_setting("backup_count", 1))
	if backups < 0 or backups > 1:
		_add("error", "Backup Count must be 0 or 1 in Savestead Lite (one backup; backup history is a Full-edition feature).", "", "Set Backup Count to 0 or 1 in Project Settings > General > Savestead.")
	var autosave := float(_setting("autosave_seconds", 60.0))
	if autosave != 0.0 and (autosave < 1.0 or autosave > 3600.0):
		_add("error", "Autosave Seconds is outside the supported 1 second–1 hour range.", "", "Set Autosave Seconds to 0 (off) or a value between 1 and 3600 in Project Settings > General > Savestead.")
	# flipping global_per_profile or encryption_passphrase
	# after saves exist strands / breaks those saves. The manager records
	# the values saves were written under (see SaveManager.
	# get_setting_flip_warnings()); surface that here so the flip is
	# caught before the next run.
	for flip_warning in _setting_flip_warnings():
		_add("warn", str(flip_warning), "", "Flip the setting back in Project Settings > General > Savestead, or delete the old saves first if losing them is intended.")


# ---------------------------------------------------------------- one scene

## the settings-guard warnings, mirroring
## SaveManager.get_setting_flip_warnings() without needing a manager
## instance (Project Check runs in the editor). The guard file is
## user://saves/.savestead_setting_guard.json, written by the manager on
## every successful save with the global_per_profile /
## encryption_passphrase values those saves were written under (the
## passphrase as a SHA-256 hash, never plaintext). No guard file, or no
## saves in the default profile folder, means there is nothing to strand.
func _setting_flip_warnings() -> Array:
	var warnings: Array = []
	var guard_path := "user://saves/.savestead_setting_guard.json"
	if not FileAccess.file_exists(guard_path):
		return warnings
	# the guard is a tiny JSON file; reading it unbounded
	# and bool()/str() on forged container fields aborted check.
	var guard_file := FileAccess.open(guard_path, FileAccess.READ)
	if guard_file == null or guard_file.get_length() > 1048576:
		if guard_file != null:
			guard_file.close()
		return warnings
	var parsed: Variant = JSON.parse_string(guard_file.get_as_text())
	guard_file.close()
	if not (parsed is Dictionary):
		return warnings
	var guard: Dictionary = parsed
	var saves_exist := false
	# Saves live in profiles/default/ now; the root is still checked
	# so a legacy tree that has not been migrated yet counts too.
	for saves_dir in ["user://saves/profiles/default/", "user://saves/"]:
		var d := DirAccess.open(saves_dir)
		if d == null:
			continue
		d.include_hidden = true  # leading-dot save templates count too
		if d.file_exists("global.sav"):
			saves_exist = true
			break
		for f in d.get_files():
			if str(f).begins_with("slot_"):
				saves_exist = true
				break
		if saves_exist:
			break
	if not saves_exist:
		return warnings
	var guard_hash: Variant = guard.get("encryption_passphrase_hash", "")
	var setting_pass: Variant = _setting("encryption_passphrase", "")
	if typeof(guard_hash) == TYPE_STRING and typeof(setting_pass) == TYPE_STRING \
			and str(guard_hash) != str(setting_pass).sha256_text():
		warnings.append("Savestead: 'encryption_passphrase' changed since these saves were written. The passphrase derives the encryption and signing keys, so saves written under the old passphrase can no longer be opened.")
	return warnings


func _note_flag(flag: String, scene: String, where: String) -> void:
	if flag == "" or Util.is_internal(flag):
		return
	flags_found[flag] = true
	if _collect_only:
		return
	if _declared.is_empty() or _declared.has(flag):
		return
	var near := Util.closest(flag, _declared)
	_add("warn", "%s: the flag '%s' is not in your flag list.%s" % [where, flag, ("  Did you mean '%s'?" % near) if near != "" else ""], scene)


func _check_scene(path: String, info: Dictionary) -> void:
	var nodes := _read_scene(path)
	# The edited scene is checked live (see _edited_scene_path): an
	# unsaved inspector edit must show up without a save.
	if path != "" and path == _edited_scene_path():
		var live := _live_scene_nodes()
		if not live.is_empty():
			nodes = live
	if nodes.is_empty():
		return
	var ids := {}
	_check_scene_nodes(nodes, path, info, ids)
	# Also check the nodes inside instanced sub-scenes (below).
	_check_instanced(path, nodes, info, 0, [path])


## The per-node checks for one scene's nodes. `path` is the scene file the
## findings are attributed to (the outer scene, or the instanced scene file
## when _check_instanced calls this with prefixed nodes).
func _check_scene_nodes(nodes: Array, path: String, info: Dictionary, ids: Dictionary) -> void:
	var children := {}   # parent path -> Array of node dictionaries
	for n in nodes:
		var par := _parent_of(str(n["path"]))
		if not children.has(par):
			children[par] = []
		(children[par] as Array).append(n)
	var by_path := {}
	for n in nodes:
		by_path[str(n["path"])] = n
	for n in nodes:
		var label := "'%s'" % str(n["path"]).get_file()
		var props: Dictionary = n["props"]
		if _is(n, "save_point_2d.gd") or _is(n, "save_point_3d.gd"):
			info["save_points"] = int(info["save_points"]) + 1
			if str(n["instance"]) == "":
				var has_shape := false
				for c in children.get(str(n["path"]), []):
					var child_type := str((c as Dictionary)["type"])
					var child_props: Dictionary = (c as Dictionary).get("props", {})
					if child_type in ["CollisionShape2D", "CollisionShape3D"] and child_props.get("shape", null) != null:
						has_shape = true
						break
					if child_type in ["CollisionPolygon2D", "CollisionPolygon3D"]:
						var polygon: Variant = child_props.get("polygon", PackedVector2Array())
						if (polygon is PackedVector2Array or polygon is PackedVector3Array) and polygon.size() >= 3:
							has_shape = true
							break
					if str((c as Dictionary).get("instance", "")) != "" and _scene_has_collision(str((c as Dictionary)["instance"]), 0):
						has_shape = true
						break
				if not has_shape:
					_add("error", "Save point %s has no CollisionShape: nothing can ever touch it. Add a CollisionShape2D/3D as its child." % label, path)
			if int(props.get("trigger", 0)) == 0:
				var action := str(props.get("interact_action", "ui_accept"))
				# NOTE: in the editor, InputMap only carries the built-in
				# ui_* actions — a project's own actions live in
				# ProjectSettings ("input/<name>") and are only loaded into
				# InputMap when a game runs. Checking InputMap alone flags
				# every custom action as missing (false positive at export).
				if action != "" and not ProjectSettings.has_setting("input/" + action) and not InputMap.has_action(action):
					_add("error", "Save point %s uses the missing input action '%s'. Add it in Project Settings > Input Map or choose another action." % [label, action], path)
			# An open save point: the default is the "player" group, so a
			# missing who_can_use is SAFE and gets no warning. Only the explicit
			# opt-in "*" (any body) and the legacy stored "" (where empty meant
			# any body and now means "player") are warned about — the same
			# two cases SavePointCommon.config_warnings() warns about.
			var who := str(props.get("who_can_use", "player"))
			var trigger := int(props.get("trigger", 0))
			if who == "*":
				_add("warn", "Save point %s allows ANY body to use it (Who Can Use is '*').%s" % [label, " With ON_ENTER, an enemy walking over it saves the game." if trigger == 1 else " Any body that presses the interact action saves the game."], path, "Set Who Can Use to the player group (usually 'player') unless any body really may use this save point.")
			elif who == "":
				_add("warn", "Save point %s has an empty Who Can Use (in older saves empty meant any body). Empty now means the 'player' group; set it to '*' to allow any body again, or to 'player' to keep the safe default." % label, path)
		elif _is(n, "save_properties.gd"):
			_check_properties(n, by_path, ids, path)
		elif _is(n, "save_spawned.gd"):
			if _parent_of(str(n["path"])) != ".":
				_add("warn", "SaveSpawned %s should be a direct child of the ROOT node of the scene that is spawned, or it won't be remembered." % label, path)
		elif _is(n, "save_flag_setter.gd"):
			if str(props.get("flag", "")) == "":
				_add("warn", "SaveFlagSetter %s has no flag name." % label, path)
			_note_flag(str(props.get("flag", "")), path, "SaveFlagSetter " + label)
		elif _is(n, "save_flag_watcher.gd"):
			if str(props.get("flag", "")) == "":
				_add("warn", "SaveFlagWatcher %s has no flag name." % label, path)
			_note_flag(str(props.get("flag", "")), path, "SaveFlagWatcher " + label)
		elif _is(n, "save_one_shot.gd"):
			var explicit_flag := str(props.get("flag_id", ""))
			if explicit_flag != "":
				_note_flag(explicit_flag, path, "SaveOneShot " + label)
			for f in PackedStringArray(props.get("also_set_flags", PackedStringArray())):
				_note_flag(str(f), path, "SaveOneShot " + label)
		elif _is(n, "save_action.gd"):
			var action_type := int(props.get("what_to_do", 0))
			# SAVE_NOW only writes in Anywhere mode unless explicitly forced.
			# NEW_GAME and LOAD_OR_NEW_GAME can create a slot save.
			var effective_save_action := action_type in [1, 4, 5]
			if action_type == 1 and int(_setting("save_mode", 1)) == 0 and not bool(props.get("save_even_away_from_save_points", false)):
				effective_save_action = false
			if effective_save_action:
				info["save_buttons"] = int(info["save_buttons"]) + 1
			var configured_slot := int(props.get("slot_number", -1))
			# A SaveSlot card above the action decides the slot, so Slot Number does not matter there.
			# -1 means "the slot being played": only "Save the game" can use it on its own.
			# 0 is not a slot (reserved for shared data) and can no longer be stored — a scene
			# that still has 0 needs the number picked again.
			if action_type in [3, 4, 5, 6, 7] and configured_slot < 1 and not _has_slot_card(str(n["path"]), children):
				if configured_slot == -1:
					_add("error", "SaveAction %s has no slot: Slot Number is -1 (\"the slot being played\"), which Load / New Game / Delete / Rename cannot use — only \"Save the game\" can. Pick a numbered slot, or put the action inside a slot card (a SaveSlot)." % label, path, "Set Slot Number to 1 or more, or put the action inside a slot card.")
				elif configured_slot == 0:
					_add("error", "SaveAction %s has Slot Number 0, which is not a slot (0 is reserved for data shared by all saves). Set it to -1 for the slot being played, or to a positive number." % label, path, "Set Slot Number to -1 or to 1 or more, or put the action inside a slot card.")
				else:
					_add("error", "SaveAction %s uses the negative slot number %d." % [label, configured_slot], path)
			elif configured_slot < -1:
				_add("error", "SaveAction %s uses the negative slot number %d." % [label, configured_slot], path)
		elif _is(n, "save_folder_button.gd"):
			info["folder_buttons"] = int(info["folder_buttons"]) + 1


## Check the nodes inside instanced sub-scenes: reading only the nodes
## written in the scene file itself would miss a SaveProperties
## with a typo'd property or an undeclared flag inside an instanced scene.
## (Only UUID duplicates were reported, via the UUID tool.) The
## sub-scene's nodes are checked with their paths prefixed by the instance
## node, attributed to the sub-scene file, with their own id namespace.
## Scenes run() scans directly are skipped here (their own top-level check
## reports them once), and a visited stack + the UUID tool's depth limit (8)
## stop cyclic instance chains. Global Save Ids still share one registry
## across the whole project (_global_save_ids).
func _check_instanced(scene: String, nodes: Array, info: Dictionary, depth: int, stack: Array) -> void:
	if depth >= UuidTool.MAX_DEPTH:
		return
	for n in nodes:
		var inst := str((n as Dictionary).get("instance", ""))
		if inst == "":
			continue
		if _scanned_paths.has(inst):
			continue
		if inst in stack:
			continue
		var sub := _read_scene(inst)
		if sub.is_empty():
			continue
		var prefix := str((n as Dictionary)["path"])
		var prefixed: Array = []
		for sn in sub:
			var copy: Dictionary = (sn as Dictionary).duplicate(true)
			# PackedScene paths carry a leading "./" ("./SaveProperties");
			# strip it before joining, or the parent lookup in
			# _check_properties ("./Sub/.") would miss by_path ("./Sub")
			# and the typo check would silently skip the node.
			var sub_path := str(copy["path"]).trim_prefix("./")
			copy["path"] = prefix if sub_path == "." else prefix + "/" + sub_path
			prefixed.append(copy)
		var ids := {}
		_check_scene_nodes(prefixed, inst, info, ids)
		var next_stack := stack.duplicate()
		next_stack.append(inst)
		_check_instanced(inst, prefixed, info, depth + 1, next_stack)

## Same rule SaveAction uses at runtime (see SaveSlot.find_for): a SaveSlot next to the action or next to one of its
## ancestors, or else the single SaveSlot found anywhere inside the nearest ancestor that has one. If one is found, the
## card's slot is used and Slot Number is ignored.
static func _has_slot_card(path: String, children: Dictionary) -> bool:
	var cur := _parent_of(path)
	while cur != "":
		for c in children.get(cur, []):
			if _is(c as Dictionary, "save_slot.gd"):
				return true
		cur = _parent_of(cur)
	cur = _parent_of(path)
	while cur != "":
		var count := _count_slots(cur, children, 2)
		if count == 1:
			return true
		if count > 1:
			return false
		cur = _parent_of(cur)
	return false


static func _count_slots(path: String, children: Dictionary, limit: int) -> int:
	var total := 0
	for c in children.get(path, []):
		if total >= limit:
			break
		var node := c as Dictionary
		if _is(node, "save_slot.gd"):
			total += 1
		total += _count_slots(str(node["path"]), children, limit - total)
	return total


func _check_id(n: Dictionary, ids: Dictionary, scene: String, label: String) -> void:
	var props: Dictionary = n["props"]
	var id := str(props.get("save_id", "")).strip_edges()
	if id == "":
		if bool(props.get("global_scope", false)):
			_add("error", "%s is global but has no Save Id, so it cannot be registered safely. Give it a unique one (for example player_bag)." % label, scene)
		return
	if ids.has(id):
		_add("error", "%s uses the Save Id '%s', which another node of this scene already uses. They would overwrite each other." % [label, id], scene)
	ids[id] = true
	if bool(props.get("global_scope", false)):
		# Non-global ids are namespaced per node (UUID key), but a global id is
		# one shared "global::<save_id>" key across every scene.
		if _global_save_ids.has(id) and str(_global_save_ids[id]) != scene:
			_add("error", "%s uses the global Save Id '%s', which is already used in %s. Global ids are shared across all scenes, so the two nodes would overwrite each other. Give one of them a different Save Id." % [label, id, str(_global_save_ids[id])], scene)
		elif not _global_save_ids.has(id):
			_global_save_ids[id] = scene


func _check_properties(n: Dictionary, by_path: Dictionary, ids: Dictionary, scene: String) -> void:
	var props: Dictionary = n["props"]
	var label := "SaveProperties '%s'" % str(n["path"]).get_file()
	var uuid := str(props.get("uuid", ""))
	if uuid == "":
		_add("error", "%s has no serialized UUID, so it is not registered and will not be saved." % label, scene, "Project > Tools > Savestead > Generate missing UUIDs.")
	elif not SaveIds.is_uuid(uuid):
		_add("error", "%s has an invalid serialized UUID '%s'." % [label, uuid], scene, "Replace it with a UUID v4 and keep it stable.")
	elif ids.has("__uuid__" + uuid):
		_add("error", "%s duplicates UUID '%s' in this scene." % [label, uuid], scene, "Give each persistent entity a unique serialized UUID.")
	else:
		ids["__uuid__" + uuid] = true
	var listed := PackedStringArray(props.get("properties", PackedStringArray()))
	_check_id(n, ids, scene, label)  # identity is checked even when nothing is saved
	if listed.is_empty():
		_add("warn", "%s has an empty property list: it saves nothing." % label, scene)
		return
	var configured_target := str(props.get("target", ".."))
	if configured_target != "" and configured_target != "..":
		var resolved_target := str(n["path"]).path_join(configured_target).simplify_path()
		if not by_path.has(resolved_target):
			_add("error", "%s targets '%s', but that node is not in this scene." % [label, configured_target], scene, "Set Target back to '..' or choose an existing node path.")
		return   # the target is another node: its property list is checked at runtime
	var parent: Variant = by_path.get(_parent_of(str(n["path"])))
	if typeof(parent) != TYPE_DICTIONARY or str((parent as Dictionary)["instance"]) != "":
		return
	var known := _known_properties(parent as Dictionary)
	if known.is_empty():
		return
	var child_known_cache := {}
	for p in listed:
		var base := str(p).get_slice(":", 0)
		var slash := base.rfind("/")
		if slash == -1:
			if not known.has(base):
				_add("error", "%s: '%s' is not a property of its parent (typo?). It would silently save nothing." % [label, p], scene)
			continue
		# A child entry ("CSGBox3D/scale:x") names a property of a
		# descendant, not of the parent: check it on the CHILD node.
		# The child is resolved through this scene file's own node
		# list (SceneState paths carry a "./" prefix); when it is not
		# there (inside an instanced sub-scene) the check cannot be
		# done statically and is left to the runtime _check_names,
		# which does resolve child paths. The error names the node
		# that was checked.
		var node_part := base.substr(0, slash)
		if node_part.begins_with("."):
			continue
		var prop := base.substr(slash + 1)
		var parent_path := _parent_of(str(n["path"]))
		var child_path := ("./" + node_part) if parent_path == "." else (parent_path + "/" + node_part)
		var child: Variant = by_path.get(child_path)
		if typeof(child) != TYPE_DICTIONARY:
			continue
		var child_known: Dictionary
		if child_known_cache.has(child_path):
			child_known = child_known_cache[child_path] as Dictionary
		else:
			child_known = _known_properties(child as Dictionary)
			child_known_cache[child_path] = child_known
		if child_known.is_empty():
			continue
		if not child_known.has(prop):
			_add("error", "%s: '%s' is not a property of '%s' (typo?). It would silently save nothing." % [label, p, child_path], scene)


func _known_properties(node: Dictionary) -> Dictionary:
	var names := {}
	var native := str(node["type"])
	var script_path := str(node["script"])
	if script_path != "":
		var sc := load(script_path) as Script
		if sc == null:
			return {}
		for pi in sc.get_script_property_list():
			names[str((pi as Dictionary)["name"])] = true
		native = sc.get_instance_base_type()
	if native == "" or not ClassDB.class_exists(native):
		return {}
	for pi in ClassDB.class_get_property_list(native):
		names[str((pi as Dictionary)["name"])] = true
	return names


# ---------------------------------------------------------------- whole project

## Duplicates that only show up once instancing/inheritance is resolved, or across scene files.
func _check_uuid_duplicates() -> void:
	var report: Dictionary = UuidTool.new().scan()
	# UUID scans have their own higher scene/depth limits and can be incomplete
	# even when the basic Project Check scan completed. Surface that explicitly.
	if not bool(report.get("complete", false)):
		for warning in report.get("warnings", []):
			_add("warn", "UUID scan incomplete: " + str(warning))
	for d in report["duplicates"]:
		var dd: Dictionary = d
		if str(dd["kind"]) == "definition":
			continue   # already reported per scene by _check_properties
		var places := PackedStringArray()
		for pl in dd["places"]:
			places.append("%s:%s" % [str((pl as Dictionary)["scene"]).get_file(), str((pl as Dictionary)["path"])])
		var first: Dictionary = (dd["places"] as Array)[0]
		var fix := "Project > Tools > Savestead > Generate missing UUIDs gives each instance its own UUID."
		if str(dd["kind"]) == "copied":
			fix = "The same UUID is in different scene files (copied scene?). Saved data of these nodes would be shared. Change one UUID on purpose: it changes that node's identity."
		_add("error", "UUID %s is used more than once: %s." % [str(dd["uuid"]).substr(0, 8), ", ".join(places)], str(first["scene"]), fix)

func _check_overall(info: Dictionary) -> void:
	var can_save := int(info["save_points"]) > 0 or int(info["save_buttons"]) > 0
	# these fallbacks are the defaults (autosave 60 s,
	# save-on-quit on, F5 quick-save). The older defaults were
	# (0.0 / false / ""), so a fresh project — where nothing is stored in
	# project.godot yet and the live defaults are all on — falsely reported
	# ERROR "Nothing will ever save". An untouched default never reaches
	# project.godot, so the fallback literal at each read site IS the
	# default (same rule as save_manager.gd's runtime fallbacks).
	can_save = can_save or float(_setting("autosave_seconds", 60.0)) > 0.0 or bool(_setting("autosave_on_level", false))
	# Save-on-quit and quick-save shortcuts only write in Anywhere mode.
	if int(_setting("save_mode", 1)) == 1:
		can_save = can_save or bool(_setting("save_on_quit", true))
		can_save = can_save or str(_setting("quick_save_action", "savestead_quick_save")) != ""
	if not can_save:
		_add("error", "Nothing will ever save: no SavePoint in any scene, no Save button, no auto-save, no quick keys. Configure triggers in Project Settings > General > Savestead.")
	if int(_setting("save_mode", 1)) == 0 and int(info["save_points"]) == 0 and int(info["save_buttons"]) == 0 \
			and float(_setting("autosave_seconds", 60.0)) <= 0.0 and not bool(_setting("autosave_on_level", false)):
		_add("warn", "Save Mode is 'Save Points Only' but no scene has a SavePoint2D/3D.")
	# the old warning claimed save-on-quit and quick-save
	# "only write in 'Anywhere' mode" — false, when both became
	# documented exceptions that work in Save Points Only mode too. No
	# warning: the settings do what they say in either mode.
	if (bool(_setting("encrypt_saves", true)) or bool(_setting("sign_saves", true))) and (str(_setting("encryption_password", "")) == "" or str(_setting("integrity_key", "")) == ""):
		_add("error", "Save protection is enabled but its keys are missing. Do not export this project.", "", "Reopen the project in the editor (keys are created automatically) or turn protection off on purpose in Project Settings > General > Savestead, then run Check again.")
	if _declared.is_empty() and not flags_found.is_empty():
		_add("info", "Tip: add your %d flag names to 'declared_flags' in Project Settings > General > Savestead so misspellings can be caught." % flags_found.size())
