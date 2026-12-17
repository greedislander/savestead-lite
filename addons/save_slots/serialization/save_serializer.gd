@tool
extends RefCounted
## SaveSerializer - value-level encoding/decoding: numbers, strings, Vectors, Colors,
## arrays (typed too), dictionaries (typed too) and Resources.
## Save files contain no live Objects: a Resource is encoded as a file reference or as script + props.
##
## This is the middle layer: game data <-> serializer <-> provider (bytes) <-> file
##
## To support a new data type: edit encode/decode here only.

const MAX_DEPTH := 32  # protection against infinite recursion in corrupt data (see below)
const MAX_DECODE_ITEMS := 64000000  # protection against huge forged saves (see below)
## The limits above are internal constants,
## not settings — the max_depth / max_decode_items settings are removed.
## SaveManager applies them to the static vars on startup (see
## _refresh_storage_setup()). The consts stay as the defaults — and because
## the official suite reads SaveSerializer.MAX_DEPTH directly, they must not
## be removed. 64,000,000 = the 1,000,000-entity internal cap x 64: every
## entity costs a few dozen decoded items (every entity is stored
## twice, in world_state.entities and in states), so 64M covers 1M
## entities with margin for denser games.
static var max_depth := MAX_DEPTH
static var max_decode_items := MAX_DECODE_ITEMS
const BLOCKED_RESOURCE_EXTENSIONS := ["gd", "gdc", "gde", "cs", "dll", "so", "dylib", "a", "wasm", "exe", "pck", "gdextension"]
## Keys the serializer itself uses to describe special values. A user Dictionary that happens to
## contain one of them is wrapped in {"__dict": ...} so it is never mistaken for a marker.
const MARKER_KEYS := ["__res", "__resobj", "__arr", "__dict", "__tdict"]

## Scripts (res:// paths) a save file is allowed to turn back into Resource objects.
## Empty by default: a save can never create an object of a type you did not register.
static var _allowed_resource_scripts := {}
static var _decode_items := 0
## set while a top-level decode() is tripping the item
## cap, so the warning below fires once per load instead of once per
## dropped value (there could be tens of thousands). The cap used to null
## values SILENTLY — a 100k-entity save loaded "successfully" with
## 69% of its entities gone. A tripped cap is now loud by design.
static var _decode_cap_warned := false
## Same once-per-decode throttle for the DEPTH cap,
## which stays silent otherwise (it fires per deeply-nested value and already
## means corrupt data). One warning per top-level decode is loud enough
## without spamming.
static var _decode_depth_warned := false

class EncodingFailure:
	extends RefCounted
	var reason: String
	func _init(message: String) -> void:
		reason = message


## Allow save files to recreate Resources of this script type. Pass the script or its res:// path.
static func register_resource_type(script_or_path: Variant) -> bool:
	var path := _script_path(script_or_path)
	# any string was stored as "allowed" — only a real script
	# path can ever match the decode-side check, anything else was
	# a silent no-op the developer believed had registered.
	if path == "" or not _is_safe_resource_script_path(path):
		return false
	if _allowed_resource_scripts.size() >= 4096 and not _allowed_resource_scripts.has(path):
		return false
	_allowed_resource_scripts[path] = true
	return true


static func unregister_resource_type(script_or_path: Variant) -> void:
	_allowed_resource_scripts.erase(_script_path(script_or_path))


static func clear_resource_types() -> void:
	_allowed_resource_scripts.clear()


static func is_resource_type_allowed(script_or_path: Variant) -> bool:
	return _allowed_resource_scripts.has(_script_path(script_or_path))


static func _script_path(script_or_path: Variant) -> String:
	if script_or_path is Script:
		return str((script_or_path as Script).resource_path)
	# str() on a container argument stringified it whole.
	return script_or_path if typeof(script_or_path) == TYPE_STRING else ""


## A res:// path with no ".." parts and no script/binary extension.
static func is_safe_resource_path(path: String) -> bool:
	# "::" addresses a sub-resource inside another file and
	# "?"/"#" suffixes are loader arguments — neither is a plain
	# resource file a save may name. Percent-escapes are refused
	# too: "res://%2e%2e/x" must not become a traversal the ".."
	# check cannot see, whatever the loader does with it.
	if not path.begins_with("res://") or path.length() <= 6 or path.contains("..") \
			or path.contains("\\") or path.contains("::") or path.contains("?") \
			or path.contains("#") or path.contains("%"):
		return false
	return not BLOCKED_RESOURCE_EXTENSIONS.has(path.get_extension().to_lower())


static func _is_safe_resource_script_path(path: String) -> bool:
	if not path.begins_with("res://") or path.contains("..") or path.contains("\\") \
			or path.contains("::") or path.contains("?") or path.contains("#") or path.contains("%"):
		return false
	return ["gd", "gdc", "gde", "cs"].has(path.get_extension().to_lower())


## A normal value -> a storable form (Resources become {"__res": path} or {"__resobj":...}).
## On failure this returns EncodingFailure (never a valid serialized null).
static func encode(v: Variant, depth := 0) -> Variant:
	var result := encode_checked(v, depth)
	if bool(result["ok"]):
		return result["value"]
	return EncodingFailure.new(str(result["error"]))


## Explicit result: {"ok": true, "value": Variant} or {"ok": false, "error": String}.
## `share_plain` (staged autosave only): plain Dictionaries/Arrays whose
## children all encode to themselves are returned AS-IS instead of
## rebuilt, so encoding detached save data is a walk, not a deep copy.
## The caller must own the data and never mutate it after encoding
## (the autosave pipeline deep-copies user sections first and entity
## records are replace-not-mutate). Default false keeps the copy
## semantics every other caller relies on.
static func encode_checked(v: Variant, depth := 0, share_plain := false) -> Dictionary:
	# a negative depth defeated the recursion guard entirely
	# (cyclic data recursed to stack overflow).
	depth = maxi(depth, 0)
	var context := {"error": "", "share_plain": share_plain}
	var value: Variant = _encode_value(v, depth, context, share_plain)
	if str(context["error"]) != "":
		return {"ok": false, "error": str(context["error"])}
	return {"ok": true, "value": value}


## encode_checked() with a caller-owned reusable context, for the
## per-entity staged projection loops (10k entities = 20k throwaway
## Dictionaries per save otherwise). The caller resets context["error"]
## to "" before each call and reads it after; the returned value is the
## encoded form, or null when context["error"] != "".
static func encode_with_context(v: Variant, depth: int, context: Dictionary) -> Variant:
	return _encode_value(v, maxi(depth, 0), context, bool(context.get("share_plain", false)))


static func is_encoding_failure(v: Variant) -> bool:
	return v is EncodingFailure


## True when a dictionary key (possibly a container key) holds only
## plain data a provider can write. Depth-bounded like encode itself.
static func _key_is_savable(key: Variant, depth: int) -> bool:
	var kt := typeof(key)
	if kt != TYPE_DICTIONARY and kt != TYPE_ARRAY:
		return depth <= max_depth and kt != TYPE_OBJECT and kt != TYPE_CALLABLE and kt != TYPE_SIGNAL and kt != TYPE_RID
	var stack: Array = [[key, depth]]
	var budget := 100000
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var value: Variant = item[0]
		var d := int(item[1])
		budget -= 1
		if budget < 0 or d > max_depth:
			return false
		match typeof(value):
			TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
				return false
			TYPE_DICTIONARY:
				for k in (value as Dictionary):
					stack.append([k, d + 1])
					stack.append([(value as Dictionary)[k], d + 1])
			TYPE_ARRAY:
				for element in (value as Array):
					stack.append([element, d + 1])
	return true


## _key_is_savable as a stepper — a huge container key used
## to walk its whole budget (100k) in one unit inside an encode
## slice. Same stack, budget, depth and verdict as the recursive
## check; step until it returns true, then read state["ok"].
static func _key_savable_begin(key: Variant, depth: int) -> Dictionary:
	return {"stack": [[key, depth, -1, null]], "budget": 100000, "ok": true}


static func _key_savable_step(state: Dictionary, deadline_usec: int) -> bool:
	# Frame stack [value, depth, next_index, keys]: a container
	# emits one child per work unit, so entering a huge container
	# key never pushes all its entries in one unit. The verdict is
	# order-independent (any unsafe node, any over-deep node, or
	# more nodes than the budget), so this traversal agrees with
	# _key_is_savable exactly.
	var stack: Array = state["stack"]
	var budget := int(state["budget"])
	var work := 0
	while not stack.is_empty():
		var frame: Array = stack[stack.size() - 1]
		var value: Variant = frame[0]
		var d := int(frame[1])
		if int(frame[2]) == -1:
			budget -= 1
			if budget < 0 or d > max_depth:
				state["ok"] = false
				state["budget"] = budget
				return true
			match typeof(value):
				TYPE_OBJECT, TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
					state["ok"] = false
					state["budget"] = budget
					return true
				TYPE_DICTIONARY:
					frame[3] = (value as Dictionary).keys()
					frame[2] = 0
				TYPE_ARRAY:
					frame[2] = 0
				_:
					stack.pop_back()
		else:
			var idx := int(frame[2])
			if typeof(value) == TYPE_DICTIONARY:
				var keys: Array = frame[3]
				if idx < keys.size():
					frame[2] = idx + 1
					var k: Variant = keys[idx]
					stack.append([k, d + 1, -1, null])
					stack.append([(value as Dictionary)[k], d + 1, -1, null])
				else:
					stack.pop_back()
			else:
				var arr := value as Array
				if idx < arr.size():
					frame[2] = idx + 1
					stack.append([arr[idx], d + 1, -1, null])
				else:
					stack.pop_back()
		work += 1
		if work >= 64:
			work = 0
			if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec \
					and not stack.is_empty():
				state["budget"] = budget
				return false
	state["budget"] = budget
	return true


