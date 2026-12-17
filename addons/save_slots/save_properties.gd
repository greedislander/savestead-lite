@tool
@icon("res://addons/save_slots/icons/save_properties.svg")
class_name SaveProperties
extends Node
const SaveIds = preload("res://addons/save_slots/core/save_ids.gd")
const Util = preload("res://addons/save_slots/save_util.gd")
## NO CODE: add as a child of any node, type the property names to remember.
## Example: ["health", "coins", "visible", "position:x"].
## Saves numbers, text, bools, Vector2/3, Color, arrays, dictionaries and Resources
## (custom Resource classes and loaded .tres files). Nodes are not saved.

## Node whose properties are saved. Empty = parent.
@export var target: NodePath = ^"..":
	set(value):
		target = value
		update_configuration_warnings()
## The property names to remember. Click an entry (or Add Element) to
## choose a whole property name from the target node or its children
## (e.g. "Weapon/position"), or type a name by hand — components such
## as "position:x" are typed by hand; the dropdown lists whole names.
@export var properties: PackedStringArray = []:
	set(value):
		properties = value
		update_configuration_warnings()
## Optional stable name. If empty the node path is used.
@export var save_id := ""
## Stable UUID v4 for the entity, stored in the scene file. It is written for you as soon as the node is
## in the scene you are editing (never at runtime), and a UUID that is already there is never replaced.
## Copied a node? The copy is detected and given a new UUID automatically (the original keeps its UUID and saved data); save the scene to keep the fix. The node path is never used as the save identity.
@export var uuid := "":
	set(value):
		uuid = value
		update_configuration_warnings()
		if value == "" and Engine.is_editor_hint() and is_inside_tree():
			_editor_fill_uuid.call_deferred()  # cleared on purpose (for example on a copied node): make a new one
## ON = the same data in every level (player health, coins). OFF = tied to this scene.
## When ON, give it a unique save_id.
@export var global_scope := false
## World persistence opt-out when OFF, the world-persistence scan
## skips this node even if it is in the "persistent" group. ON by default.
## The save manager honours it through is_world_persistent() below.
@export var world_persistent := true


## The check the save manager uses to honour the world-persistence opt-out.
func is_world_persistent() -> bool:
	return world_persistent


## Guard against re-entering suggest_properties(): get_property_list()
## runs _validate_property(), and suggest_properties() walks the target's
## subtree — a SaveProperties anywhere in that walk would call this again.
var _suggesting := false


## The property list comes from the target node, so no name has to be typed.
func _validate_property(property: Dictionary) -> void:
	if property["name"] == "properties" and not _suggesting:
		_suggesting = true
		Util.suggest_properties(property, _target())
		_suggesting = false


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if _target() == null:
		warnings.append("\"Target\" does not point to a node. Leave it as the parent, or pick another node.")
	if properties.is_empty():
		warnings.append("\"Properties\" is empty, so nothing is saved. Pick the properties to remember.")
	if global_scope and save_id.strip_edges() == "":
		warnings.append("\"Global Scope\" requires a unique Save Id. Without one, this node is not registered.")
	if uuid == "":
		warnings.append("No UUID yet, so this node is not saved. One is created automatically when this node is in the scene you are editing; if it does not appear, run Project > Tools > Savestead > Generate missing UUIDs.")
	elif not SaveIds.is_uuid(uuid):
		warnings.append("The UUID is not valid, so this node is not saved. Clear the field to get a new one (this changes the node's save identity).")
	else:
		var twin := _twin_in_edited_scene()
		if twin != "":
			warnings.append("Same UUID as \"%s\" (a copied node?). Savestead gives the copy a new UUID automatically; save the scene to keep it." % twin)
	return warnings


## The scene being edited, or null at runtime. The editor class is reached by name so this script
## still loads in an exported game, where EditorInterface does not exist.
func _edited_root() -> Node:
	if not Engine.is_editor_hint() or not Engine.has_singleton("EditorInterface"):
		return null
	return Engine.get_singleton("EditorInterface").call("get_edited_scene_root") as Node


## one shared editor scan per edited scene per frame. Opening a
## scene ran _get_configuration_warnings() (twin check) AND a deferred
## fill/fix on EVERY SaveProperties, and each one walked the whole
## scene with find_children() — O(SaveProperties x scene nodes), with
## a full node Array allocated per node. All of those calls land in
## the same editor frame, so the first scan is cached for that frame
## (keyed by root + script, weakref-validated) and fills/fixes update
## it in place; the next frame rescans, so no edit is ever judged by
## a stale scan for more than the frame it was made in.
static var _editor_scan_cache := {}


