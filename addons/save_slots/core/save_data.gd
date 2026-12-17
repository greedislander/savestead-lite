@tool
extends RefCounted
## SaveData - the official save data structure (the envelope) as a typed wrapper.
## Instead of dealing with a raw Dictionary everywhere, data is built and read from here:
##
## var d := SaveData.create(slot, scene_path) ## var d := SaveData.create(slot, scene_path) # a new empty save
## d.set_section("custom", my_dict)
## d.get_section("flags")
## d.version, d.scene, d.timestamp, d.profile ...
##
## On-disk layout:
## version, timestamp, playtime, completion, scene, respawn,
## flags, states, custom, spawned, world_state, extra, summary.
## + format, format_version, profile, slot_index, app_version
##
## To add a new section to every save: add its name to SECTIONS and add an accessor.

const Keys = preload("res://addons/save_slots/editor/save_keys.gd")
const Versioning = preload("res://addons/save_slots/core/save_versioning.gd")

const SECTIONS := ["flags", "states", "custom", "spawned", "world_state"]
## Extra sections registered at runtime (register_section).
## They are stored in the save Dictionary like the built-ins.
static var _custom_sections: Array = []


## Register a new save section, e.g. SaveData.register_section("quests").
## Returns false (and logs a warning) for an empty name, a duplicate, or a
## name that collides with an envelope key. Registered sections are included
## in new saves (create()) and in get/set_section().
static func register_section(section_name: String) -> bool:
	var clean := section_name.strip_edges()
	if clean == "":
		push_warning("Savestead: register_section() called with an empty name; ignored.")
		return false
	if SECTIONS.has(clean) or _custom_sections.has(clean):
		push_warning("Savestead: save section '%s' is already registered." % clean)
		return false
	# "app_version" is stamped by stamp_envelope() and the
	# marker keys are the serializer's — registering any of them as
	# a section silently overwrote envelope/marker data on create.
	if ["version", "timestamp", "playtime", "completion", "scene", "respawn", "extra", "summary", "profile", "slot_index", "format", "format_version", "app_version", "sync", "data", "__ss_sections", "__res", "__resobj", "__arr", "__dict", "__tdict"].has(clean):
		push_warning("Savestead: '%s' is an envelope key, not a section name; register_section() ignored it." % clean)
		return false
	_custom_sections.append(clean)
	return true


## All sections: the five built-ins plus any registered with register_section().
static func registered_sections() -> Array:
	var out: Array = SECTIONS.duplicate()
	out.append_array(_custom_sections)
	return out
const FORMAT_KEY := "format"
const PROFILE_KEY := "profile"
const SLOT_INDEX_KEY := "slot_index"

var data: Dictionary = {}


## A new save for a given slot in a given scene.
static func create(slot: int, scene_path: String) -> RefCounted:
	var d = new()
	d.data = {
		"version": Versioning.game_version(),
		"timestamp": Time.get_unix_time_from_system(),
		"playtime": 0.0,
		"completion": -1.0,
		"scene": scene_path,
		"respawn": {},
		"flags": {},
		"states": {},
		"custom": {},
		"spawned": {},
		"world_state": {"version": 2, "current_region": "", "entities": {}, "regions": {}, "relationships": {}, "tombstones": {}},
		"extra": {},
		"summary": "",
		PROFILE_KEY: "default",
		SLOT_INDEX_KEY: slot,
	}
	for section_name in _custom_sections:
		d.data[section_name] = {}
	Versioning.stamp_envelope(d.data)
	return d


## Wrap a Dictionary that came from a file (new or after migration). Does not change the content.
static func from_dictionary(raw: Dictionary) -> RefCounted:
	var d = new()
	d.data = raw
	return d


func get_version() -> int:
	return Versioning.read_version(data)


func set_version(v: int) -> void:
	data["version"] = maxi(v, 1)


func get_format_version() -> int:
	return Versioning.read_format_version(data)


func get_timestamp() -> int:
	# forged non-numeric values read as the default, never a
	# SCRIPT ERROR from int({}) / float([]) (see save_versioning).
	# _safe_version capped at 2^31, so every timestamp from 2038
	# on read as 0; timestamps get the int64-safe reader instead.
	return Versioning.safe_nonnegative_int(data.get("timestamp", 0), 0)


