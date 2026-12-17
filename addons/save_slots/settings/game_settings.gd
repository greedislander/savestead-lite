class_name SSSaveGameSettings
extends RefCounted

const Util = preload("res://addons/save_slots/save_util.gd")
## SSSaveGameSettings — player game settings as an OPTIONAL side component
## (a full options menu with volume / fullscreen / V-Sync / key rebinding;
## Savestead previously had only SaveSettingControl, which stores one value
## and applies nothing).
## First-class location (addons/save_slots/settings/), linked from the
## Setup Wizard and the Save Inspector panel and documented in the README
## Quick Start.
## The old path keeps a compatibility shim, so existing preloads still work.
##
## This file is the LOGIC (no UI): volumes, display mode, V-Sync and input
## rebinding, with save/load to a plain JSON file. The ready-made UI is
## `settings/settings_menu.gd` (SSSettingsMenu). Neither file is
## loaded by the core addon and neither changes any default behaviour:
## a game that never touches this file behaves exactly as before, and the
## core save system never reads the settings file.
##
## How to use (three lines):
## var settings := SSSaveGameSettings.new()
## settings.load() # player file, or defaults on first run
## settings.apply() # volumes + display + bindings -> the engine
## # ... later, after the player changes something in SSSettingsMenu:
## settings.save()
##
## Volumes are stored LINEAR (0.0-1.0, what a slider shows) and applied as dB.
## The settings file is `user://settings/game_settings.json` — plain JSON on
## purpose (player options, not a save: every game stores these in the clear,
## and the player may edit them). It is NOT inside `user://saves/`, so cloud
## sync / trash / slot tooling never sees it.
##
## Bindings: the game OWNS its actions. Register each action once with its
## default keys (`register_action()`), and this file owns the CURRENT keys
## after that: apply() rewrites the InputMap action from the stored events.
## Actions the game never registers are never touched. Reset restores the
## registered defaults, never Godot's built-ins.

const DEFAULT_FILE := "user://settings/game_settings.json"
const FILE_VERSION := 1

## Audio buses this file knows. A game without a Music/SFX bus simply skips
## that bus on apply (reported in the apply() result) — no bus is created.
const BUS_MASTER := "Master"
const BUS_MUSIC := "Music"
const BUS_SFX := "SFX"
const KNOWN_BUSES := [BUS_MASTER, BUS_MUSIC, BUS_SFX]

const DEFAULT_VOLUMES := {BUS_MASTER: 1.0, BUS_MUSIC: 1.0, BUS_SFX: 1.0}

enum VSync { DISABLED = 0, ENABLED = 1, ADAPTIVE = 2 }

## Conventional defaults for the actions most games have. Registering is
## still explicit — these are only the DEFAULTS used when the game registers
## one of these names without passing its own events.
const DEFAULT_BINDINGS := {
	"move_left": [{"kind": "key", "physical_keycode": KEY_A, "keycode": KEY_A}],
	"move_right": [{"kind": "key", "physical_keycode": KEY_D, "keycode": KEY_D}],
	"move_up": [{"kind": "key", "physical_keycode": KEY_W, "keycode": KEY_W}],
	"move_down": [{"kind": "key", "physical_keycode": KEY_S, "keycode": KEY_S}],
	"jump": [{"kind": "key", "physical_keycode": KEY_SPACE, "keycode": KEY_SPACE}],
	"interact": [{"kind": "key", "physical_keycode": KEY_E, "keycode": KEY_E}],
	"pause_game": [{"kind": "key", "physical_keycode": KEY_ESCAPE, "keycode": KEY_ESCAPE}],
}

var volumes: Dictionary = DEFAULT_VOLUMES.duplicate()
var fullscreen := false
var vsync: int = VSync.ENABLED
## action (String) -> {"defaults": Array[Dictionary], "current": Array[Dictionary]}.
## Event dictionaries are plain data (see event_to_dict / event_from_dict),
## so they survive JSON round-trips.
var bindings: Dictionary = {}

## True while headless (no real display): apply() skips the display part and
## says so in its report instead of pushing errors into the log.
static func is_headless() -> bool:
	return DisplayServer.get_name() == "headless"


## Stored volume (linear 0.0-1.0) for a bus. Unknown bus -> 1.0.
func get_volume(bus: String) -> float:
	var raw: Variant = volumes.get(bus, 1.0)
	if typeof(raw) != TYPE_INT and typeof(raw) != TYPE_FLOAT:
		return 1.0
	var value := float(raw)
	return clampf(value, 0.0, 1.0) if is_finite(value) else 1.0


