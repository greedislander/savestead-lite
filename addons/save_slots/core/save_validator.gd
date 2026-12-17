@tool
extends RefCounted
## SaveValidator - checks a save before loading it: built-in rules + rules you add.
##
## var result := SaveManager.validate_save(data) ## var result := SaveManager.validate_save(data) # manual check
## SaveManager.add_validation_rule("gold_cap", func(d):
## return "" if int(d.get("custom", {}).get("gold", 0)) <= 999999 else "gold exceeds cap")
##
## A rule returns: "" = OK, or text = a message. Severity is set at registration time
## (default error - a single error rejects the load and the original save is never touched).

const Versioning = preload("res://addons/save_slots/core/save_versioning.gd")
const SaveIds = preload("res://addons/save_slots/core/save_ids.gd")

const SEVERITY_ERROR := "error"
const SEVERITY_WARNING := "warning"

## Anti-DoS cap for the NON-entity sections (flags / custom / spawned /
## world_state.regions): a forged 100,001-entry flags section is still
## refused even when max_entities is 1,000,000. It is
## deliberately NOT the entity cap — see `states` below.
const MAX_SECTION_ENTRIES := 100000
const MAX_KEY_LEN := 512
const MAX_RESPAWN_DATA_CHARS := 65536

## The effective cap for world_state.entities AND
## for the `states` section. Both follow the internal entity cap (1,000,000
## — there is no `max_entities` setting): SaveManager pushes the same
## number here on every _refresh_storage_setup(), and a standalone validator
## defaults to it too. `states` holds one entry per persistent entity, so a
## world with 200k entities must not be rejected as "corrupt" just because a
## section cap still thought 100k was the max (the 110k over-cap check hit
## exactly that: save_game returned error 30). The other sections keep their
## own 100,000 anti-DoS cap (MAX_SECTION_ENTRIES above).
const MAX_WORLD_ENTITIES := 1000000
var max_world_entities := MAX_WORLD_ENTITIES


class ValidationResult:
	extends RefCounted

	var errors: Array = []
	var warnings: Array = []

	func add_error(message: String) -> void:
		errors.append(message)

	func add_warning(message: String) -> void:
		warnings.append(message)

	func is_ok() -> bool:
		return errors.is_empty()

	func has_warnings() -> bool:
		return not warnings.is_empty()

	func all_messages() -> Array:
		var out := []
		for e in errors:
			out.append("[E] " + (e.left(4096) if typeof(e) == TYPE_STRING else "<%s>" % type_string(typeof(e))))
		for w in warnings:
			out.append("[W] " + (w.left(4096) if typeof(w) == TYPE_STRING else "<%s>" % type_string(typeof(w))))
		return out


var _rules: Array = []  # {id, name, fn, severity}

## Optional: when not empty, a save may only send the player to scenes under these res:// prefixes
## (e.g. ["res://levels/"]). Empty = any scene in your project.
var allowed_scene_prefixes: PackedStringArray = PackedStringArray()


## Returns "" when the scene path is acceptable, otherwise the reason it is not.
func scene_path_problem(scene: String) -> String:
	return _scene_path_problem(scene, allowed_scene_prefixes)


## scene_path_problem() against an explicit prefix snapshot — pure, so
## a validation worker can call it without touching live validator state.
static func _scene_path_problem(scene: String, prefixes: PackedStringArray) -> String:
	if scene.length() > 1024 or not scene.begins_with("res://"):
		return "scene path is not a valid res:// path: " + _short_text(scene)
	# query/fragment/percent/:: spellings and control chars
	# were accepted as scene paths.
	if scene.contains("..") or scene.contains("\\") or scene.contains("?") \
			or scene.contains("#") or scene.contains("%") or scene.contains("::"):
		return "scene path contains a forbidden part: " + _short_text(scene)
	for i in scene.length():
		if scene.unicode_at(i) < 32 or scene.unicode_at(i) == 127:
			return "scene path contains a forbidden part: " + _short_text(scene)
	# match, not a fresh Array literal — this runs once per
	# spawned record (up to 100k) on every validated save/load.
	match scene.get_extension().to_lower():
		"tscn", "scn", "res":
			pass
		_:
			return "scene path is not a scene file: " + _short_text(scene)
	if not prefixes.is_empty():
		var ok := false
		for prefix in prefixes:
			# a prefix without trailing slash matched sibling
			# folders ("res://levels" allowed "res://levels_evil/").
			if prefix == "" or prefix.length() > 512 or not prefix.begins_with("res://"):
				continue
			if scene.begins_with(prefix) and (prefix.ends_with("/") or scene.length() == prefix.length() \
					or scene[prefix.length()] == "/"):
				ok = true
				break
		if not ok:
			return "scene is outside the allowed folders: " + _short_text(scene)
	return ""
