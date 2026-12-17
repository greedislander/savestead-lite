@tool
@icon("res://addons/save_slots/icons/save_slot.svg")
class_name SaveSlot
extends Node
## Reads ONE save slot and tells YOUR slot card what is in it. Put it inside your card design.
## It draws nothing: layout, fonts, animation and hover are all yours.
##
## 1. Drag your own labels / picture into "Show This Slot's Info In".
## (Leave one empty and it still finds a node of your card named Title, Location, Playtime, Completion,
## Date, Summary or Thumbnail.)
## 2. Optionally pick parts that should only show for a slot with a save / an empty slot / a corrupted slot.
## (Or name them UsedState, EmptyState, CorruptedState.)
## 3. Connect the signals below to your own animation or sound if you want.
## To make the whole card clickable, add a SaveAction (Load it if it exists or else start a new game).


## SaveSlotList marks the root of every card it makes, so a lookup never climbs out of one card into the next.
const CARD_META := &"_savestead_card"
const Util = preload("res://addons/save_slots/save_util.gd")


## The SaveSlot that belongs to `node` (a SaveAction, usually). SaveAction, SaveSlotList and the Project Check all use this rule:
## 1. a SaveSlot that sits next to the node or next to one of its ancestors (the usual card layout), nearest first;
## 2. otherwise the single SaveSlot found anywhere inside the nearest ancestor that has one, so a SaveSlot inside
## its own Container (Panel, VBox, Margin...) is found too. If that ancestor has several, nothing is chosen.
## Climbing stops at the root of a card made by a SaveSlotList, and a node outside such a card never picks up its SaveSlot.
static func find_for(node: Node) -> Node:
	if node == null or not is_instance_valid(node):
		return null
	var n := node.get_parent()
	while n != null:
		for c in n.get_children():
			if c is SaveSlot:
				return c
		if n.has_meta(CARD_META):
			break
		n = n.get_parent()
	# Second rule: widen the search one ancestor at a time, looking only at the parts not looked at yet.
	var came_from: Node = node
	var total := count_inside(node, 2)
	var first: Node = first_inside(node) if total > 0 else null
	n = node.get_parent()
	while n != null:
		for c in n.get_children():
			if c == came_from or total >= 2:
				continue
			var found_here := count_inside(c, 2 - total)
			if found_here > 0 and first == null:
				first = first_inside(c)
			total += found_here
		if total >= 2:
			return null
		if total == 1:
			return first
		if n.has_meta(CARD_META):
			return null
		came_from = n
		n = n.get_parent()
	return null


## The first SaveSlot in `root` or anywhere below it (used for a card design that is not in the tree yet).
static func first_inside(root: Node) -> Node:
	# iterative — a planted/generated deep tree overflowed the
	# stack in the recursive walk. Card boundaries still stop it.
	if root == null or not is_instance_valid(root):
		return null
	var stack: Array = [root]
	var visited := 0
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		visited += 1
		if visited > 100000:
			return null
		if current != root and current.has_meta(CARD_META):
			continue
		if current == root and root.has_meta(CARD_META):
			return null
		if current is SaveSlot:
			return current
		var children := current.get_children()
		for i in range(children.size() - 1, -1, -1):
			stack.append(children[i])
	return null


## How many SaveSlots are in `root` and below it (stops counting at `limit`).
static func count_inside(root: Node, limit := 2) -> int:
	if root == null or not is_instance_valid(root) or limit <= 0 or root.has_meta(CARD_META):
		return 0
	var total := 0
	var stack: Array = [root]
	var visited := 0
	while not stack.is_empty() and total < limit:
		var current: Node = stack.pop_back()
		visited += 1
		if visited > 100000:
			break
		if current != root and current.has_meta(CARD_META):
			continue
		if current is SaveSlot:
			total += 1
			if total >= limit:
				break
		var children := current.get_children()
		for i in range(children.size() - 1, -1, -1):
			stack.append(children[i])
	return total


const STATE_EMPTY := "empty"
const STATE_USED := "used"
const STATE_CORRUPTED := "corrupted"

## The slot just changed between "empty", "used" and "corrupted". Plays nicely with an AnimationPlayer:
## name your animations the same as the state.
signal state_changed(state: String)
## The slot was read again. `info` has: exists, corrupted, name, summary, location, playtime, completion, date, thumbnail.
signal refreshed(info: Dictionary)