## Store a volume (clamped). Call apply() / apply_volumes() to hear it.
func set_volume(bus: String, linear: float) -> void:
	# clampf(NaN) is NaN, which then JSON.stringify()d into an
	# unreadable settings file.
	if not _valid_name(bus, 128) or (not volumes.has(bus) and volumes.size() >= 64):
		return
	volumes[bus] = clampf(linear, 0.0, 1.0) if is_finite(linear) else 1.0


## action/bus names from a forged file or caller were unbounded
## and could be Godot built-ins (ui_*) that apply() then overwrote.
static func _valid_name(name: String, cap: int) -> bool:
	if name == "" or name.length() > cap:
		return false
	for i in name.length():
		var c := name.unicode_at(i)
		if c < 32 or c == 127:
			return false
	return true


static func _valid_action(name: String) -> bool:
	return _valid_name(name, 128) and not name.begins_with("ui_")


func _entry(action: String) -> Dictionary:
	var raw: Variant = bindings.get(action, {})
	return raw if typeof(raw) == TYPE_DICTIONARY else {}


## Register an action with its default keys. The CURRENT keys start as a copy
## of the defaults. Re-registering keeps the player's current keys and only
## replaces the defaults (so a reset after a game update uses the new defaults).
## `default_events` is an Array of InputEvents, or empty to use
## DEFAULT_BINDINGS for that name (or no keys when the name is unknown there).
func register_action(action: StringName, default_events: Array = []) -> void:
	var key := String(action)
	if not _valid_action(key) or (not bindings.has(key) and bindings.size() >= 1024):
		return
	var defaults: Array = []
	if not default_events.is_empty():
		var examined := 0
		for e in default_events:
			examined += 1
			if defaults.size() >= 16 or examined > 1024:
				break
			if e is InputEvent:
				var dict := event_to_dict(e)
				if not dict.is_empty() and event_from_dict(dict) != null:
					defaults.append(dict)
	elif DEFAULT_BINDINGS.has(key):
		defaults = (DEFAULT_BINDINGS[key] as Array).duplicate(true)
	var entry := _entry(key)
	if entry.is_empty():
		bindings[key] = {"defaults": defaults, "current": defaults.duplicate(true)}
	else:
		entry["defaults"] = defaults
		bindings[key] = entry


## The actions this file manages (registered ones only).
func registered_actions() -> Array:
	var out: Array = []
	for key in bindings.keys():
		if typeof(key) == TYPE_STRING and _valid_action(key):
			out.append(key)
	return out


## The CURRENT events of an action as live InputEvents (empty = unbound).
func get_binding(action: StringName) -> Array:
	return _events_of(_entry(String(action)).get("current", []))


static func _events_of(raw: Variant) -> Array:
	var out: Array = []
	if typeof(raw) != TYPE_ARRAY:
		return out
	var examined := 0
	for d in (raw as Array):
		examined += 1
		if out.size() >= 16 or examined > 1024:
			break
		if typeof(d) == TYPE_DICTIONARY:
			var e := event_from_dict(d)
			if e != null:
				out.append(e)
	return out


## The DEFAULT events of an action as live InputEvents.
func get_default_binding(action: StringName) -> Array:
	return _events_of(_entry(String(action)).get("defaults", []))


## Human-readable binding, e.g. "Space" or "Joypad Button 0" or "Unbound".
## Uses the FIRST current event; a second key for the same action is shown
## in the menu as a second row, not in this string.
func binding_text(action: StringName) -> String:
	var events := get_binding(action)
	if events.is_empty():
		return "Unbound"
	return (events[0] as InputEvent).as_text()


## Replace an action's CURRENT keys with one event (the rebind flow: the menu
## captures the next pressed key / button / mouse button and calls this).
## An unregistered action is registered on the spot with no defaults, so a
## later reset_binding() leaves it unbound instead of inventing keys.
## Returns ERR_INVALID_PARAMETER when the event is null or of an unsupported
## kind (joypad MOTION is not a binding: sticks need axes, not buttons).
func rebind(action: StringName, event: InputEvent) -> Error:
	if event == null or event_to_dict(event).is_empty():
		return ERR_INVALID_PARAMETER
	var key := String(action)
	if not _valid_action(key) or (not bindings.has(key) and bindings.size() >= 1024):
		return ERR_INVALID_PARAMETER
	var entry := _entry(key)
	if entry.is_empty():
		entry = {"defaults": [], "current": []}
	entry["current"] = [event_to_dict(event)]
	bindings[key] = entry
	return OK