var _next_rule_id := 1


## Add your rule. Returns the rule id (you can remove it later with remove_rule).
func add_rule(name: String, fn: Callable, severity := SEVERITY_ERROR) -> int:
	if name == "" or name.length() > 128 or not fn.is_valid() or _rules.size() >= 1024:
		return -1
	var id := _next_rule_id
	_next_rule_id += 1
	_rules.append({"id": id, "name": name, "fn": fn,
		"severity": SEVERITY_WARNING if severity == SEVERITY_WARNING else SEVERITY_ERROR})
	return id


func remove_rule(id: int) -> bool:
	for i in _rules.size():
		var rule: Variant = _rules[i]
		if typeof(rule) == TYPE_DICTIONARY and typeof((rule as Dictionary).get("id", -1)) == TYPE_INT \
				and int((rule as Dictionary).get("id", -1)) == id:
			_rules.remove_at(i)
			return true
	return false


func clear_custom_rules() -> void:
	_rules.clear()


## The full check: built-in rules first, then yours.
func validate(data: Dictionary) -> ValidationResult:
	var result := ValidationResult.new()
	if data.is_empty():
		result.add_error("save data is empty")
		return result
	_builtin_checks(data, result, {"prefixes": allowed_scene_prefixes,
		"max_world_entities": max_world_entities})
	validate_custom(data, result)
	return result


## Built-in checks ONLY (no user rules), as plain {errors, warnings}
## arrays. Pure data in, pure data out: this is the half the staged
## save / async load run on a worker thread over detached save data.
## `opts` snapshots everything the checks would otherwise read from
## live state, so the worker never touches this validator instance:
##   prefixes: PackedStringArray — allowed scene prefixes (default: this
##     validator's allowed_scene_prefixes)
##   max_world_entities: int — entity cap (default: this validator's)
##   scene_exists: int — -1 = ask ResourceLoader (main thread only),
##     0/1 = precomputed answer for data["scene"] (worker form)
##   skip_entity_uuid_loop: bool — the caller also runs
##     WorldStateManager.validate(), which checks every entity key;
##     running the loop here too was a duplicate O(N) pass per save/load
static func validate_builtin(data: Dictionary, opts := {}) -> Dictionary:
	var result := ValidationResult.new()
	if data.is_empty():
		result.add_error("save data is empty")
		return {"errors": result.errors, "warnings": result.warnings}
	_builtin_checks(data, result, opts)
	return {"errors": result.errors, "warnings": result.warnings}


## Your rules only, appended to `result`. User Callables always run on
## the main thread — never on a validation worker.
## the rule list is snapshotted — a rule that adds/removes
## rules mid-run used to corrupt the live iteration (skipped or
## repeated rules); the snapshot runs exactly the rules registered
## when the run began.
func validate_custom(data: Dictionary, result: ValidationResult) -> void:
	for rule in _rules.duplicate():
		_validate_one_rule(rule, data, result)


## stepped custom rules for the staged save / async load
## slices: every rule used to run in ONE unit inside dispatch /
## the validate stage, stacking arbitrary user code on one frame.
## Begin once, then step under a slice deadline; at least one
## rule always runs per step (a single user Callable remains one
## unit by nature), rules run in registration order over the
## same snapshot validate_custom() uses.
func validate_custom_begin(data: Dictionary, result: ValidationResult) -> Dictionary:
	return {"rules": _rules.duplicate(), "index": 0,
			"data": data, "result": result}


