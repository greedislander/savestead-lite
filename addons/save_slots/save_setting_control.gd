@tool
@icon("res://addons/save_slots/icons/save_setting_control.svg")
class_name SaveSettingControl
extends Node
const Util = preload("res://addons/save_slots/save_util.gd")
## NO CODE: add this node as a child of a control in your options menu. It remembers the player's
## choice (shared by all save slots) and puts it back the next time the game starts.
##
## It stores the value only. It never changes volume, screen mode or language by itself: read the value
## with SaveManager.get_user_setting(key) or connect to value_changed, and apply it your own way.
##
## Slider / SpinBox -> number CheckBox / CheckButton -> true / false
## OptionButton -> chosen item LineEdit / TextEdit -> text
## ColorPickerButton -> color TabBar -> chosen tab

## Emitted after the player changed the option (it has been saved already).
signal value_changed(key: String, value: Variant)

@export_group("Setting")
## Name the choice is saved under. Empty = the name of the control.
@export var key := ""
## The control this option belongs to. Empty = the parent node, which is the usual setup.
@export_node_path("Control") var target: NodePath = ^"":
	set(value):
		target = value
		_refresh_warnings()

@export_group("First time")
## Value shown the first time (slider value, or the number of the dropdown / tab item).
@export var default_number := 1.0
## Value shown the first time (checkbox).
@export var default_bool := true
## Value shown the first time (text box).
@export var default_text := ""
## Value shown the first time (color picker).
@export var default_color := Color.WHITE

var _key := ""
var _control: Node = null


func _ready() -> void:
	if Engine.is_editor_hint():
		return
	var control := _target_control()
	var sm := Util.manager(self)
	if control == null or sm == null:
		return
	if not _is_supported(control):
		push_warning("SaveSettingControl: '%s' is not a Slider, SpinBox, CheckBox, OptionButton, TabBar, LineEdit, TextEdit or ColorPickerButton." % control.name)
		return
	_control = control
	_key = key if key != "" else str(control.name)
	if _key == "_save_folder" or _key == "_input" or _key.length() > 512:
		push_warning("SaveSettingControl: key '%s' is reserved or too long; not connected." % _key.left(64))
		return
	_show_value(sm.get_user_setting(_key, null))
	_connect_control(control)


## The value the player has chosen, or null when nothing was chosen yet.
func get_value() -> Variant:
	var sm := Util.manager(self)
	if sm == null:
		return null
	return sm.get_user_setting(_setting_name(), null)


## Sets the option from code (for example a "Reset to defaults" button): the control is updated and the choice is saved.
func set_value(value: Variant) -> void:
	_show_value(value)
	_save(value)


# ============================ the control ============================

func _target_control() -> Node:
	if not target.is_empty():
		return get_node_or_null(target)
	return get_parent()


func _setting_name() -> String:
	if _key != "":
		return _key
	if key != "":
		return key
	var c := _target_control()
	return str(c.name) if c != null else ""


static func _is_supported(c: Node) -> bool:
	return c is OptionButton or c is TabBar or c is Range or c is BaseButton or c is LineEdit or c is TextEdit


func _connect_control(c: Node) -> void:
	# OptionButton and ColorPickerButton are buttons too: they must be checked before BaseButton.
	if c is OptionButton:
		(c as OptionButton).item_selected.connect(_save)
	elif c is TabBar:
		(c as TabBar).tab_changed.connect(_save)
	elif c is Range:
		(c as Range).value_changed.connect(_save)
	elif c is ColorPickerButton:
		(c as ColorPickerButton).color_changed.connect(_save)
	elif c is BaseButton:
		(c as BaseButton).toggled.connect(_save)
	elif c is LineEdit:
		(c as LineEdit).text_changed.connect(_save)
	elif c is TextEdit:
		(c as TextEdit).text_changed.connect(_on_text_edit_changed)