## Restore ONE action's keys to its registered defaults.
func reset_binding(action: StringName) -> void:
	var key := String(action)
	var entry := _entry(key)
	if entry.is_empty():
		return
	entry["current"] = _clean_event_dicts(entry.get("defaults", []))
	bindings[key] = entry


## Restore EVERY action's keys to its registered defaults.
func reset_all_bindings() -> void:
	for key in bindings.keys():
		if typeof(key) == TYPE_STRING:
			reset_binding(StringName(key))


## Restore volumes + display to the built-in defaults (bindings untouched).
func reset_display_and_volumes() -> void:
	volumes = DEFAULT_VOLUMES.duplicate()
	fullscreen = false
	vsync = VSync.ENABLED


## Restore everything: volumes, display AND all bindings.
func reset_all() -> void:
	reset_display_and_volumes()
	reset_all_bindings()


## Push the stored values into the engine. Returns a report so the caller can
## tell the player what happened:
## {"volumes_applied": [buses], "volumes_skipped": [missing buses],
## "display_applied": bool, "display_reason": String,
## "bindings_applied": [actions]}
## Headless: volumes and bindings still apply (the dummy audio driver and the
## InputMap both work headless); only the display part is skipped.
func apply() -> Dictionary:
	var report := {
		"volumes_applied": apply_volumes(),
		"volumes_skipped": _missing_buses(),
		"display_applied": apply_display(),
		"display_reason": "" if apply_display_ok() else ("headless: no real display" if is_headless() else ""),
		"bindings_applied": apply_bindings(),
	}
	return report


## Push volumes to the AudioServer. Returns the buses actually set.
func apply_volumes() -> Array:
	var done: Array = []
	for bus in volumes.keys().slice(0, 64):
		if typeof(bus) != TYPE_STRING or not _valid_name(bus, 128):
			continue
		var idx := AudioServer.get_bus_index(bus)
		if idx < 0:
			continue
		var linear := get_volume(bus)
		AudioServer.set_bus_volume_db(idx, -80.0 if linear <= 0.001 else linear_to_db(linear))
		done.append(bus)
	return done


## Push fullscreen + V-Sync to the DisplayServer. False headless (nothing to
## push to) or when the setters refuse — never an error in the log.
func apply_display() -> bool:
	if is_headless():
		return false
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	match vsync:
		VSync.DISABLED:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		VSync.ADAPTIVE:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ADAPTIVE)
		_:
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	return true


## Whether apply_display() would do anything (false headless).
func apply_display_ok() -> bool:
	return not is_headless()


## Push the CURRENT keys of every registered action into the InputMap.
## Registered actions are OWNED by this file: their InputMap events are
## replaced wholesale, so a stale key from an older binding can never linger.
## Returns the actions actually written.
func apply_bindings() -> Array:
	var done: Array = []
	for key in bindings.keys().slice(0, 1024):
		if typeof(key) != TYPE_STRING or not _valid_action(key):
			continue
		var action := StringName(key)
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		InputMap.action_erase_events(action)
		for e in get_binding(action):
			InputMap.action_add_event(action, e)
		done.append(key)
	return done


## Buses in volumes that do not exist in this project (skipped on apply).
func _missing_buses() -> Array:
	var out: Array = []
	for bus in volumes.keys():
		if typeof(bus) == TYPE_STRING and _valid_name(bus, 128) and AudioServer.get_bus_index(bus) < 0:
			out.append(bus)
	return out