func validate_custom_step(state: Dictionary, deadline_usec: int) -> bool:
	var rules: Array = state["rules"]
	var i := int(state["index"])
	while i < rules.size():
		_validate_one_rule(rules[i], state["data"], state["result"])
		i += 1
		if i < rules.size() and deadline_usec > 0 \
				and Time.get_ticks_usec() >= deadline_usec:
			state["index"] = i
			return false
	state["index"] = i
	return true


func _validate_one_rule(rule: Variant, data: Dictionary, result: ValidationResult) -> void:
	if typeof(rule) != TYPE_DICTIONARY:
		return
	var raw_name: Variant = (rule as Dictionary).get("name", "rule")
	var rule_name := String(raw_name).left(128) if typeof(raw_name) == TYPE_STRING or typeof(raw_name) == TYPE_STRING_NAME else "rule"
	var raw_fn: Variant = (rule as Dictionary).get("fn", Callable())
	if typeof(raw_fn) != TYPE_CALLABLE or not (raw_fn as Callable).is_valid():
		# a rule that can no longer run (freed target) is a
		# validation error, never a silent pass.
		result.add_error("%s: custom validation rule is no longer callable" % rule_name)
		return
	var msg: Variant = (raw_fn as Callable).call(data)
	if typeof(msg) != TYPE_STRING and typeof(msg) != TYPE_STRING_NAME:
		# a non-String return (including null from a rule that
		# crashed with a script error) is a validation error at
		# error severity, whatever the rule's registered severity:
		# the check did not pass, it failed to run.
		result.add_error("%s: custom validation rule returned %s, expected a String message" % [rule_name, type_string(typeof(msg))])
		return
	var text := String(msg).left(4096)
	if text == "":
		return
	if (rule as Dictionary).get("severity", "") == SEVERITY_WARNING:
		result.add_warning("%s: %s" % [rule_name, text])
	else:
		result.add_error("%s: %s" % [rule_name, text])


## True when any custom rule is registered (the staged/async paths use
## this to decide whether a main-thread custom-rule pass is needed).
func has_custom_rules() -> bool:
	return not _rules.is_empty()


