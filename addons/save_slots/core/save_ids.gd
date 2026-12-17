@tool
extends RefCounted
## Stable UUID v4 identity service for persistent nodes and spawned objects.
##
## Duplicate UUIDs (a node duplicated in the editor or duplicate() at
## runtime copies the `uuid` field verbatim) are AUTO-FIXED, never a save
## error: the first live claimant keeps the UUID and all data saved under
## it; every later duplicate is re-keyed and warned about loudly
## (push_warning + the manager log + the duplicate_uuid_fixed signal).
## The replacement UUID is DETERMINISTIC — derived from the old UUID and
## the duplicate node's stable scene path — so if the scene file still
## carries the duplicated UUID, the next run derives the SAME replacement
## and the duplicate's saved data is found again instead of orphaned
## (the failure mode of a random re-key). In the editor the re-keyed
## value is written into the node and the scene is marked unsaved, so
## saving the scene persists the fix permanently. Renaming or moving the
## duplicate node in the scene changes its derived UUID; fix the scene
## (save it after the editor re-key) to make the identity permanent.
## Nothing is ever silently changed: the original node is never touched,
## and every re-key is reported with old UUID, new UUID and node path.
##
const GLOBAL_PREFIX := "global::"
const UUID_PREFIX := "uuid::"
const SEPARATOR := "::"
const UID_PROPERTY := "uid"
const UUID_PROPERTY := "uuid"
const META_KEY := "__save_slots_uuid"
const META_UID_KEY := "__save_slots_uid"
const REGISTRY_PATH := "user://save_slots/uuid_registry.json"
const Util = preload("res://addons/save_slots/save_util.gd")

## Presence probes run per entity per save/load pass (dup scan,
## barrier sweep, states projection, restore, repair — 6+ times per
## entity). A GDScript verdict cache per script/class was measured
## SLOWER than the native C++ check it replaced (get_script + two
## Dictionary lookups per probe), so these keep only the guards
## (validity, forged-name length) and call the native probe.
static func has_property(node: Node, prop: String) -> bool:
	if node == null or not is_instance_valid(node) or prop == "" or prop.length() > 256:
		return false
	return prop in node


static func has_method_cached(node: Node, method: String) -> bool:
	if node == null or not is_instance_valid(node) or method == "" or method.length() > 256:
		return false
	return node.has_method(method)

static func new_uuid() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = (b[6] & 0x0F) | 0x40
	b[8] = (b[8] & 0x3F) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]

static func is_uuid(value: String) -> bool:
	# Hand-rolled, exactly equivalent to the compiled
	# RegEx `^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB]
	# [0-9a-fA-F]{3}-[0-9a-fA-F]{12}$` — a RegEx search per call cost
	# ~1.5-5 us and is_uuid runs ~160k times per 20k-entity save
	# (validation passes, duplicate scan, registration sweep). The
	# equivalence is proven by the differential corpus in
	# perf regression tests (valids, edge cases, every
	# one-character mutation of a valid UUID) against the regex kept
	# there as the oracle. Two regex quirks are preserved deliberately:
	# * PCRE2 `$` matches before ONE trailing newline, so "<uuid>\n"
	# validated before and still does.
	# * String.is_valid_hex_number() accepts a leading '+', so the
	# first stripped character is checked as a hex digit explicitly
	# (a '+' anywhere else is already rejected by the hex check).
	var n := value.length()
	if n == 37 and value.unicode_at(36) == 10:
		value = value.substr(0, 36)
		n = 36
	if n != 36:
		return false
	if value.unicode_at(8) != 45 or value.unicode_at(13) != 45 or value.unicode_at(18) != 45 or value.unicode_at(23) != 45:
		return false
	if value.unicode_at(14) != 52:  # "4" — the version nibble
		return false
	var variant := value.unicode_at(19)
	if variant != 56 and variant != 57 and variant != 97 and variant != 98 and variant != 65 and variant != 66:
		return false  # 8, 9, a, b, A, B — the variant nibble
	# Hex scan in C++: one replace + is_valid_hex_number. Same accepted
	# set, quirks included: the first character is checked as a hex
	# digit explicitly because is_valid_hex_number accepts a leading
	# sign (a sign anywhere else fails the hex scan), and the length
	# check proves exactly the four dash positions verified above were
	# removed — an extra '-' replacing a hex digit would shrink the
	# result below 32 and is rejected, as the segment scan rejected it.
	var c := value.unicode_at(0)
	if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102) or (c >= 65 and c <= 70)):
		return false
	var hex := value.replace("-", "")
	return hex.length() == 32 and hex.is_valid_hex_number()

