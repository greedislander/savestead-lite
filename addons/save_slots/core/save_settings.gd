@tool
extends RefCounted
## Where every Savestead Project Setting lives. Project Settings > General > Savestead shows five sections:
## General, Save Management, World Persistence, Protection And Recovery and Advanced.
## Code never builds a setting path by hand: it asks this file (path / get_value).
##
## - `protect_saves` was the LEGACY master switch for protection. It was
## removed: hiding it while is_encrypted() /
## is_signed() still read it let the editor show protection ON while it
## was actually OFF. Encryption now follows `encrypt_saves` alone and
## signing follows `sign_saves` alone (see SaveManager.is_encrypted() /
## is_signed()). A stale `protect_saves` value left in an old
## project.godot is ignored; turn protection off with encrypt_saves /
## sign_saves instead.
## - `storage_mode` values: the two unimplemented modes were
## removed from the list, and "Platform cloud (Steam)" is value 2
## backed by the real GodotSteam bridge (core/
## save_steam_cloud.gd). 0 = This computer only, 1 = Player's own cloud
## folder, 2 = Platform cloud (Steam). Values are stable and are never
## remapped. There is no Savestead-hosted cloud backend.
## - Numeric limits are internal constants (backup_count 0-10 is the one
##   setting): max_entities 1,000,000, max_decode_items
## 64,000,000 (= entities x 64), max_save_bytes 64 MB, max_depth 32,
## thumbnail_gap_ms (internal) — see save_manager.gd
## MAX_ENTITIES_INTERNAL / MAX_DECODE_ITEMS_INTERNAL /
## MAX_SAVE_BYTES_INTERNAL / MAX_DEPTH_INTERNAL / THUMB_GAP_MS. The io
## clamp that cut backups to 1-5 was lifted, so
## backup_count 0-10 is effective now. World registration, snapshots,
## restores and the save validator all read the one effective entity cap
## from SaveManager._refresh_storage_setup(), and the same push wires
## max_save_bytes into the storage layer (local and Steam bridge), the
## binary provider and the editor key helpers — storage reads no longer
## stop at a separate 64 MB const. MAX_SECTION_ENTRIES in
## core/save_validator.gd is a DIFFERENT, independent cap: it still guards
## the non-entity sections (flags / states / custom / spawned / regions)
## against forged saves; only world_state.entities follows the entity cap.

const ROOT := "savestead/"

## key -> section (the folder name in the path; Godot shows it as a title).
const SECTION_OF := {
	# General
	"save_mode": "general",
	"save_thumbnails": "general",
	"thumbnail_width": "general",
	"thumbnail_format": "general",
	"thumbnail_quality": "general",
	"thumbnail_height": "general",
	"summary_template": "general",
	"completion_flags": "general",
	"declared_flags": "general",
	"save_version": "general",
	"serialization_provider": "general",
	# Save Management
	"autosave_seconds": "save_management",
	"autosave_on_level": "save_management",
	"save_on_quit": "save_management",
	"backup_count": "save_management",
	"consume_on_load": "save_management",
	"quick_save_action": "save_management",
	"quick_load_action": "save_management",
	# World Persistence
	"auto_register_persistent": "world_persistence",
	"location_names": "world_persistence",
	# Protection And Recovery
	"encrypt_saves": "protection_and_recovery",
	"sign_saves": "protection_and_recovery",
	"bind_to_device": "protection_and_recovery",
	"encryption_password": "protection_and_recovery",   # hidden from the editor (set_as_internal)
	"integrity_key": "protection_and_recovery",         # hidden from the editor (set_as_internal)
	"encryption_passphrase": "protection_and_recovery", # optional developer passphrase; derives both keys when set
	# Advanced
	"log_level": "advanced",
	# max_save_bytes / max_depth /
	# max_decode_items / max_entities / thumbnail_gap_ms are NOT settings
	# anymore — internal constants in save_manager.gd (see plugin.gd).
	# They are deliberately absent here so Cfg.path() never resolves them
	# and no stale value in an old project.godot is ever read again.
}

## Settings that only show when Project Settings' "Advanced Settings" switch is on.
## Detail/niche settings: registered and documented, but only shown
## with Advanced Settings on, so the everyday list stays short
## (15 settings). Safety behaviour that must never be off
## (checksum, crash recovery, validate-on-save, verify-after-save)
## and internal defaults (display_local_time=local,
## autosave_slot_base=90) are not settings at all anymore.
const HIDDEN_UNTIL_ADVANCED := ["thumbnail_width", "thumbnail_format", "thumbnail_quality", "thumbnail_height", "serialization_provider", "consume_on_load", "auto_register_persistent", "encryption_passphrase", "bind_to_device", "log_level"]

## Keys that are never shown in the editor.
const INTERNAL := ["encryption_password", "integrity_key"]

