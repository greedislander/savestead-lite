class_name SSSaveMenuUtil
extends RefCounted
const Util = preload("res://addons/save_slots/save_util.gd")
## Small shared helpers for the ready-made menus.
##
## Pure functions over `SaveManager.get_slot_info()` dictionaries and the
## public SaveManager API — no menu state lives here, so tests and games can
## reuse them directly.

## The SaveManager autoload, or null when the plugin is not enabled.
static func manager_of(node: Node) -> Node:
	if node == null or not is_instance_valid(node) or not node.is_inside_tree():
		return null
	return node.get_node_or_null(Util.AUTOLOAD_PATH)


static func _safe_text(v: Variant) -> String:
	if typeof(v) == TYPE_STRING or typeof(v) == TYPE_STRING_NAME:
		return String(v).left(4096)
	if typeof(v) in [TYPE_INT, TYPE_BOOL]:
		return str(v)
	if typeof(v) == TYPE_FLOAT and is_finite(float(v)):
		return str(v)
	return ""


## Format a save's Unix timestamp.
##
## `use_local` shows the player's local time instead of UTC. Pass the
## slot's stored bias — `get_slot_info()["utc_bias_minutes"]` — as
## `stored_bias` and the display uses the bias recorded at write time, so
## it stays exact even across a DST change. When `stored_bias`
## is null (an older save, a backup, or a timeline entry, none of which
## carries a bias) it falls back to the CURRENT system bias
## (`Time.get_time_zone_from_system()["bias"]`), which can still display an
## hour off across a DST change — the old caveat, now confined to those
## cases. Default is UTC, matching the manager.
##
## The setting that should drive this is the
## project setting local time: `SSSlotMenuBase` sets it in `_ready`
## when it exists and uses it as the default for its `use_local_time` export.
static func format_date(sm: Node, unix_time: int, wording: String, use_local: bool, stored_bias: Variant = null) -> String:
	if sm == null or unix_time <= 0 or unix_time >= 253402300800:
		return ""
	if not use_local:
		return _safe_text(sm.format_date(unix_time, wording.left(512)))
	return _safe_text(sm.format_date(unix_time, wording.left(512), true, stored_bias))


## The `extra` Dictionary a game passed to `save_game(slot, extra)` — where
## a game stores per-run display data such as difficulty or chapter
## (`save_game(slot, {"difficulty": "Hard", "chapter": "Night 3"})`).
## Empty when the game stored nothing.
static func extra_of(info: Dictionary) -> Dictionary:
	var extra: Variant = info.get("extra", {})
	return extra if typeof(extra) == TYPE_DICTIONARY else {}


## Difficulty label from `extra["difficulty"]` ("" when the game stored none).
static func difficulty_of(info: Dictionary) -> String:
	return _safe_text(extra_of(info).get("difficulty", ""))


## Chapter name: `extra["chapter"]` when the game stored one, otherwise the
## location name (`location_names` setting) from `get_slot_info()`.
static func chapter_of(info: Dictionary) -> String:
	var chapter := _safe_text(extra_of(info).get("chapter", ""))
	return chapter if chapter != "" else _safe_text(info.get("location", ""))


## Completion percent from `get_slot_info()` (-1.0 = the game has no
## `completion_flags` setting, so no progress bar is shown).
static func completion_of(info: Dictionary) -> float:
	var v: Variant = info.get("completion", -1.0)
	match typeof(v):
		TYPE_INT:
			return clampf(float(v), -1.0, 100.0)
		TYPE_FLOAT:
			return clampf(float(v), -1.0, 100.0) if is_finite(float(v)) else -1.0
	return -1.0


## First slot in `ids` with no save, or -1 when every slot is full.
static func first_empty_slot(sm: Node, ids: Array) -> int:
	if sm == null:
		return -1
	var checked := 0
	for slot in ids:
		checked += 1
		if checked > 100000:
			break
		if typeof(slot) != TYPE_INT or int(slot) < 1:
			continue
		var raw: Variant = sm.has_save(int(slot))
		if not (typeof(raw) == TYPE_BOOL and bool(raw)):
			return int(slot)
	return -1


## Badge for a slot card: green "Valid", red "Corrupted", grey
## "Autosave" for timeline autosave points. Returns
## `{"text": String, "color": Color}`.
static func badge_for(info: Dictionary, kind := "manual") -> Dictionary:
	if typeof(info.get("corrupted", false)) == TYPE_BOOL and bool(info.get("corrupted", false)):
		return {"text": "Corrupted", "color": Color("ff6b6b")}
	if kind == "autosave":
		return {"text": "Autosave", "color": Color("9a9a9a")}
	if not (typeof(info.get("exists", false)) == TYPE_BOOL and bool(info.get("exists", false))):
		return {"text": "", "color": Color("9a9a9a")}
	return {"text": "Valid", "color": Color("7be07b")}
