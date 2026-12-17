@tool
@icon("res://addons/save_slots/icons/save_point_2d.svg")
class_name SavePoint2D
extends Area2D
## Save trigger. Give it a CollisionShape2D.
## Who can use it: only bodies in the "player" group by default. Set
## "Who Can Use" to another group to limit it to that group, or to "*"
## to allow any body (an enemy walking over it with ON_ENTER saves the
## game). "Who Can Use Groups" (below) accepts a LIST of groups instead:
## when the list is non-empty it replaces "Who Can Use" — any body in ANY
## listed group may use the point. An empty value means the "player"
## group; set "*" to allow any body.
## Limits: "Cooldown Seconds" blocks a second save until the time passes;
## "One Shot" lets the point save exactly once; "Condition" (set from code,
## func(body) -> bool) is an extra rule that must allow the save.
## The default is Checkpoint (save and update the respawn point). Select
## Save Point in Save Behavior to save without moving the respawn point.
## Input order: ON_BUTTON listens with _unhandled_input, so a UI control
## that consumes the interact action first blocks the save point silently
## (the editor warning says so).

const Common = preload("res://addons/save_slots/save_point_common.gd")
const Util = preload("res://addons/save_slots/save_util.gd")

enum Trigger { ON_BUTTON, ON_ENTER }
enum SaveBehavior { SAVE_ONLY, CHECKPOINT }

@export var trigger: Trigger = Trigger.ON_BUTTON:
	set(value):
		trigger = value
		update_configuration_warnings()
## Input action (Project Settings > Input Map) used when trigger = ON_BUTTON.
## Godot 4.4 compat: PROPERTY_HINT_INPUT_NAME exists only since 4.5, so the
## hint is written as its numeric value (43, measured on 4.7.2; PropertyHint
## values are append-only, so 43 is the 4.5 value too). On 4.4 the editor
## ignores the unknown hint and shows a plain text field; on 4.5+ it shows
## the input-action picker. Runtime behaviour is identical on all versions.
const INPUT_NAME_HINT := 43
@export_custom(INPUT_NAME_HINT, "show_builtin,loose_mode") var interact_action: StringName = &"ui_accept":
	set(value):
		interact_action = value
		update_configuration_warnings()
@export var respawn_offset := Vector2.ZERO
## Only bodies in this group can use the save point. Default "player".
## Set to "*" to allow any body (explicit opt-in).
@export var who_can_use: StringName = Common.DEFAULT_GROUP
## Extra groups that may use the save point. When this list is NON-EMPTY it
## replaces "Who Can Use" above: any body in ANY listed group may use it.
## Put "*" in the list to allow any body. Leave it empty to keep the
## single-group behaviour (old scenes keep working unchanged).
@export var who_can_use_groups: Array[StringName] = []
@export_group("Limits")
## Seconds after a successful save before this point can save again. 0 = no cooldown.
@export var cooldown_seconds := 0.0
## After one successful save this point never saves again (until reset_save_point()).
@export var one_shot := false
## Optional extra rule, set from code (not the Inspector): a Callable taking the
## triggering body (or null for a direct save_here() call) and returning bool.
## A save only happens while it returns true. Invalid = no condition.
var condition: Callable
## Your own data stored with this checkpoint (room number, chapter...). After a load, `SaveManager.checkpoint_restored` gives it back.
@export var checkpoint_data: Dictionary = {}
@export_group("Save Behavior")
## Checkpoint is the default, so scenes made with older builds keep updating the stored checkpoint.
@export_enum("Save Point (save only)", "Checkpoint (save and update respawn)") var save_behavior: int = SaveBehavior.CHECKPOINT

## A body that may use this save point came in / went out (any body, or only the ones in the group you chose).
signal accepted_body_entered(body: Node)
signal accepted_body_exited(body: Node)
signal saved_here

## Optional: your own prompt ("Press E to save"). It is hidden at the start and shown only while
## an accepted body stands inside, so it never has to be wired by code.
@export var prompt: CanvasItem

