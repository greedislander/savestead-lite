@tool
class_name SaveWizard
extends RefCounted

const Util = preload("res://addons/save_slots/save_util.gd")
## Savestead Setup Wizard — first save in 60 seconds.
##
## Three questions, no code:
## 1. What kind of game is this? A Preset sets save_mode, autosave_seconds,
## backup_count, world_persistence and save_strategy in one go.
## 2. Where are the save points? Adds a ready-made SavePoint2D / SavePoint3D
## to the currently edited scene.
##   3. Quicksave keys? Creates the Input Map actions (F5 save / F9 load by
## default) and points quick_save_action / quick_load_action at them.
##
## The logic here is pure and headless-testable (see tests/wizard_tests.gd):
## apply_preset / apply_settings / ensure_input_action / add_save_point do not
## touch the editor. Only open_wizard() and place_save_point_in_edited_scene()
## need EditorInterface, and both refuse to run outside the editor.
##
## Lite ships exactly one preset (see LITE_PRESET_IDS and
## presets_for_edition(true)); everything else here is edition-neutral.
## Registration lives in plugin.gd plus one menu item in
## editor/save_tools.gd ("Setup Wizard...").

const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
const SavePoint2DScript = preload("res://addons/save_slots/save_point_2d.gd")
const SavePoint3DScript = preload("res://addons/save_slots/save_point_3d.gd")

## Preset ids, in the order the wizard shows them.
## LITE EDITION: one preset only — platformer. The other four
## presets are Full-edition; their entries were removed from PRESETS below,
## so the window offers only platformer and apply_preset() refuses the rest
## as unknown presets.
const PRESET_IDS := ["platformer"]

## The only preset(s) the Lite edition ships. Merger: delete every other id
## from PRESETS in the Lite tree (or filter with presets_for_edition(true)).
const LITE_PRESET_IDS := ["platformer"]

## id -> {name, description, settings}. Settings keys are Savestead setting
## keys (see core/save_settings.gd). Rationale, one line each:
## rpg: save points only — the genre's contract; no timer autosave.
## platformer: anywhere + a 60 s autosave; the balanced default.
## roguelike: anywhere, no autosave timer, 1 backup (runs are disposable),
## no world persistence (a run rebuilds its world).
## visual_novel: anywhere + a slow 120 s autosave, 5 backups (long text
## sessions, cheap saves), no world persistence.
## sandbox: anywhere + 30 s autosave, 5 backups, world on, delta saves
## (big worlds change a little at a time).
const PRESETS := {
	"platformer": {
		"name": "Platformer",
		"description": "Save anywhere, autosave every 60 s. World persistence on, full saves.",
		"settings": {"save_mode": 1, "autosave_seconds": 60.0, "backup_count": 1},
	},
}

## Input Map action names the wizard creates for quicksave / quickload.
## Namespaced so they never collide with a game's own actions.
const QUICK_SAVE_ACTION := &"savestead_quick_save"
const QUICK_LOAD_ACTION := &"savestead_quick_load"
const DEFAULT_QUICK_SAVE_KEY := KEY_F5
const DEFAULT_QUICK_LOAD_KEY := KEY_F9

## Autosave has no minimum: 1-9 s is accepted as-is, so
## clamp_autosave() below is an identity kept for API compatibility.

## First-run auto-open. The plugin opens the wizard once,
## on a fresh project, and never again. The decision is two files in
## user:// (per project, never shipped, never in project.godot):
## - the flag file below: written the moment the wizard auto-opens,
## so dismissing it (or closing the editor with it open) never nags.
## - the saves folder: a project that already has saves is not fresh,
## even if the flag file was lost (fresh clone without user://, new
## machine) — the wizard does not pop up over a working game.
## Both paths are parameters so tests can point them at scratch folders;
## the plugin calls with the defaults.
const FIRST_RUN_FLAG_PATH := "user://savestead_first_run.cfg"
const FIRST_RUN_SAVES_DIR := "user://saves/"


