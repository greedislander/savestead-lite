@tool
extends RefCounted
## SaveDiff - pure, read-only structural comparison of two decoded save payloads.
##
## No file access, no storage call, no side effects: callers pass Dictionaries
## that already came out of SaveStorage.read() and get back an ordered, flat
## list of rows plus per-kind counters. Rendering is the caller's job.
##
## Row: {path, name, depth, kind, left, right, container}
## path location from the payload root ("" is the root itself)
## name the key (dictionary) or "[i]" (array) to show in the tree
## depth 0 for the root row, +1 per nesting level
## kind Kind.UNCHANGED / Kind.ADDED / Kind.REMOVED / Kind.CHANGED
## left value in payload A (null when the value only exists in B)
## right value in payload B (null when the value only exists in A)
## container true for dictionaries and arrays, false for primitives
##
## Counters are derived from the finished rows (never from intermediate
## tallies) and count leaves only, so "3 changed" means three values, not three
## parent nodes. An empty Dictionary/Array ({} or []) is a value in its own
## right and counts as one leaf. A dictionary/array present on both sides is
## CHANGED when anything inside it differs (whatever the kind of the inner
## difference) and UNCHANGED otherwise; one present on a single side is ADDED
## or REMOVED as a whole.
##
## "truncated" means the row/depth limit was reached: the result is incomplete,
## so it is never reported as "identical".

enum Kind { UNCHANGED = 0, ADDED = 1, REMOVED = 2, CHANGED = 3 }

const MAX_DEPTH := 32


static func kind_label(kind: int) -> String:
	match kind:
		Kind.ADDED:
			return "Added"
		Kind.REMOVED:
			return "Removed"
		Kind.CHANGED:
			return "Changed"
		_:
			return "Unchanged"


static func type_name(value: Variant) -> String:
	return type_string(typeof(value))


## A single-line, bounded rendering of any Variant for tree cells.
static func format_value(value: Variant, max_chars := 160) -> String:
	var text := ""
	match typeof(value):
		TYPE_NIL:
			text = "null"
		TYPE_BOOL:
			text = "true" if bool(value) else "false"
		TYPE_STRING, TYPE_STRING_NAME:
			text = str(value)
			if text == "" or text.find(" ") >= 0:
				text = "\"" + text + "\""
		TYPE_DICTIONARY:
			text = "%d keys" % (value as Dictionary).size()
		TYPE_ARRAY:
			text = "%d items" % (value as Array).size()
		TYPE_PACKED_BYTE_ARRAY:
			text = "%d bytes" % (value as PackedByteArray).size()
		TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, \
				TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY, \
				TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			# str() built the whole packed array to show a cell.
			text = "%d items" % value.size()
		TYPE_FLOAT:
			text = String.num(float(value), 6)
		_:
			text = str(value)
	text = text.replace("\n", " ").replace("\r", " ")
	if max_chars > 0 and text.length() > max_chars:
		text = text.substr(0, max_chars - 1) + "..."
	return text


## Compare two decoded payloads. Never throws on odd data: unsupported or
## mismatched types are reported as a changed leaf instead of recursing.
static func compare(a: Variant, b: Variant, options: Dictionary = {}) -> Dictionary:
	var rows: Array = []
	# int({}) on forged options aborted compare(); an
	# unbounded max_depth recursed _diff until the stack
	# overflowed on nested data. Options are clamped to the
	# shapes the panel actually passes.
	var raw_rows: Variant = options.get("max_rows", 6000)
	var raw_depth: Variant = options.get("max_depth", MAX_DEPTH)
	var ctx := {
		"rows": rows,
		"limit": clampi(int(raw_rows) if typeof(raw_rows) == TYPE_INT else 6000, 16, 1000000),
		"max_depth": clampi(int(raw_depth) if typeof(raw_depth) == TYPE_INT else MAX_DEPTH, 1, 128),
		"truncated": false,
		"nodes": 0,
	}
	_diff(a, b, "", "", 0, ctx)
	var counts := _tally(rows)
	var differences := int(counts["added"]) + int(counts["removed"]) + int(counts["changed"])
	var truncated := bool(ctx["truncated"])
	return {
		"rows": rows,
		"counts": counts,
		"truncated": truncated,
		"complete": not truncated,
		# Never "identical" unless the whole comparison actually ran.
		"identical": differences == 0 and not truncated,
		"differences": differences,
		"same_type": typeof(a) == typeof(b),
	}