func _editor_scan(root: Node, force := false) -> Dictionary:
	var script: Script = get_script()
	var key := str(root.get_instance_id()) + ":" + str(script.get_instance_id() if script != null else 0)
	var frame := Engine.get_process_frames()
	var cached: Variant = _editor_scan_cache.get(key)
	if not force and typeof(cached) == TYPE_DICTIONARY \
			and int(cached.get("frame", -1)) == frame \
			and (cached.get("root_ref") as WeakRef).get_ref() == root:
		return cached
	var first := {}
	var second := {}
	var taken := {}
	for n in root.find_children("*", "", true, false):
		if n.get_script() == script:
			var u := str(n.get("uuid"))
			taken[u] = true
			if not first.has(u):
				first[u] = n
			elif not second.has(u):
				second[u] = n
	var scan := {"frame": frame, "root_ref": weakref(root), "script": script,
		"first": first, "second": second, "taken": taken}
	_editor_scan_cache[key] = scan
	return scan


## Another SaveProperties in the same scene with the same UUID: its path, or "".
func _twin_in_edited_scene() -> String:
	var root := _edited_root()
	if root == null or not root.is_ancestor_of(self):
		return ""
	var scan := _editor_scan(root)
	var twin: Variant = (scan["first"] as Dictionary).get(uuid)
	if twin == self:
		twin = (scan["second"] as Dictionary).get(uuid)
	if twin != null and (not is_instance_valid(twin) or str(twin.get("uuid")) != uuid):
		# Re-keyed since this frame's scan: rescan once, then answer.
		scan = _editor_scan(root, true)
		twin = (scan["first"] as Dictionary).get(uuid)
		if twin == self:
			twin = (scan["second"] as Dictionary).get(uuid)
	if twin != null and twin != self and is_instance_valid(twin):
		return str(root.get_path_to(twin))
	return ""


## Editor only. A SaveProperties without a UUID is never saved, so a fresh one is written the moment the
## node belongs to the scene being edited. A UUID that is already there (valid or not) is never replaced:
## it is the identity of the saved data. Nodes that live inside an instanced or inherited scene are left
## alone; open that scene (or use the UUID tool) and they get theirs there.
func _editor_fill_uuid() -> void:
	if uuid != "" or not is_inside_tree():
		return
	var root := _edited_root()
	if root == null or owner != root:
		return
	# A scene root whose script is not @tool is a placeholder instance in
	# the editor. We cannot tell whether the node comes from an inherited
	# scene, so leave it alone — the UUID tool fills it, and the startup
	# scan already warns about it. Same outcome as the error path (no UUID
	# is written), without the noise.
	var root_script: Script = root.get_script()
	if root_script != null and not root_script.is_tool():
		return
	# Nodes that live in a scene this one inherits from are left alone:
	# open that scene (or use the UUID tool) and they get theirs there.
	if _defined_in_inherited_scene(root):
		return
	var scan := _editor_scan(root)
	var taken: Dictionary = scan["taken"]
	var fresh := SaveIds.new_uuid()
	while taken.has(fresh):
		fresh = SaveIds.new_uuid()
	_editor_set_uuid(fresh)
	# Keep this frame's shared scan truthful for the next node.
	taken[fresh] = true
	if not (scan["first"] as Dictionary).has(fresh):
		(scan["first"] as Dictionary)[fresh] = self
	notify_property_list_changed()
	Engine.get_singleton("EditorInterface").call("mark_scene_as_unsaved")


## True when this node is defined in a scene the edited scene inherits
## from. Godot has no GDScript-callable "is this node inherited" query:
## Node.get_scene_inherited_state() does not exist in ClassDB on 4.7.2
## or 4.8 (probed both — calling it is a script error on both, so
## UUID auto-fill in the editor never worked), and SceneState has no
## find_node_by_path either. The scene FILE is asked instead: the base
## scene's state lists the nodes defined there, and a node from an
## inherited scene is not listed in the edited scene's own node list.
## When the file cannot be read the answer is false — a UUID is
## generated rather than silently skipped. PackedScene.get_state exists
## on 4.4.1, but SceneState.get_base_scene_state does not (it arrived
## after 4.4 — probed live in the 4.4.1 editor, 2026-12-11, where calling
## it was a script error on every scene open). On 4.4 the inherited-scene
## check therefore answers false, the same outcome as the unreadable-file
## path: a UUID is generated rather than silently skipped.
func _defined_in_inherited_scene(root: Node) -> bool:
	var path := str(root.scene_file_path)
	if path == "":
		return false
	var ps := ResourceLoader.load(path, "PackedScene") as PackedScene
	if ps == null:
		return false
	var st := ps.get_state()
	if st == null:
		return false
	if not st.has_method("get_base_scene_state"):
		return false
	var base: SceneState = st.call("get_base_scene_state")
	if base == null:
		return false
	var mine := root.get_path_to(self)
	for i in base.get_node_count():
		if base.get_node_path(i) == mine:
			return true
	return false