func set_timestamp(t: int) -> void:
	data["timestamp"] = maxi(t, 0)


func get_playtime() -> float:
	var raw: Variant = data.get("playtime", 0.0)
	var p := float(raw) if typeof(raw) == TYPE_INT or typeof(raw) == TYPE_FLOAT \
			or (typeof(raw) == TYPE_STRING and (raw as String).is_valid_float()) else 0.0
	return p if is_finite(p) and p >= 0.0 else 0.0


func set_playtime(seconds: float) -> void:
	# maxf(0, NaN) is NaN and INF stored verbatim; both then
	# travelled into the save envelope.
	data["playtime"] = maxf(0.0, seconds) if is_finite(seconds) else 0.0


func get_scene() -> String:
	# str() on a forged container scene stringifies the whole
	# container; only a real String is a scene.
	var raw: Variant = data.get("scene", "")
	return raw if typeof(raw) == TYPE_STRING else ""


func set_scene(scene_path: String) -> void:
	data["scene"] = scene_path


func get_respawn() -> Dictionary:
	return _dict_of("respawn")


func set_respawn(r: Dictionary) -> void:
	data["respawn"] = r


func get_summary() -> String:
	var raw: Variant = data.get("summary", "")
	return raw if typeof(raw) == TYPE_STRING else ""


func set_summary(text: String) -> void:
	data["summary"] = text


func get_extra() -> Dictionary:
	return _dict_of("extra")


func set_extra(e: Dictionary) -> void:
	data["extra"] = e


func get_completion() -> float:
	var raw: Variant = data.get("completion", -1.0)
	if typeof(raw) == TYPE_INT or typeof(raw) == TYPE_FLOAT:
		return float(raw) if is_finite(float(raw)) else -1.0
	if typeof(raw) == TYPE_STRING and (raw as String).is_valid_float():
		var parsed := float(raw)
		return parsed if is_finite(parsed) else -1.0
	return -1.0


func set_completion(c: float) -> void:
	data["completion"] = c if is_finite(c) else -1.0


func get_profile() -> String:
	var raw: Variant = data.get(PROFILE_KEY, "default")
	return raw if typeof(raw) == TYPE_STRING and raw != "" else "default"


func set_profile(profile_id: String) -> void:
	data[PROFILE_KEY] = profile_id


func get_slot_index() -> int:
	return Versioning.safe_nonnegative_int(data.get(SLOT_INDEX_KEY, 0), 0)


func set_slot_index(slot: int) -> void:
	data[SLOT_INDEX_KEY] = slot


## One of the save sections (flags/states/custom/spawned/world_state, plus any
## registered with register_section()). Returns an independent copy. An
## UNREGISTERED name warns loudly and returns {} instead of silently
## returning an empty section. A registered section that this
## particular save simply does not contain returns {} without a warning.
func get_section(name: String) -> Dictionary:
	if not _is_registered(name):
		push_warning("Savestead: get_section('%s') — no such section. Register it first with SaveData.register_section('%s'), or check the spelling." % [name, name])
		return {}
	return _dict_of(name)


func set_section(name: String, value: Dictionary) -> void:
	if not _is_registered(name):
		push_warning("Savestead: set_section('%s', ...) was IGNORED — no such section. Register it first with SaveData.register_section('%s'), or check the spelling." % [name, name])
		return
	data[name] = value


## True when the section is registered AND present as a Dictionary in this save.
func has_section(name: String) -> bool:
	return _is_registered(name) and typeof(data.get(name)) == TYPE_DICTIONARY


static func _is_registered(section_name: String) -> bool:
	return SECTIONS.has(section_name) or _custom_sections.has(section_name)


## The raw Dictionary, ready to be written (after the manager has filled it in).
func to_dictionary() -> Dictionary:
	return data


## Minimal shape check - the essential keys must be present.
func is_well_formed() -> bool:
	return typeof(data) == TYPE_DICTIONARY and data.has("version") and data.has("scene")


func _dict_of(key: String) -> Dictionary:
	var v: Variant = data.get(key, {})
	return (v as Dictionary).duplicate(true) if typeof(v) == TYPE_DICTIONARY else {}