static func _set_encoding_error(context: Dictionary, message: String) -> void:
	if str(context.get("error", "")) == "":
		context["error"] = message
		push_warning("Savestead: " + message)


static func _encode_value(v: Variant, depth: int, context: Dictionary, share_plain: bool) -> Variant:
	if depth > max_depth:
		if str(context.get("error", "")) == "":
			context["error"] = "data is nested too deeply to save (maximum %d levels)" % max_depth
			push_warning("Savestead: " + str(context["error"]) + ".")
		return null
	match typeof(v):
		TYPE_DICTIONARY:
			var src: Dictionary = v
			var shared := share_plain
			# Allocated lazily: a shared plain Dictionary returns as-is
			# and never needs the throwaway copy target.
			var d: Variant = {} if not shared else null
			for k in src:
				# keys are stored as-is, so an Object/Callable/
				# Signal/RID key would reach the provider unencoded.
				# the same held one level down — a Dictionary/Array
				# KEY containing an Object/Callable passed encode and
				# reached the provider raw. Plain keys (the overwhelming
				# case) are judged inline — depth <= max_depth already
				# holds here, so _key_is_savable's verdict for them is
				# exactly the type test below; container keys keep the
				# full walk.
				var kt := typeof(k)
				# Plain keys (String/int/...) sit below TYPE_RID in the
				# type enum; Object/Callable/Signal/RID and the container
				# keys sit at or above it (packed-array keys too, and those
				# are savable, as the explicit test judged them).
				if kt >= TYPE_RID and (kt == TYPE_OBJECT or kt == TYPE_CALLABLE or kt == TYPE_SIGNAL or kt == TYPE_RID \
						or ((kt == TYPE_DICTIONARY or kt == TYPE_ARRAY) and not _key_is_savable(k, depth))):
					_set_encoding_error(context, "unsupported %s dictionary key cannot be saved" % type_string(typeof(k)))
					return null
				var child: Variant = src[k]
				var child_type := typeof(child)
				var encoded_child: Variant
				# Containers and unsupported Objects/RIDs are >= TYPE_RID;
				# packed arrays are too and encode to themselves in the
				# recursive call (same depth guard, same result).
				if child_type >= TYPE_RID:
					encoded_child = _encode_value(child, depth + 1, context, share_plain)
					if context["error"] != "":
						return null
				elif depth + 1 > max_depth:
					# Plain values encode to themselves; only the depth
					# guard still applies (same error as the recursive path).
					if str(context.get("error", "")) == "":
						context["error"] = "data is nested too deeply to save (maximum %d levels)" % max_depth
						push_warning("Savestead: " + str(context["error"]) + ".")
					return null
				else:
					encoded_child = child
				if shared and not is_same(encoded_child, child):
					shared = false
					d = src.duplicate(false)
				if not shared:
					d[k] = encoded_child
			var has_marker: bool = src.has("__res") or src.has("__resobj") or src.has("__arr") or src.has("__dict") or src.has("__tdict")
			if shared:
				if not src.is_typed() and not has_marker:
					return src
				d = src.duplicate(false)  # typed/marker dicts still wrap below
			if src.is_typed() and _is_plain_builtin_type(src.get_typed_key_builtin()) and _is_plain_builtin_type(src.get_typed_value_builtin()):
				# Typed Dictionary[K, V]: remember K and V so the loaded value can be assigned back to a typed variable.
				return {"__tdict": d, "kt": src.get_typed_key_builtin(), "vt": src.get_typed_value_builtin()}
			if has_marker:
				return {"__dict": d}
			return d
		TYPE_ARRAY:
			var a: Array = v
			var shared_arr := share_plain and not a.is_typed()
			var items: Variant = [] if not shared_arr else null
			for idx in a.size():
				var item: Variant = a[idx]
				var item_type := typeof(item)
				var encoded_item: Variant
				if item_type >= TYPE_RID:
					encoded_item = _encode_value(item, depth + 1, context, share_plain)
					if context["error"] != "":
						return null
				elif depth + 1 > max_depth:
					if str(context.get("error", "")) == "":
						context["error"] = "data is nested too deeply to save (maximum %d levels)" % max_depth
						push_warning("Savestead: " + str(context["error"]) + ".")
					return null
				else:
					encoded_item = item
				if shared_arr and not is_same(encoded_item, item):
					shared_arr = false
					items = a.duplicate(false)
				if not shared_arr:
					if items.size() == a.size():
						items[idx] = encoded_item
					else:
						items.append(encoded_item)
			if shared_arr:
				return a
			if a.is_typed():
				var sc: Variant = a.get_typed_script()
				return {"__arr": items, "t": a.get_typed_builtin(), "c": str(a.get_typed_class_name()),
					"s": (sc as Script).resource_path if sc != null else ""}
			return items
		TYPE_OBJECT:
			if v == null:
				return null
			if not is_instance_valid(v):
				_set_encoding_error(context, "an invalid Object instance cannot be saved")
				return null
			if v is Resource:
				return _encode_resource_checked(v, depth, context, share_plain)
			_set_encoding_error(context, "unsupported %s value cannot be saved; save its id or path instead" % v.get_class())
			return null
		TYPE_CALLABLE, TYPE_SIGNAL, TYPE_RID:
			# these fell through to `return v` and encode
			# reported success, so the failure surfaced later as a
			# provider writing a meaningless Callable/Signal/RID
			# (or erroring) instead of a clear encode refusal.
			_set_encoding_error(context, "unsupported %s value cannot be saved; save its id or path instead" % type_string(typeof(v)))
			return null
	return v


## The reverse: stored form -> live value. Unknown or corrupt values return null instead of breaking the load.
## `reuse_input` decodes plain Dictionaries/Arrays IN PLACE instead
## of rebuilding the whole tree. A decoded save is a second full copy of the
## parsed file (storage.read -> decode -> migrator -> _dict -> restore
## held ~5-6 copies at once). The load transaction is the only caller that
## passes true, and only for `raw` fresh from storage.read / delta merge —
## a Dictionary nobody else holds — so mutating it is safe. The default
## (false) keeps the old copy semantics for every other caller and test.
## Begin a chunked decode (load_game_async spreads decode of the big
## sections across frames): resets the item-cap accounting exactly like
## a top-level decode() call, then decode_entry() decodes one section
## entry at a time under the SAME cap/depth guards. Main-thread only,
## like decode() — the counters are statics.
static func decode_begin() -> void:
	_decode_items = 0
	_decode_cap_warned = false
	_decode_depth_warned = false


## Account `n` container items a chunked decode walks past without a
## decode_entry() call (the envelope/section Dictionaries themselves),
## so the item cap total matches the recursive decode() exactly.
static func decode_add_items(n: int) -> void:
	# a negative n rewound the item cap, defeating the guard.
	_decode_items += maxi(n, 0)


## Decode one entry of a chunked decode begun with decode_begin().
## `depth` is the entry's depth in the whole save (states entry = 2,
## world_state.entities entry = 3), so the depth guard trips at exactly
## the same nesting as decode(). Never resets the item counter.
static func decode_entry(v: Variant, depth: int, reuse_input := false) -> Variant:
	return decode(v, depth, reuse_input)


## decode ONLY the named top-level keys of an encoded save envelope.
## Slot-info / sync-clock / cloud-compare callers used to decode() the
## whole save (every entity, every Resource reference loaded) to read
## timestamp/scene/sync/flags. This returns {key: decoded value} for the
## requested keys present in `raw`, plus a "present" Dictionary naming
## every top-level key (so scene/data presence can be judged without
## decoding either section). A marker-wrapped top level (__dict/__tdict)
## is unwrapped exactly as decode() does; any other marker top level is
## not an envelope and yields {}. Values decode at depth 1, so the depth
## guard trips at the same nesting as a whole-save decode.
static func decode_envelope(raw: Dictionary, keys: Array) -> Dictionary:
	var src: Dictionary = raw
	if src.has("__dict"):
		if typeof(src["__dict"]) != TYPE_DICTIONARY:
			return {}
		src = src["__dict"]
	elif src.has("__tdict"):
		if typeof(src["__tdict"]) != TYPE_DICTIONARY:
			return {}
		src = src["__tdict"]
	elif src.has("__res") or src.has("__resobj") or src.has("__arr"):
		return {}
	var present := {}
	for k in src:
		if typeof(k) == TYPE_STRING:
			present[k] = true
	var out := {"present": present}
	# Per-key decode() at depth 0 would reset the shared item-cap
	# accounting; preserve it so an envelope read can never disturb a
	# chunked decode's counters.
	var saved_items := _decode_items
	var saved_cap_warned := _decode_cap_warned
	var saved_depth_warned := _decode_depth_warned
	for key in keys:
		if typeof(key) != TYPE_STRING:
			continue
		var name: String = key
		if src.has(name):
			_decode_items = 0
			out[name] = decode(src[name], 1)
	_decode_items = saved_items
	_decode_cap_warned = saved_cap_warned
	_decode_depth_warned = saved_depth_warned
	return out