## Write the settings file. Creates user://settings/ on first use.
func save(path: String = DEFAULT_FILE) -> Error:
	# caller-chosen path could write settings anywhere,
	# including over a save; mutated volumes/bindings stringified
	# huge/cyclic data. Path stays user:// outside saves/, data is
	# rebuilt clean below.
	if not _valid_settings_path(path):
		return ERR_INVALID_PARAMETER
	# A FIFO/socket/directory squatting on the settings name
	# (or its .tmp stage) was renamed over / unlinked while
	# the save reported success: refuse, occupant intact.
	if Util.existing_nonfile_entry(path) or Util.existing_nonfile_entry(path + ".tmp"):
		return ERR_FILE_CANT_WRITE
	var dir := path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)):
		if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir)) != OK:
			return ERR_CANT_CREATE
	var clean_volumes: Dictionary = {}
	for bus in volumes.keys():
		if clean_volumes.size() >= 64:
			break
		if typeof(bus) == TYPE_STRING and _valid_name(bus, 128):
			clean_volumes[bus] = get_volume(bus)
	var data := {
		"version": FILE_VERSION,
		"volumes": clean_volumes,
		"fullscreen": fullscreen,
		"vsync": clampi(vsync, VSync.DISABLED, VSync.ADAPTIVE),
		"bindings": _bindings_to_data(),
	}
	# tmp + rename, like profiles.json — a crash mid-save used
	# to leave a truncated settings file, and a planted symlink at
	# the settings path was written through.
	var tmp := path + ".tmp"
	var probe := DirAccess.open("user://")
	if probe != null and (probe.is_link(tmp) or (FileAccess.file_exists(tmp) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(tmp)))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var text := JSON.stringify(data)
	f.store_string(text)
	f.flush()
	var write_error := f.get_error()
	f.close()
	# A truncated tmp (full disk / quota) renamed over the settings
	# reported success, then the next load fell back to defaults.
	# Verify before finalizing, like profiles.json.
	if write_error != OK or FileAccess.get_file_as_string(tmp) != text:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return ERR_FILE_CANT_WRITE
	var parent := path.get_base_dir()
	var d := DirAccess.open(parent if parent != "" else "user://")
	if d == null or d.rename(tmp.get_file(), path.get_file()) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return ERR_CANT_CREATE
	return OK


## Read the settings file. Missing file -> defaults (first run), Error OK.
## A corrupt file -> defaults + ERR_FILE_CORRUPT (the file is left alone so
## the player can recover it by hand; the next save() overwrites it).
## Unknown keys and out-of-range values are clamped / dropped, never fatal.
static func _valid_settings_path(path: String) -> bool:
	if path.length() > 1024 or not path.begins_with("user://") or path.contains("\\") or path.contains("..") or Util.has_bad_scheme(path):
		return false
	for i in path.length():
		if path.unicode_at(i) < 32:
			return false
	var rest := path.trim_prefix("user://")
	# "user://./saves/x" and "user:///saves/x" slipped past the
	# prefix check and wrote settings inside the saves folder; judge
	# normalized segments, and refuse the saves folder itself.
	var segments := rest.split("/", false)
	if segments.is_empty():
		return false
	for segment in segments:
		if segment == "." or segment == "..":
			return false
	if segments[0].to_lower() == "saves":
		return false
	# Lexical segments missed a symlinked folder pointing into
	# the saves: settings written through it overwrote a slot
	# file and reported success. Judge canonically too. Owned
	# user:// files (settings.save, device id, sync records…)
	# are refused the same way; only this component's own
	# default file stays writable.
	if Util.is_owned_user_file(path, [DEFAULT_FILE]):
		return false
	if Util.is_regenerable_export_file(path):
		return false
	# Share scratch too: a file parked there under a share
	# name is deleted by the next share export/import.
	var roots: Array = ["user://saves/", "res://",
			"user://savestead_share_tmp"]
	var chosen := Util.chosen_save_folder()
	if chosen != "":
		roots.append(chosen)
	return not Util.path_is_inside(path, roots)