static func _builtin_checks(d: Dictionary, result: ValidationResult, opts: Dictionary) -> void:
	# forged opts aborted on the typed prefixes assignment,
	# int(container/huge) cap, and bool(container) conversions.
	var prefixes := PackedStringArray()
	var raw_prefixes: Variant = opts.get("prefixes", PackedStringArray())
	if typeof(raw_prefixes) == TYPE_PACKED_STRING_ARRAY:
		for prefix in (raw_prefixes as PackedStringArray):
			if prefixes.size() >= 256:
				break
			if prefix.length() <= 512:
				prefixes.append(prefix)
	elif typeof(raw_prefixes) == TYPE_ARRAY:
		for prefix in (raw_prefixes as Array):
			if prefixes.size() >= 256:
				break
			if typeof(prefix) == TYPE_STRING and (prefix as String).length() <= 512:
				prefixes.append(prefix)
	var entity_cap := MAX_WORLD_ENTITIES
	var raw_cap: Variant = opts.get("max_world_entities", MAX_WORLD_ENTITIES)
	if typeof(raw_cap) == TYPE_INT:
		entity_cap = clampi(int(raw_cap), 0, MAX_WORLD_ENTITIES)
	elif typeof(raw_cap) == TYPE_FLOAT and is_finite(float(raw_cap)):
		entity_cap = clampi(int(clampf(float(raw_cap), 0.0, float(MAX_WORLD_ENTITIES))), 0, MAX_WORLD_ENTITIES)
	# envelope
	# never str() a forged envelope field into an error message:
	# str() on a container (or a multi-MB string) builds that whole
	# text again, and the message is then stored/logged. Non-strings
	# are simply the wrong format; real strings are truncated.
	if d.has("format") and (typeof(d["format"]) != TYPE_STRING or d["format"] != Versioning.FORMAT):
		result.add_error("unknown save format: " + _short_text(d["format"]))
		return
	if Versioning.is_from_newer_format(d):
		result.add_error("save file uses a newer file format (%d > %d)" % [Versioning.read_format_version(d), Versioning.FORMAT_VERSION])
	if Versioning.is_from_newer_game(d):
		result.add_error("save was written by a newer version of the game (save version %d)" % Versioning.read_version(d))
	# scene
	var scene := _string_of(d.get("scene", ""))
	var scene_problem := _scene_path_problem(scene, prefixes)
	if scene_problem != "":
		result.add_error(scene_problem)
	elif _opt_int(opts, "scene_exists", -1) == 0 or (_opt_int(opts, "scene_exists", -1) < 0 and not ResourceLoader.exists(scene)):
		result.add_warning("scene file does not exist: " + _short_text(scene))
	# sections must be dictionaries of a reasonable size. `states` is an
	# entity population (one entry per persistent entity), so it follows
	# the 1,000,000 entity cap; the other sections keep the 100,000
	# anti-DoS cap (a forged 100,001-entry flags section is refused).
	for section in ["flags", "states", "custom", "spawned"]:
		var v: Variant = d.get(section, {})
		if typeof(v) != TYPE_DICTIONARY:
			result.add_error('section "%s" is not a dictionary' % section)
			continue
		var sec: Dictionary = v
		var cap := entity_cap if section == "states" else MAX_SECTION_ENTRIES
		if sec.size() > cap:
			result.add_error('section "%s" has %d entries (max %d)' % [section, sec.size(), cap])
		# an over-cap section is already refused; walking its
		# million keys anyway (and str()-ing a forged container key
		# to measure it) only taxed the rejection. A non-String key
		# is oversized by definition here — sections are keyed by
		# name — so it is refused without stringifying it.
		if sec.size() <= cap:
			for k in sec:
				if typeof(k) != TYPE_STRING or (k as String).length() > MAX_KEY_LEN:
					result.add_error('section "%s" has an oversized key' % section)
					break
	# Spawned records carry scene paths that are loaded later during restoration;
	# apply the same path policy as the primary and respawn scenes before any load().
	var spawned_records: Variant = d.get("spawned", {})
	if typeof(spawned_records) == TYPE_DICTIONARY:
		# _scene_path_problem is pure in (scene, prefixes); spawned
		# records group by scene, so remember the last verdict.
		var last_scene := ""
		var last_problem := ""
		var have_last := false
		for spawned_id in spawned_records:
			# cap detailed errors (see WorldStateManager
			# MAX_VALIDATION_ERRORS) — 100k forged records must not
			# build 100k error strings before rejection.
			if result.errors.size() >= 100:
				result.add_error("spawned validation truncated after 100 errors")
				break
			var record: Variant = spawned_records[spawned_id]
			if typeof(record) != TYPE_DICTIONARY:
				result.add_error("spawned record must be a dictionary")
				continue
			var spawned_scene := _string_of((record as Dictionary).get("scene", ""))
			var spawned_scene_problem: String
			if have_last and spawned_scene == last_scene:
				spawned_scene_problem = last_problem
			else:
				spawned_scene_problem = _scene_path_problem(spawned_scene, prefixes)
				last_scene = spawned_scene
				last_problem = spawned_scene_problem
				have_last = true
			if spawned_scene_problem != "":
				result.add_error("spawned scene: " + spawned_scene_problem)
	var world: Variant = d.get("world_state", {})
	if typeof(world) != TYPE_DICTIONARY:
		result.add_error("section \"world_state\" is not a dictionary")
	else:
		var entities: Variant = (world as Dictionary).get("entities", {})
		if typeof(entities) != TYPE_DICTIONARY:
			result.add_error("world_state.entities is not a dictionary")
		else:
			if (entities as Dictionary).size() > entity_cap:
				result.add_error("world_state.entities exceeds the safety limit")
			if not (typeof(opts.get("skip_entity_uuid_loop", false)) == TYPE_BOOL and bool(opts.get("skip_entity_uuid_loop", false))):
				for entity_id in entities:
					if typeof(entity_id) != TYPE_STRING or not SaveIds.is_uuid(entity_id):
						result.add_error("world entity key is not a UUID v4")
						break
		var regions: Variant = (world as Dictionary).get("regions", {})
		if typeof(regions) != TYPE_DICTIONARY:
			result.add_error("world_state.regions is not a dictionary")
		elif (regions as Dictionary).size() > MAX_SECTION_ENTRIES:
			result.add_error("world_state.regions exceeds the safety limit")

	# respawn: may be empty, but if present it must be valid
	var respawn: Variant = d.get("respawn", {})
	if typeof(respawn) != TYPE_DICTIONARY:
		result.add_error("respawn must be a dictionary")
	elif not (respawn as Dictionary).is_empty():
		var r: Dictionary = respawn
		var rs := _string_of(r.get("scene", ""))
		var respawn_problem := _scene_path_problem(rs, prefixes)
		if respawn_problem != "":
			result.add_error("respawn scene: " + respawn_problem)
		# The position is optional (a game may have no player body); when present it must be a finite Vector2/Vector3.
		if r.has("position") and not _is_finite_position(r["position"]):
			result.add_error("respawn position is not a finite Vector2/Vector3")
		# Free checkpoint data of the game. Plain data only and small. An old "offsets" key is ignored.
		if r.has("data"):
			if typeof(r["data"]) != TYPE_DICTIONARY:
				result.add_error("respawn data must be a dictionary")
			elif not respawn_data_within_cap(r["data"]):
				result.add_error("respawn data exceeds the %d-character limit" % MAX_RESPAWN_DATA_CHARS)
	# type-check before converting. float({}) / int([]) on a
	# forged envelope printed a SCRIPT ERROR and converted to 0, so
	# playtime={} and timestamp=[] VALIDATED as 0; float("abc") also
	# silently became 0. Non-numeric values are corrupt, not zero.
	# (Numeric strings keep their old verdict — int("123") worked.)
	for field in ["version", "format_version"]:
		if d.has(field) and not _is_numeric(d[field]):
			result.add_error('"%s" is not a number' % field)
	if d.has("playtime") and not _is_numeric(d["playtime"]):
		result.add_error("playtime must be a finite non-negative number")
	else:
		var raw_pt: Variant = d.get("playtime", 0.0)
		var pt := float(raw_pt) if typeof(raw_pt) != TYPE_STRING else (raw_pt as String).to_float()
		if not is_finite(pt) or pt < 0.0 or pt > 3153600000.0:
			result.add_error("playtime must be a finite non-negative number")
	# int(1e30) wraps to INT64_MIN and int("999...9") clamps
	# with an engine ERROR; a timestamp is judged by the int64-safe
	# reader, and one past year 9999 is corrupt, not futuristic.
	if d.has("timestamp") and (not _is_numeric(d["timestamp"]) \
			or Versioning.safe_nonnegative_int(d["timestamp"], -1) < 0 \
			or Versioning.safe_nonnegative_int(d["timestamp"], -1) > 253402300799):
		result.add_error("timestamp cannot be negative")


