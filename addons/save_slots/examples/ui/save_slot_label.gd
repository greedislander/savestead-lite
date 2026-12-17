class_name SSSaveSlotLabel
extends Label
## A Label that shows what is in ONE save slot — no code needed.
##
## Drop it on a title screen next to the Continue button: with a save in the
## slot it reads e.g. `Continue (Night 3)` (the slot's custom name), without
## one it reads `New Game`. It refreshes itself whenever saves change.
##
## Templates use `{name}` (custom slot name, or "Save N"), `{slot}`, `{chapter}`
## (extra["chapter"] or the location_names chapter) and `{playtime}`. All
## templates go through `tr()`, like every other menu string.

## Which slot this label shows.
@export var slot_number := 1:
	set(value):
		slot_number = value
		if is_inside_tree():
			refresh()
## Shown when the slot has a save. Default: the swoopy-style title label.
@export var template_with_save := "Continue ({name})"
## Shown when the slot is empty.
@export var template_empty := "New Game"
## Shown when the slot's save is corrupted.
@export var template_corrupted := "Corrupted save"
## Re-read the slot whenever saves change (files_changed, saved, renamed,
## deleted). Turn off when the game refreshes the label itself.
@export var auto_refresh := true


func _ready() -> void:
	SSSaveMenuStrings.install_translations()
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm != null and auto_refresh:
		sm.files_changed.connect(refresh)
		sm.slot_renamed.connect(_on_slot_event)
		sm.slot_deleted.connect(_on_slot_event)
		sm.saved.connect(_on_slot_event)
	refresh()


## Re-read the slot and update the text.
func refresh() -> void:
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm == null:
		text = tr(template_empty)
		return
	if slot_number < 1:
		text = tr(template_empty)
		return
	var raw_info: Variant = sm.get_slot_info(slot_number)
	var info: Dictionary = raw_info if typeof(raw_info) == TYPE_DICTIONARY else {}
	if typeof(info.get("corrupted", false)) == TYPE_BOOL and bool(info.get("corrupted", false)):
		text = tr(template_corrupted)
		return
	if not (typeof(info.get("exists", false)) == TYPE_BOOL and bool(info.get("exists", false))):
		text = tr(template_empty)
		return
	var slot_name := SSSaveMenuUtil._safe_text(info.get("name", ""))
	if slot_name == "":
		slot_name = tr("Save %d") % slot_number
	text = _fill_template(tr(template_with_save), info, slot_name)


func _fill_template(template: String, info: Dictionary, slot_name: String) -> String:
	var sm := SSSaveMenuUtil.manager_of(self)
	var playtime := ""
	if sm != null:
		var raw_playtime: Variant = info.get("playtime", 0.0)
		var seconds := 0.0
		if typeof(raw_playtime) == TYPE_INT:
			seconds = float(raw_playtime)
		elif typeof(raw_playtime) == TYPE_FLOAT and is_finite(float(raw_playtime)):
			seconds = float(raw_playtime)
		playtime = SSSaveMenuUtil._safe_text(sm.format_playtime(clampf(seconds, 0.0, 3153600000.0)))
	# fill structural placeholders before {name}/{chapter} so a
	# slot name containing "{slot}" stays literal.
	return template.left(4096).replace("{slot}", str(slot_number)) \
		.replace("{playtime}", playtime) \
		.replace("{chapter}", SSSaveMenuUtil.chapter_of(info)) \
		.replace("{name}", slot_name)


func _on_slot_event(_slot: int) -> void:
	refresh()
