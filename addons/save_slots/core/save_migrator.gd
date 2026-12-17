@tool
extends RefCounted
## SaveMigrator - upgrades old saves to the new data shape of your game.
##
## Two kinds of migrations run back to back:
## 1) Built-in: format 1 -> 2 (stamping the new envelope) - runs on its own.
## 2) Yours: register them with every bump of save_version in Project Settings:
## SaveManager.register_migration(2, func(d): d["custom"]["gold"] *= 10; return d)
## SaveManager.migrate_rename_flag(2, "bossdead", "boss_dead") # no code needed
##
## Every migration must return the Dictionary (even if it changes nothing). If it returns anything
## else, the load is rejected (the original save is never touched).
##
## To add migrations for a new version: register them in the manager's _init or from game code.

const Versioning = preload("res://addons/save_slots/core/save_versioning.gd")

var _logger = null
var _rename_error := ""


func _init(logger = null) -> void:
	_logger = logger


## A custom migration from one version to the next. The same version may have more than one (in registration order).
func register(from_version: int, fn: Callable, description := "") -> void:
	_log_error("migration", "Savestead Lite: custom migrations are a Full-edition feature (the built-in 1 to 2 migration still runs).")
	return




func register_rename_flag(from_version: int, old_name: String, new_name: String) -> void:
	_log_error("migration", "Savestead Lite: custom migrations are a Full-edition feature (the built-in 1 to 2 migration still runs).")
	return


func register_rename_custom(from_version: int, old_name: String, new_name: String) -> void:
	_log_error("migration", "Savestead Lite: custom migrations are a Full-edition feature (the built-in 1 to 2 migration still runs).")
	return


## A node was moved or renamed: its state key ("scene.tscn::save_id") changed.
func register_rename_state(from_version: int, old_key: String, new_key: String) -> void:
	_log_error("migration", "Savestead Lite: custom migrations are a Full-edition feature (the built-in 1 to 2 migration still runs).")
	return


## Dry-run — run the whole migration chain on a COPY of the
## data and report before/after WITHOUT touching any file. The input
## Dictionary is never modified (run() duplicates internally too).
## Returns {"ok": bool, "before": Dictionary, "after": Dictionary,
## "applied": [String], "changed": bool, "changes": [String]}. "changes" is
## a capped, human-readable list ("flags.gold: 10 -> 100"); "ok" is false
## when the migration itself would fail (e.g. a rename collision).
func dry_run(data: Dictionary) -> Dictionary:
	var before: Dictionary = data.duplicate(true)
	var result := run(data)
	if result.is_empty():
		return {"ok": false, "before": before, "after": {}, "applied": [], "changed": false, "changes": ["migration failed: " + _rename_error if _rename_error != "" else "migration failed (see the log)"]}
	var after: Dictionary = result["data"]
	var changes: Array = []
	_diff_summary(before, after, "", changes)
	return {"ok": true, "before": before, "after": after,
		# fingerprint (var_to_bytes + SHA-256) instead of
		# var_to_str() on BOTH whole saves — the text form is several
		# times the save size at ~4 bytes/char, built twice just to
		# answer changed-or-not. Byte form keeps the same distinctions
		# (1 vs 1.0, key order, -0.0).
		"applied": result["applied"], "changed": var_to_bytes(before) != var_to_bytes(after), "changes": changes}


