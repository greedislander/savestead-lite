@tool
@icon("res://addons/save_slots/icons/save_slot_list.svg")
class_name SaveSlotList
extends Node
const Util = preload("res://addons/save_slots/save_util.gd")
## Fills a container YOU designed with one copy of YOUR slot card for every save slot.
## It has no layout, colors, windows or buttons of its own: use any Container (a VBox, a Grid, inside a
## ScrollContainer...) and a card scene that has a SaveSlot node inside.
##
## Delete and rename: put a SaveAction ("Delete this slot" / "Rename this slot") inside your card.

## The cards were (re)built. `slot_numbers` are the slots that now have a card.
signal rebuilt(slot_numbers: Array)

## The container (yours) that receives the cards.
@export var put_the_cards_inside: Container
## Your card design: a scene that contains a SaveSlot node.
@export var card_design: PackedScene
## How many cards to show: 5 shows slots 1, 2, 3, 4 and 5 (even when they are empty).
@export_range(1, 100, 1, "or_greater") var number_of_slots := 5
## Also show saves that exist in other slot numbers (for example slot 9). Leave off to show exactly the number above.
@export var also_show_other_saves := false
## Put the keyboard / gamepad selection on the first card when the list appears.
@export var select_first_card := true

@export_group("Advanced")
## Use these exact slot numbers instead of 1 to "Number Of Slots" (for example 1 and 3). Leave empty for the normal behavior.
## Only positive numbers are slots: 0 is reserved for shared data and -1 means "the slot being played"
## (a list cannot show a slot that changes). 0 and -1 are
## stripped on assignment, so they can never be stored here.
## Values stripped from Custom Slot Numbers on assignment (0/-1), kept only
## so _get_configuration_warnings() can tell the user what was dropped.
## (the setter strips them, so the stored list can never contain
## them — the warning would otherwise be dead code.)
var _stripped_custom_slots: Array[int] = []

const MAX_CARDS := 1000

@export var custom_slot_numbers: Array[int] = []:
	set(value):
		# quadratic dedupe and no cap — a huge custom list
		# froze the editor/game instantiating cards.
		var clean: Array[int] = []
		var stripped: Array[int] = []
		var seen: Dictionary = {}
		var seen_stripped: Dictionary = {}
		for v in value:
			var n := int(v)
			if n > 0 and not seen.has(n) and clean.size() < MAX_CARDS:
				seen[n] = true
				clean.append(n)
			elif n <= 0 and not seen_stripped.has(n) and stripped.size() < 16:
				seen_stripped[n] = true
				stripped.append(n)
		custom_slot_numbers = clean
		_stripped_custom_slots = stripped

var _generated: Array[Node] = []
var _queued := false


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var sm := Util.manager(self)
	if sm != null:
		sm.files_changed.connect(_queue_rebuild)
	if put_the_cards_inside != null:
		put_the_cards_inside.visibility_changed.connect(_on_container_visibility)
	_queue_rebuild()


## Build the cards again (this happens by itself when saves change or the list is shown).
func rebuild() -> void:
	_queued = false
	if Engine.is_editor_hint() or put_the_cards_inside == null or card_design == null:
		return
	# A deferred rebuild can fire after the list left the tree; get_node()
	# with an absolute path logs an error in that case, so bail out first.
	if not is_inside_tree():
		return
	var sm := Util.manager(self)
	if sm == null or not put_the_cards_inside.is_visible_in_tree():
		return  # a hidden list is rebuilt when it is shown
	for old in _generated:
		if is_instance_valid(old):
			if old.get_parent() != null:
				old.get_parent().remove_child(old)
			old.queue_free()
	_generated.clear()
	var ids := _slot_ids(sm)
	var rebuilt_ids: Array[int] = []
	for id in ids:
		var card := card_design.instantiate()
		if card == null:
			push_warning("SaveSlotList: card design could not be instantiated for slot %d." % id)
			continue
		var slot_node := SaveSlot.first_inside(card)
		card.set_meta(SaveSlot.CARD_META, true)
		if slot_node != null:
			slot_node.set("slot_number", id)  # before add_child, so the card reads the right slot in _ready
		else:
			push_warning("SaveSlotList: your card design has no SaveSlot node, so it can't show slot %d." % id)
		put_the_cards_inside.add_child(card)
		_generated.append(card)
		rebuilt_ids.append(id)
	rebuilt.emit(rebuilt_ids)
	if select_first_card:
		_focus_first.call_deferred()


func _queue_rebuild() -> void:
	if _queued:
		return
	_queued = true
	rebuild.call_deferred()


func _on_container_visibility() -> void:
	if put_the_cards_inside != null and put_the_cards_inside.is_visible_in_tree():
		_queue_rebuild()


func _base_ids() -> Array[int]:
	var found: Dictionary = {}
	if custom_slot_numbers.is_empty():
		for i in range(1, clampi(number_of_slots, 0, MAX_CARDS) + 1):
			found[i] = true
	else:
		for value in custom_slot_numbers:
			if int(value) > 0:
				found[int(value)] = true
	var result: Array[int] = []
	for key in found.keys():
		result.append(int(key))
	result.sort()
	return result


func _slot_ids(sm: Node) -> Array[int]:
	var base := _base_ids()
	if also_show_other_saves:
		var raw: Variant = sm.get_slot_ids(base)
		var out: Array[int] = []
		var seen: Dictionary = {}
		if typeof(raw) == TYPE_ARRAY:
			for v in (raw as Array):
				if out.size() >= MAX_CARDS:
					break
				if typeof(v) == TYPE_INT and int(v) > 0 and not seen.has(int(v)):
					seen[int(v)] = true
					out.append(int(v))
		return out
	return base


func _focus_first() -> void:
	if not is_inside_tree() or _generated.is_empty() or put_the_cards_inside == null or not put_the_cards_inside.is_visible_in_tree():
		return
	var first := _first_focusable(_generated[0])
	if first != null:
		first.grab_focus()


func _first_focusable(n: Node) -> Control:
	if n == null or not is_instance_valid(n):
		return null
	var stack: Array = [n]
	var visited := 0
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		visited += 1
		if visited > 100000:
			return null
		if current is BaseButton and (current as BaseButton).is_visible_in_tree() and not (current as BaseButton).disabled:
			return current as Control
		var children := current.get_children()
		for i in range(children.size() - 1, -1, -1):
			stack.append(children[i])
	return null


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if put_the_cards_inside == null:
		warnings.append("Choose the container (yours) in \"Put The Cards Inside\".")
	if card_design == null:
		warnings.append("Choose your slot card scene in \"Card Design\" (it needs a SaveSlot node inside).")
	if not _stripped_custom_slots.is_empty() or custom_slot_numbers.has(0) or custom_slot_numbers.has(-1):
		warnings.append("Custom Slot Numbers contains 0 or -1: those are not list slots (0 is reserved for shared data, -1 means \"the slot being played\") and are ignored.")
	return warnings