## Returns the same UUID for the same node during its lifetime and across scene reloads.
## For nodes without a uuid property, metadata is the runtime source of truth and the
## stable scene/path registry is the cross-process source of truth.
static func ensure_uuid(node: Node) -> String:
	if not is_instance_valid(node):
		return ""
	# fast path: ensure_uuid() runs 6+ times per entity per save/load.
	# The meta mirror was written by this same function (or assign_uuid)
	# only after full is_uuid() validation, so when the serialized
	# property still equals the meta value, re-validating (36-char GDScript
	# hex scan) and re-setting the meta is pure waste. A CHANGED property
	# (identity change / duplicate re-key) never equals the meta and takes
	# the full validation path below, exactly as before.
	# str() of a container meta/property stringified it whole on
	# this per-entity hot path; only real strings are identities.
	var raw_meta: Variant = node.get_meta(META_KEY, "")
	var meta_uuid: String = raw_meta if typeof(raw_meta) == TYPE_STRING else ""
	# get() directly instead of a presence probe first: a missing
	# property reads null (which takes the meta/registry path below,
	# exactly as the probed form did), and a dynamic _get property
	# reports true for `in` anyway, so no verdict changes.
	var raw_property: Variant = node.get(UUID_PROPERTY)
	var property_uuid: String = raw_property if typeof(raw_property) == TYPE_STRING else ""
	if property_uuid != "" and property_uuid == meta_uuid:
		return property_uuid
	if property_uuid != "" or (raw_property != null and typeof(raw_property) != TYPE_STRING):
		if is_uuid(property_uuid):
			node.set_meta(META_KEY, property_uuid)
			return property_uuid
		push_error("Savestead[uuid]: invalid serialized UUID on %s; identity was not replaced." % str(node.get_path()))
		return ""
	if meta_uuid != "" and is_uuid(meta_uuid):
		return meta_uuid
	var stable_key := _stable_key(node)
	if stable_key != "":
		push_error("Savestead[uuid]: scene-owned node %s has no serialized UUID; refusing path-derived identity." % str(node.get_path()))
		return ""
	var registry := _registry()
	if Engine.has_meta("save_slots_uuid_registry_invalid"):
		return ""
	var raw_uuid: Variant = registry.get(stable_key, "")
	var uuid := raw_uuid if typeof(raw_uuid) == TYPE_STRING else ""
	if not is_uuid(uuid):
		uuid = new_uuid()
		if stable_key != "":
			registry[stable_key] = uuid
			_save_registry(registry)
	node.set_meta(META_KEY, uuid)
	return uuid

static func _stable_key(node: Node) -> String:
	if not node.is_inside_tree():
		return ""
	var root: Node = node.owner if node.owner != null else node
	while root.owner != null and root.owner != root:
		root = root.owner
	var scene := root.scene_file_path
	if scene == "":
		scene = root.owner.scene_file_path if root.owner != null else ""
	if scene == "":
		return ""
	return scene + "::" + str(root.get_path_to(node))