var _bodies_inside := {}
## Time.get_ticks_msec() of the last successful save (-1 = never). Drives the cooldown.
var _last_saved_msec := -1
## True after a one-shot point saved once (reset_save_point() re-arms it).
var _used_up := false


func _get_configuration_warnings() -> PackedStringArray:
	var has_shape := false
	for child in get_children():
		if child.get_class() in ["CollisionShape2D", "CollisionPolygon2D"]:
			has_shape = true
	return Common.config_warnings(who_can_use, has_shape, "CollisionShape2D", trigger == Trigger.ON_BUTTON, interact_action, who_can_use_groups)


func _ready() -> void:
	if Engine.is_editor_hint():
		# Re-check the yellow-triangle warning when a collision shape is added or removed.
		if not child_order_changed.is_connected(update_configuration_warnings):
			child_order_changed.connect(update_configuration_warnings)
		return
	if prompt != null:
		prompt.visible = false
	body_entered.connect(_on_enter)
	body_exited.connect(_on_exit)


func _can_use(body: Node) -> bool:
	var sm := Util.manager(self)
	return Common.can_use_multi(who_can_use, who_can_use_groups, body, sm != null)


func _on_enter(body: Node) -> void:
	if not _can_use(body):
		return
	Common.note_enter(_bodies_inside, body)
	if prompt != null and trigger == Trigger.ON_BUTTON and not _used_up:
		prompt.visible = true
	accepted_body_entered.emit(body)
	if trigger == Trigger.ON_ENTER:
		save_here(body)


func _on_exit(body: Node) -> void:
	# exit rechecked eligibility — a body that left its group
	# (or whose manager vanished) while inside stayed tracked, so
	# the prompt stuck and ON_BUTTON could save from anywhere.
	var tracked := body != null and _bodies_inside.has(body.get_instance_id())
	if tracked or _can_use(body):
		Common.note_exit(_bodies_inside, body)
		if prompt != null and not _has_bodies_inside():
			prompt.visible = false
		accepted_body_exited.emit(body)


func _unhandled_input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if trigger == Trigger.ON_BUTTON and _has_bodies_inside() and interact_action != &"" and InputMap.has_action(interact_action) and event.is_action_pressed(interact_action):
		save_here(Common.first_body(_bodies_inside))
		get_viewport().set_input_as_handled()


func _has_bodies_inside() -> bool:
	return Common.has_bodies_inside(_bodies_inside)


## Save through this point, honouring one-shot, cooldown and condition. A
## failed save (manager error, condition false, cooldown active) consumes
## nothing: only a successful save starts the cooldown or uses the one shot.
## `body` is the triggering body (or null for a direct call); the condition
## callable gets it.
func save_here(body: Node = null) -> void:
	if _used_up:
		return
	if not Common.cooldown_ready(_last_saved_msec, cooldown_seconds, Time.get_ticks_msec()):
		return
	if not Common.condition_allows(condition, body):
		return
	var sm := Util.manager(self)
	if sm == null:
		return
	# a forged save_behavior fell into the checkpoint branch,
	# and a NaN/INF respawn offset stored a poisoned respawn point.
	if save_behavior != SaveBehavior.SAVE_ONLY and save_behavior != SaveBehavior.CHECKPOINT:
		return
	if save_behavior == SaveBehavior.CHECKPOINT and (not respawn_offset.is_finite() or not global_position.is_finite()):
		return
	var err: int = sm.save_current_state() if save_behavior == SaveBehavior.SAVE_ONLY else sm.save_at_point(global_position + respawn_offset, checkpoint_data)
	if err == OK:
		_last_saved_msec = Time.get_ticks_msec()
		if one_shot:
			_used_up = true
			if prompt != null:
				prompt.visible = false
		saved_here.emit()


## Re-arm a one-shot point (and clear its cooldown) so it can save again.
func reset_save_point() -> void:
	_used_up = false
	_last_saved_msec = -1