## Which slot this card shows. A SaveSlotList sets it for you.
## -1 (the default) means "the slot being played right now": the card follows
## SaveManager.current_slot, and shows as empty when no game is running.
## 0 is not a slot: it is reserved for the data shared by all saves, so the
## Inspector cannot store it here — assigning 0 becomes -1. (The
## Inspector range starts at -1 and the setter rewrites 0 to -1, so 0
## is unrepresentable; -1 is the only sentinel.)
@export_range(-1, 999, 1, "or_greater") var slot_number := -1:
	set(value):
		slot_number = -1 if int(value) <= 0 else int(value)
		if is_inside_tree():
			if Engine.is_editor_hint():
				update_configuration_warnings()
			else:
				refresh()

@export_group("Show This Slot's Info In")
## Shows the slot's name ("Save 1", the name the player gave it, "New Game" when empty).
@export var title_text: Control
## Shows where the player saved.
@export var location_text: Control
## Shows how long the player has played.
@export var playtime_text: Control
## Shows the completion percentage.
@export var completion_text: Control
## Shows the date of the save.
@export var date_text: Control
## Shows the extra line you set in Project Settings > General > Savestead slot-card text.
@export var summary_text: Control
## Shows the save's screenshot (a TextureRect).
@export var picture: Control

@export_group("Show Parts Depending On The Slot")
## Only visible when the slot has a save.
@export var show_if_has_save: Control
## Only visible when the slot is empty.
@export var show_if_empty: Control
## Only visible when the save is damaged.
@export var show_if_corrupted: Control

@export_group("Wording")
## Title when the slot has a save and no custom name. {slot} becomes the slot number.
@export var title_with_save := "Save {slot}"
## Title when the slot is empty.
@export var title_if_empty := "New Game"
## Title when the save is damaged.
@export var title_if_corrupted := "Corrupted save"
## How the play time is written. {time} becomes for example 2:15:30; or use {hours} {minutes} {seconds}, e.g. "{hours}h {minutes}m".
@export var playtime_wording := "{time}"
## How the date is written, in the player's local time (the bias stored in the save, like the ready-made menus and get_slot_info()). {year} {month} {day} {hour} {minute} {second}, or {hour12} and {ampm}.
@export var date_wording := "{year}-{month}-{day} {hour}:{minute}:{second}"
## How the completion is written. {percent} becomes for example 45.
@export var completion_wording := "{percent}%"
## Hide the picture when the slot has no screenshot (keeps your layout tidy).
@export var hide_picture_if_none := true

## Same as `slot_number` (lets older menus talk to this node).
var slot: int:
	get:
		return slot_number
	set(value):
		slot_number = value

## What the slot contains right now (empty until the first refresh).
var info: Dictionary = {}
## "empty", "used" or "corrupted".
var state := ""


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var sm := Util.manager(self)
	if sm != null:
		sm.files_changed.connect(refresh)
		sm.slot_renamed.connect(_on_slot_renamed)
	refresh()


## Used by SaveSlotList to assign the slot.
func setup(new_slot: int) -> void:
	slot_number = new_slot  # the setter refreshes when the node is already in the tree


## Read the slot again and update your card.
func refresh() -> void:
	if Engine.is_editor_hint():
		return
	# The card's scene may have been left (scene change queues the card
	# for deletion) while this node is still connected to the
	# files_changed signal: get_node() with an absolute path errors
	# outside the tree, so bail out first (same guard as SaveSlotList).
	if not is_inside_tree():
		return
	var sm := Util.manager(self)
	if sm == null:
		return
	# -1 is "the slot being played": resolve it to the live slot, or show
	# the card as empty when no game is running.
	var shown_slot := slot_number
	if shown_slot == -1:
		var raw_current: Variant = sm.get("current_slot")
		shown_slot = int(raw_current) if typeof(raw_current) == TYPE_INT else -1
	var data: Dictionary = {"exists": false}
	if shown_slot > 0:
		var raw_info: Variant = sm.get_slot_info(shown_slot)
		if typeof(raw_info) == TYPE_DICTIONARY:
			data = raw_info
	data["slot"] = shown_slot
	var exists := typeof(data.get("exists", false)) == TYPE_BOOL and bool(data.get("exists", false))
	var bad := typeof(data.get("corrupted", false)) == TYPE_BOOL and bool(data.get("corrupted", false))
	var new_state := STATE_CORRUPTED if bad else (STATE_USED if exists else STATE_EMPTY)
	info = data
	_fill(sm, data, new_state, shown_slot)
	var changed := new_state != state
	state = new_state
	refreshed.emit(info)
	if changed:
		state_changed.emit(state)


func _on_slot_renamed(changed_slot: int) -> void:
	if changed_slot == slot_number or (slot_number == -1 and changed_slot > 0):
		refresh()


