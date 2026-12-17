@tool
@icon("res://addons/save_slots/icons/save_action.svg")
class_name SaveAction
extends Node
## Makes something in YOUR design save, load, start a new game, delete... You choose WHAT it does and WHEN.
## Put it under anything you designed (a button, a panel, an Area2D, the scene root...).
## It is invisible and never touches your look, hover or animation.
##
## It can also show, hide or disable something depending on whether a save exists
## (for example a "Load Game" button that only appears when there is something to load).

const Util = preload("res://addons/save_slots/save_util.gd")

enum Action {
	NONE,
	SAVE_NOW,
	CONTINUE,
	LOAD_SLOT,
	NEW_GAME,
	LOAD_OR_NEW_GAME,
	DELETE_SLOT,
	RENAME_SLOT,
	QUIT_TO_MENU,
	END_RUN,
	RELOAD_LAST,
}

## It worked. Connect your success sound / animation / message here.
signal succeeded
## It did not work (for example the file could not be written). `error` is the Godot Error code.
signal failed(error: int)
## It finished, successfully or not (`ok` tells which). Most people use `succeeded` and `failed` instead.
signal done(ok: bool)
## "Ask Before Doing It" is on: show YOUR OWN confirmation window, then call `confirm()` on this node when the player agrees.
signal confirm_requested

## What happens when this runs.
@export_enum(
	"Nothing (only show or hide)",
	"Save the game",
	"Continue (load the last save)",
	"Load this slot",
	"Start a new game in this slot (your game then loads its first scene)",
	"Load it if it exists or else start a new game",
	"Delete this slot",
	"Rename this slot",
	"End the session (your game then shows its menu - use the succeeded signal)",
	"End the run (delete this save and then your game shows its menu)",
	"Reload the last save (try again)"
) var what_to_do: int = 0:
	set(value):
		what_to_do = value
		_changed()

## Which save slot to use. Not needed when this node is inside a slot card (a SaveSlot above it decides).
## -1 (the default) means "the slot the player is playing right now" — the one meaning of -1 everywhere
## in Savestead. Only "Save the game" can use it on its own: Load, New Game, Load or New Game, Delete
## and Rename need a real slot number, so with -1 they fail and `failed` fires (pick a number, or put
## the action inside a slot card). 0 is not a slot at all (it is reserved for the data shared by all
## saves) and cannot be stored here — assigning 0 becomes -1.
@export_range(-1, 999, 1, "or_greater") var slot_number := -1:
	set(value):
		slot_number = -1 if int(value) <= 0 else int(value)
		_changed()

## Save even when the game only allows saving at save points.
@export var save_even_away_from_save_points := false

## The text box (yours) that holds the new name.
@export var name_field: LineEdit

## Don't act right away: send `confirm_requested` first so you can show your own "Are you sure?" window.
## Then call `confirm()` on this node when the player says yes.
@export var ask_before_doing_it := false

@export_group("Run When")
## The node whose signal starts this. Leave empty to use the node this one is under.
@export var run_on_node: Node:
	set(value):
		run_on_node = value
		_changed()
## The signal that starts it. "pressed" is what a button sends when clicked. Pick from the list or type one.
@export var run_on_signal := "pressed"

@export_group("Show / Hide Rules")
## Show the node below only when this is true. "Always" means this node never shows or hides anything.
@export_enum("Always", "A save exists", "No save exists") var visible_only_if: int = 0:
	set(value):
		visible_only_if = value
		_changed()
## What to do when the rule is not met: hide it, or keep it on screen but disabled (only works for buttons).
@export_enum("Hide it", "Disable it (buttons only)") var otherwise: int = 0:
	set(value):
		otherwise = value
		_changed()
## The node (yours) that is shown, hidden or disabled. Leave empty to use the node this one is under.
@export var node_to_show_hide: CanvasItem

var _card: Node = null


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	_connect_trigger()
	var sm := _manager()
	if sm != null:
		sm.files_changed.connect(_refresh_visibility)
		sm.slot_deleted.connect(_on_slot_event)
		sm.new_game_started.connect(_on_slot_event)
		sm.saved.connect(_on_slot_event)
		sm.loaded.connect(_on_slot_event)
		sm.session_ended.connect(_refresh_visibility)
	_card = _find_slot_node()
	if _card != null and _card.has_signal("refreshed"):
		_card.refreshed.connect(_on_card_refreshed)
	_refresh_visibility()