## True only on a fresh project that has never been shown the wizard:
## no "wizard_shown" flag AND no save files yet. Pure and
## headless-testable. A missing saves folder counts as "no saves".
## true when the editor was launched for a
## non-interactive run — `--import` or `--quit`. An `--editor --import`
## run WITH a DISPLAY set reports DisplayServer "x11", not "headless",
## so the plugin's headless guard did not fire and the import consumed
## the one-time first-run wizard (mark_wizard_shown() ran with no user
## to show it to). The same holds for `--quit` runs. `args` is injectable
## for tests; empty means "read the real command line".
static func is_non_interactive_editor_run(args: Array = []) -> bool:
	var cmdline: Array = args if not args.is_empty() else Array(OS.get_cmdline_args())
	if "--import" in cmdline or "--quit" in cmdline:
		return true
	# OS.get_cmdline_args() does
	# NOT contain --import/--quit — Godot consumes its own mode flags
	# before exposing the list (proven: a `--editor --import` run reports
	# cmdline ["--editor"]). The raw command line is only reachable on
	# Linux, via /proc/self/cmdline (NUL-separated). On Windows/macOS
	# there is no GDScript API for it, so a DISPLAY-set --import there
	# still consumes the flag — documented, not hidden; the wizard stays
	# reachable via Project > Tools > Savestead > Setup Wizard...
	if args.is_empty() and OS.has_feature("linux"):
		# /proc files report length 0, so read byte-by-byte to EOF;
		# the command line is NUL-separated, and a whole-buffer
		# get_string_from_utf8() would stop at the first NUL.
		var f := FileAccess.open("/proc/self/cmdline", FileAccess.READ)
		if f != null:
			var cur := PackedByteArray()
			while not f.eof_reached():
				var b: int = f.get_8()
				if b == 0:
					if cur.get_string_from_utf8() == "--import" or cur.get_string_from_utf8() == "--quit":
						return true
					cur = PackedByteArray()
				else:
					cur.append(b)
			if cur.get_string_from_utf8() == "--import" or cur.get_string_from_utf8() == "--quit":
				return true
	return false


static func should_auto_open_wizard(flag_path := FIRST_RUN_FLAG_PATH, saves_dir := FIRST_RUN_SAVES_DIR) -> bool:
	# Relative caller paths resolved against the working
	# directory (the project folder): a flag planted there
	# suppressed the wizard, and a relative saves dir scanned
	# the project. Same plain-path rule mark_wizard_shown makes.
	var clean_flag := flag_path.strip_edges()
	if clean_flag != "" and not clean_flag.begins_with("res://") \
			and (clean_flag.begins_with("user://") or clean_flag.is_absolute_path()) \
			and not Util.has_bad_scheme(flag_path):
		var cfg := ConfigFile.new()
		if cfg.load(flag_path) == OK and bool(cfg.get_value("first_run", "wizard_shown", false)):
			return false
	var clean_dir := saves_dir.strip_edges()
	if clean_dir == "" or clean_dir.begins_with("res://") \
			or not (clean_dir.begins_with("user://") or clean_dir.is_absolute_path()) or Util.has_bad_scheme(saves_dir):
		return true
	return not _saves_exist(saves_dir)


## True when the saves folder (or a profile folder inside it) holds any
## save file — an established project never gets the first-run wizard.
static func _saves_exist(saves_dir: String, depth := 0) -> bool:
	var d := DirAccess.open(saves_dir)
	if d == null:
		return false
	d.include_hidden = true  # leading-dot save templates count too
	for f in d.get_files():
		# Any .sav counts (custom slot-name templates included), and a
		# profiles.json means profiles were already set up here.
		if f.ends_with(".sav") or f == "profiles.json":
			return true
	if depth < 3:
		for sub in d.get_directories():
			if _saves_exist(saves_dir.path_join(sub), depth + 1):
				return true
	return false