static func _registry() -> Dictionary:
	if Engine.has_meta("save_slots_uuid_registry"):
		return Engine.get_meta("save_slots_uuid_registry")
	var result := {}
	if FileAccess.file_exists(REGISTRY_PATH):
		var file := FileAccess.open(REGISTRY_PATH, FileAccess.READ)
		if file != null:
			# read unbounded before. A registry is ~100 bytes
			# per node; past the 64 MB save cap it is corrupt, and
			# corrupt means refuse (identities are never regenerated
			# over a registry we could not read).
			if file.get_length() > 64 * 1024 * 1024:
				file.close()
				Engine.set_meta("save_slots_uuid_registry_invalid", true)
				push_error("Savestead[uuid]: UUID registry is oversized; identities will not be regenerated.")
				Engine.set_meta("save_slots_uuid_registry", result)
				return result
			var parsed: Variant = JSON.parse_string(file.get_as_text())
			file.close()
			if typeof(parsed) == TYPE_DICTIONARY:
				# keep only string -> valid-UUID entries, bounded.
				# Forged container values / megabyte keys were retained
				# in memory and re-written by every _save_registry().
				for reg_key in (parsed as Dictionary):
					if result.size() >= 100000:
						break
					var reg_value: Variant = (parsed as Dictionary)[reg_key]
					if typeof(reg_key) == TYPE_STRING and (reg_key as String).length() <= 1024 \
							and typeof(reg_value) == TYPE_STRING and is_uuid(reg_value):
						result[reg_key] = reg_value
			else:
				Engine.set_meta("save_slots_uuid_registry_invalid", true)
				push_error("Savestead[uuid]: UUID registry is corrupt; identities will not be regenerated.")
		else:
			Engine.set_meta("save_slots_uuid_registry_invalid", true)
			push_error("Savestead[uuid]: UUID registry could not be opened; identities will not be regenerated.")
	Engine.set_meta("save_slots_uuid_registry", result)
	return result

static func _save_registry(registry: Dictionary) -> void:
	if Engine.has_meta("save_slots_uuid_registry_invalid"):
		return
	Engine.set_meta("save_slots_uuid_registry", registry)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://save_slots"))
	var temp_path := REGISTRY_PATH + ".tmp"
	# A FIFO/socket/directory on the registry (or its .tmp
	# stage) was renamed over / deleted in cleanup while the
	# identity save reported nothing; refuse and keep it.
	if Util.existing_nonfile_entry(REGISTRY_PATH) or Util.existing_nonfile_entry(temp_path):
		push_error("Savestead[uuid]: UUID registry refused: a non-file entry squats on the registry or its stage; identity mapping was not persisted.")
		return
	var probe := DirAccess.open("user://")
	if probe != null and (probe.is_link(temp_path) or (FileAccess.file_exists(temp_path) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(temp_path)))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
	var file := FileAccess.open(temp_path, FileAccess.WRITE)
	if file != null:
		var text := JSON.stringify(registry)
		file.store_string(text)
		file.flush()
		var write_error := file.get_error()
		file.close()
		# A truncated tmp renamed over the registry made every
		# identity unreadable next launch; verify before committing.
		if write_error != OK or FileAccess.get_file_as_string(temp_path) != text:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
			push_error("Savestead[uuid]: UUID registry write could not be verified; identity mapping was not persisted.")
			return
		var absolute_temp := ProjectSettings.globalize_path(temp_path)
		var absolute_target := ProjectSettings.globalize_path(REGISTRY_PATH)
		if DirAccess.rename_absolute(absolute_temp, absolute_target) != OK:
			push_error("Savestead[uuid]: UUID registry commit failed; identity mapping was not persisted.")
	else:
		push_error("Savestead[uuid]: UUID registry could not be written; identity mapping was not persisted.")

## Returns duplicate UUIDs in a tree (detection only; resolve_duplicates() fixes them).
static func find_duplicates(root: Node) -> Dictionary:
	if root == null:
		return {}
	var nodes := [root]
	nodes.append_array(root.find_children("*", "", true, false))
	return find_duplicates_in_nodes(nodes)


static func find_duplicates_in_nodes(nodes: Array) -> Dictionary:
	var seen := {}
	var duplicates := {}
	for node in nodes:
		# a non-Node element (int, RefCounted) aborted on the
		# typed Node parameters below.
		if not (node is Node) or not is_instance_valid(node):
			continue
		if not (UUID_PROPERTY in node or node.is_in_group("persistent") or node.has_method("_save_data")):
			continue
		var uuid := ensure_uuid(node)
		if uuid == "":
			continue
		if seen.has(uuid) and seen[uuid] != node.get_instance_id():
			duplicates[uuid] = [seen[uuid], node.get_instance_id()]
		else:
			seen[uuid] = node.get_instance_id()
	return duplicates

