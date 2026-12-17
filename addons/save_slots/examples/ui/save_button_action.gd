class_name SSSaveButtonAction
extends Button
## SSSaveButtonAction — a Button that runs one save action, no code .
##
## The no-code counterpart to SaveAction (which lives UNDER a button and
## needs wiring): this node IS the button. Pick what it does in the
## Inspector, drop it on any screen, done. It talks to SaveManager only
## through the public API, like every ready-made menu.
##
## SSSaveButtonAction (Button, text "Save Game")
## ├── Action = Save Game
## └── Slot Number = -1 (the slot being played)
##
## Slot -1 means "the slot being played" for Save / Load / Delete (Load and
## Delete fall back to the last played slot, like SaveTrigger). New Game
## needs a real slot number (or -1 = first empty slot is NOT a thing: use
## Continue for that — see below). Continue loads the last played slot.
## `force_save` passes force=true to save_game, so the button can save
## anywhere even in Save Points Only mode (same as SSSaveMenu's force_save).
## The result arrives on `action_finished(action, err)`; a missing manager
## disables the button instead of crashing.

const MenuUtil = preload("res://addons/save_slots/examples/ui/save_menu_util.gd")

enum ButtonAction { SAVE_GAME, LOAD_GAME, NEW_GAME, CONTINUE_GAME, DELETE_SLOT, QUICK_SAVE, QUICK_LOAD }

## What this button does.
@export var action: ButtonAction = ButtonAction.SAVE_GAME
## Which slot: -1 = the slot being played (Save / Load / Delete fall back to
## the last played slot); New Game needs a real slot number.
@export var slot_number := -1
## Save even in Save Points Only mode (Save Game only).
@export var force_save := false

## Emitted when the action finishes: (action, err) with the real
## result — OK only when the save landed / the load finished.
signal action_finished(action: ButtonAction, err: int)

var _in_flight := false


func _ready() -> void:
	pressed.connect(run_action)
	refresh_enabled()


## Grey out when there is no manager to talk to (never a crash on press).
func refresh_enabled() -> void:
	disabled = MenuUtil.manager_of(self) == null


## Run the action now (the pressed handler calls this — tests call it too).
## Returns OK when the attempt was accepted (the real result arrives on
## `action_finished`), or the immediate refusal Error.
func run_action() -> Error:
	if _in_flight:
		return ERR_SKIP
	var sm := MenuUtil.manager_of(self)
	if sm == null:
		action_finished.emit(action, ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	if slot_number == 0 or slot_number < -1:
		action_finished.emit(action, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	if action == ButtonAction.NEW_GAME and slot_number < 1:
		action_finished.emit(action, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	if action not in [ButtonAction.SAVE_GAME, ButtonAction.LOAD_GAME,
			ButtonAction.NEW_GAME, ButtonAction.CONTINUE_GAME,
			ButtonAction.DELETE_SLOT, ButtonAction.QUICK_SAVE, ButtonAction.QUICK_LOAD]:
		action_finished.emit(action, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	_in_flight = true
	_run(sm)
	return OK


func _run(sm: Node) -> void:
	var err: Error = OK
	match action:
		ButtonAction.SAVE_GAME:
			# save_game() OK only means "queued"; wait for the disk.
			if sm.has_method("save_game_async"):
				err = await sm.save_game_async(slot_number, {}, force_save)
			else:
				err = sm.save_game(slot_number, {}, force_save)
		ButtonAction.LOAD_GAME, ButtonAction.QUICK_LOAD:
			err = await sm.load_game(_resolve_slot(sm))
		ButtonAction.NEW_GAME:
			err = sm.new_game(slot_number)
		ButtonAction.CONTINUE_GAME:
			err = await sm.continue_game()
		ButtonAction.DELETE_SLOT:
			# a manager/mock returning void assigned Nil to the
			# typed Error and aborted before action_finished.
			var raw_delete: Variant = sm.delete_slot(_resolve_slot(sm))
			err = int(raw_delete) as Error if typeof(raw_delete) == TYPE_INT else OK
		ButtonAction.QUICK_SAVE:
			if sm.has_method("save_game_async"):
				err = await sm.save_game_async(_resolve_slot(sm), {}, true)
			else:
				err = sm.save_game(_resolve_slot(sm), {}, true)
	_in_flight = false
	action_finished.emit(action, err)


## The slot this button acts on: the export, or the last played slot.
func _resolve_slot(sm: Node) -> int:
	if slot_number > 0:
		return slot_number
	if sm.has_method("get_last_slot"):
		var raw_last: Variant = sm.get_last_slot()
		if typeof(raw_last) == TYPE_INT and int(raw_last) >= 1:
			return int(raw_last)
	if sm.has_method("get_current_slot"):
		var raw_current: Variant = sm.get_current_slot()
		if typeof(raw_current) == TYPE_INT and int(raw_current) >= 1:
			return int(raw_current)
	return 1
