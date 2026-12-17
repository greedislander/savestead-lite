@tool
@icon("res://addons/save_slots/icons/save_trigger.svg")
class_name SaveTrigger
extends Node
## SaveTrigger — save / load on touch, key, timer or signal .
##
## SavePoint2D/3D only fire when a body walks into them (or presses a key
## while inside). A trigger fires on ANY of four events, with no area and no
## body required:
##
## MANUAL — connect any signal to trigger() (a boss dying, a quest
## completing, a dialogue ending, a button pressed).
## INPUT_ACTION — a key / joypad button / mouse button, anywhere in the
## level (a "press F to quicksave here" zone without an area).
## TIMER — every N seconds while this node is in the tree (a
## checkpoint that saves the run on a schedule).
## BODY_ENTERED — like SavePoint's ON_ENTER, but the PARENT must be the
## Area2D / Area3D: drop this node under any area you
## already have instead of adding a second save point.
##
## The action is SAVE (the current game, like SavePoint's Save Only),
## LOAD (a slot — see `slot`) or CHECKPOINT (save + store a respawn point,
## like SavePoint's Checkpoint). Limits mirror SavePoint: cooldown,
## one-shot and an optional `condition` callable. Only a successful
## trigger starts the cooldown or uses the one shot.
##
## A trigger is a developer-placed device like a SavePoint, so SAVE works
## even in Save Points Only mode (the save is forced, as SavePoint does).
## SAVE / LOAD / CHECKPOINT finish asynchronously: `triggered` fires
## only with the REAL result (the save on disk, the load done), and
## only a successful result starts the cooldown or spends the
## one-shot. trigger() itself returns OK when the attempt was
## accepted, ERR_SKIP when a limit blocked it, or the immediate
## refusal Error.

const Common = preload("res://addons/save_slots/save_point_common.gd")
const Util = preload("res://addons/save_slots/save_util.gd")

enum TriggerMode { MANUAL, INPUT_ACTION, TIMER, BODY_ENTERED }
enum TriggerAction { SAVE, LOAD, CHECKPOINT }

## What fires this trigger.
@export var trigger_mode: TriggerMode = TriggerMode.MANUAL
## What happens when it fires.
@export var trigger_action: TriggerAction = TriggerAction.SAVE
## SAVE: -1 = the slot being played, N = that slot. LOAD: -1 = the last
## played slot (SaveManager.get_last_slot()), falling back to slot 1.
## CHECKPOINT ignores this (a checkpoint always saves the current game).
@export var slot := -1
## Input action used when trigger_mode = INPUT_ACTION.
## Godot 4.4 compat: PROPERTY_HINT_INPUT_NAME exists only since 4.5, so the
## hint is written as its numeric value (43, measured on 4.7.2; PropertyHint
## values are append-only, so 43 is the 4.5 value too). On 4.4 the editor
## ignores the unknown hint and shows a plain text field; on 4.5+ it shows
## the input-action picker. Runtime behaviour is identical on all versions.
const INPUT_NAME_HINT := 43
@export_custom(INPUT_NAME_HINT, "show_builtin,loose_mode") var input_action: StringName = &"ui_accept"
## Seconds between fires when trigger_mode = TIMER. 0 = never (manual only).
@export var interval_seconds := 10.0
## Start the timer on ready (TIMER mode). Off = call start_timer() yourself.
@export var auto_start_timer := true
## Only bodies in this group can fire the trigger (BODY_ENTERED mode).
## "*" allows any body (explicit opt-in, same as SavePoint).
@export var who_can_use: StringName = Common.DEFAULT_GROUP
## Extra groups that may fire the trigger. Non-empty replaces who_can_use
## (same rule as SavePoint's who_can_use_groups).
@export var who_can_use_groups: Array[StringName] = []
## Seconds after a successful trigger before it can fire again. 0 = none.
@export var cooldown_seconds := 0.0
## After one successful trigger this node never fires again (until reset_trigger()).
@export var one_shot := false
## Optional extra rule, set from code (not the Inspector): a Callable taking
## the triggering body (or null) and returning bool. Invalid = no condition.
var condition: Callable
## Your own data stored with the checkpoint (room number, chapter...).
## CHECKPOINT action only. After a load, `SaveManager.checkpoint_restored`
## gives it back — same as SavePoint.
@export var checkpoint_data: Dictionary = {}
## Where a CHECKPOINT stores the player: an explicit position (Vector2 /
## Vector3), or null = the PARENT node's position when the parent is a
## Node2D / Node3D (drop the trigger under the player spawn), else
## Vector2.ZERO. A plain Node has no position of its own to store.
@export var checkpoint_position: Variant = null

## Fired when a trigger attempt finishes: (action, slot, err) with
## the real result — OK only when the save landed / load finished.
signal triggered(action: TriggerAction, slot: int, err: int)

var _last_fired_msec := -1
var _used_up := false
var _in_flight := false
var _timer: Timer


func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	if trigger_mode == TriggerMode.BODY_ENTERED and not (get_parent() is Area2D or get_parent() is Area3D):
		warnings.append("BODY_ENTERED needs this node under an Area2D or Area3D (its body_entered signal is used). Other modes work anywhere.")
	if trigger_mode == TriggerMode.INPUT_ACTION and not InputMap.has_action(input_action):
		warnings.append("Input Action \"%s\" is not in the Input Map." % input_action)
	if trigger_mode == TriggerMode.TIMER and interval_seconds <= 0.0:
		warnings.append("Interval Seconds is 0, so the timer never fires. Set it above 0 or use another trigger mode.")
	return warnings


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	match trigger_mode:
		TriggerMode.TIMER:
			if auto_start_timer:
				start_timer()
		TriggerMode.BODY_ENTERED:
			var parent := get_parent()
			if parent is Area2D:
				(parent as Area2D).body_entered.connect(_on_body_entered)
			elif parent is Area3D:
				(parent as Area3D).body_entered.connect(_on_body_entered)
			else:
				push_warning("Savestead SaveTrigger: BODY_ENTERED needs an Area2D/Area3D parent; trigger() still works from code.")