## Stable key identifying WHERE a node lives, for deterministic re-keying:
## owner scene + path relative to the owner, else the full tree path,
## else the node name. Two duplicates in one scene always differ here.
static func stable_node_key(node: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	# The HIGHEST scene ancestor wins, not node.owner: for a SaveProperties
	# inside an instanced scene (eight coins instanced into one level),
	# owner is the coin scene root and owner-relative path is identical
	# for every instance, so every duplicate derived the SAME replacement
	# UUID and they collided again in a cascade. Relative to the level
	# scene that instances them, each path is unique. For a plain
	# duplicated node in one scene the highest ancestor IS the owner, so
	# existing derived UUIDs are unchanged.
	var top: Node = null
	var cursor: Node = node
	while cursor != null:
		if cursor.scene_file_path != "":
			top = cursor
		cursor = cursor.get_parent()
	if top != null and top != node:
		return top.scene_file_path + "::" + str(top.get_path_to(node))
	if node.scene_file_path != "" and node.is_inside_tree():
		# Scene root instanced several times: its own path in the
		# containing tree is what tells the instances apart.
		return node.scene_file_path + "::" + str(node.get_path())
	if node.scene_file_path != "":
		return node.scene_file_path + "::" + str(node.name)
	if node.is_inside_tree():
		return str(node.get_path())
	return str(node.name)


## The deterministic replacement UUID for a duplicate claimant. Same old
## UUID + same node location + same occurrence index = same replacement,
## every run, on every device. Shaped as a UUID v4 so is_uuid() accepts it.
static func deterministic_replacement_uuid(old_uuid: String, node: Node, occurrence: int = 1) -> String:
	var seed_text := "savestead-duplicate-uuid-v1|" + old_uuid + "|" + stable_node_key(node) + "|" + str(occurrence)
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(seed_text.to_utf8_buffer())
	var b := context.finish().slice(0, 16)
	b[6] = (b[6] & 0x0F) | 0x40
	b[8] = (b[8] & 0x3F) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]


## Give a node a new UUID (serialized property when it has one, meta
## always). Only ever called on a duplicate claimant, never the original.
static func assign_uuid(node: Node, uuid: String) -> void:
	# an invalid uuid assigned here became "valid" via the
	# ensure_uuid fast path (property == meta), so key_for() emitted
	# uuid::<garbage> keys the validator then refused at load.
	if node == null or not is_instance_valid(node) or not is_uuid(uuid):
		return
	if UUID_PROPERTY in node:
		node.set(UUID_PROPERTY, uuid)
	node.set_meta(META_KEY, uuid)


## Detect duplicate UUIDs among `nodes` and re-key every later claimant.
## The first claimant in list order keeps the UUID (callers pass tree /
## registration order, so the original wins). Returns one Dictionary per
## fix: {old_uuid, new_uuid, node, node_path, kept_path}. Every fix is
## also push_warning()ed here so it is visible even without a manager.
static func resolve_duplicates(nodes: Array) -> Array:
	var state := begin_resolve_duplicates(nodes)
	while not resolve_duplicates_step(state, 0):
		pass
	return state["fixes"]


## Begin a duplicate-UUID resolution that can be spread across frames
## (the staged save / async load dup scan over a whole tree). Call
## resolve_duplicates_step() once per frame with a time budget until it
## returns true, then read state["fixes"] exactly like
## resolve_duplicates()' return value. Claimant order, deterministic
## replacement UUIDs and warnings are identical to the synchronous form:
## the stepper is the same two passes (collect candidates + taken set,
## then re-key later claimants), each resumable by index. Each candidate's
## UUID is read ONCE in pass 1 and cached, instead of ensure_uuid()
## running again per node in pass 2.
static func begin_resolve_duplicates(nodes: Array) -> Dictionary:
	return {"nodes": nodes, "phase": 0, "index": 0, "candidates": [],
		"candidate_uuids": [], "seen": {}, "taken": {}, "occurrence": {},
		"fixes": []}