## Recursive before/after summary, capped at 50 entries so a huge save
## cannot flood the report. Only changed/added/removed keys are listed.
func _diff_summary(before: Variant, after: Variant, prefix: String, out: Array, depth := 0) -> void:
	# depth-capped (a forged save nested thousands deep
	# recursed this dry-run summary until the stack overflowed)
	# and container keys are labelled by type, never str()-ed whole.
	if out.size() >= 50 or depth > 64:
		return
	if typeof(before) == TYPE_DICTIONARY and typeof(after) == TYPE_DICTIONARY:
		# non-string keys were replaced by their type label and
		# then indexed by that label — an invalid-index abort.
		var keys: Array = []
		for k in (before as Dictionary):
			keys.append(k)
		for k in (after as Dictionary):
			if not (before as Dictionary).has(k):
				keys.append(k)
		for k in keys:
			if out.size() >= 50:
				return
			var label: String = k if typeof(k) == TYPE_STRING else "<%s>" % type_string(typeof(k))
			var path: String = (prefix + "." + label) if prefix != "" else label
			var has_before := (before as Dictionary).has(k)
			var has_after := (after as Dictionary).has(k)
			if not has_before:
				out.append("%s: <added> -> %s" % [path, _short_value((after as Dictionary)[k])])
			elif not has_after:
				out.append("%s: %s -> <removed>" % [path, _short_value((before as Dictionary)[k])])
			elif (before as Dictionary)[k] != (after as Dictionary)[k]:
				_diff_summary((before as Dictionary)[k], (after as Dictionary)[k], path, out, depth + 1)
	elif before != after:
		out.append("%s: %s -> %s" % [prefix, _short_value(before), _short_value(after)])


func _short_value(v: Variant) -> String:
	# never str() a whole container to show 60 chars of it — an
	# added/removed section stringified megabytes for the report.
	match typeof(v):
		TYPE_DICTIONARY:
			return "<Dictionary: %d entries>" % (v as Dictionary).size()
		TYPE_ARRAY:
			return "<Array: %d entries>" % (v as Array).size()
		TYPE_STRING, TYPE_STRING_NAME:
			var s := str(v)
			return s.left(60) + ("…" if s.length() > 60 else "")
		TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
				TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, \
				TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, \
				TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			# str() built the whole packed array's text to
			# show 60 chars of it.
			return "<%s: %d entries>" % [type_string(typeof(v)), v.size()]
	var s := str(v)
	return s.left(60) + ("…" if s.length() > 60 else "")


## A migration step's result is only a valid envelope when it is a
## Dictionary that keeps every top-level key the step started with, and
## (for a global envelope) keeps a non-empty "data" section when the
## input had one. Migrations rename / move keys INSIDE sections; they
## never drop top-level keys. A callback that aborts with a
## runtime error returns the default for its declared return type — an
## EMPTY Dictionary — and accepting ANY Dictionary as success
## would let the empty result silently replace the whole save (a
## global migration that touched d["custom"] wiped global.sav while
## reporting ok=true). An empty or gutted result is a FAILED migration:
## the load falls back to the unmigrated data and the file is untouched.
static func _valid_migration_result(out: Variant, before_keys: Array, before_data_nonempty: bool) -> bool:
	if typeof(out) != TYPE_DICTIONARY:
		return false
	var d := out as Dictionary
	if d.is_empty():
		return false
	for k in before_keys:
		if not d.has(k):
			return false
	if before_data_nonempty:
		var data: Variant = d.get("data", null)
		if typeof(data) != TYPE_DICTIONARY or (data as Dictionary).is_empty():
			return false
	return true


## True when run() would need its isolating deep copy (a format or
## game-version step will mutate the data). The async load uses this to
## spread that copy across frames and hand run() the isolated copy
## (run(data, true)) instead of paying duplicate(true) in one frame.
## Read-only; foreign/newer saves report false (run() rejects them
## before any copy, exactly as before).
func needs_isolation(data: Dictionary) -> bool:
	return Versioning.read_format_version(data) < Versioning.FORMAT_VERSION or Versioning.read_version(data) != Versioning.game_version()


