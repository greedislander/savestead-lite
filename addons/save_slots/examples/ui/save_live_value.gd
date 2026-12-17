class_name SSSaveLiveValue
extends Label
## SSSaveLiveValue — a Label that shows one live save value, no code .
##
## The no-code counterpart to SSSaveSlotLabel (which shows a whole slot): this
## one shows ONE value — a flag ("boss_dead: true"), a custom value
## ("gold: 250") or a global value ("deaths: 3") — and keeps itself fresh
## whenever saves change. Drop it on a HUD or a debug screen:
##
## SSSaveLiveValue (Label)
## ├── Value Source = Custom Data
## ├── Value Key = "gold"
## └── Template = "Gold: {value}"
##
## Templates use `{value}` (the value itself) and `{key}` (the key). All
## templates go through tr(), like every other menu string. A missing key
## shows the `missing_text` ("—" by default) instead of an error, so a HUD
## never breaks because a flag was never set.
## Numbers format with `value_format` ("%.0f" by default: 250, not 250.0);
## anything else uses str(). Refresh is automatic on the manager's save/load
## and flag signals; turn `auto_refresh` off when the game refreshes itself.

const MenuUtil = preload("res://addons/save_slots/examples/ui/save_menu_util.gd")

enum ValueSource { FLAG, CUSTOM, GLOBAL }

## Where the value comes from: a flag, custom data, or shared global data.
@export var value_source: ValueSource = ValueSource.CUSTOM
## The flag / custom / global key to show.
@export var value_key := "gold"
## Text template: {value} is the value, {key} is the key.
@export var template := "{value}"
## Shown when the key has no value yet.
@export var missing_text := "—"
## printf-style format for numbers ("%.0f" = no decimals, "%.1f" = one).
@export var value_format := "%.0f"
## Re-read the value whenever saves change. Off = refresh() by hand.
@export var auto_refresh := true


func _ready() -> void:
	var sm := MenuUtil.manager_of(self)
	if sm != null and auto_refresh:
		if sm.has_signal("saved"):
			sm.saved.connect(_on_manager_event)
		if sm.has_signal("loaded"):
			sm.loaded.connect(_on_manager_event)
		if sm.has_signal("flag_changed"):
			sm.flag_changed.connect(_on_manager_event)
	refresh()


func _on_manager_event(_a: Variant = null, _b: Variant = null) -> void:
	refresh()


## The raw value right now (null when the key has no value). Testable without
## a Label: the text is just the template filled with this.
func current_value() -> Variant:
	var sm := MenuUtil.manager_of(self)
	if sm == null:
		return null
	# A fresh RefCounted sentinel tells "no such key" apart from a stored
	# null. It is compared by identity behind a typeof() guard: Godot raises
	# a runtime error for `==` between mismatched builtin types (e.g. an int
	# value == a Dictionary sentinel), so a plain {} sentinel cannot be
	# compared against an int value. A stored Object that is not the
	# sentinel passes the guard and is returned as a value.
	var sentinel := RefCounted.new()
	if value_key == "" or value_key.length() > 512:
		return null
	match value_source:
		ValueSource.FLAG:
			var flag_value: Variant = sm.get_flag(value_key, sentinel)
			return null if typeof(flag_value) == TYPE_OBJECT and flag_value == sentinel else flag_value
		ValueSource.CUSTOM:
			var custom_value: Variant = sm.get_custom(value_key, sentinel)
			return null if typeof(custom_value) == TYPE_OBJECT and custom_value == sentinel else custom_value
		ValueSource.GLOBAL:
			var global_value: Variant = sm.get_global(value_key, sentinel)
			return null if typeof(global_value) == TYPE_OBJECT and global_value == sentinel else global_value
	return null


## Re-read the value and update the text.
func refresh() -> void:
	var value := current_value()
	if value == null:
		text = tr(missing_text)
		return
	text = _fill_template(tr(template), value)


func _fill_template(tpl: String, value: Variant) -> String:
	var shown := ""
	if typeof(value) in [TYPE_INT, TYPE_FLOAT]:
		shown = _format_number(float(value))
	elif typeof(value) == TYPE_BOOL:
		shown = "true" if value else "false"
	elif typeof(value) == TYPE_STRING or typeof(value) == TYPE_STRING_NAME:
		shown = String(value).left(4096)
	elif typeof(value) == TYPE_ARRAY:
		shown = "[%d items]" % (value as Array).size()
	elif typeof(value) == TYPE_DICTIONARY:
		shown = "{%d entries}" % (value as Dictionary).size()
	else:
		shown = str(value).left(256)
	# substitute {key} first so a value containing "{key}" is
	# shown literally instead of being rewritten.
	return tpl.left(4096).replace("{key}", value_key.left(512)).replace("{value}", shown)


## "%999999f" allocated a megabyte string per refresh, and an
## invalid format errored. Only a bounded numeric format is used.
func _format_number(number: float) -> String:
	if not is_finite(number):
		return "—"
	var fmt := value_format.strip_edges()
	if fmt.length() > 16 or not fmt.begins_with("%"):
		return str(number)
	# Reject width/precision above 32 (the allocation vector).
	var digits := ""
	for i in range(1, fmt.length()):
		var c := fmt[i]
		if c.is_valid_int():
			digits += c
		elif c == ".":
			if digits != "" and int(digits) > 32:
				return str(number)
			digits = ""
		elif c in ["f", "e", "E", "g", "G", "d", "i", "x", "X", "o", "%", "+", "-", " ", "#"]:
			if digits != "" and int(digits) > 32:
				return str(number)
			digits = ""
		else:
			return str(number)
	if digits != "" and int(digits) > 32:
		return str(number)
	return fmt % number