static func decode(v: Variant, depth := 0, reuse_input := false) -> Variant:
	depth = maxi(depth, 0)
	if depth == 0:
		_decode_items = 0
		_decode_cap_warned = false
		_decode_depth_warned = false
	_decode_items += 1
	if depth > max_depth or _decode_items > max_decode_items:
		# a tripped ITEM cap warns once per top-level
		# decode instead of silently nulling values (see _decode_cap_warned).
		# a tripped DEPTH cap warns once per
		# top-level decode too (see _decode_depth_warned) — over-deep data
		# is corrupt or forged, not a too-small limit, and there is no
		# setting to raise anymore, so the warning names the internal
		# limit instead of advising a raise.
		if _decode_items > max_decode_items and not _decode_cap_warned:
			_decode_cap_warned = true
			push_warning("Savestead: save data hit the internal decode limit (%d items); the rest of the save loaded as null. The limit covers 1,000,000 entities at the expected density — if the save is legitimate and larger, split world data across saves." % max_decode_items)
		if depth > max_depth and not _decode_depth_warned:
			_decode_depth_warned = true
			push_warning("Savestead: save data is nested deeper than the internal 32-level limit; the over-deep value loaded as null. Over-deep data is corrupt or forged, not a too-small limit.")
		return null
	match typeof(v):
		TYPE_DICTIONARY:
			var d: Dictionary = v
			if d.has("__res"):
				var path: String = d["__res"] if typeof(d["__res"]) == TYPE_STRING else ""
				if is_safe_resource_path(path) and ResourceLoader.exists(path):
					var resource := load(path) as Resource
					if resource == null:
						return null
					var attached_script := resource.get_script() as Script
					if attached_script != null:
						var script_path := str(attached_script.resource_path)
						if script_path == "" or not _allowed_resource_scripts.has(script_path):
							return null
					return resource
				return null
			if d.has("__resobj"):
				return _decode_resource_object(d, depth, reuse_input)  # props decode at depth+1 inside
			if d.has("__arr"):
				return _decode_typed_array(d, depth, reuse_input)  # items decode at depth+1 inside
			if d.has("__tdict"):
				return _decode_typed_dictionary(d, depth, reuse_input)
			if d.has("__dict"):
				if typeof(d["__dict"]) != TYPE_DICTIONARY:
					return {}
				return _decode_plain_dictionary(d["__dict"] as Dictionary, depth, reuse_input)
			# Plain Dictionary, decoded inline: scalar children decode to
			# themselves, so they only need the item count / cap / depth
			# accounting _decode_child() did — without a call per scalar.
			# Containers recurse. Counts and trip behaviour are identical.
			if reuse_input:
				for k in d:
					var child: Variant = d[k]
					var ct := typeof(child)
					if ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
						d[k] = decode(child, depth + 1, reuse_input)
					else:
						_decode_items += 1
						if depth + 1 > max_depth or _decode_items > max_decode_items:
							_note_decode_trip(depth + 1)
							d[k] = null
				return d
			var out := {}
			for k in d:
				var child: Variant = d[k]
				var ct := typeof(child)
				if ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
					out[k] = decode(child, depth + 1, reuse_input)
				else:
					_decode_items += 1
					if depth + 1 > max_depth or _decode_items > max_decode_items:
						_note_decode_trip(depth + 1)
						out[k] = null
					else:
						out[k] = child
			return out
		TYPE_ARRAY:
			var a: Array = v
			if reuse_input:
				for i in a.size():
					var child: Variant = a[i]
					var ct := typeof(child)
					if ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
						a[i] = decode(child, depth + 1, reuse_input)
					else:
						_decode_items += 1
						if depth + 1 > max_depth or _decode_items > max_decode_items:
							_note_decode_trip(depth + 1)
							a[i] = null
				return a
			var arr := []
			for child in a:
				var ct := typeof(child)
				if ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
					arr.append(decode(child, depth + 1, reuse_input))
				else:
					_decode_items += 1
					if depth + 1 > max_depth or _decode_items > max_decode_items:
						_note_decode_trip(depth + 1)
						arr.append(null)
					else:
						arr.append(child)
			return arr
	return v


# ====================== Sliced (stepper) encode/decode/copy ======================
## large-entity slicing. The recursive encode()/decode() walk a
## whole value in one call, so ONE entity/custom entry holding a huge
## nested Dictionary/Array used to blow the staged-save / async-load
## slice budget no matter how small the budget was. These steppers
## walk plain (untyped, non-marker) containers with an explicit stack
## and stop at a deadline, resumable next frame, producing exactly
## the recursive result (same depth guard, same share_plain identity,
## same decode item-cap accounting). typed/marker containers
## step entry by entry too (wrap/unwrap on frame completion).
## typed completion validation steps too, __resobj props
## encode/decode stepped, duplicate_step steps typed containers
## and deep-copies container keys. __res (one native load) and
## any single user callback remain one unit by nature.
## Main-thread use for decode (may load Resources), exactly
## like decode(); encode/copy steppers touch plain data only.
##
## Frame layout (Array, allocation-light): [src, out, keys, index,
## depth, shared, pending_key, size].

const LARGE_VALUE_THRESHOLD := 48


## Cheap size probe (bounded work): true when the value's TOTAL
## container work is large — any single container over `threshold`
## entries, or more than 4x threshold entries summed over the whole
## nested shape, at any depth. Small values keep the fast recursive
## path with no queue/stepper allocation at all.
## the old probe only looked two levels deep and gave up
## (returned false) after 512 grandchildren, so deep shapes
## ({a:{b:{c:[...10000]}}}), wide-but-shallow shapes (48x48x48
## small containers) and anything past the 512-check cap were
## judged small and encoded/decoded recursively in ONE slice —
## exactly the frame hitch the stepper exists to prevent. This
## probe walks iteratively with an explicit stack, counts entries
## (not just container sizes), and stops as soon as the count
## proves the value large, so its own work is bounded by the same
## budget it guards. A self-referential container cannot loop it:
## every visit spends from the bounded count. Typed containers are
## counted by size but not descended into (the stepper delegates
## them as one unit anyway); packed arrays count by size.
## True when `v` is a scripted Resource saved in the __resobj form
## (props walked on encode): its prop sizes are opaque to the size
## probe, so it always counts as large and routes to the stepped
## encode. A path Resource encodes as the O(1) __res marker and an
## invalid/unsupported Object errors in O(1); neither is large.
static func _is_resobj_form(v: Variant) -> bool:
	if not (v is Resource) or not is_instance_valid(v):
		return false
	var r := v as Resource
	if r.resource_path != "" and is_safe_resource_path(r.resource_path):
		return false
	var sc := r.get_script() as Script
	return sc != null and sc.resource_path != ""


static func is_large_value(v: Variant, threshold := LARGE_VALUE_THRESHOLD) -> bool:
	if _is_resobj_form(v):
		return true
	var t := typeof(v)
	if t != TYPE_DICTIONARY and t != TYPE_ARRAY:
		return false
	var limit := maxi(threshold, 1) * 4
	return _large_walk(v, threshold, limit, 0, 0) < 0


## Recursive form of the size probe: returns the running entry count,
## or -1 once the value is proven large. The verdict is the iterative
## probe's: every container's size and every packed array's size is
## added exactly once, any container over `threshold` is large, a
## scripted-Resource child/key is large, typed containers and
## container keys are descended into. All increments are positive, so
## crossing the limit in depth-first order proves the same total the
## stack order proved. Recursion is bounded by the budget itself:
## descending spends at least one entry per level, so at the default
## threshold the walk stops within ~200 levels even on a cyclic or
## pathologically deep value; the depth guard only fires for a huge
## caller-supplied threshold, where "large" (route to the stepper) is
## the safe verdict.
static func _large_walk(v: Variant, threshold: int, limit: int, spent: int, depth: int) -> int:
	if depth > 512:
		return -1
	var t := typeof(v)
	if t == TYPE_DICTIONARY:
		var d: Dictionary = v
		if d.size() > threshold:
			return -1
		spent += d.size()
		if spent > limit:
			return -1
		for k in d:
			var kt := typeof(k)
			if kt == TYPE_DICTIONARY or kt == TYPE_ARRAY:
				spent = _large_walk(k, threshold, limit, spent, depth + 1)
				if spent < 0:
					return -1
			elif kt == TYPE_OBJECT and _is_resobj_form(k):
				return -1
			var child: Variant = d[k]
			var ct := typeof(child)
			if ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
				spent = _large_walk(child, threshold, limit, spent, depth + 1)
				if spent < 0:
					return -1
			elif ct >= TYPE_PACKED_BYTE_ARRAY and ct <= TYPE_PACKED_VECTOR4_ARRAY:
				spent += _packed_size(child, ct)
				if spent > limit:
					return -1
			elif ct == TYPE_OBJECT and _is_resobj_form(child):
				return -1
		return spent
	var a: Array = v
	if a.size() > threshold:
		return -1
	spent += a.size()
	if spent > limit:
		return -1
	for child in a:
		var ct := typeof(child)
		if ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
			spent = _large_walk(child, threshold, limit, spent, depth + 1)
			if spent < 0:
				return -1
		elif ct >= TYPE_PACKED_BYTE_ARRAY and ct <= TYPE_PACKED_VECTOR4_ARRAY:
			spent += _packed_size(child, ct)
			if spent > limit:
				return -1
		elif ct == TYPE_OBJECT and _is_resobj_form(child):
			return -1
	return spent