## True for int / finite float / numeric String — the shapes
## int()/float() convert without a SCRIPT ERROR or a silent 0.
static func _is_numeric(value: Variant) -> bool:
	var t := typeof(value)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		return is_finite(float(value))
	if t == TYPE_STRING:
		return (value as String).is_valid_int() or (value as String).is_valid_float()
	return false


## is var_to_str(data) within the respawn cap, WITHOUT building
## it first? The old check stringified the whole respawn Dictionary
## to measure it, so a forged multi-MB respawn.data allocated its
## full text form (plus every nested container's) before refusal.
## A lower-bound walk (every entry/container/string contributes at
## least its minimum text length) refuses oversized data early —
## cyclic data included, since each revisit grows the bound — and
## only data whose bound fits pays the exact var_to_str(), whose
## output is then O(cap): string content, container count and
## packed-element count are all bounded by the walk. Verdicts are
## identical to the old length check.
static func _opt_int(opts: Dictionary, key: String, fallback: int) -> int:
	var raw: Variant = opts.get(key, fallback)
	if typeof(raw) == TYPE_INT:
		return clampi(int(raw), -1000000, 1000000)
	if typeof(raw) == TYPE_FLOAT and is_finite(float(raw)):
		return clampi(int(clampf(float(raw), -1000000.0, 1000000.0)), -1000000, 1000000)
	return fallback


