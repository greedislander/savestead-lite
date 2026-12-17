@tool
@icon("res://addons/save_slots/icons/save_spawned.svg")
class_name SaveSpawned
extends Node
const SaveIds = preload("res://addons/save_slots/core/save_ids.gd")
const Util = preload("res://addons/save_slots/save_util.gd")
## NO CODE: for things created while the game runs (enemies, dropped items,
## placed blocks, projectiles you want to keep...).
## 1. Add this node as a DIRECT CHILD of the root node of the scene you spawn
## (e.g. Enemy.tscn > Enemy > SaveSpawned).
## 2. List the properties to remember. DEFAULT: only "global_position" is
## saved — a moved enemy comes back where it was, but its health, state or
## anything else is NOT remembered. List every property you want kept
## (e.g. ["global_position", "health", "visible"]), or turn on
## "Save All Properties" to save every property the Inspector stores.
## 3. When saved and loaded, those objects are created again in the same level
## where they were, with their saved values.
## An object removed with queue_free() by your game (killed, picked up) is
## forgotten automatically. If you hide it some other way, call forget().

@export var properties: PackedStringArray = ["global_position"]
## When ON, every property the Inspector stores on the parent is saved too
## (script variables, position, rotation, scale, visible...), not just the list
## above. The default OFF keeps the old behaviour: ONLY "global_position" is
## saved unless you list more. Identity/engine values (name, scene path,
## global transforms) and Node references are never saved. Prefer the explicit
## list when you need precise control over what is stored.
@export var save_all_properties := false
## World persistence opt-out when OFF, the world-persistence scan
## skips this node even if it is in the "persistent" group. ON by default.
## The save manager honours it through is_world_persistent() below.
@export var world_persistent := true
## Optional: a signal of the parent (e.g. "died") that also forgets this object.
@export var forget_on_signal := ""

## Set automatically.
var uid := ""
## Canonical UUID v4. uid remains as a backwards-compatible alias.
@export var uuid := ""
var restore_data := {}


## Guard against re-entering suggest_properties(): get_property_list()
## runs _validate_property(), and suggest_properties() walks the target's
## subtree — a SaveSpawned anywhere in that walk would call this again
## (same guard as SaveProperties; without it the editor overflows the
## stack when a SaveSpawned node is a descendant of its own suggestion
## target, e.g. the demo's bat scene).
var _suggesting := false


func _validate_property(property: Dictionary) -> void:
	match str(property["name"]):
		"properties":
			if not _suggesting:
				_suggesting = true
				Util.suggest_properties(property, get_parent())
				_suggesting = false
		"forget_on_signal":
			Util.suggest_signals(property, get_parent())


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	if uuid == "":
		var resolved_uuid := SaveIds.ensure_uid(self)
		if resolved_uuid != "":
			uuid = resolved_uuid
	if SaveIds.is_uuid(uuid):
		uid = uuid
	else:
		push_error("Savestead[uuid]: invalid serialized UUID on spawned entity %s; identity was not replaced." % str(get_path()))
	var sm := Util.manager(self)
	if sm == null:
		return
	sm.register_spawned(self)
	Util.connect_signal(get_parent(), forget_on_signal, forget)
	if not restore_data.is_empty():
		_load_data.call_deferred(restore_data)


func forget() -> void:
	var sm := Util.manager(self)
	if sm != null:
		sm.forget_spawned(self)


## The check the save manager uses to honour the world-persistence opt-out.
func is_world_persistent() -> bool:
	return world_persistent


func _save_data() -> Dictionary:
	var d := {}
	var t := get_parent()
	if t == null:
		return d
	for p in _effective_properties(t):
		if _property_path_is_valid(t, str(p)):
			var value: Variant = Util.entry_value(t, str(p))
			if value is Node:
				continue  # a Node reference cannot survive a save/load round-trip
			d[p] = value
	return d


func _load_data(d: Dictionary) -> void:
	var t := get_parent()
	if t == null:
		return
	var allowed := _effective_properties(t)
	for p in d:
		var key := str(p)
		if key in allowed and _property_path_is_valid(t, key):
			Util.set_entry_value(t, key, d[key])


## Properties that may be saved for this target. The explicit list, plus —
## when save_all_properties is ON — every property the Inspector stores on the
## parent (script variables, position, rotation, visible...). Identity and
## engine values are never auto-included: the node's name, scene path, owner,
## process settings, metadata and global transforms are excluded, and the
## explicit list always wins (a name in it is saved even if it is skipped here).
const _AUTO_SKIP := ["name", "scene_file_path", "owner", "unique_name_in_owner",
	"process_mode", "process_priority", "process_physics_priority",
	"process_thread_group", "process_thread_group_order",
	"physics_interpolation_mode", "auto_translate_mode", "editor_description", "script"]