## Record that the wizard has been shown (called the moment it opens).
## Returns false only when the flag file could not be written — the
## caller still opens the wizard; the worst case is one repeat prompt.
static func mark_wizard_shown(flag_path := FIRST_RUN_FLAG_PATH) -> bool:
	# A relative caller path resolved against the working
	# directory (the project folder) and planted the flag there.
	var clean_flag := flag_path.strip_edges()
	if clean_flag == "" or clean_flag.begins_with("res://") \
			or not (clean_flag.begins_with("user://") or clean_flag.is_absolute_path()) or Util.has_bad_scheme(flag_path):
		return false
	# A caller path inside the saves/project, or on an owned
	# user:// file, wrote the flag over that data.
	# Share scratch too: a file parked there under a share
	# name is deleted by the next share export/import.
	var roots: Array = ["user://saves/", "res://",
			"user://savestead_share_tmp"]
	var chosen := Util.chosen_save_folder()
	if chosen != "":
		roots.append(chosen)
	if Util.path_is_inside(flag_path, roots) \
			or Util.is_regenerable_export_file(flag_path) \
			or Util.is_owned_user_file(flag_path, [FIRST_RUN_FLAG_PATH]):
		return false
	# A FIFO/socket/directory occupant was unlinked and
	# replaced while the flag write reported success.
	if Util.existing_nonfile_entry(flag_path):
		return false
	# ConfigFile.save() truncates in place: a planted symlink
	# OR hard link at the flag path would destroy its target.
	var probe := DirAccess.open("user://")
	if probe != null and (probe.is_link(flag_path) or (FileAccess.file_exists(flag_path) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(flag_path)))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(flag_path))
	var cfg := ConfigFile.new()
	cfg.set_value("first_run", "wizard_shown", true)
	return cfg.save(flag_path) == OK


## Preset ids available in this edition. Full: all five. Lite: LITE_PRESET_IDS.
static func presets_for_edition(is_lite: bool) -> Array:
	if is_lite:
		return LITE_PRESET_IDS.duplicate()
	return PRESET_IDS.duplicate()


## True when this preset ships in Lite (see LITE_PRESET_IDS).
static func is_preset_available_in_lite(preset_id: String) -> bool:
	return LITE_PRESET_IDS.has(preset_id)


## One-line description shown under the preset picker.
static func describe_preset(preset_id: String) -> String:
	var preset: Dictionary = PRESETS.get(preset_id, {})
	if preset.is_empty():
		return "Unknown preset '%s'." % preset_id
	return "%s — %s" % [str(preset.get("name", preset_id)), str(preset.get("description", ""))]


## Apply a preset by id. Writes the five settings to Project Settings and
## saves project.godot. Returns {ok, preset, applied, warnings, error}.
## Lite: a non-Lite preset is refused with ok=false and nothing is written.
static func apply_preset(preset_id: String, is_lite := false) -> Dictionary:
	if is_lite and not is_preset_available_in_lite(preset_id):
		return {"ok": false, "preset": preset_id, "applied": {},
			"warnings": [],
			"error": "Savestead Lite ships only the '%s' preset. '%s' is a Full-edition preset." % [", ".join(LITE_PRESET_IDS), preset_id]}
	var preset: Dictionary = PRESETS.get(preset_id, {})
	if preset.is_empty():
		return {"ok": false, "preset": preset_id, "applied": {}, "warnings": [],
			"error": "Unknown preset '%s'. Available: %s." % [preset_id, ", ".join(PRESET_IDS)]}
	var result := apply_settings(preset.get("settings", {}))
	result["preset"] = preset_id
	return result


## Apply an explicit settings dictionary (same keys as a preset's "settings").
## Values are validated and clamped the same way plugin.gd does:
## autosave is stored as-is (1-9 s accepted), backup_count
## clamped to 0-10, save_strategy must be "full" or "delta". Returns
## {ok, applied, warnings, error}.
static func apply_settings(settings: Dictionary) -> Dictionary:
	var applied := {}
	var warnings: PackedStringArray = []
	for key in settings:
		var value: Variant = settings[key]
		match str(key):
			"save_mode":
				var mode := clampi(int(value), 0, 1)
				if mode != int(value):
					warnings.append("save_mode %s is not 0 or 1; clamped to %d." % [str(value), mode])
				applied[key] = mode
			"autosave_seconds":
				var seconds := clamp_autosave(float(value))
				applied[key] = seconds
			"backup_count":
				var count := clampi(int(value), 0, 1)
				if count != int(value):
					warnings.append("backup_count %s was clamped to %d (range 0-10)." % [str(value), count])
				applied[key] = count
			_:
				return {"ok": false, "applied": {}, "warnings": warnings,
					"error": "Unknown Savestead setting '%s'." % str(key)}
	for key in applied:
		ProjectSettings.set_setting(Cfg.path(str(key)), applied[key])
	var err := ProjectSettings.save()
	if err != OK:
		return {"ok": false, "applied": applied, "warnings": warnings,
			"error": "Settings were set but project.godot could not be saved (error %d)." % err}
	return {"ok": true, "applied": applied, "warnings": warnings, "error": ""}