# ============================ Internals ============================

static func _push(ctx: Dictionary, path: String, name: String, depth: int, kind: int,
		left: Variant, right: Variant, container: bool) -> int:
	var rows: Array = ctx["rows"]
	if rows.size() >= int(ctx["limit"]):
		ctx["truncated"] = true
		return -1
	rows.append({
		"path": path,
		"name": name,
		"depth": depth,
		"kind": kind,
		"left": left,
		"right": right,
		"container": container,
	})
	ctx["nodes"] = int(ctx["nodes"]) + 1
	return rows.size() - 1


## Leaf counters computed from the rows that were actually produced. A leaf is
## a primitive value, a type mismatch, or an empty Dictionary/Array.
static func _tally(rows: Array) -> Dictionary:
	var counts := {"added": 0, "removed": 0, "changed": 0, "unchanged": 0}
	for entry in rows:
		var row: Dictionary = entry
		if bool(row["container"]) and not _is_empty_container(row):
			continue
		match int(row["kind"]):
			Kind.ADDED:
				counts["added"] = int(counts["added"]) + 1
			Kind.REMOVED:
				counts["removed"] = int(counts["removed"]) + 1
			Kind.CHANGED:
				counts["changed"] = int(counts["changed"]) + 1
			_:
				counts["unchanged"] = int(counts["unchanged"]) + 1
	return counts


## True when every side that holds this container holds it empty.
static func _is_empty_container(row: Dictionary) -> bool:
	var seen := false
	for side in ["left", "right"]:
		var value: Variant = row[side]
		if value == null:
			continue
		seen = true
		if typeof(value) == TYPE_DICTIONARY and not (value as Dictionary).is_empty():
			return false
		if typeof(value) == TYPE_ARRAY and not (value as Array).is_empty():
			return false
	return seen


static func _row_kind(ctx: Dictionary, index: int) -> int:
	if index < 0:
		return -1
	var rows: Array = ctx["rows"]
	if index >= rows.size():
		return -1
	return int((rows[index] as Dictionary)["kind"])


## A container present on both sides: any difference inside it, of any kind,
## makes the container itself CHANGED (never ADDED or REMOVED).
static func _merge_child(current: int, candidate: int) -> int:
	if candidate > Kind.UNCHANGED:
		return Kind.CHANGED
	return current


## Type-sensitive equality: 1 and true are different values, "a" and &"a" are
## different types, and floats compare exactly (a hidden epsilon would report two
## genuinely different numbers as equal).
static func _equal(a: Variant, b: Variant) -> bool:
	if typeof(a) != typeof(b):
		return false
	return a == b


static func _diff(a: Variant, b: Variant, path: String, name: String, depth: int, ctx: Dictionary) -> int:
	if depth > int(ctx["max_depth"]) or int(ctx["nodes"]) >= int(ctx["limit"]):
		ctx["truncated"] = true
		return -1
	if typeof(a) != typeof(b):
		return _push(ctx, path, name, depth, Kind.CHANGED, a, b, false)
	if typeof(a) == TYPE_DICTIONARY:
		return _diff_dict(a as Dictionary, b as Dictionary, path, name, depth, ctx)
	if typeof(a) == TYPE_ARRAY:
		return _diff_array(a as Array, b as Array, path, name, depth, ctx)
	var same := _equal(a, b)
	var kind := Kind.UNCHANGED if same else Kind.CHANGED
	return _push(ctx, path, name, depth, kind, a, b, false)


static func _diff_dict(a: Dictionary, b: Dictionary, path: String, name: String, depth: int, ctx: Dictionary) -> int:
	var row := _push(ctx, path, name, depth, Kind.UNCHANGED, a, b, true)
	var worst := Kind.UNCHANGED
	for pair in _union_keys(a, b):
		# once truncated, stop walking — the old loop still
		# built a path/label per remaining key of a huge section.
		if int(ctx["nodes"]) >= int(ctx["limit"]):
			ctx["truncated"] = true
			break
		var key: Variant = pair[0]
		var label := str(pair[1])
		var child_path := label if path == "" else path + "/" + label
		var in_a := a.has(key)
		var in_b := b.has(key)
		var child := -1
		if in_a and in_b:
			child = _diff(a[key], b[key], child_path, label, depth + 1, ctx)
		elif in_a:
			child = _emit_side(a[key], child_path, label, depth + 1, Kind.REMOVED, ctx)
		else:
			child = _emit_side(b[key], child_path, label, depth + 1, Kind.ADDED, ctx)
		worst = _merge_child(worst, _row_kind(ctx, child))
	if row >= 0:
		(ctx["rows"] as Array)[row]["kind"] = worst
	return row


