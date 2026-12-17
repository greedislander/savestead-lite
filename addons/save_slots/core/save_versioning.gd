@tool
extends RefCounted
## SaveVersioning - save versioning on two levels:
## 1) format_version: the shape of the save file itself (1 = old, 2 = current, with the envelope).
## 2) version: your game version (save_version in Project Settings) - raise it when you
## change the data shape and register migrations (see save_migrator.gd).
##
## To create format v3 someday: edit this file and add a migration in save_migrator.gd.

const FORMAT := "save_slots"
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
const FORMAT_VERSION := 2


## Your game version (the one new saves are written with).
static func game_version() -> int:
	# a forged save_version (0, negative, container) read as an
	# ancient game, so every save looked newer-than-supported or
	# migrations ran from a nonsense base. Same safe reader as files.
	return _safe_version(Cfg.get_value("save_version", 1), 1)


## int() on a forged non-numeric version ({}, [], true) printed
## a SCRIPT ERROR and read as 0/1 — an unreadable version silently
## treated as the OLDEST save, so migrations ran over corrupt data.
## A version that is not a number now reads as far-future, so every
## caller (validator, migrator) refuses it as newer-than-supported.
## Numeric strings keep their old reading (int("3") worked).
const UNREADABLE_VERSION := 2147483647


static func _safe_version(value: Variant, fallback: int) -> int:
	# a version is a positive whole number. Negative, fractional
	# (2.9 read as 2), or out-of-int64-range values are unreadable,
	# not "old": int("-99999999999999999999") clamps to INT64_MIN with
	# an engine ERROR, and that read as the oldest save of all, so
	# migrations ran over it. The string form is range-checked by
	# length/digits before int() ever sees it.
	var t := typeof(value)
	if t == TYPE_INT:
		return int(value) if int(value) >= 1 and int(value) < UNREADABLE_VERSION else fallback
	if t == TYPE_FLOAT and is_finite(float(value)) and float(value) >= 1.0 \
			and float(value) < float(UNREADABLE_VERSION) and float(value) == floorf(float(value)):
		return int(value)
	if t == TYPE_STRING and (value as String).is_valid_int():
		var text := (value as String).strip_edges()
		if text.length() > 10:
			return fallback
		var parsed := int(text)
		return parsed if parsed >= 1 and parsed < UNREADABLE_VERSION else fallback
	return fallback


## A non-negative whole number that fits int64 (timestamps, slot
## indexes), or `fallback`. Separate from _safe_version: a unix
## timestamp past 2038 is legitimate and must not read as 0, and a
## float past int64 range must not wrap to INT64_MIN via int().
static func safe_nonnegative_int(value: Variant, fallback: int) -> int:
	var t := typeof(value)
	if t == TYPE_INT:
		return int(value) if int(value) >= 0 else fallback
	if t == TYPE_FLOAT and is_finite(float(value)) and float(value) >= 0.0 \
			and float(value) < 9223372036854775808.0:
		return int(float(value))
	if t == TYPE_STRING and (value as String).is_valid_int():
		var text := (value as String).strip_edges()
		if text.begins_with("-") or text.length() > 19:
			return fallback
		if text.length() == 19 and text > "9223372036854775807":
			return fallback
		return int(text)
	return fallback


## The version inside the save file (the game version when it was saved).
static func read_version(data: Dictionary) -> int:
	if not data.has("version"):
		return 1
	return _safe_version(data["version"], UNREADABLE_VERSION)


## format_version inside the file. Files from older builds lack this key entirely = 1.
static func read_format_version(data: Dictionary) -> int:
	if not data.has("format"):
		return 1
	if not data.has("format_version"):
		return 1
	return _safe_version(data["format_version"], UNREADABLE_VERSION)


## Is the file from a newer game version than this one? (it cannot be loaded)
static func is_from_newer_game(data: Dictionary) -> bool:
	return read_version(data) > game_version()


## Is the file from a newer format than this addon understands?
static func is_from_newer_format(data: Dictionary) -> bool:
	return read_format_version(data) > FORMAT_VERSION


## Stamp the envelope on new data before writing.
static func stamp_envelope(data: Dictionary) -> Dictionary:
	data["format"] = FORMAT
	data["format_version"] = FORMAT_VERSION
	data["app_version"] = _app_version()
	return data


## The game version from project settings (application/config/version).
static func _app_version() -> String:
	var v: Variant = ProjectSettings.get_setting("application/config/version", "")
	if typeof(v) == TYPE_STRING and (v as String) != "" and (v as String).length() <= 128:
		return v
	if typeof(v) == TYPE_STRING_NAME and String(v) != "" and String(v).length() <= 128:
		return String(v)
	return "unknown"