## The order inside the Project Settings window (top to bottom).
const ORDER := [
	"save_mode", "save_thumbnails", "thumbnail_width", "thumbnail_format", "thumbnail_quality", "thumbnail_height",
	"summary_template", "completion_flags", "declared_flags",
	"save_version", "serialization_provider",
	"autosave_seconds", "autosave_on_level", "save_on_quit", "backup_count", "consume_on_load",
	"quick_save_action", "quick_load_action",
	"auto_register_persistent", "location_names",
	"encrypt_saves", "sign_saves", "bind_to_device", "encryption_passphrase",
	"log_level",
	# the five internal caps/throttle above are
	# not ordered — they are not settings anymore.
]


## Online documentation (also linked from the Savestead panel and
## Project > Tools > Savestead > Documentation).
const DOCS_URL := "https://www.savestead.tech/docs"

## One plain-language description per setting. Godot (4.4.1 and 4.8,
## probed) drops the `description` key in add_property_info(), so
## Project Settings cannot show these on hover; plugin.gd passes the
## description anyway (future Godot versions may honour it) and the
## Savestead panel + Tools menu show this table in the editor.
const DESCRIPTIONS := {
	"save_mode": "Anywhere: any SaveAction, quick save or autosave can save. Save Points Only: saving happens at SavePoint2D/3D nodes.",
	"save_thumbnails": "Store a screenshot with each save. Give your own picture with SaveManager.thumbnail_provider.",
	"thumbnail_width": "Width of that screenshot in pixels.",
	"thumbnail_format": "The screenshot format: png, jpg or webp.",
	"thumbnail_quality": "Only used when the format is jpg or webp; ignored for png.",
	"thumbnail_height": "Height of that screenshot in pixels. 0 = keep the screenshot's aspect ratio.",
	"autosave_seconds": "Save every 60 seconds while playing. 0 = off. Autosaves are staged across frames and prepared in the background, so they spread the work across frames instead of hitching one frame (a single very large value can still exceed a slice); the write is skipped when nothing changed.",
	"save_on_quit": "Save when the game closes (and when the app is backgrounded on mobile). Works in both modes \u2014 it is a documented exception to Save Points Only mode.",
	"autosave_on_level": "Save when a new level finishes loading. Scene changes caused by loading a save do not count.",
	"consume_on_load": "A save can be loaded only once, then it is deleted. For roguelikes.",
	"backup_count": "One backup copy of slot 1 is kept (1 = on, 0 = none). Backup history is a Full-edition feature.",
	"auto_register_persistent": "Register nodes that are in the persistent group and have _save_data() automatically.",
	"save_version": "Raise it when your data shape changes, then register a migration (see Migrations).",
	"bind_to_device": "Tie saves to this computer. Ignored in every cloud mode and in the editor.",
	"encrypt_saves": "Encrypt save files with AES-256. Turn off for readable, modding-friendly saves \u2014 signing below still proves they were not tampered with.",
	"sign_saves": "Sign save files with HMAC-SHA256. A changed file is detected on load and the newest valid backup is restored instead.",
	"encryption_passphrase": "Your own passphrase (derives both the encryption and signing keys). Changing it after release re-keys the game and makes every old save unreadable \u2014 Project Check warns you. Leave empty to use the generated keys.",
	"summary_template": "The extra line on a slot card. You can use {location}, {playtime}, {completion} and any flag or custom value by name, for example Level {level} - {gold} gold.",
	"encryption_password": "Protection key generated in the editor and stored in project.godot. Never shown; do not edit or share it \u2014 losing it makes existing saves unreadable.",
	"integrity_key": "Protection key generated in the editor and stored in project.godot. Never shown; do not edit or share it \u2014 losing it makes existing saves unreadable.",
	"quick_save_action": "The Input Map action for quick save. Created automatically when the plugin is enabled. Empty = no shortcut. Works in both modes \u2014 quick save/load are a documented exception to Save Points Only mode.",
	"quick_load_action": "The Input Map action for quick load. Created automatically when the plugin is enabled. Empty = no shortcut.",
	"completion_flags": "The flags that count toward the completion percentage. The percentage is the share of these flags that are set.",
	"declared_flags": "Your list of flag names. They appear in dropdowns, and Project Check reports names you mistyped.",
	"location_names": "A dictionary from scene path to a display name for {location}. Without an entry the scene's file name is used.",
	"serialization_provider": "The save format: binary (default), var_text or json (readable JSON that keeps Godot types). Saves written in any format keep loading \u2014 the read path tries every provider.",
	"compression": "Whole-file GZIP for saves: none (old behaviour) or gzip (compress every provider's bytes at the storage layer; old uncompressed saves keep loading). Full edition only \u2014 Lite always stores none.",
	"log_level": "Auto is debug in the editor and quieter in exported games. Levels: Auto, Debug, Info, Warning, Error.",
}


## Description of one setting key ("" when unknown).
static func description(key: String) -> String:
	return str(DESCRIPTIONS.get(key, ""))


## The settings guide shown in the editor: every visible setting of
## this edition, in Project Settings order, with its description.
static func settings_guide_text() -> String:
	var out: PackedStringArray = ["Savestead settings (Project Settings > General > Savestead)", "Documentation: " + DOCS_URL, ""]
	for key in ORDER:
		if SECTION_OF.has(key) and DESCRIPTIONS.has(key):
			var suffix := " (Advanced Settings)" if key in HIDDEN_UNTIL_ADVANCED else ""
			out.append("%s%s — %s" % [str(key), suffix, str(DESCRIPTIONS[key])])
	return "\n".join(out)