static func _packed_size(v: Variant, t: int) -> int:
	match t:
		TYPE_PACKED_BYTE_ARRAY:
			return (v as PackedByteArray).size()
		TYPE_PACKED_INT32_ARRAY:
			return (v as PackedInt32Array).size()
		TYPE_PACKED_INT64_ARRAY:
			return (v as PackedInt64Array).size()
		TYPE_PACKED_FLOAT32_ARRAY:
			return (v as PackedFloat32Array).size()
		TYPE_PACKED_FLOAT64_ARRAY:
			return (v as PackedFloat64Array).size()
		TYPE_PACKED_STRING_ARRAY:
			return (v as PackedStringArray).size()
		TYPE_PACKED_VECTOR2_ARRAY:
			return (v as PackedVector2Array).size()
		TYPE_PACKED_VECTOR3_ARRAY:
			return (v as PackedVector3Array).size()
		TYPE_PACKED_COLOR_ARRAY:
			return (v as PackedColorArray).size()
		TYPE_PACKED_VECTOR4_ARRAY:
			return (v as PackedVector4Array).size()
	return 0


static func _is_plain_container(v: Variant) -> bool:
	var t := typeof(v)
	if t == TYPE_DICTIONARY:
		var d: Dictionary = v
		return not d.is_typed() and not _has_marker_key(d)
	if t == TYPE_ARRAY:
		return not (v as Array).is_typed()
	return false


## typed/marker containers step too. A frame's wrap (index 8)
## is {} for a plain container, or describes how the walked inner
## container is wrapped (encode) / unwrapped (decode) on
## completion — exactly the recursive _encode_value/decode result,
## without delegating the whole subtree to one recursive unit.
## Encode kinds: "tdict" (typed Dictionary), "dict" (marker-key
## Dictionary), "tarr" (typed Array), "copy" (typed Dictionary
## with non-plain-builtin types: recursive encode returns a plain
## Dictionary). Decode kinds: "udict"/"utdict"/"uarr" for the
## __dict/__tdict/__arr wrappers. __res/__resobj stay one unit
## (a Resource load), as do forged wrapper shapes.
static func _encode_wrap(v: Variant) -> Dictionary:
	if typeof(v) == TYPE_DICTIONARY:
		var d: Dictionary = v
		if d.is_typed() and _is_plain_builtin_type(d.get_typed_key_builtin()) \
				and _is_plain_builtin_type(d.get_typed_value_builtin()):
			return {"kind": "tdict", "kt": d.get_typed_key_builtin(),
				"vt": d.get_typed_value_builtin()}
		if _has_marker_key(d):
			return {"kind": "dict"}
		if d.is_typed():
			return {"kind": "copy"}
	elif typeof(v) == TYPE_ARRAY and (v as Array).is_typed():
		var a: Array = v
		var sc: Variant = a.get_typed_script()
		return {"kind": "tarr", "t": a.get_typed_builtin(),
			"c": str(a.get_typed_class_name()),
			"s": (sc as Script).resource_path if sc != null else ""}
	return {}


static func _decode_wrap(v: Variant) -> Dictionary:
	if typeof(v) != TYPE_DICTIONARY:
		return {}
	var d: Dictionary = v
	if d.has("__res"):
		return {"kind": "unit"}
	if d.has("__resobj"):
		# props walk stepped. Checks/instantiation resolve at
		# frame push (after the item-cap/depth gate, exactly where
		# recursive decode would reach them), never at wrap probe.
		var props: Variant = d.get("props", {})
		return {"kind": "uresobj_pending", "src": d,
				"inner": props if typeof(props) == TYPE_DICTIONARY else {}}
	if d.has("__arr"):
		if typeof(d["__arr"]) != TYPE_ARRAY:
			return {"kind": "unit"}
		return {"kind": "uarr", "inner": d["__arr"],
			"t": d.get("t", 0), "c": d.get("c", ""), "s": d.get("s", "")}
	if d.has("__tdict"):
		if typeof(d["__tdict"]) != TYPE_DICTIONARY:
			return {"kind": "unit"}
		return {"kind": "utdict", "inner": d["__tdict"],
			"kt": d.get("kt", TYPE_NIL), "vt": d.get("vt", TYPE_NIL)}
	if d.has("__dict"):
		if typeof(d["__dict"]) != TYPE_DICTIONARY:
			return {"kind": "unit"}
		return {"kind": "udict", "inner": d["__dict"]}
	return {}