func _effective_properties(target: Object) -> PackedStringArray:
	if not save_all_properties:
		return properties
	var names := {}
	for p in properties:
		names[str(p)] = true
	for info in target.get_property_list():
		var pname := str(info.get("name", ""))
		if pname == "" or names.has(pname):
			continue
		if pname in _AUTO_SKIP or pname.begins_with("metadata/") or pname.begins_with("global_"):
			continue
		# Stored inspector properties are either engine properties with the
		# STORAGE bit (position, visible, modulate...) or script variables
		# (usage is SCRIPT_VARIABLE alone — no STORAGE bit — in Godot 4).
		var usage := int(info.get("usage", 0))
		if usage & PROPERTY_USAGE_STORAGE == 0 and usage & PROPERTY_USAGE_SCRIPT_VARIABLE == 0:
			continue
		names[pname] = true
	var out := PackedStringArray()
	for n in names.keys():
		out.append(n)
	return out


## A path is valid when every step resolves: all but the last name are
## child-node steps ("Weapon" in "Weapon/position:x"), and the last name
## plus the subnames are the property path on the node they land on
## ("position" + "x"). A path naming a child that does not exist is not
## valid, so it is never saved or loaded.
func _property_path_is_valid(target: Object, path: String) -> bool:
	if path == "":
		return false
	var node_path := NodePath(path)
	if node_path.is_absolute() or (node_path.get_name_count() == 0 and node_path.get_subname_count() == 0):
		return false
	var names := PackedStringArray()
	for i in node_path.get_name_count():
		names.append(node_path.get_name(i))
	var value: Variant = target
	for i in maxi(names.size() - 1, 0):
		if not (value is Node):
			return false
		# ".." / "." / "%Unique" steps escape the spawned
		# subtree (get_node_or_null resolves them); entries name
		# descendants only, like SaveProperties entries.
		if names[i] == "" or names[i] == "." or names[i] == ".." or names[i].begins_with("%"):
			return false
		var child := (value as Node).get_node_or_null(names[i])
		if child == null:
			return false
		value = child
	var segments := PackedStringArray()
	if not names.is_empty():
		segments.append(names[names.size() - 1])
	for i in node_path.get_subname_count():
		segments.append(node_path.get_subname(i))
	for segment in segments:
		if not _value_has_property(value, segment):
			return false
		value = _value_get_property(value, segment)
	return true


func _value_has_property(value: Variant, name: String) -> bool:
	if value is Object:
		for info in (value as Object).get_property_list():
			if str(info.get("name", "")) == name:
				return true
		return false
	if value is Dictionary:
		return (value as Dictionary).has(name)
	if value is Vector2 or value is Vector2i:
		return name in ["x", "y"]
	if value is Vector3 or value is Vector3i:
		return name in ["x", "y", "z"]
	if value is Vector4 or value is Vector4i:
		return name in ["x", "y", "z", "w"]
	if value is Quaternion:
		return name in ["x", "y", "z", "w"]
	if value is Basis:
		return name in ["x", "y", "z"]
	if value is Transform2D:
		return name in ["x", "y", "origin"]
	if value is Transform3D:
		return name in ["basis", "origin"]
	if value is AABB:
		return name in ["position", "size", "end"]
	if value is Plane:
		return name in ["normal", "d"]
	if value is Color:
		return name in ["r", "g", "b", "a", "h", "s", "v"]
	if value is Rect2 or value is Rect2i:
		return name in ["position", "size", "end"]
	return false


func _value_get_property(value: Variant, name: String) -> Variant:
	if value is Object:
		return (value as Object).get(name)
	if value is Dictionary:
		return (value as Dictionary).get(name)
	if value is Vector2 or value is Vector2i:
		return value.x if name == "x" else value.y
	if value is Vector3 or value is Vector3i:
		return value.x if name == "x" else (value.y if name == "y" else value.z)
	if value is Vector4 or value is Vector4i:
		match name:
			"x": return value.x
			"y": return value.y
			"z": return value.z
			"w": return value.w
	if value is Quaternion:
		match name:
			"x": return value.x
			"y": return value.y
			"z": return value.z
			"w": return value.w
	if value is Basis:
		match name:
			"x": return value.x
			"y": return value.y
			"z": return value.z
	if value is Transform2D:
		match name:
			"x": return value.x
			"y": return value.y
			"origin": return value.origin
	if value is Transform3D:
		match name:
			"basis": return value.basis
			"origin": return value.origin
	if value is AABB:
		match name:
			"position": return value.position
			"size": return value.size
			"end": return value.end
	if value is Plane:
		match name:
			"normal": return value.normal
			"d": return value.d
	if value is Color:
		match name:
			"r": return value.r
			"g": return value.g
			"b": return value.b
			"a": return value.a
			"h": return value.h
			"s": return value.s
			"v": return value.v
	if value is Rect2 or value is Rect2i:
		if name == "position": return value.position
		if name == "size": return value.size
		if name == "end": return value.end
	return null