## Advance a resolution begun with begin_resolve_duplicates().
## budget_usec <= 0 means no budget (run to completion). Returns true
## when done. At least one unit of work always runs per call, so a tiny
## budget can never livelock.
static func resolve_duplicates_step(state: Dictionary, budget_usec: int) -> bool:
	var deadline := Time.get_ticks_usec() + budget_usec if budget_usec > 0 else 0
	if int(state["phase"]) == 0:
		var nodes: Array = state["nodes"]
		var candidates: Array = state["candidates"]
		var candidate_uuids: Array = state["candidate_uuids"]
		var taken: Dictionary = state["taken"]
		var i := int(state["index"])
		while i < nodes.size():
			var node: Variant = nodes[i]
			i += 1
			if node is Node and is_instance_valid(node) and (UUID_PROPERTY in node or node.is_in_group("persistent") or node.has_method("_save_data")):
				var uuid := ensure_uuid(node)
				if uuid != "":
					taken[uuid] = true
					candidates.append(node)
					candidate_uuids.append(uuid)
			if deadline > 0 and (i & 15) == 0 and Time.get_ticks_usec() >= deadline:
				state["index"] = i
				return false
		state["index"] = 0
		state["phase"] = 1
		if deadline > 0 and Time.get_ticks_usec() >= deadline:
			return false
	var candidates: Array = state["candidates"]
	var candidate_uuids: Array = state["candidate_uuids"]
	var seen: Dictionary = state["seen"]
	var taken: Dictionary = state["taken"]
	var occurrence: Dictionary = state["occurrence"]
	var fixes: Array = state["fixes"]
	var j := int(state["index"])
	var j_start := j
	while j < candidates.size():
		# Deadline check at the TOP of the walk: the common
		# no-duplicate path below `continue`s, so a check at the
		# bottom never ran and the whole seen-set walk (one entry
		# per candidate) landed inside a single staged-save slice.
		# The first unit always runs, so progress is guaranteed.
		if deadline > 0 and j > j_start and ((j - j_start) & 15) == 0 \
				and Time.get_ticks_usec() >= deadline:
			state["index"] = j
			return false
		var node: Variant = candidates[j]
		var uuid := str(candidate_uuids[j])
		j += 1
		if not is_instance_valid(node):
			continue
		if not seen.has(uuid):
			seen[uuid] = node
			continue
		if seen[uuid] == node:
			continue
		var n := int(occurrence.get(uuid, 1)) + 1
		occurrence[uuid] = n
		var fresh := deterministic_replacement_uuid(uuid, node, n)
		var salt := n
		while taken.has(fresh):
			salt += 1
			fresh = deterministic_replacement_uuid(uuid, node, salt)
		taken[fresh] = true
		var kept: Node = seen[uuid]
		var fix := {
			"old_uuid": uuid, "new_uuid": fresh, "node": node,
			"node_path": str(node.get_path()) if node.is_inside_tree() else str(node.name),
			"kept_path": str(kept.get_path()) if kept.is_inside_tree() else str(kept.name),
		}
		assign_uuid(node, fresh)
		seen[fresh] = node
		fixes.append(fix)
		push_warning("Savestead: duplicate UUID %s on %s (already used by %s). The original keeps its UUID and saved data; the duplicate was given a new UUID %s and will save under it. Save the scene in the editor to make the fix permanent." % [uuid, fix["node_path"], fix["kept_path"], fresh])
		if deadline > 0 and (j & 15) == 0 and Time.get_ticks_usec() >= deadline:
			state["index"] = j
			return false
	state["index"] = j
	return true