## a scripted Resource (the __resobj form) steps its props;
## a path Resource (__res) and every refusal stay the recursive
## unit, exactly as _encode_resource_checked decides.
static func _encode_resource_wrap(v: Variant) -> Dictionary:
	if not (v is Resource) or not is_instance_valid(v):
		return {}
	var r := v as Resource
	if r.resource_path != "" and is_safe_resource_path(r.resource_path):
		return {}
	var sc := r.get_script() as Script
	if sc == null or sc.resource_path == "":
		return {}
	var props := {}
	for prop in r.get_property_list():
		if (int(prop["usage"]) & PROPERTY_USAGE_STORAGE) != 0 and (int(prop["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
			props[prop["name"]] = r.get(prop["name"])
	return {"kind": "resobj", "path": sc.resource_path, "props": props}


## resolve a pending __resobj frame: the same allow-list /
## script / base-class checks and instantiation as
## _decode_resource_object, plus the writable-prop set the
## stepped walk filters by. Any refusal resolves to obj = null
## and the props are never decoded, exactly as recursive.
static func _resolve_resobj_wrap(wrap: Dictionary) -> Dictionary:
	var d: Dictionary = wrap["src"]
	var resolved := {"kind": "uresobj", "obj": null, "writable": {}}
	var spath: String = d["__resobj"] if typeof(d["__resobj"]) == TYPE_STRING else ""
	if not _is_safe_resource_script_path(spath) or not ResourceLoader.exists(spath):
		return resolved
	if not _allowed_resource_scripts.has(spath):
		push_warning("Savestead: a save asked for the Resource type '%s' which is not registered; ignored. Register it with SaveManager.register_resource_type()." % spath)
		return resolved
	var script := load(spath) as Script
	if script == null:
		return resolved
	if not ClassDB.is_parent_class(script.get_instance_base_type(), "Resource"):
		return resolved
	var obj: Variant = script.new()
	if not (obj is Resource):
		return resolved
	var writable := {}
	for info in obj.get_property_list():
		var usage := int(info.get("usage", 0))
		if (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
			writable[str(info.get("name", ""))] = true
	resolved["obj"] = obj
	resolved["writable"] = writable
	return resolved


static func _step_frame(src: Variant, depth: int, shared: bool, reuse: bool, wrap := {}) -> Array:
	var is_dict := typeof(src) == TYPE_DICTIONARY
	var out: Variant
	if reuse:
		out = src
	elif is_dict:
		out = {}
	else:
		out = []
		(out as Array).resize((src as Array).size())
	return [src, out, (src as Dictionary).keys() if is_dict else null, 0, depth,
		shared, null, (src as Dictionary).size() if is_dict else (src as Array).size(), wrap]


static func _step_assign(frame: Array, key: Variant, original: Variant, encoded: Variant) -> void:
	if bool(frame[5]):  # share_plain and still identical so far
		if is_same(encoded, original):
			return
		frame[5] = false
		frame[1] = (frame[0] as Dictionary).duplicate(false) if typeof(frame[0]) == TYPE_DICTIONARY \
			else (frame[0] as Array).duplicate(false)
	var out: Variant = frame[1]
	if frame[2] != null:
		(out as Dictionary)[key] = encoded
	else:
		(out as Array)[int(key)] = encoded


## Begin a sliced encode. Step with encode_step() until it returns
## true, then read state["ok"] / state["value"] / state["error"] —
## the encode_checked() result shape.
static func encode_begin(v: Variant, depth := 0, share_plain := false) -> Dictionary:
	depth = maxi(depth, 0)
	var state := {"done": false, "ok": true, "error": "", "value": null,
		"stack": [], "slices": 0,
		"context": {"error": "", "share_plain": share_plain}}
	var wrap := _encode_wrap(v)
	if wrap.is_empty() and typeof(v) != TYPE_DICTIONARY and typeof(v) != TYPE_ARRAY:
		wrap = _encode_resource_wrap(v)
	if wrap.is_empty() and typeof(v) != TYPE_DICTIONARY and typeof(v) != TYPE_ARRAY:
		var result := encode_checked(v, depth, share_plain)
		state["done"] = true
		state["ok"] = bool(result.get("ok", false))
		state["value"] = result.get("value")
		state["error"] = str(result.get("error", ""))
		return state
	if depth > max_depth:
		var context: Dictionary = state["context"]
		context["error"] = "data is nested too deeply to save (maximum %d levels)" % max_depth
		push_warning("Savestead: " + str(context["error"]) + ".")
		state["done"] = true
		state["ok"] = false
		state["error"] = str(context["error"])
		return state
	# Wrap frames never share: the recursive result is a fresh
	# wrapper around a fresh inner container either way.
	var frame_src: Variant = wrap["props"] if str(wrap.get("kind", "")) == "resobj" else v
	(state["stack"] as Array).append(_step_frame(frame_src, depth,
			share_plain and wrap.is_empty(), false, wrap))
	return state


## Advance a sliced encode until `deadline_usec` (0 = run to
## completion). Returns true when finished. At least one entry is
## always processed, so a tiny budget cannot livelock.
static func encode_step(state: Dictionary, deadline_usec: int) -> bool:
	if bool(state.get("done", true)):
		return true
	state["slices"] = int(state.get("slices", 0)) + 1
	var stack: Array = state["stack"]
	var context: Dictionary = state["context"]
	var share_plain := bool(context.get("share_plain", false))
	var work := 0
	while not stack.is_empty():
		var frame: Array = stack[stack.size() - 1]
		var idx := int(frame[3])
		if idx < int(frame[7]):
			var src: Variant = frame[0]
			var key: Variant = (frame[2] as Array)[idx] if frame[2] != null else idx
			var child: Variant = (src as Dictionary)[key] if typeof(src) == TYPE_DICTIONARY else (src as Array)[idx]
			# dictionary keys are stored as-is, exactly as in
			# the recursive _encode_value — but the stepper never
			# validated them, so an Object/Callable/Signal/RID key
			# (or a container key holding one) in a plain
			# Dictionary reached the provider raw whenever the
			# sliced path took the value. Same check, same depth
			# (the Dictionary's own), same error as recursive.
			# a container key's check steps under the deadline
			# (its walk is O(key size)); scalar keys keep the O(1)
			# direct check. The frame index only advances once the
			# key is proven savable.
			if frame[2] != null and (typeof(key) == TYPE_DICTIONARY or typeof(key) == TYPE_ARRAY):
				var frame_wrap: Dictionary = frame[8]
				if not frame_wrap.has("key_check"):
					frame_wrap["key_check"] = _key_savable_begin(key, int(frame[4]))
				if not _key_savable_step(frame_wrap["key_check"], deadline_usec):
					return false
				var key_ok := bool((frame_wrap["key_check"] as Dictionary)["ok"])
				frame_wrap.erase("key_check")
				if not key_ok:
					_set_encoding_error(context, "unsupported %s dictionary key cannot be saved" % type_string(typeof(key)))
					state["done"] = true
					state["ok"] = false
					state["error"] = str(context["error"])
					return true
			elif frame[2] != null and typeof(key) >= TYPE_RID and (typeof(key) == TYPE_OBJECT \
					or typeof(key) == TYPE_CALLABLE or typeof(key) == TYPE_SIGNAL or typeof(key) == TYPE_RID):
				# Plain/packed keys are savable exactly as _key_is_savable
				# judged them (frame depth never exceeds max_depth: begin
				# and every frame push check it), so only the four
				# unsupported key types refuse here.
				_set_encoding_error(context, "unsupported %s dictionary key cannot be saved" % type_string(typeof(key)))
				state["done"] = true
				state["ok"] = false
				state["error"] = str(context["error"])
				return true
			frame[3] = idx + 1
			var child_type := typeof(child)
			# A plain scalar encodes to itself; only the depth guard
			# applies, and an over-deep scalar falls through to the
			# recursive unit below for the exact error. Containers:
			# _encode_wrap returning {} IS the plain-container verdict
			# (typed/marker containers all produce a wrap), so no
			# _is_plain_container marker rescan per entry.
			var child_wrap := {}
			if child_type == TYPE_DICTIONARY or child_type == TYPE_ARRAY:
				child_wrap = _encode_wrap(child)
			elif child_type == TYPE_OBJECT:
				child_wrap = _encode_resource_wrap(child)
			if child_type < TYPE_RID and int(frame[4]) + 1 <= max_depth:
				_step_assign(frame, key, child, child)
			elif child_type == TYPE_DICTIONARY or child_type == TYPE_ARRAY \
					or not child_wrap.is_empty():
				if int(frame[4]) + 1 > max_depth:
					if str(context.get("error", "")) == "":
						context["error"] = "data is nested too deeply to save (maximum %d levels)" % max_depth
						push_warning("Savestead: " + str(context["error"]) + ".")
					state["done"] = true
					state["ok"] = false
					state["error"] = str(context["error"])
					return true
				frame[6] = key
				var child_src: Variant = child_wrap["props"] if str(child_wrap.get("kind", "")) == "resobj" else child
				stack.append(_step_frame(child_src, int(frame[4]) + 1,
						share_plain and child_wrap.is_empty(), false, child_wrap))
			else:
				var encoded: Variant = _encode_value(child, int(frame[4]) + 1, context, share_plain)
				if str(context.get("error", "")) != "":
					state["done"] = true
					state["ok"] = false
					state["error"] = str(context["error"])
					return true
				_step_assign(frame, key, child, encoded)
			work += 1
			if work >= 64:
				work = 0
				if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec:
					return false
		else:
			var result: Variant = _encode_frame_result(frame)
			stack.pop_back()
			if stack.is_empty():
				state["done"] = true
				state["value"] = result
				return true
			var parent: Array = stack[stack.size() - 1]
			_step_assign(parent, parent[6], frame[0], result)
			work += 1
			if work >= 64:
				work = 0
				if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec:
					return false
	return true


static func _encode_frame_result(frame: Array) -> Variant:
	var wrap: Dictionary = frame[8]
	if wrap.is_empty():
		return frame[0] if bool(frame[5]) else frame[1]
	match str(wrap.get("kind", "")):
		"tdict":
			return {"__tdict": frame[1], "kt": wrap["kt"], "vt": wrap["vt"]}
		"dict":
			return {"__dict": frame[1]}
		"tarr":
			return {"__arr": frame[1], "t": wrap["t"], "c": wrap["c"], "s": wrap["s"]}
		"resobj":
			return {"__resobj": wrap["path"], "props": frame[1]}
	return frame[1]  # "copy": plain Dictionary, as recursive encode


static func _note_decode_trip(depth: int) -> void:
	if _decode_items > max_decode_items and not _decode_cap_warned:
		_decode_cap_warned = true
		push_warning("Savestead: save data hit the internal decode limit (%d items); the rest of the save loaded as null. The limit covers 1,000,000 entities at the expected density — if the save is legitimate and larger, split world data across saves." % max_decode_items)
	if depth > max_depth and not _decode_depth_warned:
		_decode_depth_warned = true
		push_warning("Savestead: save data is nested deeper than the internal 32-level limit; the over-deep value loaded as null. Over-deep data is corrupt or forged, not a too-small limit.")


## Begin a sliced decode of one entry inside a chunked decode begun
## with decode_begin() (item-cap accounting is shared and identical
## to decode_entry()). Step until true, then read state["value"].
static func decode_begin_value(v: Variant, depth: int, reuse_input := false) -> Dictionary:
	depth = maxi(depth, 0)
	var state := {"done": false, "value": null, "stack": [], "slices": 0,
		"reuse": reuse_input}
	var wrap := _decode_wrap(v)
	var v_type := typeof(v)
	var plain := wrap.is_empty() and (v_type == TYPE_DICTIONARY or v_type == TYPE_ARRAY) \
			and not ((v as Dictionary).is_typed() if v_type == TYPE_DICTIONARY else (v as Array).is_typed())
	if not plain and (wrap.is_empty() or str(wrap.get("kind", "")) == "unit"):
		state["done"] = true
		state["value"] = decode(v, depth, reuse_input)
		return state
	_decode_items += 1
	if depth > max_depth or _decode_items > max_decode_items:
		_note_decode_trip(depth)
		state["done"] = true
		return state
	# The frame walks the wrapper's inner container at the
	# wrapper's own depth: recursive decode counts the wrapper
	# once and decodes inner children at depth + 1, exactly this.
	var inner: Variant = wrap["inner"] if not wrap.is_empty() else v
	if str(wrap.get("kind", "")) == "uresobj_pending":
		wrap = _resolve_resobj_wrap(wrap)
	(state["stack"] as Array).append(_step_frame(inner, depth, false, reuse_input, wrap))
	return state


static func decode_step(state: Dictionary, deadline_usec: int) -> bool:
	if bool(state.get("done", true)):
		return true
	state["slices"] = int(state.get("slices", 0)) + 1
	var stack: Array = state["stack"]
	var reuse := bool(state.get("reuse", false))
	var work := 0
	while not stack.is_empty():
		var frame: Array = stack[stack.size() - 1]
		var idx := int(frame[3])
		if idx < int(frame[7]):
			var src: Variant = frame[0]
			var key: Variant = (frame[2] as Array)[idx] if frame[2] != null else idx
			var child: Variant = (src as Dictionary)[key] if typeof(src) == TYPE_DICTIONARY else (src as Array)[idx]
			frame[3] = idx + 1
			var frame_wrap: Dictionary = frame[8]
			if not frame_wrap.is_empty() and str(frame_wrap.get("kind", "")) == "uresobj" \
					and (typeof(key) != TYPE_STRING or not (frame_wrap["writable"] as Dictionary).has(key)):
				# non-writable props are never decoded (no
				# item-cap charge, no Resource load), exactly as
				# _decode_resource_object; only the filter walk
				# itself is spread across slices.
				work += 1
				if work >= 64:
					work = 0
					if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec:
						return false
				continue
			var child_type := typeof(child)
			var child_wrap := _decode_wrap(child) if child_type == TYPE_DICTIONARY else {}
			var stepped := false
			if child_type == TYPE_DICTIONARY or child_type == TYPE_ARRAY:
				stepped = (not child_wrap.is_empty() and str(child_wrap.get("kind", "")) != "unit") \
						or (child_wrap.is_empty() and not ((child as Dictionary).is_typed() if child_type == TYPE_DICTIONARY else (child as Array).is_typed()))
			if stepped:
				_decode_items += 1
				var child_depth := int(frame[4]) + 1
				if child_depth > max_depth or _decode_items > max_decode_items:
					_note_decode_trip(child_depth)
					_step_assign(frame, key, child, null)
				else:
					frame[6] = key
					var child_inner: Variant = child_wrap["inner"] if not child_wrap.is_empty() else child
					if str(child_wrap.get("kind", "")) == "uresobj_pending":
						child_wrap = _resolve_resobj_wrap(child_wrap)
					stack.append(_step_frame(child_inner, child_depth, false, reuse, child_wrap))
			elif child_type == TYPE_DICTIONARY or child_type == TYPE_ARRAY:
				# __res, a forged wrapper, or a typed container: recursive unit.
				_step_assign(frame, key, child, decode(child, int(frame[4]) + 1, reuse))
			else:
				# Plain scalar: _decode_child's accounting inline, no call.
				_decode_items += 1
				if int(frame[4]) + 1 > max_depth or _decode_items > max_decode_items:
					_note_decode_trip(int(frame[4]) + 1)
					_step_assign(frame, key, child, null)
				else:
					_step_assign(frame, key, child, child)
			work += 1
			if work >= 64:
				work = 0
				if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec:
					return false
		else:
			# typed completion validation is its own stepped
			# phase under the same deadline — it used to re-walk
			# every entry in the final slice as one unit.
			var done_wrap: Dictionary = frame[8]
			if str(done_wrap.get("kind", "")) in ["utdict", "uarr"] \
					and not bool(done_wrap.get("validated", false)):
				if not _decode_validate_chunk(frame, deadline_usec):
					return false
			var result: Variant = _decode_frame_result(frame)
			stack.pop_back()
			if stack.is_empty():
				state["done"] = true
				state["value"] = result
				return true
			var parent: Array = stack[stack.size() - 1]
			_step_assign(parent, parent[6], frame[0], result)
			work += 1
			if work >= 64:
				work = 0
				if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec:
					return false
	return true


static func _decode_frame_result(frame: Array) -> Variant:
	var wrap: Dictionary = frame[8]
	if wrap.is_empty():
		return frame[1]
	match str(wrap.get("kind", "")):
		"utdict":
			if bool(wrap.get("mismatch", true)):
				return frame[1]
			return Dictionary(wrap["fixed"], int(wrap["kt"]), &"", null,
					int(wrap["vt"]), &"", null)
		"uarr":
			if bool(wrap.get("mismatch", true)):
				return frame[1]
			return Array(frame[1], int(wrap["elem_type"]),
					StringName(str(wrap["elem_class"])), wrap.get("tscript"))
		"uresobj":
			var obj: Variant = wrap.get("obj")
			if obj == null:
				return null
			var writable: Dictionary = wrap["writable"]
			for k in frame[1]:
				if typeof(k) == TYPE_STRING and writable.has(k):
					obj.set(k, (frame[1] as Dictionary)[k])
			return obj
	return frame[1]  # "udict": the decoded inner Dictionary


## one chunk of typed completion validation for a finished
## utdict/uarr frame. Returns true when validation is complete
## (wrap["validated"], wrap["mismatch"] set); false when the
## deadline cut it — the frame stays on the stack and resumes.
## Semantics are _typed_dict_from_plain / _typed_array_from_items
## exactly, including int->float conversion before a later
## mismatch and the plain fallback on any mismatch.
static func _decode_validate_chunk(frame: Array, deadline_usec: int) -> bool:
	var wrap: Dictionary = frame[8]
	if not wrap.has("vidx"):
		wrap["vidx"] = 0
		wrap["mismatch"] = false
		if str(wrap["kind"]) == "utdict":
			var kt_raw: Variant = wrap.get("kt", TYPE_NIL)
			var vt_raw: Variant = wrap.get("vt", TYPE_NIL)
			if typeof(kt_raw) != TYPE_INT or typeof(vt_raw) != TYPE_INT \
					or not _is_plain_builtin_type(int(kt_raw)) \
					or not _is_plain_builtin_type(int(vt_raw)):
				wrap["mismatch"] = true
				wrap["validated"] = true
				return true
			wrap["kt"] = int(kt_raw)
			wrap["vt"] = int(vt_raw)
			wrap["vkeys"] = (frame[1] as Dictionary).keys()
			wrap["fixed"] = {}
		else:
			var pre := _typed_array_precheck(wrap.get("t", 0),
					wrap.get("c", ""), wrap.get("s", ""))
			if not bool(pre.get("ok", false)):
				wrap["mismatch"] = true
				wrap["validated"] = true
				return true
			wrap["elem_type"] = int(pre["elem_type"])
			wrap["elem_class"] = str(pre["elem_class"])
			wrap["tscript"] = pre.get("tscript")
	var plain: Variant = frame[1]
	var total := (plain as Dictionary).size() if typeof(plain) == TYPE_DICTIONARY else (plain as Array).size()
	var i := int(wrap["vidx"])
	var work := 0
	while i < total:
		if str(wrap["kind"]) == "utdict":
			var k: Variant = (wrap["vkeys"] as Array)[i]
			var value: Variant = (plain as Dictionary)[k]
			if int(wrap["kt"]) != TYPE_NIL and typeof(k) != int(wrap["kt"]):
				wrap["mismatch"] = true
				break
			if int(wrap["vt"]) == TYPE_FLOAT and typeof(value) == TYPE_INT:
				value = float(value)
			if int(wrap["vt"]) != TYPE_NIL and typeof(value) != int(wrap["vt"]):
				wrap["mismatch"] = true
				break
			(wrap["fixed"] as Dictionary)[k] = value
		else:
			var item: Variant = (plain as Array)[i]
			var elem_type := int(wrap["elem_type"])
			if elem_type != TYPE_NIL:
				if elem_type == TYPE_FLOAT and typeof(item) == TYPE_INT:
					(plain as Array)[i] = float(item)
				elif typeof(item) != elem_type:
					if not (elem_type == TYPE_OBJECT and item == null):
						wrap["mismatch"] = true
						break
				elif elem_type == TYPE_OBJECT and item != null:
					if str(wrap["elem_class"]) != "" and not (item as Object).is_class(str(wrap["elem_class"])):
						wrap["mismatch"] = true
						break
					if wrap.get("tscript") != null and not _script_is_or_extends(item, wrap["tscript"]):
						wrap["mismatch"] = true
						break
		i += 1
		work += 1
		if work >= 64:
			work = 0
			if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec and i < total:
				wrap["vidx"] = i
				return false
	wrap["vidx"] = i
	wrap["validated"] = true
	return true


## Begin a sliced deep copy (duplicate(true) semantics for plain
## containers; every other value, Objects included, is shared —
## exactly what Dictionary.duplicate(true) does). Used to detach a
## large user section across frames instead of one deep-copy hitch.
## typed containers step too; the typed metadata rides the
## frame wrap and the native typed construction happens once at
## completion over the already-deep-copied plain entries.
## with duplicate_resources, Resources inside the containers
## are deep-copied too (Resource.duplicate(true), sub-Resources
## included) instead of shared — the rollback snapshot's unsafe
## fallback used duplicate(true), so mutating a live Resource
## after capture corrupted the snapshot. A memo keyed by instance
## id keeps one copy per Resource, so sharing topology inside the
## copy is preserved. Other Objects/Callables/RIDs still share:
## they cannot be duplicated. Default off: every other caller
## keeps exact duplicate(true) semantics.
static func _duplicate_wrap(v: Variant) -> Dictionary:
	if typeof(v) == TYPE_DICTIONARY and (v as Dictionary).is_typed():
		var d: Dictionary = v
		return {"kind": "dup_tdict",
				"kt": d.get_typed_key_builtin(), "kc": d.get_typed_key_class_name(),
				"ks": d.get_typed_key_script(),
				"vt": d.get_typed_value_builtin(), "vc": d.get_typed_value_class_name(),
				"vs": d.get_typed_value_script()}
	if typeof(v) == TYPE_ARRAY and (v as Array).is_typed():
		var a: Array = v
		return {"kind": "dup_tarr", "t": a.get_typed_builtin(),
				"c": a.get_typed_class_name(), "s": a.get_typed_script()}
	return {}


static func _duplicate_resource(res: Resource, memo: Dictionary) -> Resource:
	var id := res.get_instance_id()
	if memo.has(id):
		return memo[id]
	var copy: Resource = res.duplicate(true)
	memo[id] = copy
	return copy


static func duplicate_begin(v: Variant, duplicate_resources := false) -> Dictionary:
	var state := {"done": false, "value": null, "stack": [], "slices": 0,
			"dup_res": duplicate_resources, "res_memo": {}}
	if typeof(v) != TYPE_DICTIONARY and typeof(v) != TYPE_ARRAY:
		state["done"] = true
		state["value"] = _duplicate_resource(v, state["res_memo"]) \
				if duplicate_resources and v is Resource else v
		return state
	(state["stack"] as Array).append(_step_frame(v, 0, false, false, _duplicate_wrap(v)))
	return state


static func duplicate_step(state: Dictionary, deadline_usec: int) -> bool:
	if bool(state.get("done", true)):
		return true
	state["slices"] = int(state.get("slices", 0)) + 1
	var stack: Array = state["stack"]
	var dup_res := bool(state.get("dup_res", false))
	var res_memo: Dictionary = state["res_memo"]
	var work := 0
	while not stack.is_empty():
		var frame: Array = stack[stack.size() - 1]
		var idx := int(frame[3])
		if idx < int(frame[7]):
			var src: Variant = frame[0]
			var key: Variant = (frame[2] as Array)[idx] if frame[2] != null else idx
			# container KEYS deep-copy too (duplicate(true)
			# does); they used to be shared, so mutating an
			# original container key corrupted the detached copy.
			# The key copy is its own stepped sub-state.
			var assign_key: Variant = key
			if dup_res and key is Resource:
				assign_key = _duplicate_resource(key, res_memo)
			elif frame[2] != null and \
					(typeof(key) == TYPE_DICTIONARY or typeof(key) == TYPE_ARRAY):
				var frame_wrap: Dictionary = frame[8]
				if not frame_wrap.has("key_state"):
					frame_wrap["key_state"] = duplicate_begin(key, dup_res)
					(frame_wrap["key_state"] as Dictionary)["res_memo"] = res_memo
				var key_state: Dictionary = frame_wrap["key_state"]
				if not duplicate_step(key_state, deadline_usec):
					return false
				assign_key = key_state["value"]
				frame_wrap.erase("key_state")
			var child: Variant = (src as Dictionary)[key] if typeof(src) == TYPE_DICTIONARY else (src as Array)[idx]
			frame[3] = idx + 1
			var ct := typeof(child)
			if (ct == TYPE_DICTIONARY or ct == TYPE_ARRAY) and stack.size() < 256:
				frame[6] = assign_key
				var child_wrap := _duplicate_wrap(child) if ((child as Dictionary).is_typed() \
						if ct == TYPE_DICTIONARY else (child as Array).is_typed()) else {}
				stack.append(_step_frame(child, int(frame[4]) + 1, false, false, child_wrap))
			elif ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
				# Past the stepper depth cap: one C++ duplicate(true),
				# except the Resource-detaching copy, which runs a
				# fresh stepper synchronously (its depth restarts, so
				# pathological nesting adds one GDScript frame per 256
				# levels, never a stack overflow) sharing the memo.
				if dup_res:
					var sub := duplicate_begin(child, true)
					sub["res_memo"] = res_memo
					while not duplicate_step(sub, 0):
						pass
					_step_assign(frame, assign_key, child, sub["value"])
				elif ct == TYPE_DICTIONARY:
					_step_assign(frame, assign_key, child, (child as Dictionary).duplicate(true))
				else:
					_step_assign(frame, assign_key, child, (child as Array).duplicate(true))
			elif dup_res and child is Resource:
				_step_assign(frame, assign_key, child,
						_duplicate_resource(child, res_memo))
			elif frame[2] != null:
				(frame[1] as Dictionary)[assign_key] = child
			else:
				(frame[1] as Array)[int(assign_key)] = child
			work += 1
			if work >= 64:
				work = 0
				if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec:
					return false
		else:
			var result: Variant = _duplicate_frame_result(frame)
			stack.pop_back()
			if stack.is_empty():
				state["done"] = true
				state["value"] = result
				return true
			var parent: Array = stack[stack.size() - 1]
			_step_assign(parent, parent[6], frame[0], result)
			work += 1
			if work >= 64:
				work = 0
				if deadline_usec > 0 and Time.get_ticks_usec() >= deadline_usec:
					return false
	return true


## Synchronous deep copy with Resources detached : the
## duplicate_step machinery run to completion in one call. The
## sync rollback snapshot used Dictionary.duplicate(true), which
## shares Resources; this is its drop-in replacement there.
static func duplicate_with_resources(v: Variant) -> Variant:
	var state := duplicate_begin(v, true)
	while not duplicate_step(state, 0):
		pass
	return state["value"]


static func _duplicate_frame_result(frame: Array) -> Variant:
	var wrap: Dictionary = frame[8]
	match str(wrap.get("kind", "")):
		"dup_tdict":
			return Dictionary(frame[1], int(wrap["kt"]), wrap["kc"], wrap["ks"],
					int(wrap["vt"]), wrap["vc"], wrap["vs"])
		"dup_tarr":
			return Array(frame[1], int(wrap["t"]), wrap["c"], wrap["s"])
	return frame[1]


## True when the type can be stored as a typed Dictionary key/value: Variant (untyped, TYPE_NIL) or
## any built-in type except Object (Object-typed containers keep the older untyped behaviour).
static func _is_plain_builtin_type(t: int) -> bool:
	return t >= 0 and t < TYPE_MAX and t != TYPE_OBJECT


static func _has_marker_key(d: Dictionary) -> bool:
	return d.has("__res") or d.has("__resobj") or d.has("__arr") \
			or d.has("__dict") or d.has("__tdict")


## Decodes the entries of a user Dictionary without looking for marker keys at this level.
## With `reuse`, the entries are decoded back into the same Dictionary
## (assigning existing keys during iteration is safe); otherwise a fresh one
## is built, as before.
## Decode one child value. Plain values decode to themselves, so they
## skip the recursive call — but the item count, the item cap and the
## depth guard apply exactly as in decode() (a tripped cap still nulls
## the value and warns once). Containers/objects take the full path.
static func _decode_child(v: Variant, depth: int, reuse: bool) -> Variant:
	var t := typeof(v)
	if t == TYPE_DICTIONARY or t == TYPE_ARRAY:
		return decode(v, depth, reuse)
	_decode_items += 1
	if depth > max_depth or _decode_items > max_decode_items:
		if _decode_items > max_decode_items and not _decode_cap_warned:
			_decode_cap_warned = true
			push_warning("Savestead: save data hit the internal decode limit (%d items); the rest of the save loaded as null. The limit covers 1,000,000 entities at the expected density — if the save is legitimate and larger, split world data across saves." % max_decode_items)
		if depth > max_depth and not _decode_depth_warned:
			_decode_depth_warned = true
			push_warning("Savestead: save data is nested deeper than the internal 32-level limit; the over-deep value loaded as null. Over-deep data is corrupt or forged, not a too-small limit.")
		return null
	return v


static func _decode_plain_dictionary(d: Dictionary, depth: int, reuse := false) -> Dictionary:
	if reuse:
		for k in d:
			var child: Variant = d[k]
			var ct := typeof(child)
			if ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
				d[k] = decode(child, depth + 1, reuse)
			else:
				_decode_items += 1
				if depth + 1 > max_depth or _decode_items > max_decode_items:
					_note_decode_trip(depth + 1)
					d[k] = null
		return d
	var out := {}
	for k in d:
		var child: Variant = d[k]
		var ct := typeof(child)
		if ct == TYPE_DICTIONARY or ct == TYPE_ARRAY:
			out[k] = decode(child, depth + 1, reuse)
		else:
			_decode_items += 1
			if depth + 1 > max_depth or _decode_items > max_decode_items:
				_note_decode_trip(depth + 1)
				out[k] = null
			else:
				out[k] = child
	return out


## Rebuilds a Dictionary[K, V]. If the stored entries do not match the stored types (corrupt or edited
## file) the plain Dictionary is returned instead, so a bad save can never raise an engine error.
static func _decode_typed_dictionary(d: Dictionary, depth: int, reuse := false) -> Dictionary:
	if typeof(d["__tdict"]) != TYPE_DICTIONARY:
		return {}
	var plain := _decode_plain_dictionary(d["__tdict"] as Dictionary, depth, reuse)
	return _typed_dict_from_plain(plain, d.get("kt", TYPE_NIL), d.get("vt", TYPE_NIL))


## Typed-Dictionary construction from already-decoded entries,
## shared by the recursive decode and the stepper completion.
static func _typed_dict_from_plain(plain: Dictionary, kt_raw: Variant, vt_raw: Variant) -> Dictionary:
	# int({}) on a forged kt/vt aborted decode with a SCRIPT
	# ERROR; fractional/bool types truncated silently. Only the
	# exact ints encode writes are honoured.
	if typeof(kt_raw) != TYPE_INT or typeof(vt_raw) != TYPE_INT:
		return plain
	var key_type := int(kt_raw)
	var value_type := int(vt_raw)
	if not _is_plain_builtin_type(key_type) or not _is_plain_builtin_type(value_type):
		return plain
	var fixed := {}
	for k in plain:
		var value: Variant = plain[k]
		if key_type != TYPE_NIL and typeof(k) != key_type:
			return plain
		if value_type == TYPE_FLOAT and typeof(value) == TYPE_INT:
			value = float(value)
		if value_type != TYPE_NIL and typeof(value) != value_type:
			return plain
		fixed[k] = value
	return Dictionary(fixed, key_type, &"", null, value_type, &"", null)


static func _encode_resource_checked(r: Resource, depth: int, context: Dictionary, share_plain: bool) -> Variant:
	var path := r.resource_path
	# a user:// / absolute / script path encoded as __res
	# reported success, then decode refused it and the value loaded
	# as null — silent data loss. Only a path decode accepts is
	# written as a reference; anything else falls through to the
	# script+props form, or a loud encode error.
	if path != "" and is_safe_resource_path(path):
		return {"__res": path}
	var sc := r.get_script() as Script
	if sc != null and sc.resource_path != "":
		var props := {}
		for p in r.get_property_list():
			if (int(p["usage"]) & PROPERTY_USAGE_STORAGE) != 0 and (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
				props[p["name"]] = _encode_value(r.get(p["name"]), depth + 1, context, share_plain)
				if context["error"] != "":
					return null
		return {"__resobj": sc.resource_path, "props": props}
	_set_encoding_error(context, "Resource cannot be saved because it has neither a file path nor a script resource path")
	return null


static func _decode_resource_object(d: Dictionary, depth := 1, reuse := false) -> Variant:
	var spath: String = d["__resobj"] if typeof(d["__resobj"]) == TYPE_STRING else ""
	if not _is_safe_resource_script_path(spath) or not ResourceLoader.exists(spath):
		return null
	if not _allowed_resource_scripts.has(spath):
		push_warning("Savestead: a save asked for the Resource type '%s' which is not registered; ignored. Register it with SaveManager.register_resource_type()." % spath)
		return null
	var script := load(spath) as Script
	if script == null:
		return null
	if not ClassDB.is_parent_class(script.get_instance_base_type(), "Resource"):
		return null
	var obj: Variant = script.new()
	if obj is Resource:
		var props_value: Variant = d.get("props", {})
		if typeof(props_value) != TYPE_DICTIONARY:
			return obj
		var props: Dictionary = props_value
		# only the properties encode actually writes (storage
		# script variables) may be set back. "exists on the object"
		# also admitted "script", "resource_path" and every engine
		# property — a forged save could re-script the instance or
		# point it at another file. Container keys are refused by
		# type instead of str()-ed whole.
		var writable := {}
		for info in obj.get_property_list():
			var usage := int(info.get("usage", 0))
			# Script variables only (a plain `var hp` carries
			# SCRIPT_VARIABLE without STORAGE in Godot 4).
			if (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
				writable[str(info.get("name", ""))] = true
		for k in props:
			if typeof(k) == TYPE_STRING and writable.has(k):
				obj.set(k, decode(props[k], depth + 1, reuse))
		return obj
	return null


static func _decode_typed_array(d: Dictionary, depth := 1, reuse := false) -> Array:
	var items := []
	if typeof(d["__arr"]) != TYPE_ARRAY:
		return items
	if reuse:
		# Decode the stored items back into the same Array (index assignment
		# keeps the length; the typed-Array construction below may still wrap
		# them in a fresh typed Array, as before).
		items = d["__arr"]
		for i in range(items.size()):
			items[i] = decode(items[i], depth + 1, reuse)
	else:
		for x in (d["__arr"] as Array):
			items.append(decode(x, depth + 1, reuse))
	return _typed_array_from_items(items, d.get("t", 0), d.get("c", ""), d.get("s", ""))


## Typed-Array construction from already-decoded items, shared by
## the recursive decode and the stepper completion.
## Forged t/c/s prechecks for a typed Array, shared by the
## recursive decode and the stepped completion validation.
## {ok: false} means: return the plain items.
static func _typed_array_precheck(t_raw: Variant, c_raw: Variant, s_raw: Variant) -> Dictionary:
	# int({})/str(container) on forged t/c/s aborted decode
	# or stringified the container; only encode's exact types pass.
	if typeof(t_raw) != TYPE_INT or typeof(c_raw) != TYPE_STRING \
			or typeof(s_raw) != TYPE_STRING:
		return {"ok": false}
	var sp := str(s_raw)
	var tscript: Variant = null
	var elem_type := int(t_raw)
	var elem_class := str(c_raw)
	if elem_class.length() > 128 or sp.length() > 1024:
		return {"ok": false}
	if elem_type < 0 or elem_type >= TYPE_MAX:
		return {"ok": false}
	if sp != "":
		# Script paths use the script-specific validator. The generic Resource
		# path validator intentionally rejects script extensions.
		if elem_type != TYPE_OBJECT or not _allowed_resource_scripts.has(sp) or not _is_safe_resource_script_path(sp) or not ResourceLoader.exists(sp):
			return {"ok": false}
		tscript = load(sp) as Script
		if tscript == null or str(tscript.resource_path) != sp:
			return {"ok": false}
		var base_type: String = tscript.get_instance_base_type()
		if base_type != "Resource" and not ClassDB.is_parent_class(base_type, "Resource"):
			return {"ok": false}
		var probe: Variant = tscript.new()
		if not (probe is Resource):
			return {"ok": false}
		if elem_class != "" and ClassDB.class_exists(elem_class) and not ClassDB.is_parent_class(base_type, elem_class) and base_type != elem_class:
			return {"ok": false}
	elif elem_type == TYPE_OBJECT and (elem_class == "" or not ClassDB.class_exists(elem_class)):
		return {"ok": false}
	return {"ok": true, "elem_type": elem_type,
			"elem_class": elem_class, "tscript": tscript}


static func _typed_array_from_items(items: Array, t_raw: Variant, c_raw: Variant, s_raw: Variant) -> Array:
	var pre := _typed_array_precheck(t_raw, c_raw, s_raw)
	if not bool(pre.get("ok", false)):
		return items
	var tscript: Variant = pre.get("tscript")
	var elem_type := int(pre["elem_type"])
	var elem_class := str(pre["elem_class"])
	# validate element types before the typed construction, like
	# _decode_typed_dictionary already does. Array(items, TYPE_INT)
	# over ["x"] printed an engine ERROR ("Unable to convert array
	# index 0") and returned an EMPTY typed array — a corrupt or
	# hand-edited save lost the whole value and spammed the log
	# instead of loading the plain values. Mismatch now returns the
	# plain Array, exactly as a typed Dictionary mismatch does.
	# int elements in a float array still convert (JSON round-trips
	# whole floats as ints); every other type must match exactly.
	if elem_type != TYPE_NIL:
		for i in items.size():
			var item: Variant = items[i]
			if elem_type == TYPE_FLOAT and typeof(item) == TYPE_INT:
				items[i] = float(item)
				continue
			if typeof(item) != elem_type:
				# null is a legal element of an Object-typed array.
				if not (elem_type == TYPE_OBJECT and item == null):
					return items
			elif elem_type == TYPE_OBJECT and item != null:
				if elem_class != "" and not (item as Object).is_class(elem_class):
					return items
				if tscript != null and not _script_is_or_extends(item, tscript):
					return items
	return Array(items, elem_type, StringName(elem_class), tscript)


## True when `obj`'s script is `script` or inherits from it.
static func _script_is_or_extends(obj: Variant, script: Variant) -> bool:
	var current: Variant = (obj as Object).get_script()
	while current != null:
		if current == script:
			return true
		current = (current as Script).get_base_script()
	return false