static func _diff_array(a: Array, b: Array, path: String, name: String, depth: int, ctx: Dictionary) -> int:
	var row := _push(ctx, path, name, depth, Kind.UNCHANGED, a, b, true)
	var worst := Kind.UNCHANGED
	var count := maxi(a.size(), b.size())
	for i in count:
		if int(ctx["nodes"]) >= int(ctx["limit"]):
			ctx["truncated"] = true
			break
		var label := "[%d]" % i
		var child_path := label if path == "" else path + "/" + label
		var child := -1
		if i < a.size() and i < b.size():
			child = _diff(a[i], b[i], child_path, label, depth + 1, ctx)
		elif i < a.size():
			child = _emit_side(a[i], child_path, label, depth + 1, Kind.REMOVED, ctx)
		else:
			child = _emit_side(b[i], child_path, label, depth + 1, Kind.ADDED, ctx)
		worst = _merge_child(worst, _row_kind(ctx, child))
	if row >= 0:
		(ctx["rows"] as Array)[row]["kind"] = worst
	return row


## A value that exists on one side only: one row for the value itself plus rows
## for everything inside it, all tagged with the same kind.
static func _emit_side(value: Variant, path: String, name: String, depth: int, kind: int, ctx: Dictionary) -> int:
	if depth > int(ctx["max_depth"]) or int(ctx["nodes"]) >= int(ctx["limit"]):
		ctx["truncated"] = true
		return -1
	var left: Variant = null
	var right: Variant = null
	if kind == Kind.REMOVED:
		left = value
	else:
		right = value
	if typeof(value) == TYPE_DICTIONARY:
		var dict_row := _push(ctx, path, name, depth, kind, left, right, true)
		var d: Dictionary = value
		for pair in _union_keys(d, {}):
			if int(ctx["nodes"]) >= int(ctx["limit"]):
				ctx["truncated"] = true
				break
			var key: Variant = pair[0]
			var label := str(pair[1])
			var child_path := label if path == "" else path + "/" + label
			_emit_side(d[key], child_path, label, depth + 1, kind, ctx)
		return dict_row
	if typeof(value) == TYPE_ARRAY:
		var array_row := _push(ctx, path, name, depth, kind, left, right, true)
		var arr: Array = value
		for i in arr.size():
			if int(ctx["nodes"]) >= int(ctx["limit"]):
				ctx["truncated"] = true
				break
			var label := "[%d]" % i
			var child_path := label if path == "" else path + "/" + label
			_emit_side(arr[i], child_path, label, depth + 1, kind, ctx)
		return array_row
	return _push(ctx, path, name, depth, kind, left, right, false)


## Keys of both dictionaries, strings first in alphabetical order, then any
## non-string keys in encounter order. Returns [[key, display_text], ...] so a
## StringName key is looked up with its own type instead of being coerced.
static func _union_keys(a: Dictionary, b: Dictionary) -> Array:
	var strings: Array = []
	var others: Array = []
	var seen := {}
	for d in [a, b]:
		for key in (d as Dictionary).keys():
			# container keys labelled by type, never str()-ed.
			var key_label := str(key).left(120) if typeof(key) == TYPE_STRING or typeof(key) == TYPE_STRING_NAME else "<%s>" % type_string(typeof(key))
			var ident := "%d|%s" % [typeof(key), key_label]
			if seen.has(ident):
				continue
			seen[ident] = true
			var pair := [key, key_label]
			if typeof(key) == TYPE_STRING or typeof(key) == TYPE_STRING_NAME:
				strings.append(pair)
			else:
				others.append(pair)
	strings.sort_custom(func(x, y): return str(x[1]) < str(y[1]))
	var out: Array = []
	out.append_array(strings)
	out.append_array(others)
	return out