## The autosave clamp, exposed so tests (and the UI hint) use the same rule.
## there is no minimum — 1-9 s is stored as-is, so this
## is an identity. Kept so callers do not need a special case.
static func clamp_autosave(seconds: float) -> float:
	return seconds


## Create an Input Map action with one key event, unless it already exists.
## Returns true only when the action was created by this call. Never
## overwrites an existing action or its events.
## the action is ALSO written to Project Settings
## (input/<name>) so it survives an editor restart. InputMap alone is
## session memory — without it F5/F9 work until the editor closes
## and then silently stop, while quick_save_action / quick_load_action
## still pointed at the missing actions. The caller must save
## project.godot afterwards (ensure_quicksave_actions() does); a direct
## ensure_input_action() caller gets the setting in memory only.
static func ensure_input_action(action: StringName, keycode: Key) -> bool:
	if keycode == KEY_NONE:
		return false
	if InputMap.has_action(action):
		# Already in this session (created earlier, or loaded from
		# project.godot). Make sure it is persisted too, so an action that
		# only exists in memory is not lost on restart.
		_persist_input_action(action)
		return false
	InputMap.add_action(action)
	var event := InputEventKey.new()
	event.physical_keycode = keycode
	InputMap.action_add_event(action, event)
	_persist_input_action(action)
	return true


## Write an Input Map action to Project Settings (input/<name>, the
## {"deadzone", "events"} dictionary Godot itself uses) so it is saved in
## project.godot and reloaded on the next editor start. Never overwrites
## an existing project setting — a developer who rebound the action keeps
## their binding.
static func _persist_input_action(action: StringName) -> void:
	var path := "input/" + String(action)
	if ProjectSettings.has_setting(path):
		return
	var events: Array = InputMap.action_get_events(action)
	ProjectSettings.set_setting(path, {"deadzone": 0.5, "events": events})


## Step 3 of the wizard: create the quicksave / quickload actions (defaults
## F5 / F9) and point quick_save_action / quick_load_action at them.
## Pass KEY_NONE for a key to skip that action. Returns
## {created_save, created_load, quick_save_action, quick_load_action}.
## Existing actions are kept and still wired into the settings.
## Turn the quicksave shortcuts off: clear both action settings (empty =
## no shortcut). The Input Map actions themselves are left in place, and
## the plugin respects an existing action with an empty setting, so the
## shortcuts stay off across editor restarts.
static func disable_quicksave_actions() -> void:
	ProjectSettings.set_setting(Cfg.path("quick_save_action"), "")
	ProjectSettings.set_setting(Cfg.path("quick_load_action"), "")
	ProjectSettings.save()


static func ensure_quicksave_actions(save_key: Key = DEFAULT_QUICK_SAVE_KEY, load_key: Key = DEFAULT_QUICK_LOAD_KEY) -> Dictionary:
	var created_save := false
	var created_load := false
	if save_key != KEY_NONE:
		created_save = ensure_input_action(QUICK_SAVE_ACTION, save_key)
		ProjectSettings.set_setting(Cfg.path("quick_save_action"), String(QUICK_SAVE_ACTION))
	if load_key != KEY_NONE:
		created_load = ensure_input_action(QUICK_LOAD_ACTION, load_key)
		ProjectSettings.set_setting(Cfg.path("quick_load_action"), String(QUICK_LOAD_ACTION))
	ProjectSettings.save()
	return {"created_save": created_save, "created_load": created_load,
		"quick_save_action": str(Cfg.get_value("quick_save_action", "")),
		"quick_load_action": str(Cfg.get_value("quick_load_action", ""))}