static func respawn_data_within_cap(data: Dictionary) -> bool:
	var total := 0
	# track depth/node budget — deep nesting within the char
	# bound still made var_to_str() hit max-recursion engine errors.
	var stack: Array = [[data, 0]]
	var nodes := 0
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var v: Variant = item[0]
		var depth := int(item[1])
		nodes += 1
		if depth > 512 or nodes > 100000:
			return false
		match typeof(v):
			TYPE_DICTIONARY:
				total += 2
				for k in (v as Dictionary):
					total += _respawn_lower_len(k) + 2
					if total > MAX_RESPAWN_DATA_CHARS:
						return false
					stack.append([(v as Dictionary)[k], depth + 1])
			TYPE_ARRAY:
				total += 2
				for element in (v as Array):
					total += 1
					if total > MAX_RESPAWN_DATA_CHARS:
						return false
					stack.append([element, depth + 1])
			TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
				total += str(v).length() + 2
			TYPE_PACKED_STRING_ARRAY:
				total += 16
				for s in (v as PackedStringArray):
					total += s.length() + 2
					if total > MAX_RESPAWN_DATA_CHARS:
						return false
			TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, \
					TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, \
					TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, \
					TYPE_PACKED_COLOR_ARRAY, TYPE_PACKED_VECTOR4_ARRAY:
				total += 16 + _packed_size(v) * 2
			_:
				total += 8
		if total > MAX_RESPAWN_DATA_CHARS:
			return false
	return var_to_str(data).length() <= MAX_RESPAWN_DATA_CHARS


static func _respawn_lower_len(key: Variant) -> int:
	if typeof(key) == TYPE_STRING or typeof(key) == TYPE_STRING_NAME:
		return str(key).length() + 2
	return 1


static func _packed_size(v: Variant) -> int:
	match typeof(v):
		TYPE_PACKED_BYTE_ARRAY: return (v as PackedByteArray).size()
		TYPE_PACKED_INT32_ARRAY: return (v as PackedInt32Array).size()
		TYPE_PACKED_INT64_ARRAY: return (v as PackedInt64Array).size()
		TYPE_PACKED_FLOAT32_ARRAY: return (v as PackedFloat32Array).size()
		TYPE_PACKED_FLOAT64_ARRAY: return (v as PackedFloat64Array).size()
		TYPE_PACKED_VECTOR2_ARRAY: return (v as PackedVector2Array).size()
		TYPE_PACKED_VECTOR3_ARRAY: return (v as PackedVector3Array).size()
		TYPE_PACKED_VECTOR4_ARRAY: return (v as PackedVector4Array).size()
		TYPE_PACKED_COLOR_ARRAY: return (v as PackedColorArray).size()
	return 0


static func _is_finite_position(value: Variant) -> bool:
	if typeof(value) == TYPE_VECTOR2:
		var v2: Vector2 = value
		return is_finite(v2.x) and is_finite(v2.y)
	if typeof(value) == TYPE_VECTOR3:
		var v3: Vector3 = value
		return is_finite(v3.x) and is_finite(v3.y) and is_finite(v3.z)
	return false


## The value when it is a String, "" otherwise (never str() a container).
static func _string_of(value: Variant) -> String:
	return value if typeof(value) == TYPE_STRING else ""


## A bounded rendering for error messages: strings truncated,
## anything else named by type only.
static func _short_text(value: Variant) -> String:
	if typeof(value) != TYPE_STRING:
		return "<%s>" % type_string(typeof(value))
	var text := value as String
	return text if text.length() <= 128 else text.left(128) + "…"