func _unhandled_input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if trigger_mode == TriggerMode.INPUT_ACTION and input_action != &"" and InputMap.has_action(input_action) and event.is_action_pressed(input_action):
		# an empty/unknown action errored on every input event,
		# and the event was consumed even when the trigger failed.
		if trigger() == OK:
			get_viewport().set_input_as_handled()


func _on_body_entered(body: Node) -> void:
	var sm := Util.manager(self)
	if Common.can_use_multi(who_can_use, who_can_use_groups, body, sm != null):
		trigger(body)


func _on_timer_timeout() -> void:
	trigger()


## Start (or restart) the timer. TIMER mode only; harmless in other modes.
func start_timer() -> void:
	# Timer accepts NaN/INF wait_time (never fires, no error)
	# and a microscopic interval save-spammed every frame.
	if not is_finite(interval_seconds) or interval_seconds <= 0.0:
		return
	if _timer == null:
		_timer = Timer.new()
		_timer.name = "SaveTriggerTimer"
		_timer.timeout.connect(_on_timer_timeout)
		add_child(_timer)
	_timer.wait_time = clampf(interval_seconds, 0.01, 31536000.0)
	_timer.start()


## Stop the timer (TIMER mode). start_timer() starts it again.
func stop_timer() -> void:
	if _timer != null:
		_timer.stop()


## Fire the trigger now. `body` is the triggering body (or null for a direct
## call / timer / key): the condition callable gets it. Returns OK when the
## attempt was accepted (the real result arrives on `triggered`), ERR_SKIP
## when a limit blocked it, or the immediate refusal Error.
func trigger(body: Node = null) -> Error:
	if _used_up or _in_flight:
		return ERR_SKIP
	if not Common.cooldown_ready(_last_fired_msec, cooldown_seconds, Time.get_ticks_msec()):
		return ERR_SKIP
	if not Common.condition_allows(condition, body):
		return ERR_SKIP
	var sm := Util.manager(self)
	if sm == null:
		return ERR_UNCONFIGURED
	var target_slot := _resolve_slot(sm)
	# Immediate refusals report synchronously; everything else runs
	# to its real result in _run() before `triggered` fires. The old
	# form reported OK at queue time (and for LOAD unconditionally),
	# spending the one-shot on saves/loads that then failed.
	if trigger_action == TriggerAction.SAVE and slot != -1 and slot <= 0:
		triggered.emit(trigger_action, target_slot, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	if trigger_action == TriggerAction.LOAD and (slot == 0 or slot < -1):
		triggered.emit(trigger_action, target_slot, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	if trigger_action not in [TriggerAction.SAVE, TriggerAction.LOAD, TriggerAction.CHECKPOINT]:
		triggered.emit(trigger_action, target_slot, ERR_INVALID_PARAMETER)
		return ERR_INVALID_PARAMETER
	_in_flight = true
	_run(sm, target_slot)
	return OK


func _run(sm: Node, target_slot: int) -> void:
	var err: Error = OK
	match trigger_action:
		TriggerAction.SAVE:
			if sm.has_method("save_game_async"):
				err = await sm.save_game_async(slot, {}, true, null, slot == -1)
			elif slot == -1:
				err = sm.save_current_state()
			else:
				err = sm.save_game(slot, {}, true)
		TriggerAction.LOAD:
			err = await sm.load_game(target_slot)
		TriggerAction.CHECKPOINT:
			if sm.has_method("save_game_async"):
				err = await sm.save_game_async(-1, {}, true, _trigger_position(), false, checkpoint_data)
			else:
				err = sm.save_at_point(_trigger_position(), checkpoint_data)
	_in_flight = false
	if err == OK:
		_last_fired_msec = Time.get_ticks_msec()
		if one_shot:
			_used_up = true
	triggered.emit(trigger_action, target_slot, err)


## Re-arm a one-shot trigger (and clear its cooldown) so it can fire again.
func reset_trigger() -> void:
	_used_up = false
	_in_flight = false
	_last_fired_msec = -1


## True after a one-shot trigger fired once (until reset_trigger()).
func is_used_up() -> bool:
	return _used_up


## The slot LOAD will load (the resolved value, not the raw export).
func _resolve_slot(sm: Node) -> int:
	if slot > 0:
		return slot
	if sm.has_method("get_last_slot"):
		var raw_last: Variant = sm.get_last_slot()
		if typeof(raw_last) == TYPE_INT and int(raw_last) >= 1:
			return int(raw_last)
	return 1


## The checkpoint position: the explicit `checkpoint_position` when set,
## else the PARENT node's position when it is a Node2D / Node3D, else
## Vector2.ZERO (a plain Node has no position to store).
func _trigger_position() -> Variant:
	if checkpoint_position is Vector2 and (checkpoint_position as Vector2).is_finite():
		return checkpoint_position
	if checkpoint_position is Vector3 and (checkpoint_position as Vector3).is_finite():
		return checkpoint_position
	var parent := get_parent()
	if parent is Node2D:
		return (parent as Node2D).global_position
	if parent is Node3D:
		return (parent as Node3D).global_position
	return Vector2.ZERO
