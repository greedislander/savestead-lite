extends RefCounted
## SavePointCommon - the behaviour shared by SavePoint2D and SavePoint3D.
## The two nodes cannot share a base class (Area2D vs Area3D), so the
## identical logic lives here as static helpers and both nodes delegate to
## it. A rule changed here changes both dimensions at once; the suite pins
## the shared behaviour through both node types.
##
## Who can use a save point:
## - default: only bodies in the "player" group. "player" is the group
## the demo, the test scenes and plugin.gd _group_suggestions() use.
## - who_can_use = "*": explicit opt-in to the old permissive behaviour
## (any body). "*" is a sentinel, never a real group lookup: no group
## is ever named "*".
## - who_can_use = "" (stored by older scenes, where the
## default was empty = any body): now means the "player" group, so an
## upgraded scene becomes safe instead of silently dead (is_in_group("")
## is false for every body) or silently permissive. Authors who relied
## on the old default set who_can_use = "*" to keep it.

## Default group that may use a save point.
const DEFAULT_GROUP := &"player"
## Explicit opt-in for the old permissive behaviour: any body may use it.
const ANY_BODY := &"*"


## The group a stored value actually means ("" = the old default).
static func effective_group(who_can_use: StringName) -> StringName:
	return DEFAULT_GROUP if who_can_use == &"" else who_can_use


## True when this body may use a save point with this setting.
static func can_use(who_can_use: StringName, body: Node, has_manager: bool) -> bool:
	if not is_instance_valid(body):
		return false
	if not has_manager:
		return false
	if who_can_use == ANY_BODY:
		return true
	return body.is_in_group(effective_group(who_can_use))


## True when this body may use a save point with a GROUP LIST .
## A non-empty list REPLACES the single who_can_use value: the body may use the
## point when it is in ANY listed group ("*" in the list means any body, the
## same opt-in as the single value). An empty list falls back to can_use(),
## so scenes saved before the list existed behave exactly as before.
static func can_use_multi(who_can_use: StringName, groups: Array, body: Node, has_manager: bool) -> bool:
	if not is_instance_valid(body):
		return false
	if not has_manager:
		return false
	# who_can_use="*" was checked before the list, so a
	# restrictive group list was overridden by the single value —
	# the opposite of the documented "non-empty list replaces it".
	if groups.is_empty():
		if who_can_use == ANY_BODY:
			return true
		return body.is_in_group(effective_group(who_can_use))
	var checked := 0
	for g in groups:
		checked += 1
		if checked > 256:
			break
		if typeof(g) != TYPE_STRING and typeof(g) != TYPE_STRING_NAME:
			continue
		var group := StringName(String(g))
		if String(group).length() > 256:
			continue
		if group == ANY_BODY:
			return true
		if group != &"" and body.is_in_group(group):
			return true
	return false


## True when the cooldown after the last successful save has passed .
## cooldown_seconds <= 0 means no cooldown; last_saved_msec < 0 means "never
## saved". Times are Time.get_ticks_msec().
static func cooldown_ready(last_saved_msec: int, cooldown_seconds: float, now_msec: int) -> bool:
	if cooldown_seconds <= 0.0 or last_saved_msec < 0:
		return true
	# int(INF * 1000) / int(NaN * 1000) wrap to INT64_MIN, so
	# an infinite cooldown read as "ready immediately". A non-finite
	# or absurd cooldown is simply not ready yet.
	if not is_finite(cooldown_seconds) or cooldown_seconds > 1.0e12:
		return false
	return now_msec - last_saved_msec >= int(cooldown_seconds * 1000.0)


## True when the optional condition allows a save . An invalid
## Callable means "no condition". The callable gets the triggering body (or
## null for a direct save_here() call) and must return true to allow the save.
static func condition_allows(condition: Callable, body: Node) -> bool:
	if not condition.is_valid():
		return true
	var result: Variant = condition.call(body)
	# bool(container/String) aborted; only exact true allows.
	return typeof(result) == TYPE_BOOL and bool(result)


## The editor warnings for a save point. Callers pass what differs between
## 2D and 3D (shape class names, trigger mode, interact action). `groups` is
## the optional group list: when it is non-empty it decides who may use the
## point, so the single-value warnings do not apply to it.
static func config_warnings(who_can_use: StringName, has_shape: bool, shape_label: String, trigger_is_button: bool, interact_action: StringName, groups: Array = []) -> PackedStringArray:
	var warnings := PackedStringArray()
	if not has_shape:
		warnings.append("Add a %s as a child, otherwise nothing can ever trigger this save point." % shape_label)
	if trigger_is_button and not ProjectSettings.has_setting("input/" + str(interact_action)) and not InputMap.has_action(interact_action):
		warnings.append("Interact Action \"%s\" is not in the Input Map. Pick one from the list." % interact_action)
	if trigger_is_button:
		# ON_BUTTON listens with _unhandled_input, so the
		# point silently never fires when a UI control above it consumes
		# the interact action first. Say so here, where the buyer sets
		# the trigger — a silent save point is otherwise undebuggable.
		warnings.append("ON_BUTTON listens with _unhandled_input: if a UI control (button, menu, dialog) consumes the \"%s\" action first, this save point silently never fires. Keep UI from handling that action first, or use ON_ENTER." % interact_action)
	if not groups.is_empty():
		var any_body := false
		for g in groups:
			if (typeof(g) == TYPE_STRING or typeof(g) == TYPE_STRING_NAME) and StringName(String(g)) == ANY_BODY:
				any_body = true
		if any_body:
			warnings.append("Who Can Use Groups contains \"*\", so ANY body can use this save point (an enemy walking over it with ON_ENTER saves the game). Keep \"*\" only if you mean it.")
		return warnings
	if who_can_use == ANY_BODY:
		warnings.append("Who Can Use is \"*\", so ANY body can use this save point (an enemy walking over it with ON_ENTER saves the game). Keep \"*\" only if you mean it.")
	elif who_can_use == &"":
		warnings.append("Who Can Use is empty (in older saves empty meant any body). Empty now means the \"player\" group; set it to \"*\" to allow any body again.")
	return warnings


## Remember a body that entered (kept as a WeakRef so a freed body prunes).
static func note_enter(bodies: Dictionary, body: Node) -> void:
	if body == null or not is_instance_valid(body):
		return
	if bodies.size() >= 4096 and not bodies.has(body.get_instance_id()):
		return
	bodies[body.get_instance_id()] = weakref(body)


## Forget a body that left.
static func note_exit(bodies: Dictionary, body: Node) -> void:
	if body == null:
		return
	bodies.erase(body.get_instance_id())


## True while at least one remembered body is still alive. Prunes freed
## bodies from the dictionary as a side effect.
static func has_bodies_inside(bodies: Dictionary) -> bool:
	for id in bodies.keys():
		var raw: Variant = bodies[id]
		# `as WeakRef` on a forged non-object aborted.
		if typeof(raw) != TYPE_OBJECT or not (raw is WeakRef) or (raw as WeakRef).get_ref() == null:
			bodies.erase(id)
	return not bodies.is_empty()


## The first body still inside (prunes freed bodies like has_bodies_inside).
## Used for the ON_BUTTON prompt: the condition callable gets this body.
static func first_body(bodies: Dictionary) -> Node:
	for id in bodies.keys():
		var raw: Variant = bodies[id]
		if typeof(raw) != TYPE_OBJECT or not (raw is WeakRef) or (raw as WeakRef).get_ref() == null:
			bodies.erase(id)
		else:
			var found: Variant = (raw as WeakRef).get_ref()
			return found if found is Node else null
	return null