## Puts a value into the control without triggering a save. null = the first-time value.
func _show_value(v: Variant) -> void:
	var c := _control
	if c == null or not is_instance_valid(c):
		return
	# a forged stored setting (container/String/NaN) aborted
	# int()/float()/bool() or stringified whole into the control.
	if c is OptionButton:
		var dropdown := c as OptionButton
		var index := _safe_int(v, _safe_int(default_number, 0))
		if index >= 0 and index < dropdown.item_count:
			dropdown.select(index)
	elif c is TabBar:
		var tabs := c as TabBar
		var tab := _safe_int(v, _safe_int(default_number, 0))
		if tab >= 0 and tab < tabs.tab_count:
			tabs.set_block_signals(true)
			tabs.current_tab = tab
			tabs.set_block_signals(false)
	elif c is Range:
		(c as Range).set_value_no_signal(_safe_float(v, _safe_float(default_number, 0.0)))
	elif c is ColorPickerButton:
		(c as ColorPickerButton).color = v if typeof(v) == TYPE_COLOR else default_color
	elif c is BaseButton:
		(c as BaseButton).set_pressed_no_signal(_safe_bool(v, default_bool))
	elif c is LineEdit:
		(c as LineEdit).text = _safe_text(v, default_text)
	elif c is TextEdit:
		(c as TextEdit).text = _safe_text(v, default_text)


static func _safe_int(v: Variant, fallback: int) -> int:
	match typeof(v):
		TYPE_INT:
			return int(v)
		TYPE_BOOL:
			return 1 if v else 0
		TYPE_FLOAT:
			return int(clampf(float(v), -2147483648.0, 2147483647.0)) if is_finite(float(v)) else fallback
		TYPE_STRING, TYPE_STRING_NAME:
			var text := String(v).strip_edges()
			return int(clampf(text.to_float(), -2147483648.0, 2147483647.0)) if (text.is_valid_int() or text.is_valid_float()) and is_finite(text.to_float()) else fallback
	return fallback


static func _safe_float(v: Variant, fallback: float) -> float:
	match typeof(v):
		TYPE_INT:
			return float(v)
		TYPE_BOOL:
			return 1.0 if v else 0.0
		TYPE_FLOAT:
			return float(v) if is_finite(float(v)) else fallback
		TYPE_STRING, TYPE_STRING_NAME:
			var text := String(v).strip_edges()
			return text.to_float() if (text.is_valid_int() or text.is_valid_float()) and is_finite(text.to_float()) else fallback
	return fallback


static func _safe_bool(v: Variant, fallback: bool) -> bool:
	match typeof(v):
		TYPE_BOOL:
			return bool(v)
		TYPE_INT:
			return int(v) != 0
		TYPE_FLOAT:
			return is_finite(float(v)) and float(v) != 0.0
		TYPE_STRING, TYPE_STRING_NAME:
			var text := String(v).strip_edges().to_lower()
			if text in ["true", "yes", "1"]:
				return true
			if text in ["false", "no", "0"]:
				return false
	return fallback


static func _safe_text(v: Variant, fallback: String) -> String:
	if typeof(v) == TYPE_STRING or typeof(v) == TYPE_STRING_NAME:
		return String(v).left(65536)
	if typeof(v) in [TYPE_INT, TYPE_BOOL]:
		return str(v)
	if typeof(v) == TYPE_FLOAT and is_finite(float(v)):
		return str(v)
	return fallback


func _on_text_edit_changed() -> void:
	if _control is TextEdit:
		_save((_control as TextEdit).text)


func _save(value: Variant) -> void:
	var sm := Util.manager(self)
	if sm == null:
		return
	if _key == "":
		_key = _setting_name()
	if _key == "" or _key == "_save_folder" or _key == "_input" or _key.length() > 512:
		return
	# Only announce (and let the game apply) a value that actually
	# persisted; on failure put the control back to the stored value
	# instead of showing a setting that reverts on the next start.
	if sm.set_user_setting(_key, value) != OK:
		_show_value(sm.get_user_setting(_key, get_value()))
		return
	value_changed.emit(_key, value)


# ============================ editor help ============================

func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()
	var c := _target_control()
	if c == null:
		warnings.append("Add this node as a child of the control it should remember (or set Target).")
	elif not _is_supported(c):
		warnings.append("'%s' is not supported. Use a Slider, SpinBox, CheckBox, OptionButton, TabBar, LineEdit, TextEdit or ColorPickerButton." % c.name)
	return warnings


func _notification(what: int) -> void:
	if what == NOTIFICATION_PARENTED or what == NOTIFICATION_UNPARENTED:
		_refresh_warnings()


func _refresh_warnings() -> void:
	if Engine.is_editor_hint() and is_inside_tree():
		update_configuration_warnings()