## Run it now. (The "Run When" signal calls this; you can also connect any signal to it yourself.)
func trigger() -> void:
	if Engine.is_editor_hint() or what_to_do == Action.NONE:
		return
	if _manager() == null:
		return
	if ask_before_doing_it:
		confirm_requested.emit()
		return
	await _run()


## Call this from your own "Are you sure?" window when the player agrees (needs "Ask Before Doing It").
func confirm() -> void:
	# confirm() bypassed trigger()'s editor/NONE/manager checks.
	if Engine.is_editor_hint() or what_to_do == Action.NONE or _manager() == null:
		return
	await _run()


## The slot this works on: the slot card's slot if there is one, else `slot_number`.
func get_target_slot() -> int:
	if _card != null and is_instance_valid(_card):
		var raw: Variant = _card.get("slot_number")
		return int(raw) if typeof(raw) == TYPE_INT else slot_number
	return slot_number


func _run() -> void:
	var sm := _manager()
	if sm == null:
		return
	var target := get_target_slot()
	if what_to_do == Action.SAVE_NOW and target <= 0:
		target = -1  # no slot chosen: save the slot being played
	elif _uses_slot(what_to_do) and target <= 0:
		_finish(ERR_INVALID_PARAMETER)
		return
	var err: int = OK
	match what_to_do:
			Action.SAVE_NOW:
				# save_game() OK only means "queued"; succeeded/failed
				# must wait for the real on-disk result.
				err = await sm.save_game_async(target, {}, save_even_away_from_save_points)
			Action.CONTINUE:
				err = await sm.continue_game()
			Action.LOAD_SLOT:
				err = await sm.load_game(target)
			Action.NEW_GAME:
				err = sm.new_game(target)
			Action.LOAD_OR_NEW_GAME:
				if sm.has_save(target):
					err = await sm.load_game(target)
				else:
					err = sm.new_game(target)
			Action.DELETE_SLOT:
				# delete_slot() returns Error now, so no
				# pre-check is needed — deleting nothing reports failure.
				err = sm.delete_slot(target)
			Action.RENAME_SLOT:
				if name_field == null:
					err = ERR_UNCONFIGURED
				elif not sm.has_save(target):
					err = ERR_FILE_NOT_FOUND
				else:
					err = sm.set_slot_name(target, name_field.text)
			Action.QUIT_TO_MENU:
				sm.end_session()
			Action.END_RUN:
				# end_run() reports a failed delete; discarding it
				# fired succeeded while the save was still on disk.
				err = sm.end_run()
			Action.RELOAD_LAST:
				err = await sm.reload_last_save()
			_:
				# a forged action fell through with err=OK.
				err = ERR_INVALID_PARAMETER
	_finish(err)


func _finish(err: int) -> void:
	done.emit(err == OK)
	if err == OK:
		succeeded.emit()
	else:
		failed.emit(err)


func _uses_slot(a: int) -> bool:
	return a in [Action.SAVE_NOW, Action.LOAD_SLOT, Action.NEW_GAME, Action.LOAD_OR_NEW_GAME, Action.DELETE_SLOT, Action.RENAME_SLOT]


func _manager() -> Node:
	return Util.manager(self)


# --- trigger ---------------------------------------------------------------

func _trigger_source() -> Node:
	return run_on_node if run_on_node != null else get_parent()


func _connect_trigger() -> void:
	if what_to_do == Action.NONE or run_on_signal == "":
		return
	var src := _trigger_source()
	if not Util.connect_signal(src, run_on_signal, trigger):
		push_warning("SaveAction '%s': %s has no signal '%s'. Change 'Run When', or connect a signal to trigger() yourself." % [name, str(src), run_on_signal])


# --- slot card lookup ------------------------------------------------------

## The SaveSlot of the card this action is in. The rule is shared with SaveSlotList and the Project Check (see SaveSlot.find_for).
func _find_slot_node() -> Node:
	return SaveSlot.find_for(self)


func _on_slot_event(_slot: int) -> void:
	_refresh_visibility()


func _on_card_refreshed(_info: Dictionary) -> void:
	_refresh_visibility()


# --- show / hide -----------------------------------------------------------

func _visual() -> Node:
	return node_to_show_hide if node_to_show_hide != null else get_parent()