## Full Project Settings path of a key, for example "savestead/general/save_mode".
static func path(key: String) -> String:
	var section: String = SECTION_OF.get(key, "")
	return ROOT + (section + "/" if section != "" else "") + key


## The path used before the sections existed ("savestead/save_mode").
static func legacy_path(key: String) -> String:
	return ROOT + key


## Reads a setting. A project that was never reopened in the editor after the upgrade still has the old
## path in project.godot, so it is read as a fallback.
static func get_value(key: String, default: Variant = null) -> Variant:
	var p := path(key)
	if ProjectSettings.has_setting(p):
		return _typed_value(ProjectSettings.get_setting(p, default), default)
	var old := legacy_path(key)
	if SECTION_OF.has(key) and ProjectSettings.has_setting(old):
		return _typed_value(ProjectSettings.get_setting(old, default), default)
	return default


## project.godot is hand-editable text, so a setting can hold ANY
## Variant — a Dictionary where a bool belongs made every bool()/int()/
## str() call site abort with a SCRIPT ERROR (bool("false") and
## bool({}) are invalid calls) or stringify the container whole, and
## int(1e30) wrapped to INT64_MIN. The DEFAULT's type is the contract
## every caller already assumes: a value of an incompatible type reads
## as the default instead. Compatible spellings keep their old reading
## (int 1 for a bool, 2.9 for an int, "3" for a number, an Array of
## strings for a PackedStringArray). A null default means "raw" for
## callers that type-check themselves.
static func _typed_value(value: Variant, default: Variant) -> Variant:
	match typeof(default):
		TYPE_BOOL:
			if typeof(value) == TYPE_BOOL:
				return value
			if typeof(value) == TYPE_INT:
				return int(value) != 0
			if typeof(value) == TYPE_FLOAT and is_finite(float(value)):
				return float(value) != 0.0
			return default
		TYPE_INT:
			if typeof(value) == TYPE_INT:
				return value
			if typeof(value) == TYPE_BOOL:
				return 1 if value else 0
			if typeof(value) == TYPE_FLOAT and is_finite(float(value)):
				return int(clampf(float(value), -9223372036854775808.0, 9223372036854774784.0))
			if typeof(value) == TYPE_STRING and (value as String).is_valid_int() \
					and (value as String).strip_edges().length() <= 20:
				var text := (value as String).strip_edges()
				var digits := text.trim_prefix("-").trim_prefix("+").lstrip("0")
				if digits == "":
					return 0
				var limit := "9223372036854775808" if text.begins_with("-") else "9223372036854775807"
				if digits.length() > 19 or (digits.length() == 19 and digits > limit):
					return default
				return int(text)
			return default
		TYPE_FLOAT:
			if typeof(value) == TYPE_FLOAT and is_finite(float(value)):
				return value
			if typeof(value) == TYPE_INT:
				return float(value)
			if typeof(value) == TYPE_BOOL:
				return 1.0 if value else 0.0
			if typeof(value) == TYPE_STRING and (value as String).is_valid_float() \
					and is_finite((value as String).to_float()):
				return (value as String).to_float()
			return default
		TYPE_STRING:
			if typeof(value) == TYPE_STRING:
				return value
			if typeof(value) == TYPE_STRING_NAME:
				return String(value)
			return default
		TYPE_PACKED_STRING_ARRAY:
			if typeof(value) == TYPE_PACKED_STRING_ARRAY:
				return value
			if typeof(value) == TYPE_ARRAY:
				var out := PackedStringArray()
				# a hand-edited array was walked/copied unbounded.
				for item in (value as Array):
					if out.size() >= 4096:
						break
					if typeof(item) == TYPE_STRING:
						out.append(item)
					elif typeof(item) == TYPE_STRING_NAME:
						out.append(String(item))
				return out
			return default
		TYPE_DICTIONARY:
			# containers came back by reference — a caller mutating
			# the result mutated the live ProjectSettings value.
			return (value as Dictionary).duplicate() if typeof(value) == TYPE_DICTIONARY else default
		TYPE_ARRAY:
			return (value as Array).duplicate() if typeof(value) == TYPE_ARRAY else default
	return value


## Moves values from the old flat paths to the section paths (keys included), once. Returns how many moved.
static func migrate_legacy() -> int:
	var moved := 0
	for key in SECTION_OF:
		var old := legacy_path(key)
		if not ProjectSettings.has_setting(old):
			continue
		var new_path := path(key)
		if not ProjectSettings.has_setting(new_path):
			ProjectSettings.set_setting(new_path, ProjectSettings.get_setting(old))
			moved += 1
		# only clear the legacy value once the section value is
		# actually present; a failed set must not lose the only copy.
		if ProjectSettings.has_setting(new_path):
			ProjectSettings.clear(old)
	return moved