## Editor only. Write the UUID through the editor undo system: a plain
## property set on a node inside an instanced scene is NOT recorded as
## an override, so save_scene() silently dropped the re-key and the
## duplicate came back on next open (verified headless). Undoable
## property changes are recorded and persisted as per-instance overrides.
func _editor_set_uuid(value: String) -> void:
	# Overrides on instanced children only persist when the instance is
	# marked editable in the edited scene (verified headless: without
	# this, save_scene() silently dropped every re-keyed UUID).
	var root := _edited_root()
	if root != null and root.is_ancestor_of(self):
		var inst: Node = null
		var cursor: Node = self
		while cursor != null and cursor != root:
			if cursor.scene_file_path != "":
				inst = cursor
			cursor = cursor.get_parent()
		if inst != null:
			root.set_editable_instance(inst, true)
	var ei := Engine.get_singleton("EditorInterface")
	var undo: Variant = ei.call("get_editor_undo_redo") if ei != null and ei.has_method("get_editor_undo_redo") else null
	if undo != null:
		undo.call("create_action", "Savestead: unique UUID")
		undo.call("add_do_property", self, "uuid", value)
		undo.call("add_undo_property", self, "uuid", uuid)
		undo.call("commit_action")
	else:
		uuid = value

func _enter_tree() -> void:
	if Engine.is_editor_hint() and uuid == "":
		_editor_fill_uuid.call_deferred()
	elif Engine.is_editor_hint() and SaveIds.is_uuid(uuid):
		_editor_fix_duplicate_uuid.call_deferred()


## Editor only. A duplicated node copies the UUID verbatim: the FIRST
## node with that UUID in the edited scene is the original and keeps it;
## a later copy is re-keyed deterministically, warned about, and the
## scene is marked unsaved so saving it persists the fix. Nodes inside
## instanced scenes get a per-instance override in the edited scene.
func _editor_fix_duplicate_uuid() -> void:
	if not is_inside_tree() or not SaveIds.is_uuid(uuid):
		return
	var root := _edited_root()
	# Instanced nodes are fixed too: instancing one coin scene eight
	# times into a level copies the same UUID into every instance, and
	# skipping owner != root left exactly that case to explode at
	# runtime. The re-key below writes a per-instance override into
	# the edited scene; the source scene is never touched.
	if root == null or not root.is_ancestor_of(self):
		return
	var scan := _editor_scan(root)
	var first: Variant = (scan["first"] as Dictionary).get(uuid)
	if first != null and (not is_instance_valid(first) or str(first.get("uuid")) != uuid):
		scan = _editor_scan(root, true)
		first = (scan["first"] as Dictionary).get(uuid)
	if first == null or first == self:
		return  # this node IS the original (or the twin already fixed itself)
	var old_uuid := uuid
	var taken: Dictionary = scan["taken"]
	var salt := 2
	var fresh := SaveIds.deterministic_replacement_uuid(old_uuid, self, salt)
	while taken.has(fresh):
		salt += 1
		fresh = SaveIds.deterministic_replacement_uuid(old_uuid, self, salt)
	push_warning("Savestead: duplicate UUID %s on %s (already used by %s). The original keeps its UUID and saved data; the duplicate was given a new UUID %s and will save under it. Save the scene in the editor to make the fix permanent." % [old_uuid, str(root.get_path_to(self)), str(root.get_path_to(first)), fresh])
	_editor_set_uuid(fresh)
	# Keep this frame's shared scan truthful for the next node.
	(scan["taken"] as Dictionary)[uuid] = true
	if not (scan["first"] as Dictionary).has(uuid):
		(scan["first"] as Dictionary)[uuid] = self
	if (scan["second"] as Dictionary).get(old_uuid) == self:
		(scan["second"] as Dictionary).erase(old_uuid)
	notify_property_list_changed()
	update_configuration_warnings()
	Engine.get_singleton("EditorInterface").call("mark_scene_as_unsaved")


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var resolved_uuid := SaveIds.ensure_uuid(self)
	if resolved_uuid != "":
		uuid = resolved_uuid
	var sm := Util.manager(self)
	if sm != null:
		sm.register(self)
	if OS.is_debug_build():
		_check_names.call_deferred()


## Debug builds: a misspelled property name is reported instead of silently saving nothing.
func _check_names() -> void:
	var t := _target()
	if t == null:
		push_warning("SaveProperties '%s': target node not found (%s)." % [name, target])
		return
	for p in properties:
		var r := Util.resolve_entry(t, p)
		if r[0] == null:
			push_warning("SaveProperties '%s': '%s' — child node not found under %s." % [name, p, t.name])
		elif not (str(r[1]).get_slice(":", 0) in r[0]):
			push_warning("SaveProperties '%s': '%s' is not a property of %s (typo?)." % [name, p, r[0].name])


func _target() -> Node:
	return get_node_or_null(target)


func _save_data() -> Dictionary:
	var d := {}
	var t := _target()
	if t == null:
		return d
	for p in properties:
		d[p] = Util.entry_value(t, p)
	return d


func _load_data(d: Dictionary) -> void:
	var t := _target()
	if t == null:
		return
	for p in d:
		if str(p) in properties:  # a save file can only set what you listed
			Util.set_entry_value(t, str(p), d[p])
