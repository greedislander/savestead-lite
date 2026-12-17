@tool
@icon("res://addons/save_slots/icons/save_flag_watcher.svg")
class_name SaveFlagWatcher
extends Node
## NO CODE: reacts to a story flag. Examples: a door that opens when
## "boss_dead" is set, a wall that disappears when "keys" >= 3.

enum Action { NOTHING, SHOW_PARENT, HIDE_PARENT, ENABLE_PARENT, DISABLE_PARENT, FREE_PARENT }
enum Source { THIS_SAVE_SLOT, SHARED_ALL_SLOTS }

const Util = preload("res://addons/save_slots/save_util.gd")

@export var flag := "":
	set(value):
		flag = value
		update_configuration_warnings()
## Where the flag lives: this save slot, or the data shared by all slots (SaveFlagSetter with "shared" on).
@export var source: Source = Source.THIS_SAVE_SLOT
## 0 = the flag just has to be set/true. Above 0 = the counter must be at least this.
@export var at_least := 0
@export var when_met: Action = Action.SHOW_PARENT
@export var when_not_met: Action = Action.HIDE_PARENT

signal condition_changed(met: bool)


## Suggestions from the declared flag list (Saves > Settings > Flags).
func _validate_property(property: Dictionary) -> void:
	if property["name"] == "flag":
		Util.suggest(property)


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if flag == "":
		warnings.append("Choose or type a flag name in \"Flag\".")
	return warnings


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var sm := Util.manager(self)
	if sm == null:
		return
	sm.flag_changed.connect(_on_flag_changed)
	sm.global_changed.connect(_on_flag_changed)
	sm.loaded.connect(func(_slot: int) -> void: _evaluate())
	_evaluate.call_deferred()


func _on_flag_changed(changed: String, _value: Variant) -> void:
	# unlock(id) stores all unlocks under the shared `_unlocked` dictionary,
	# rather than emitting global_changed(id). Shared watchers must re-evaluate
	# when that dictionary changes so they can observe unlock(id).
	if changed == flag or (source == Source.SHARED_ALL_SLOTS and changed == "_unlocked"):
		_evaluate()


func _evaluate() -> void:
	var sm := Util.manager(self)
	if sm == null or flag == "":
		return
	var v: Variant = sm.get_global(flag, false) if source == Source.SHARED_ALL_SLOTS else sm.get_flag(flag, false)
	# bool(container)/int(container) aborted evaluation, and
	# bool("false") is an invalid call. Only real truthy scalars count.
	if source == Source.SHARED_ALL_SLOTS and not _is_true(v) and sm.is_unlocked(flag):
		v = true
	var met := false
	if at_least > 0:
		met = _as_number(v) >= float(at_least)
	else:
		met = _is_true(v)
	condition_changed.emit(met)
	_do(when_met if met else when_not_met)


static func _is_true(v: Variant) -> bool:
	match typeof(v):
		TYPE_BOOL:
			return bool(v)
		TYPE_INT:
			return int(v) != 0
		TYPE_FLOAT:
			return is_finite(float(v)) and float(v) != 0.0
		TYPE_STRING, TYPE_STRING_NAME:
			return String(v).strip_edges().to_lower() in ["true", "yes", "1"]
	return false


static func _as_number(v: Variant) -> float:
	match typeof(v):
		TYPE_BOOL:
			return 1.0 if v else 0.0
		TYPE_INT:
			return float(v)
		TYPE_FLOAT:
			return float(v) if is_finite(float(v)) else 0.0
		TYPE_STRING, TYPE_STRING_NAME:
			var text := String(v).strip_edges()
			if text.is_valid_float() or text.is_valid_int():
				var parsed := text.to_float()
				return parsed if is_finite(parsed) else 0.0
	return 0.0


func _do(a: Action) -> void:
	var p := get_parent()
	if p == null:
		return
	match a:
		Action.SHOW_PARENT:
			if "visible" in p:
				p.visible = true
		Action.HIDE_PARENT:
			if "visible" in p:
				p.visible = false
		Action.ENABLE_PARENT:
			p.process_mode = Node.PROCESS_MODE_INHERIT
		Action.DISABLE_PARENT:
			p.process_mode = Node.PROCESS_MODE_DISABLED
		Action.FREE_PARENT:
			p.queue_free()