func load(path: String = DEFAULT_FILE) -> Error:
	if not _valid_settings_path(path):
		return ERR_INVALID_PARAMETER
	if not FileAccess.file_exists(path):
		reset_all()
		bindings.clear()
		return OK
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return FileAccess.get_open_error()
	# read unbounded, and float()/bool()/int() on forged field
	# types printed SCRIPT ERRORs (or wrapped). Settings are a few
	# KB; 4 MiB is generous. Every field is type-checked, volumes
	# restart from defaults (a second load() used to keep stale
	# values for buses the file omitted), and a file from a newer
	# FILE_VERSION is refused instead of being silently downgraded
	# by the next save().
	if f.get_length() > 4 * 1024 * 1024:
		f.close()
		reset_all()
		bindings.clear()
		return ERR_FILE_CORRUPT
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		reset_all()
		bindings.clear()
		return ERR_FILE_CORRUPT
	var data: Dictionary = parsed
	var raw_version: Variant = data.get("version", FILE_VERSION)
	# version "2" / -1 / 1.5 were accepted as current.
	if typeof(raw_version) != TYPE_INT and typeof(raw_version) != TYPE_FLOAT:
		reset_all()
		bindings.clear()
		return ERR_FILE_UNRECOGNIZED
	if not is_finite(float(raw_version)) or float(raw_version) != floorf(float(raw_version)) \
			or float(raw_version) < 1.0 or float(raw_version) > float(FILE_VERSION):
		# an unrecognized file left the PREVIOUS settings live
		# (every other corrupt path resets to defaults).
		reset_all()
		bindings.clear()
		return ERR_FILE_UNRECOGNIZED
	volumes = DEFAULT_VOLUMES.duplicate()
	var stored_volumes: Variant = data.get("volumes", {})
	if typeof(stored_volumes) == TYPE_DICTIONARY:
		for bus in stored_volumes:
			# set_volume()/save() keep custom buses, but load()
			# dropped every bus outside KNOWN_BUSES.
			if typeof(bus) == TYPE_STRING and _valid_name(bus, 128) and (volumes.has(bus) or volumes.size() < 64) \
					and (typeof(stored_volumes[bus]) == TYPE_INT or typeof(stored_volumes[bus]) == TYPE_FLOAT) \
					and is_finite(float(stored_volumes[bus])):
				volumes[bus] = clampf(float(stored_volumes[bus]), 0.0, 1.0)
	fullscreen = typeof(data.get("fullscreen", false)) == TYPE_BOOL and data.get("fullscreen", false)
	var raw_vsync: Variant = data.get("vsync", VSync.ENABLED)
	# int(1e30) wrapped before the clamp.
	if typeof(raw_vsync) == TYPE_INT:
		vsync = clampi(int(raw_vsync), VSync.DISABLED, VSync.ADAPTIVE)
	elif typeof(raw_vsync) == TYPE_FLOAT and is_finite(float(raw_vsync)):
		vsync = clampi(int(clampf(float(raw_vsync), -100.0, 100.0)), VSync.DISABLED, VSync.ADAPTIVE)
	else:
		vsync = VSync.ENABLED
	_bindings_from_data(data.get("bindings", {}))
	return OK


func _bindings_to_data() -> Dictionary:
	var out := {}
	for key in bindings.keys():
		if out.size() >= 1024:
			break
		if typeof(key) != TYPE_STRING or not _valid_action(key):
			continue
		var entry := _entry(key)
		out[key] = {
			"defaults": _clean_event_dicts(entry.get("defaults", [])),
			"current": _clean_event_dicts(entry.get("current", [])),
		}
	return out


func _bindings_from_data(data: Variant) -> void:
	# load() after register_action() wiped every registered
	# default for actions the file omitted (and replaced new defaults
	# with the file's stale ones). Merge: the file owns CURRENT keys,
	# registration owns DEFAULTS; registered actions absent from the
	# file keep their entry untouched.
	var registered := bindings.duplicate(true)
	bindings.clear()
	if typeof(data) != TYPE_DICTIONARY:
		bindings = registered
		return
	for key in data:
		# unbounded forged actions became unbounded InputMap
		# actions on apply(); a real game registers dozens.
		if bindings.size() >= 1024:
			break
		if typeof(key) != TYPE_STRING or not _valid_action(key):
			continue
		var entry: Variant = data[key]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var defaults := _clean_event_dicts(entry.get("defaults", []))
		var current := _clean_event_dicts(entry.get("current", []))
		if registered.has(key):
			var reg_defaults := _clean_event_dicts((registered[key] as Dictionary).get("defaults", []))
			if not reg_defaults.is_empty():
				defaults = reg_defaults
		bindings[key] = {"defaults": defaults, "current": current}
	for key in registered:
		if not bindings.has(key) and bindings.size() < 1024:
			bindings[key] = registered[key]


## Keep only event dicts that decode to a real InputEvent (a hand-edited file
## cannot smuggle a bogus event into the InputMap).
static func _clean_event_dicts(raw: Variant) -> Array:
	var out: Array = []
	if typeof(raw) != TYPE_ARRAY:
		return out
	var examined := 0
	for d in raw:
		examined += 1
		if out.size() >= 16 or examined > 1024:
			break
		if typeof(d) == TYPE_DICTIONARY:
			var event := event_from_dict(d)
			if event != null:
				# keep the NORMALIZED event, not the raw dict —
				# extra forged fields in it were re-saved forever.
				out.append(event_to_dict(event))
	return out


