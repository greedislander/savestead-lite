@tool
@icon("res://addons/save_slots/icons/save_one_shot.svg")
class_name SaveOneShot
extends Node
## NO CODE: makes the parent a "one time thing" that stays gone/changed after
## saving: a collected item, a defeated boss, an opened door.
## Set `parent_signal` (e.g. "died") to mark automatically, or connect any
## signal to `mark()` from the editor's Node tab.

const Util = preload("res://addons/save_slots/save_util.gd")

enum Action { FREE_PARENT, HIDE_PARENT, DISABLE_PARENT }

## Name of the flag. If empty, a unique name is made from the scene and node path.
@export var flag_id := ""
## What happens to the parent when the flag is already set (on load / re-entering the room).
@export var action: Action = Action.FREE_PARENT
## Signal of the parent that marks it as done (leave empty to mark manually).
@export var parent_signal := "":
	set(value):
		parent_signal = value
		update_configuration_warnings()
## Also apply the action right when marked.
@export var apply_action_on_mark := false
## Extra flags to set when marked (e.g. "has_double_jump").
@export var also_set_flags: PackedStringArray = []

var _flag := ""


## Suggestions: the parent's signals, and the flag names already used in the project.
func _validate_property(property: Dictionary) -> void:
	match str(property["name"]):
		"parent_signal":
			Util.suggest_signals(property, get_parent())
		"also_set_flags":
			Util.suggest_flag_list(property)


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	var sig := Util.signal_warning("Parent Signal", parent_signal, get_parent())
	if sig != "":
		warnings.append(sig)
	return warnings


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var sm := Util.manager(self)
	if sm == null:
		return
	_flag = flag_id if flag_id != "" else _fallback_flag_id()
	var stored: Variant = sm.get_flag(_flag, false)
	if typeof(stored) == TYPE_BOOL and bool(stored):
		_apply_action.call_deferred()
		return
	Util.connect_signal(get_parent(), parent_signal, mark)


func _fallback_flag_id() -> String:
	var scene: Node = get_tree().current_scene if get_tree() != null else null
	var scene_path := ""
	var node_path := ""
	if scene != null and is_inside_tree() and scene.is_ancestor_of(self):
		scene_path = scene.scene_file_path if scene.scene_file_path != "" else str(scene.name)
		node_path = str(scene.get_path_to(self))
	else:
		var scene_root := owner
		while scene_root != null and scene_root.owner != null:
			scene_root = scene_root.owner
		if scene_root != null and scene_root.is_ancestor_of(self):
			scene_path = scene_root.scene_file_path if scene_root.scene_file_path != "" else str(scene_root.name)
			node_path = str(scene_root.get_path_to(self))
		else:
			scene_path = "runtime"
			node_path = str(get_path()) if is_inside_tree() else str(name)
	var identity := scene_path + "::" + node_path
	if identity.length() > 480:
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(identity.to_utf8_buffer())
		identity = "sha256:" + hash.finish().hex_encode()
	return "oneshot::" + identity


func mark() -> void:
	var sm := Util.manager(self)
	if sm == null:
		return
	# mark() before _ready() wrote flag "" (now refused by the
	# manager, so the one-shot silently never persisted).
	if _flag == "":
		_flag = flag_id if flag_id != "" else _fallback_flag_id()
	# A refused flag write (invalid flag_id) must not consume the
	# parent: freeing/hiding it anyway claimed the one-shot was
	# done while nothing was persisted, so it respawned next load.
	if sm.set_flag(_flag, true) != OK:
		push_error("SaveOneShot: flag '%s' could not be stored; the parent was left untouched so mark() can be retried." % _flag)
		return
	var seen: Dictionary = {}
	var count := 0
	for f in also_set_flags:
		if count >= 256:
			break
		if f == "" or f.length() > 512 or seen.has(f):
			continue
		seen[f] = true
		count += 1
		if sm.set_flag(f, true) != OK:
			push_error("SaveOneShot: extra flag '%s' could not be stored." % f)
	if apply_action_on_mark:
		_apply_action()


func _apply_action() -> void:
	var p := get_parent()
	if p == null:
		return
	match action:
		Action.FREE_PARENT:
			p.queue_free()
		Action.HIDE_PARENT:
			if "visible" in p:
				p.visible = false
		Action.DISABLE_PARENT:
			if "visible" in p:
				p.visible = false
			p.process_mode = Node.PROCESS_MODE_DISABLED