## Add a ready-made save point to a scene root: SavePoint2D (Area2D +
## CollisionShape2D, 64x64) or SavePoint3D (Area3D + CollisionShape3D, 2x2x2),
## trigger ON_BUTTON with the ui_accept action, "player" group (the
## default). Returns the node. The caller owns it (add it to the tree);
## place_save_point_in_edited_scene() also sets its owner so it is saved.
static func add_save_point(parent: Node, is_3d: bool, position: Variant) -> Node:
	var point: Node
	var shape: Node
	if is_3d:
		point = SavePoint3DScript.new()
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(2.0, 2.0, 2.0)
		col.shape = box
		shape = col
		point.name = "SavePoint3D"
		(point as Node3D).position = position as Vector3
	else:
		point = SavePoint2DScript.new()
		var col := CollisionShape2D.new()
		var rect := RectangleShape2D.new()
		rect.size = Vector2(64.0, 64.0)
		col.shape = rect
		shape = col
		point.name = "SavePoint2D"
		(point as Node2D).position = position as Vector2
	shape.name = "CollisionShape"
	parent.add_child(point)
	point.add_child(shape)
	return point


## Where a new save point should go in a scene. Priority:
## 1. a node in the "player" group — the save point belongs where the
## player is (usually the spawn), converted to the scene root's local
## space, so a nested player still lands right;
## 2. the editor camera centre the caller passes in (what the developer
## is looking at right now);
## 3. the scene origin — only when neither exists.
## Pure and headless-testable: `camera_centre` is a plain Vector2/Vector3
## (or null). Returns {position, source} where source is "player position",
## "editor camera centre" or "scene origin".
static func best_save_point_position(root: Node, is_3d: bool, camera_centre: Variant = null) -> Dictionary:
	var origin: Variant = Vector3.ZERO if is_3d else Vector2.ZERO
	var player_pos := _player_position(root, is_3d)
	if player_pos != null:
		return {"position": player_pos, "source": "player position"}
	if camera_centre != null:
		return {"position": camera_centre, "source": "editor camera centre"}
	return {"position": origin, "source": "scene origin"}


## The player node's position in the scene root's local space, or null
## when no player node exists (or the player node is the wrong dimension
## for this scene). "Player" means a node in the "player" group first (the
## group SavePoint itself requires); a node literally named "Player" is
## the fallback for scenes that never set the group.
static func _player_position(root: Node, is_3d: bool) -> Variant:
	var player := _find_player_node(root)
	if player == null:
		return null
	if is_3d:
		if player is Node3D:
			var gp: Vector3 = (player as Node3D).global_position
			if root is Node3D:
				return (root as Node3D).to_local(gp)
			return gp
	else:
		if player is Node2D:
			var gp2: Vector2 = (player as Node2D).global_position
			if root is Node2D:
				return (root as Node2D).to_local(gp2)
			return gp2
	return null


## First node in the "player" group under `root` (root itself included),
## else the first node named "Player". Depth-first, scene order.
static func _find_player_node(root: Node) -> Node:
	var grouped := _find_in_group(root, &"player")
	if grouped != null:
		return grouped
	return _find_named(root, "Player")


static func _find_in_group(node: Node, group: StringName) -> Node:
	if node.is_in_group(group):
		return node
	for child in node.get_children():
		var found := _find_in_group(child, group)
		if found != null:
			return found
	return null


static func _find_named(node: Node, node_name: String) -> Node:
	if str(node.name) == node_name:
		return node
	for child in node.get_children():
		var found := _find_named(child, node_name)
		if found != null:
			return found
	return null


