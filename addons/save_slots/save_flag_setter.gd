@tool
@icon("res://addons/save_slots/icons/save_flag_setter.svg")
class_name SaveFlagSetter
extends Node
## NO CODE: sets a story flag (or adds to a counter) when something happens.
## Use `parent_signal` (e.g. "body_entered", "pressed", "died") or connect any
## signal to `apply()` from the editor's Node tab.

@export var flag := "":
	set(value):
		flag = value
		update_configuration_warnings()
## Value written to the flag (ignored if `add_to_counter` is not 0).
@export var value := true
## If not 0, the flag is treated as a counter and this amount is added (e.g. keys, deaths).
@export var add_to_counter := 0
## Signal of the parent that triggers this.
@export var parent_signal := "":
	set(value):
		parent_signal = value
		update_configuration_warnings()
## Only the first trigger counts.
@export var only_once := false
## ON = remember it for ALL save slots (unlocked levels, achievements). OFF = only this save.
@export var shared := false

const Util = preload("res://addons/save_slots/save_util.gd")

## Key of the internal record of which flags this setter already fired once.
## Stored inside the save (per-slot `custom`) or the shared globals, so a fired
## `only_once` setter stays fired after a load — not just for this session.
## One Dictionary per scope keeps a single internal key instead of one per flag.
const ONCE_KEY := "_once_flags"

var _done := false


## Suggestions from the declared flag list (Saves > Settings > Flags).
func _validate_property(property: Dictionary) -> void:
	if property["name"] == "flag":
		Util.suggest(property)
	elif property["name"] == "parent_signal":
		Util.suggest_signals(property, get_parent())


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	Util.connect_signal(get_parent(), parent_signal, apply)


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if flag == "":
		warnings.append("Choose or type a flag name in \"Flag\".")
	var sig := Util.signal_warning("Parent Signal", parent_signal, get_parent())
	if sig != "":
		warnings.append(sig)
	return warnings


func apply() -> void:
	var sm := Util.manager(self)
	if sm == null or flag == "":
		return
	# only_once lives in the persisted fired state, not in `_done` only:
	# a load (or a fresh scene) would otherwise let the setter fire again.
	# The fired state is persisted (per-slot, or shared when `shared` is on)
	# and re-read on every trigger, so it survives loads. `_done` stays as the cheap in-session fast path.
	if only_once and (_done or _was_done_before(sm)):
		return
	# Write FIRST, mark done only when the write landed: marking
	# first burned the only_once record when the manager refused
	# the flag (invalid name), so the setter could never fire again
	# even after the name was fixed. The counter calls return the
	# old value on refusal, so their key is judged with the
	# manager's own rule (empty / over 512 / control characters)
	# before firing; an int counter value itself is always savable.
	if not _flag_key_savable():
		push_error("SaveFlagSetter: flag name is empty, over 512 characters, or contains control characters; not stored, and only_once was not consumed.")
		return
	var err: Error = OK
	if shared:
		if add_to_counter != 0:
			sm.add_to_global_counter(flag, add_to_counter)
		else:
			err = sm.set_global(flag, value)
	elif add_to_counter != 0:
		sm.add_to_counter(flag, add_to_counter)
	else:
		err = sm.set_flag(flag, value)
	if err != OK:
		push_error("SaveFlagSetter: flag '%s' could not be stored (error %d); only_once was not consumed." % [flag, err])
		return
	_done = true
	if only_once and _mark_done(sm) != OK:
		push_error("SaveFlagSetter: flag '%s' fired, but its only_once record could not be stored; it may fire again after a load." % flag)


## True when this flag was already fired once in an earlier session (read fresh
## from the save / shared globals each time: the scene's _ready runs before a
## load restores the manager's data, so a cached value would be stale).
## The once-record is keyed by the setter's own identity (scene path +
## scene-relative node path + flag), not by the bare flag name: three
## setters sharing one counter flag ("keys") would collide — the first
## pedestal would mark _once_flags["keys"] and the other two would refuse
## to ever fire, so Level 1's gate could never open and the level could
## never be completed. The README promises "the setter fires at most once
## per save slot" — per SETTER. The key follows the same pattern
## SaveOneShot._fallback_flag_id() already uses for its per-node once-state.
## NOTE: saves made before this change carry flag-keyed entries (e.g.
## {"keys": true}) that the new key does not match, so a setter that
## already fired may fire once more if re-triggered after the update
## (a boolean re-set is a no-op; a counter gains +1 per
## already-fired setter, only on re-entry). Fresh saves are unaffected.
func _was_done_before(sm: Node) -> bool:
	var done: Variant = sm.get_global(ONCE_KEY, {}) if shared else sm.get_custom(ONCE_KEY, {})
	if typeof(done) != TYPE_DICTIONARY:
		return false
	var value: Variant = (done as Dictionary).get(_once_key(), false)
	return typeof(value) == TYPE_BOOL and bool(value)


## Per-setter identity for the once-record: scene path + scene-relative
## node path + flag (mirrors SaveOneShot._fallback_flag_id()). Two
## setters on the same flag in the same scene get different keys; the
## same setter in the same scene always gets the same key across loads.
func _once_key() -> String:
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
	var identity := scene_path + "::" + node_path + "|" + flag
	if identity.length() > 480:
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(identity.to_utf8_buffer())
		identity = "sha256:" + hash.finish().hex_encode()
	return identity


## The manager's flag-key rule, mirrored so a counter apply can
## tell refusal from success (the counter calls return a value,
## not an Error).
func _flag_key_savable() -> bool:
	if flag == "" or flag.length() > 512:
		return false
	for i in flag.length():
		var c := flag.unicode_at(i)
		if c < 32 or c == 127:
			return false
	return true


func _mark_done(sm: Node) -> Error:
	var done: Variant = sm.get_global(ONCE_KEY, {}) if shared else sm.get_custom(ONCE_KEY, {})
	# a forged once-record was copied whole on every trigger and
	# re-saved forever. Keep only bounded true entries.
	var record: Dictionary = {}
	if typeof(done) == TYPE_DICTIONARY:
		for k in (done as Dictionary):
			if record.size() >= 65536:
				break
			var v: Variant = (done as Dictionary)[k]
			if typeof(k) == TYPE_STRING and (k as String).length() <= 512 and typeof(v) == TYPE_BOOL and bool(v):
				record[k] = true
	record[_once_key()] = true
	if shared:
		return sm.set_global(ONCE_KEY, record)
	return sm.set_custom(ONCE_KEY, record)