## Run the chain of migrations up to the game's current version.
## Returns {"data": Dictionary, "applied": [String]}, or {} if a migration failed.
## `isolated=true`: the caller already deep-copied `data` for migration
## (async load's spread copy), so run() mutates it directly.
func run(data: Dictionary, isolated := false) -> Dictionary:
	var applied: Array = []
	_rename_error = ""
	# Migration callbacks mutate their input; isolate every nested Dictionary/Array so
	# a rejected migration can never change the caller's original save in memory.
	# The duplicate below is a FULL deep copy of the save — at 100k
	# entities it is one of the ~6 copies the load path held at once.
	# It is only needed when a migration step will actually mutate `data`:
	# a format step (fv < FORMAT_VERSION) or a game-version step (v < target,
	# which writes d["version"] even with no migration registered). When the
	# save is already current on both levels, run() performs zero mutations,
	# so the caller's Dictionary is returned as-is, with no copy at all.
	# The format/version guards below are read-only and run before the fast
	# path, so a foreign or newer save is still rejected exactly as before.
	if data.has("format") and (typeof(data["format"]) != TYPE_STRING or str(data["format"]) != Versioning.FORMAT):
		# never str() a forged container format into the log.
		var shown := str(data["format"]).left(60) if typeof(data["format"]) == TYPE_STRING else "<%s>" % type_string(typeof(data["format"]))
		_log_error("migration", "unsupported save format marker '%s'; the save was left unchanged." % shown)
		return {}
	var original_format := Versioning.read_format_version(data)
	if original_format > Versioning.FORMAT_VERSION:
		_log_error("migration", "save format %d is newer than supported format %d; update Savestead before loading it." % [original_format, Versioning.FORMAT_VERSION])
		return {}
	if Versioning.is_from_newer_game(data):
		_log_error("migration", "save version %d is newer than this project supports (version %d); register/update compatible migrations before loading." % [Versioning.read_version(data), Versioning.game_version()])
		return {}
	if original_format == Versioning.FORMAT_VERSION and Versioning.read_version(data) == Versioning.game_version():
		return {"data": data, "applied": applied}
	# From here a mutation step will run, so work on an isolated copy.
	# (The format guards above already ran on the same data; a duplicate of
	# it gives identical answers, so they are not repeated here.)
	var d: Dictionary = data if isolated else data.duplicate(true)
	original_format = Versioning.read_format_version(d)
	# 1) Built-in format migrations (1 -> 2 -> ...)
	var fv := original_format
	while fv < Versioning.FORMAT_VERSION:
		var next := _run_format_step(d, fv)
		if next.is_empty():
			return {}
		if typeof(next.get("data", null)) != TYPE_DICTIONARY or (next["data"] as Dictionary).is_empty():
			_log_error("migration", "the built-in format migration from format %d returned an invalid result; the save was left unchanged." % fv)
			return {}
		d = next["data"]
		applied.append(next["label"])
		fv = Versioning.read_format_version(d)
	# 2) Game-version migrations (1 -> 2 -> ... -> save_version)
	var v := Versioning.read_version(d)
	var target := Versioning.game_version()
	if target - v > 10000:
		_log_error("migration", "save version %d to %d is too many migration steps; check the save_version setting" % [v, target])
		return {}
	if v < target:
		_log_warn("migration %d", "no migration from save version %d in Lite (custom migrations are Full-only); assuming it is compatible." % v)
		d["version"] = target
	return {"data": d, "applied": applied}


## Built-in format steps live in _run_format_step — the one place to change them.
func _run_format_step(d: Dictionary, from_format: int) -> Dictionary:
	match from_format:
		1:
			# v1 (legacy) -> v2: same keys + the new envelope stamp.
			Versioning.stamp_envelope(d)
			d["format_version"] = 2
			return {"data": d, "label": "format 1 -> 2 (envelope)"}
		_:
			_log_error("migration", "no built-in migration from file format %d." % from_format)
			return {}






func _log_warn(category: String, message: String) -> void:
	if _logger != null and _logger.has_method("warn"):
		_logger.warn(category, message)
	else:
		push_warning("Savestead: " + message)


func _log_error(category: String, message: String) -> void:
	if _logger != null and _logger.has_method("error"):
		_logger.error(category, message)
	else:
		push_error("Savestead: " + message)