## Editor-only: the centre of what the editor is showing right now.
## 2D: the middle of the visible canvas (via the canvas transform — the
## 2D editor has no Camera2D node). 3D: a point 5 m in front of the editor
## camera, i.e. the middle of the view. Null when the viewport/camera
## cannot be read. Never called outside the editor.
static func _editor_camera_centre(is_3d: bool) -> Variant:
	if not Engine.is_editor_hint():
		return null
	if is_3d:
		var vp3d := EditorInterface.get_editor_viewport_3d(0)
		if vp3d == null:
			return null
		var cam := vp3d.get_camera_3d()
		if cam == null:
			return null
		return cam.global_position + (-cam.global_transform.basis.z * 5.0)
	var vp2d := EditorInterface.get_editor_viewport_2d()
	if vp2d == null:
		return null
	return vp2d.canvas_transform.affine_inverse() * vp2d.get_visible_rect().get_center()


## Editor-only: where the wizard's new save point goes in the open scene
## The player node's position when one exists, else the
## editor camera centre, else the scene origin. Returns {ok, position,
## source, error}. Headless / no open scene: ok=false.
static func default_save_point_position(is_3d: bool) -> Dictionary:
	var origin: Variant = Vector3.ZERO if is_3d else Vector2.ZERO
	if not Engine.is_editor_hint():
		return {"ok": false, "position": origin, "source": "scene origin", "error": "The wizard can only add a save point inside the editor."}
	var root: Node = EditorInterface.get_edited_scene_root()
	if root == null:
		return {"ok": false, "position": origin, "source": "scene origin", "error": "No scene is open. Open a scene first, then add a save point."}
	var best := best_save_point_position(root, is_3d, _editor_camera_centre(is_3d))
	best["ok"] = true
	best["error"] = ""
	return best


## does a save point of this dimension belong
## under this scene root? A 2D point (Area2D) under a Node3D root, or a 3D
## point (Area3D) under a Node2D root, can never trigger — it is dead on
## arrival. A null root (no scene open) or a plain-Node root allows either;
## the "no scene" error and the user's own choice handle those.
static func save_point_matches_scene(root: Node, is_3d: bool) -> bool:
	if root == null:
		return true
	if root is Node3D and not is_3d:
		return false
	if root is Node2D and is_3d:
		return false
	return true


## First save point of the wanted dimension already in the scene, or null.
## Repeated wizard Apply must not stack duplicates at the same spot.
static func find_existing_save_point(root: Node, is_3d: bool) -> Node:
	var wanted: Script = SavePoint3DScript if is_3d else SavePoint2DScript
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node.get_script() == wanted:
			return node
		for child in node.get_children():
			stack.append(child)
	return null


## Step 2 of the wizard, editor-only: add a save point to the scene open in
## the editor, at the given position (Vector2 for 2D, Vector3 for 3D), and set
## its owner so it is written to the .tscn. Returns {ok, path, error}.
static func place_save_point_in_edited_scene(is_3d: bool, position: Variant) -> Dictionary:
	if not Engine.is_editor_hint():
		return {"ok": false, "path": "", "error": "The wizard can only add a save point inside the editor."}
	var root: Node = EditorInterface.get_edited_scene_root()
	if root == null:
		return {"ok": false, "path": "", "error": "No scene is open. Open a scene first, then add a save point."}
	if not save_point_matches_scene(root, is_3d):
		var scene_dim := "3D" if root is Node3D else "2D"
		var want_dim := "3D" if is_3d else "2D"
		return {"ok": false, "path": "", "error": "The open scene is %s, so a %s save point would never trigger. Pick %s instead." % [scene_dim, want_dim, scene_dim]}
	var existing := find_existing_save_point(root, is_3d)
	if existing != null:
		return {"ok": true, "path": str(existing.get_path()), "error": "", "existing": true}
	var point := add_save_point(root, is_3d, position)
	point.owner = root
	for child in point.get_children():
		child.owner = root
	return {"ok": true, "path": str(point.get_path()), "error": "", "existing": false}


## Shorten a full editor path ("/root/.../Main/SavePoint2D") to its last two
## segments ("Main/SavePoint2D") for the wizard result line. The full
## internal path wrapped over ~7 lines and pushed the Close button out of
## the fixed-size wizard window; the short form says everything the
## developer needs (which node, under which scene root).
static func _short_scene_path(path: String) -> String:
	var clean: PackedStringArray = []
	for part in path.split("/"):
		if part != "":
			clean.append(part)
	if clean.size() >= 2:
		return clean[clean.size() - 2] + "/" + clean[clean.size() - 1]
	return path