## One InputEvent -> plain data for JSON. Keys keep the PHYSICAL keycode
## (layout-independent: WASD stays WASD on AZERTY) plus the logical keycode
## as a fallback. Joypad motion is refused (empty dict): sticks are axes,
## not bindings, and this file does not pretend otherwise.
static func event_to_dict(event: InputEvent) -> Dictionary:
	if event is InputEventKey:
		var k := event as InputEventKey
		return {
			"kind": "key",
			"physical_keycode": int(k.physical_keycode),
			"keycode": int(k.keycode),
			"ctrl": k.ctrl_pressed, "alt": k.alt_pressed,
			"shift": k.shift_pressed, "meta": k.meta_pressed,
		}
	if event is InputEventJoypadButton:
		return {"kind": "joypad_button", "button_index": int((event as InputEventJoypadButton).button_index)}
	if event is InputEventMouseButton:
		return {"kind": "mouse_button", "button_index": int((event as InputEventMouseButton).button_index)}
	return {}


## Plain data -> a live InputEvent, or null when the dict is not an event.
## A key with no physical code falls back to the logical keycode.
## A bounded non-negative int field, or `fallback`.
static func _safe_code(value: Variant, fallback: int, cap: int) -> int:
	if typeof(value) == TYPE_INT and int(value) >= 0 and int(value) <= cap:
		return int(value)
	if typeof(value) == TYPE_FLOAT and is_finite(float(value)) and float(value) >= 0.0 and float(value) <= float(cap):
		return int(float(value))
	return fallback


static func event_from_dict(d: Dictionary) -> InputEvent:
	var raw_kind: Variant = d.get("kind", "")
	match raw_kind if typeof(raw_kind) == TYPE_STRING else "":
		"key":
			var k := InputEventKey.new()
			# int() on a container/1e30 code errored / wrapped
			# into a nonsense keycode that as_text() then choked on.
			# 0x7FFFFFFF still allowed nonsense codes; real
			# keycodes are Unicode or the 0x400000 special block.
			k.physical_keycode = _safe_code(d.get("physical_keycode", KEY_NONE), KEY_NONE, 0x400FFF) as Key
			k.keycode = _safe_code(d.get("keycode", KEY_NONE), KEY_NONE, 0x400FFF) as Key
			if k.physical_keycode == KEY_NONE and k.keycode == KEY_NONE:
				return null
			# Either code alone is enough to rebuild the event: a binding
			# stored with only one of them (older files, hand-written
			# defaults) gets both, so as_text() always has a key to show.
			if k.physical_keycode == KEY_NONE and k.keycode != KEY_NONE:
				k.physical_keycode = k.keycode
			if k.keycode == KEY_NONE and k.physical_keycode != KEY_NONE:
				k.keycode = k.physical_keycode
			k.ctrl_pressed = typeof(d.get("ctrl", false)) == TYPE_BOOL and d.get("ctrl", false)
			k.alt_pressed = typeof(d.get("alt", false)) == TYPE_BOOL and d.get("alt", false)
			k.shift_pressed = typeof(d.get("shift", false)) == TYPE_BOOL and d.get("shift", false)
			k.meta_pressed = typeof(d.get("meta", false)) == TYPE_BOOL and d.get("meta", false)
			return k
		"joypad_button":
			var joy_code := _safe_code(d.get("button_index", JOY_BUTTON_A), -1, 20)
			if joy_code < 0:
				return null
			var j := InputEventJoypadButton.new()
			j.button_index = joy_code as JoyButton
			return j
		"mouse_button":
			var mouse_code := _safe_code(d.get("button_index", MOUSE_BUTTON_LEFT), -1, 9)
			if mouse_code < 1:
				return null
			var m := InputEventMouseButton.new()
			m.button_index = mouse_code as MouseButton
			return m
	return null


## Lite: the settings system ships WHOLE in Lite (player options are part of
## a trustworthy free save system, not a Full upsell — the same reasoning as
## SavePoint2D/3D staying in Lite). No gating needed; this helper exists so
## the Lite table in README-LITE can cite it.
static func available_in_lite() -> bool:
	return true
