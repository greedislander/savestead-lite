class_name SSSaveToasts
extends Control
## Small toast popups for achievements and checkpoints — UI only.
##
## Drop it on any screen (it draws nothing until a toast fires) and it
## watches SaveManager for you:
## - `SaveManager.unlock(id)` -> a toast "Achievement unlocked: <id>"
## (via the `global_changed` signal unlock() funnels through; the toast
## shows every id in `get_unlocked()` it has not shown yet), and
## - `SaveManager.checkpoint_restored(position, data)` -> a toast
## "Checkpoint: <name>" when the checkpoint's data has a "name" key
## (named checkpoints — set it with `save_at_point(pos, {"name": "…"})`).
##
## The game can also fire toasts directly: `show_toast(text)`,
## `show_achievement(id, title)` (a display name nicer than the raw id),
## `show_checkpoint(name)`. Toasts stack top-centre, fade out after
## `toast_duration` seconds, and never take mouse input.

## How long a toast stays fully visible before fading.
@export var toast_duration := 3.0
## How long the fade-out takes.
@export var fade_duration := 0.5
## How many toasts can be on screen at once (oldest is dropped).
@export var max_toasts := 3
## Text for an auto-detected unlock. `{title}` is the achievement id, or the
## display name when the game passed one to `show_achievement()`.
@export var achievement_wording := "Achievement unlocked: %s"
## Text for a named checkpoint toast. `{name}` is the checkpoint's name.
@export var checkpoint_wording := "Checkpoint: %s"

var _stack: VBoxContainer
var _seen_unlocked: Dictionary = {}


func _ready() -> void:
	SSSaveMenuStrings.install_translations()
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_preset(PRESET_TOP_WIDE)
	_stack = VBoxContainer.new()
	_stack.name = "ToastStack"
	_stack.set_anchors_preset(PRESET_CENTER_TOP)
	_stack.position = Vector2(0, 16)
	_stack.add_theme_constant_override("separation", 8)
	_stack.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_stack)
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm != null:
		if sm.has_signal("global_changed"):
			sm.global_changed.connect(_on_global_changed)
		if sm.has_signal("checkpoint_restored"):
			sm.checkpoint_restored.connect(_on_checkpoint_restored)
		var raw_unlocked: Variant = sm.get_unlocked()
		if typeof(raw_unlocked) == TYPE_ARRAY:
			for id in (raw_unlocked as Array):
				if _seen_unlocked.size() >= 10000:
					break
				if typeof(id) == TYPE_STRING and (id as String).length() <= 512:
					_seen_unlocked[id] = true


## How many toasts are on screen right now (tests use this).
func toast_count() -> int:
	return _stack.get_child_count() if _stack != null else 0


## The text of the newest toast ("" when there is none).
func newest_toast_text() -> String:
	if _stack == null or _stack.get_child_count() == 0:
		return ""
	var last := _stack.get_child(_stack.get_child_count() - 1)
	var label := last.find_child("ToastLabel", true, false) as Label
	return label.text if label != null else ""


## Show any one-line message as a toast.
func show_toast(message: String) -> void:
	if _stack == null:
		return
	# max_toasts<=0 looped forever (queue_free does not shrink
	# the child count synchronously) or indexed child 0 of empty.
	var cap := clampi(max_toasts, 1, 20)
	while _stack.get_child_count() >= cap:
		var oldest := _stack.get_child(0)
		_stack.remove_child(oldest)
		oldest.queue_free()
	message = message.left(512)
	var panel := PanelContainer.new()
	panel.name = "Toast"
	panel.mouse_filter = MOUSE_FILTER_IGNORE
	var label := Label.new()
	label.name = "ToastLabel"
	label.text = message
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.mouse_filter = MOUSE_FILTER_IGNORE
	panel.add_child(label)
	_stack.add_child(panel)
	var tween := create_tween()
	tween.tween_interval(clampf(toast_duration, 0.0, 60.0) if is_finite(toast_duration) else 3.0)
	tween.tween_property(panel, "modulate:a", 0.0, clampf(fade_duration, 0.0, 10.0) if is_finite(fade_duration) else 0.5)
	tween.tween_callback(panel.queue_free)


## Show an achievement toast. `title` is the display name; empty falls back
## to the raw achievement id.
func show_achievement(id: String, title := "") -> void:
	var shown := (title if title != "" else id).left(256)
	show_toast(_fill_wording(tr(achievement_wording), shown))


## Show a named-checkpoint toast.
func show_checkpoint(checkpoint_name: String) -> void:
	show_toast(_fill_wording(tr(checkpoint_wording), checkpoint_name.left(256)))


## wording without %s (or with extra %) made % operator error /
## drop the name. Substitute one placeholder, else append.
static func _fill_wording(wording: String, value: String) -> String:
	var text := wording.left(512)
	if text.contains("{title}"):
		return text.replace("{title}", value)
	if text.contains("{name}"):
		return text.replace("{name}", value)
	if text.contains("%s"):
		return text.replacen("%s", value).replace("%%", "%")
	return text + " " + value if text != "" else value


func _on_global_changed(_key: String, _value: Variant) -> void:
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm == null:
		return
	var raw_unlocked: Variant = sm.get_unlocked()
	if typeof(raw_unlocked) != TYPE_ARRAY:
		return
	for id in (raw_unlocked as Array):
		if typeof(id) != TYPE_STRING or (id as String).length() > 512:
			continue
		var key := id as String
		if not _seen_unlocked.has(key):
			if _seen_unlocked.size() >= 10000:
				_seen_unlocked.clear()
			_seen_unlocked[key] = true
			show_achievement(key)


func _on_checkpoint_restored(_position: Variant, data: Dictionary) -> void:
	var raw_name: Variant = data.get("name", "")
	if typeof(raw_name) == TYPE_STRING and (raw_name as String) != "":
		show_checkpoint(raw_name)