## Open the wizard window (editor only). Called from Project > Tools >
## Savestead > Setup Wizard... (see save_tools.gd).
static func open_wizard() -> void:
	if not Engine.is_editor_hint():
		push_error("Savestead Setup Wizard can only run inside the editor.")
		return
	var window := WizardWindow.new()
	EditorInterface.get_base_control().add_child(window)
	window.popup_centered(Vector2i(560, 580))


## The wizard window. Kept in this file so the whole feature is one file
## plus one menu line. Three stacked sections (preset / save point /
## quicksave) and one Apply button — no multi-page state machine to break.
class WizardWindow extends Window:
	var _preset_button: OptionButton
	var _preset_description: Label
	var _preset_id := "platformer"
	var _add_save_point := true
	var _is_3d := false
	var _dim_button: OptionButton
	var _quicksave := true
	var _result: Label
	var _scroll: ScrollContainer

	func _init() -> void:
		title = "Savestead Setup Wizard"
		transient = true
		exclusive = true
		close_requested.connect(queue_free)
		var root := VBoxContainer.new()
		root.set_anchors_preset(Control.PRESET_FULL_RECT)
		root.add_theme_constant_override("separation", 10)
		add_child(root)
		# the steps + result live in a ScrollContainer and
		# the Close button sits OUTSIDE it, pinned at the bottom — so a long
		# result text can never push Close out of the fixed 460 px window:
		# the text scrolls and Close is always visible.
		_scroll = ScrollContainer.new()
		_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		root.add_child(_scroll)
		var margin := MarginContainer.new()
		margin.add_theme_constant_override("margin_left", 12)
		margin.add_theme_constant_override("margin_right", 12)
		margin.add_theme_constant_override("margin_top", 10)
		margin.add_theme_constant_override("margin_bottom", 10)
		_scroll.add_child(margin)
		var body := VBoxContainer.new()
		body.add_theme_constant_override("separation", 8)
		margin.add_child(body)

		var step1 := Label.new()
		step1.text = "1. What kind of game is this?"
		body.add_child(step1)
		_preset_button = OptionButton.new()
		for id in PRESET_IDS:
			_preset_button.add_item(str(PRESETS[id]["name"]), _preset_button.item_count)
			_preset_button.set_item_metadata(_preset_button.item_count - 1, id)
		_preset_button.selected = PRESET_IDS.find("platformer")
		_preset_button.item_selected.connect(_on_preset_selected)
		body.add_child(_preset_button)
		_preset_description = Label.new()
		_preset_description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_preset_description.text = SaveWizard.describe_preset(_preset_id)
		body.add_child(_preset_description)

		var step2 := Label.new()
		step2.text = "2. Where are the save points? (adds one to the open scene)"
		body.add_child(step2)
		var save_row := HBoxContainer.new()
		body.add_child(save_row)
		var add_check := CheckButton.new()
		add_check.text = "Add a save point to the open scene"
		add_check.button_pressed = true
		add_check.toggled.connect(func(pressed: bool) -> void: _add_save_point = pressed)
		save_row.add_child(add_check)
		# default the 2D/3D choice from the open
		# scene — one fewer decision for a first-time buyer. The picker
		# stays for override; with no scene open it stays 2D.
		var _open_root: Node = EditorInterface.get_edited_scene_root()
		_is_3d = _open_root is Node3D
		_dim_button = OptionButton.new()
		_dim_button.add_item("2D", 0)
		_dim_button.add_item("3D", 1)
		_dim_button.selected = 1 if _is_3d else 0
		_dim_button.item_selected.connect(func(index: int) -> void: _is_3d = index == 1)
		save_row.add_child(_dim_button)

		var step3 := Label.new()
		step3.text = "3. Quicksave keys? (creates the Input Map actions if missing)"
		body.add_child(step3)
		var quick_check := CheckButton.new()
		quick_check.text = "Create quicksave actions: F5 save, F9 load"
		quick_check.button_pressed = true
		quick_check.toggled.connect(func(pressed: bool) -> void: _quicksave = pressed)
		body.add_child(quick_check)

		var apply := Button.new()
		apply.text = "Apply setup"
		apply.pressed.connect(_on_apply)
		body.add_child(apply)
		# the settings side component is one click away
		# from the wizard — a first-time buyer who finishes setup here is
		# the buyer most likely to need an options menu next. The
		# component itself lives in addons/save_slots/settings/ (see the
		# README Quick Start); this label only points at it.
		var settings_note := Label.new()
		settings_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		settings_note.text = "Player options menu? Savestead ships a ready-made SSSettingsMenu — volumes, fullscreen, V-Sync and key rebinding — in addons/save_slots/settings/ (see the README Quick Start)."
		body.add_child(settings_note)
		_result = Label.new()
		_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(_result)
		# Close lives in the outer VBox, below the ScrollContainer, so it is
		# never pushed out of the window by the result text.
		var close := Button.new()
		close.text = "Close"
		close.pressed.connect(queue_free)
		root.add_child(close)

	func _on_preset_selected(index: int) -> void:
		_preset_id = str(_preset_button.get_item_metadata(index))
		_preset_description.text = SaveWizard.describe_preset(_preset_id)

	func _on_apply() -> void:
		var result: Dictionary = SaveWizard.apply_preset(_preset_id)
		if not bool(result.get("ok", false)):
			_result.text = "Preset failed: " + str(result.get("error", "unknown error"))
			return
		var lines: PackedStringArray = ["Applied the %s preset." % str(PRESETS[_preset_id]["name"])]
		for warning in result.get("warnings", []):
			lines.append("Note: " + str(warning))
		if _quicksave:
			var quick: Dictionary = SaveWizard.ensure_quicksave_actions()
			lines.append("Quicksave: F5 save, F9 load (%s)." % ("actions created" if bool(quick.get("created_save", false)) or bool(quick.get("created_load", false)) else "actions ready"))
		else:
			SaveWizard.disable_quicksave_actions()
			lines.append("Quicksave shortcuts off (re-enable any time in Project Settings > Savestead).")
		if _add_save_point:
			# the auto-opened wizard is built
			# before the editor opens the main scene, so the picker can
			# default to 2D under a 3D scene (and the guard below would
			# then refuse the placement). By Apply time the scene IS
			# open, so re-read it and follow it — a point of the wrong
			# dimension can never trigger, whatever the picker says.
			var _apply_root: Node = EditorInterface.get_edited_scene_root()
			if _apply_root is Node3D or _apply_root is Node2D:
				var _scene_is_3d: bool = _apply_root is Node3D
				if _scene_is_3d != _is_3d:
					_is_3d = _scene_is_3d
					_dim_button.selected = 1 if _is_3d else 0
					lines.append("Note: save point switched to %s to match the open scene." % ("3D" if _is_3d else "2D"))
			# Place it where the player is (or where the
			# editor is looking), not at the scene origin. The result
			# line says which one it was, so the buyer knows where to
			# find it — and that it can be dragged.
			var def: Dictionary = SaveWizard.default_save_point_position(_is_3d)
			if not bool(def.get("ok", false)):
				lines.append("Save point not added: " + str(def.get("error", "")))
			else:
				var placed: Dictionary = SaveWizard.place_save_point_in_edited_scene(_is_3d, def.get("position"))
				if bool(placed.get("ok", false)):
					if bool(placed.get("existing", false)):
						lines.append("Save point already in this scene: %s (not added twice)" % SaveWizard._short_scene_path(str(placed.get("path", ""))))
					else:
						lines.append("Save point added at the %s: %s" % [str(def.get("source", "scene origin")), SaveWizard._short_scene_path(str(placed.get("path", "")))])
				else:
					lines.append("Save point not added: " + str(placed.get("error", "")))
		lines.append("Done — try New Game, then save. See README 'Start here' for the next steps.")
		_result.text = "\n".join(lines)
		# the result sits below the fold of the fixed 460 px window — scroll
		# it into view, or the buyer reasonably concludes Apply did nothing.
		_scroll.ensure_control_visible.call_deferred(_result)