func _fill(sm: Node, data: Dictionary, new_state: String, shown_slot: int) -> void:
	var used := new_state == STATE_USED
	_set_shown(_target(show_if_has_save, ["UsedState"]), used)
	_set_shown(_target(show_if_empty, ["EmptyState"]), new_state == STATE_EMPTY)
	_set_shown(_target(show_if_corrupted, ["CorruptedState"]), new_state == STATE_CORRUPTED)

	var slot_name := _safe_text(data.get("name", ""))
	var title := ""
	if new_state == STATE_CORRUPTED:
		title = _with_slot(title_if_corrupted, shown_slot)
	elif new_state == STATE_EMPTY:
		title = _with_slot(title_if_empty, shown_slot)
	else:
		title = slot_name if slot_name != "" else _with_slot(title_with_save, shown_slot)
	_set_text(_target(title_text, ["Title"]), title)
	_set_text(_target(summary_text, ["Summary"]), _safe_text(data.get("summary", "")) if used else "")
	_set_text(_target(location_text, ["Location"]), _safe_text(data.get("location", "")) if used else "")
	var shown_date := _safe_text(sm.format_date(_safe_int(data.get("timestamp", 0)), date_wording, true, data.get("utc_bias_minutes", null))) if used else ""
	_set_text(_target(date_text, ["Date"]), shown_date)

	var playtime := ""
	if used:
		var playtime_seconds := clampf(_safe_float(data.get("playtime", 0.0), 0.0), 0.0, 3153600000.0)
		var shown_time := _safe_text(sm.format_playtime(playtime_seconds))
		var secs := int(playtime_seconds)
		playtime = playtime_wording.replace("{time}", shown_time).replace("{value}", shown_time) \
			.replace("{hours}", str(secs / 3600)).replace("{minutes}", str((secs / 60) % 60)).replace("{seconds}", str(secs % 60))
	_set_text(_target(playtime_text, ["Playtime"]), playtime)

	var completion := _safe_float(data.get("completion", -1.0), -1.0)
	var completion_string := ""
	if used and completion >= 0.0:
		var percent := str(int(round(clampf(completion, 0.0, 100.0))))
		completion_string = completion_wording.replace("{percent}", percent).replace("{value}", percent)
	_set_text(_target(completion_text, ["Completion"]), completion_string)

	var pic := _target(picture, ["Thumbnail", "Picture"])
	if pic != null and "texture" in pic:
		var raw_tex: Variant = data.get("thumbnail") if used else null
		var tex: Texture2D = raw_tex if raw_tex is Texture2D else null
		pic.set("texture", tex)
		if hide_picture_if_none and pic is CanvasItem:
			(pic as CanvasItem).visible = tex != null


static func _safe_text(v: Variant) -> String:
	if typeof(v) == TYPE_STRING or typeof(v) == TYPE_STRING_NAME:
		return String(v).left(4096)
	if typeof(v) in [TYPE_INT, TYPE_BOOL]:
		return str(v)
	if typeof(v) == TYPE_FLOAT and is_finite(float(v)):
		return str(v)
	return ""


static func _safe_int(v: Variant) -> int:
	match typeof(v):
		TYPE_INT:
			return int(v)
		TYPE_BOOL:
			return 1 if v else 0
		TYPE_FLOAT:
			return int(clampf(float(v), -9223372036854775808.0, 9223372036854774784.0)) if is_finite(float(v)) else 0
	return 0


static func _safe_float(v: Variant, fallback: float) -> float:
	match typeof(v):
		TYPE_INT:
			return float(v)
		TYPE_BOOL:
			return 1.0 if v else 0.0
		TYPE_FLOAT:
			return float(v) if is_finite(float(v)) else fallback
	return fallback


func _with_slot(template: String, shown_slot: int) -> String:
	return template.replace("{slot}", str(shown_slot)).replace("%d", str(shown_slot))


## The node you picked, or else a node of the card with one of these names (`%Name` or the plain name).
func _target(picked: Node, names: Array) -> Node:
	if picked != null and is_instance_valid(picked):
		return picked
	var root: Node = owner if owner != null else get_parent()
	if root == null:
		return null
	for node_name in names:
		var found := root.get_node_or_null("%" + str(node_name))
		if found == null:
			found = root.find_child(str(node_name), true, false)
		if found != null:
			return found
	return null


func _set_text(n: Node, value: String) -> void:
	if n != null and "text" in n:
		n.set("text", value)


func _set_shown(n: Node, shown: bool) -> void:
	if n is CanvasItem:
		(n as CanvasItem).visible = shown


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if slot_number == -1:
		warnings.append("Slot Number is -1 (\"the slot being played\"): the card follows the running game and shows as empty when no game is running. Set a positive number to always show one slot.")
	elif slot_number <= 0:
		warnings.append("Choose a slot number above 0, or -1 for the slot being played. 0 is reserved for data shared by all saves and cannot be shown on a card.")
	return warnings