## Which slot the show / hide rule looks at, and whether there is one:
## 1. the slot card this action is inside (even if the card's number is -1: that card follows the slot being played),
## 2. the Slot Number set on this node (above 0),
## 3. for "Save the game" with no number: the slot being played right now.
## Returns -1 when none of these gives a slot (for example "Save the game" before any game was started).
func _slot_for_rules() -> int:
	if _card != null and is_instance_valid(_card):
		var raw_card_slot: Variant = _card.get("slot_number")
		return int(raw_card_slot) if typeof(raw_card_slot) == TYPE_INT else -1
	if slot_number > 0:
		return slot_number
	if what_to_do == Action.SAVE_NOW:
		var sm := _manager()
		if sm != null and sm.session_active and sm.current_slot > 0:
			return sm.current_slot
	return -1


func _condition_met() -> bool:
	if visible_only_if != 1 and visible_only_if != 2:
		return true
	var sm := _manager()
	if sm == null:
		return true
	var exists: bool
	if _uses_slot(what_to_do):
		var target := _slot_for_rules()
		if target > 0:
			exists = sm.has_save(target)
		elif what_to_do == Action.SAVE_NOW:
			exists = sm.get_last_slot() >= 0   # no slot being played yet: is there any save at all?
		else:
			exists = false   # a slot action with no slot chosen has nothing to look at
	else:
		exists = sm.get_last_slot() >= 0
	return exists if visible_only_if == 1 else not exists


func _refresh_visibility() -> void:
	if Engine.is_editor_hint() or not is_inside_tree():
		return
	if visible_only_if == 0:
		return
	var target := _visual()
	if target == null:
		return
	var ok := _condition_met()
	if otherwise == 1 and target is BaseButton:
		(target as BaseButton).disabled = not ok
		(target as CanvasItem).visible = true
	elif target is CanvasItem:
		(target as CanvasItem).visible = ok


# --- Inspector -------------------------------------------------------------

func _changed() -> void:
	notify_property_list_changed()
	if Engine.is_editor_hint():
		if is_inside_tree():
			update_configuration_warnings()
	else:
		_refresh_visibility()


func _card_above() -> bool:
	return is_inside_tree() and _find_slot_node() != null


## Only show the options that matter for the chosen action.
func _validate_property(property: Dictionary) -> void:
	var prop := str(property.name)
	var hidden := false
	match prop:
		"slot_number":
			hidden = not _uses_slot(what_to_do) or _card_above()
		"save_even_away_from_save_points":
			hidden = what_to_do != Action.SAVE_NOW
		"name_field":
			hidden = what_to_do != Action.RENAME_SLOT
		"ask_before_doing_it", "run_on_node", "run_on_signal":
			hidden = what_to_do == Action.NONE
		"otherwise", "node_to_show_hide":
			hidden = visible_only_if == 0
	if hidden:
		property.usage = PROPERTY_USAGE_STORAGE  # kept in the scene, hidden in the Inspector
		return
	if prop == "run_on_signal":
		var src := _trigger_source()
		if src != null:
			property.hint = PROPERTY_HINT_ENUM_SUGGESTION
			property.hint_string = ",".join(Util.signal_choices(src))


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if what_to_do != Action.NONE and run_on_signal != "":
		var src := _trigger_source()
		if src == null or not src.has_signal(run_on_signal):
			warnings.append("'%s' has no signal called '%s'. Change \"Run When\", or connect a signal to trigger() yourself." % [str(src.name) if src != null else "?", run_on_signal])
	if _uses_slot(what_to_do) and what_to_do != Action.SAVE_NOW and slot_number <= 0 and not _card_above():
		warnings.append("Choose a slot number above 0 (or put this inside a slot card). -1 means \"the slot being played\", which only \"Save the game\" can use; 0 is reserved for shared data and is not a slot.")
	if what_to_do == Action.RENAME_SLOT and name_field == null:
		warnings.append("\"Rename this slot\" needs a Name Field (your text box).")
	if visible_only_if != 0 and not (_visual() is CanvasItem):
		warnings.append("\"Visible Only If\" needs something that can be shown or hidden (a Control or Node2D). Set \"Node To Show / Hide\".")
	if what_to_do in [Action.CONTINUE, Action.LOAD_SLOT, Action.RELOAD_LAST] and visible_only_if == 0:
		warnings.append("This does nothing when there is no save. Consider \"Visible Only If\" = \"A save exists\".")
	return warnings