## Storage key used for WRITING and for normal lookups.
## - global_scope nodes: "global::<save_id>" (a non-empty, unique Save Id is required)
## - everything else: "uuid::<UUID v4>"
## Returns "" when the node has no valid UUID. A path-derived key is deliberately NOT returned here:
## it would silently save the node under an identity that breaks when the scene is moved or renamed.
## Callers must treat "" as "this node cannot be saved" (see SaveManager.register()).
static func key_for(node: Node, _scene_root: Node = null) -> String:
	# Every persistent SaveProperties node needs a stable entity UUID, including
	# global-scope nodes. Global scope changes the storage key, not entity identity:
	# WorldStateManager still uses the UUID to track the live entity safely.
	# ensure_uuid() returns a valid UUID or "" (never an invalid string),
	# so the old second is_uuid() check here was a duplicate pass.
	var uuid := ensure_uuid(node)
	if uuid == "":
		return ""
	# bool()/str() on a forged-typed property (a Dictionary
	# global_scope, a container save_id) errored / stringified whole.
	var raw_scope: Variant = node.get("global_scope") if "global_scope" in node else false
	if typeof(raw_scope) == TYPE_BOOL and raw_scope:
		var raw_gid: Variant = node.get("save_id") if "save_id" in node else ""
		var gid := (raw_gid as String).strip_edges() if typeof(raw_gid) == TYPE_STRING else ""
		if gid == "":
			push_error("Savestead[uuid]: global-scope node %s has no Save Id; it was not registered to prevent collisions." % str(node.get_path()))
			return ""
		var global_key := GLOBAL_PREFIX + gid
		if not is_valid_key(global_key):
			push_error("Savestead[uuid]: global-scope node %s has an invalid Save Id (maximum key length is 512 characters)." % str(node.get_path()))
			return ""
		return global_key
	return UUID_PREFIX + uuid


## READ-ONLY compatibility: the pre-UUID path-based key ("<scene file>::<save_id or node path>").
## Used only by SaveManager._apply() to find data written by older versions for a node that now has a
## UUID; the data is then re-saved under the UUID key. It must never be used to write new data.
static func legacy_key_for(node: Node, scene_root: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	var scene_key := ""
	if scene_root != null and is_instance_valid(scene_root):
		scene_key = scene_root.scene_file_path if scene_root.scene_file_path != "" else str(scene_root.name)
	# str() of a container save_id stringified it whole.
	var raw_gid: Variant = node.get("save_id") if "save_id" in node else ""
	var gid := (raw_gid as String) if typeof(raw_gid) == TYPE_STRING else ""
	var node_key := gid if gid != "" else str(scene_root.get_path_to(node)) if scene_root != null and is_instance_valid(scene_root) else str(node.get_path())
	return scene_key + SEPARATOR + node_key

static func is_valid_key(key: String) -> bool:
	if key.length() > 512:
		return false
	if key.begins_with(GLOBAL_PREFIX):
		return key.length() > GLOBAL_PREFIX.length()
	if key.begins_with(UUID_PREFIX):
		return is_uuid(key.trim_prefix(UUID_PREFIX))
	return key.contains(SEPARATOR) and key.get_slice(SEPARATOR, 0) != ""

static func has_save_id(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or not ("save_id" in node):
		return false
	var raw: Variant = node.get("save_id")
	return typeof(raw) == TYPE_STRING and (raw as String) != ""

static func ensure_uid(node: Node) -> String:
	if node == null or not is_instance_valid(node):
		return ""
	var raw_existing: Variant = node.get(UID_PROPERTY)
	if raw_existing == null and not (UID_PROPERTY in node):
		return ensure_uuid(node)
	var existing: String = raw_existing if typeof(raw_existing) == TYPE_STRING else ""
	# Meta mirror fast path (same argument as ensure_uuid): the
	# mirror is written below only after full is_uuid() validation,
	# so a property still equal to it needs no re-validation. A
	# changed/forged value never equals the mirror.
	var raw_meta: Variant = node.get_meta(META_UID_KEY, "")
	if existing != "" and typeof(raw_meta) == TYPE_STRING and existing == raw_meta:
		return existing
	if is_uuid(existing):
		node.set_meta(META_UID_KEY, existing)
		return existing
	if existing != "":
		push_error("Savestead[uuid]: invalid serialized UID on %s; identity was not replaced." % str(node.get_path()))
		return ""
	var fresh := new_uuid()
	node.set(UID_PROPERTY, fresh)
	node.set_meta(META_UID_KEY, fresh)
	return fresh
