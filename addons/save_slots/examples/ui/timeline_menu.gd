class_name SSTimelineMenu
extends Control
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
## One chronological timeline for a load screen: manual saves, autosaves
## and backups in a single list, newest first — each point with its date,
## thumbnail and playtime.
##
## - Manual: slots 1..slot_count with a save (blue dot).
## - Autosave: the slots the manager's rotating autosave actually writes
## to (green dot) — read live from SaveManager.get_autosave_slots().
## The rotation is OFF by default (autosave_slot_count = 0), so the
## timeline shows no autosave points until the game enables it (with
## set_autosave_slots([101, 102, 103]) or the autosave_slot_count
## setting). The `autosave_slots` export below is only the
## fallback when no SaveManager is reachable.
## - Backup: every backup of every manual slot (grey dot), restorable
## in place with `SaveManager.restore_backup`.
##
## Instance `timeline_menu.tscn`, connect `loaded` and `closed`. Loading a
## point uses the same `load_game(slot, change_scene_on_load)` as SSLoadMenu.

## A point finished loading (`err` is OK on success).
signal loaded(slot: int, err: int)
## The menu was closed (Close button or `close()`).
signal closed

## Manual slots shown: 1..slot_count. In Lite this is capped to slot 1
## whatever it says, autosave slots above 1 are filtered out, and only
## the single backup Lite keeps is shown (see `_slot_limit`).
@export_range(1, 100, 1, "or_greater") var slot_count := 5
## Slot numbers the game uses for rotating autosaves. Only a
## fallback: when a SaveManager is reachable, refresh() reads the
## effective list from SaveManager.get_autosave_slots() instead, so the
## timeline never shows slots the autosave does not really write to.
## Empty = no autosave points on the timeline.
@export var autosave_slots: Array[int] = [1]
## Load into the saved scene (true) or into the scene already running (false).
@export var change_scene_on_load := true
## Show the player's local time for save dates instead of UTC.
## Default ON (local time) — the opposite default from a bare
## SaveManager.format_date() call, which defaults to UTC.
@export var use_local_time := true  # local time by default; set false for UTC
## How save dates are written (see SaveManager.format_date).
@export var date_wording := "{year}-{month}-{day} {hour}:{minute}:{second}"
## Esc / the `ui_cancel` action closes the menu.
@export var close_on_cancel := true
## Locale for this menu ("" = follow the game's current locale; "ar" also
## flips the layout to RTL — see menu_strings.gd).
@export var locale := ""

## Kind colours on the timeline (exported so a theme can restyle them).
@export var manual_color := Color("7fc8ff")
@export var autosave_color := Color("7be07b")
@export var backup_color := Color("9a9a9a")

var _rows_box: VBoxContainer
var _status_label: Label
var _entries: Array = [] # {kind, slot, index, time, info} newest first


func _ready() -> void:
	# A covering menu for thumbnails: saves made while this is visible
	# use the cached gameplay frame, never a picture of this menu.
	add_to_group("savestead_thumbnail_menu")
	SSSaveMenuStrings.install_translations()
	SSSaveMenuStrings.apply_locale_to(self, locale)
	# The project setting is the one source of truth for local-time
	# display; the export is the fallback. Read through Cfg.get_value():
	# dates are local time (with a
	# legacy flat-path fallback) — reading ProjectSettings directly with
	# the flat path never saw it, because migrate_legacy() clears that
	# path, so the setting had no effect on the menus at all.
	_rows_box = get_node_or_null("%TimelineRows") as VBoxContainer
	if _rows_box != null:
		_rows_box.size_flags_horizontal = SIZE_EXPAND_FILL
	_status_label = get_node_or_null("%StatusLabel") as Label
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm != null:
		sm.files_changed.connect(refresh)
		sm.saved.connect(_on_slot_event)
		sm.slot_deleted.connect(_on_slot_event)
	var title_label := find_child("Title", true, false) as Label
	if title_label != null and title_label.text != "":
		title_label.text = tr(title_label.text)
	var close_btn := get_node_or_null("%CloseButton")
	if close_btn is Button:
		(close_btn as Button).text = tr("Close")
		(close_btn as Button).pressed.connect(close)
	refresh()


## Show the menu again (also rebuilds the timeline) and focus the first button.
func open() -> void:
	visible = true
	refresh()
	_focus_first()


## Hide the menu and tell whoever opened it.
func close() -> void:
	visible = false
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not close_on_cancel or not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## Highest slot number the edition allows, from the manager's public
## API: 1 in Lite, 0 = no maximum in Full (get_max_slot_count() is the
## older alias). 0 also when no manager is reachable.
func _slot_limit(sm: Node) -> int:
	if sm == null:
		return 0
	if sm.has_method("get_slot_limit"):
		return maxi(int(sm.call("get_slot_limit")), 0)
	if sm.has_method("get_max_slot_count"):
		return maxi(int(sm.call("get_max_slot_count")), 0)
	return 0


## The autosave slots the timeline shows. The manager is the truth when
## it offers get_autosave_slots(): the list is empty while
## rotation is off (the default), and [101, 102, 103] only after the game
## enables it. The `autosave_slots` export is the fallback for a menu
## running without a manager.
func _effective_autosave_slots(sm: Node) -> Array:
	if sm != null and sm.has_method("get_autosave_slots"):
		var live: Variant = sm.call("get_autosave_slots")
		if typeof(live) == TYPE_ARRAY:
			return (live as Array).filter(func(s): return int(s) == 1)
	return autosave_slots.filter(func(s): return int(s) == 1)


## Rebuild the timeline from the current save files.
func refresh() -> void:
	if _rows_box == null:
		return
	for old in _rows_box.get_children():
		old.queue_free()
	_entries.clear()
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		return
	var limit := _slot_limit(sm)
	var shown := slot_count if limit <= 0 else mini(slot_count, limit)
	for slot in range(1, shown + 1):
		var info: Dictionary = sm.get_slot_info(slot)
		if bool(info.get("exists", false)) and not bool(info.get("corrupted", false)):
			_entries.append({"kind": "manual", "slot": slot, "index": 0,
				"time": int(info.get("timestamp", 0)), "info": info})
		var health: Dictionary = sm.get_save_health(slot)
		for backup in health.get("backups", []):
			# Lite keeps exactly one backup and refuses to restore any
			# other index; never offer a point it would refuse.
			if limit == 1 and int(backup.get("index", 1)) != 1:
				continue
			_entries.append({"kind": "backup", "slot": slot,
				"index": int(backup.get("index", 1)),
				"time": int(backup.get("time", 0)), "info": info})
	for slot in _effective_autosave_slots(sm):
		if limit > 0 and (int(slot) < 1 or int(slot) > limit):
			continue
		var auto_info: Dictionary = sm.get_slot_info(slot)
		if bool(auto_info.get("exists", false)) and not bool(auto_info.get("corrupted", false)):
			_entries.append({"kind": "autosave", "slot": slot, "index": 0,
				"time": int(auto_info.get("timestamp", 0)), "info": auto_info})
	_entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["time"]) > int(b["time"]))
	for entry in _entries:
		_rows_box.add_child(_build_entry(entry, sm))


## The timeline entries, newest first. Each is
## `{kind, slot, index, time, info}` (kind: "manual" / "autosave" / "backup";
## index is the backup number, 0 otherwise).
func get_entries() -> Array:
	return _entries.duplicate()


## Load a timeline point's slot. Returns the Error `load_game` returned.
func load_entry(entry: Dictionary) -> Error:
	return await _load_slot(int(entry.get("slot", -1)))


func _load_slot(slot: int) -> Error:
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		loaded.emit(slot, ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	if not sm.has_save(slot):
		_set_status(tr("Slot %d has no save to load.") % slot)
		loaded.emit(slot, ERR_FILE_NOT_FOUND)
		return ERR_FILE_NOT_FOUND
	_set_status(tr("Loading slot %d…") % slot)
	var err: Error = await sm.load_game(slot, change_scene_on_load)
	if not is_inside_tree():
		return err
	if err == OK:
		_set_status(tr("Loaded slot %d.") % slot)
	else:
		_set_status(tr("Could not load slot %d: %s") % [slot, error_string(err)])
	loaded.emit(slot, err)
	return err


func _build_entry(entry: Dictionary, sm: Node) -> Control:
	var kind := str(entry.get("kind", "manual"))
	var slot := int(entry.get("slot", 0))
	var info: Dictionary = entry.get("info", {})
	var panel := PanelContainer.new()
	panel.name = "TimelineEntry_%s_%d_%d" % [kind, slot, int(entry.get("index", 0))]
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_bottom", 8)
	panel.add_child(margin)
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 12)
	margin.add_child(hbox)
	var dot := Label.new()
	dot.name = "Kind"
	dot.text = "● " + tr(kind.capitalize())
	match kind:
		"autosave":
			dot.add_theme_color_override("font_color", autosave_color)
		"backup":
			dot.add_theme_color_override("font_color", backup_color)
		_:
			dot.add_theme_color_override("font_color", manual_color)
	hbox.add_child(dot)
	var thumb := TextureRect.new()
	thumb.name = "Thumbnail"
	thumb.custom_minimum_size = Vector2(96, 54)
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	var tex: Variant = info.get("thumbnail")
	if kind != "backup" and tex is Texture2D:
		thumb.texture = tex
	hbox.add_child(thumb)
	var text_col := VBoxContainer.new()
	text_col.size_flags_horizontal = SIZE_EXPAND_FILL
	text_col.add_theme_constant_override("separation", 4)
	hbox.add_child(text_col)
	var title := Label.new()
	title.name = "Title"
	var slot_name := str(info.get("name", ""))
	title.text = slot_name if slot_name != "" else tr("Save %d") % slot
	if kind == "backup":
		title.text += " — " + (tr("Backup %d") % int(entry.get("index", 1)))
	text_col.add_child(title)
	var detail := Label.new()
	detail.name = "Detail"
	var parts: Array[String] = []
	# Manual/autosave points pass the save's stored bias, so local
	# time is exact across a DST change. A backup carries no stored
	# bias of its own, so its date uses the current bias (see README §10).
	var stored_bias: Variant = null if kind == "backup" else info.get("utc_bias_minutes", null)
	var date := SSSaveMenuUtil.format_date(sm, int(entry.get("time", 0)), date_wording, use_local_time, stored_bias)
	if date != "":
		parts.append(date)
	parts.append(sm.format_playtime(float(info.get("playtime", 0.0))))
	var chapter := SSSaveMenuUtil.chapter_of(info)
	if chapter != "":
		parts.append(chapter)
	detail.text = "  •  ".join(parts)
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_col.add_child(detail)
	var badge := Label.new()
	badge.name = "Badge"
	var badge_info: Dictionary = SSSaveMenuUtil.badge_for(info, kind)
	badge.text = tr(str(badge_info["text"])) if str(badge_info["text"]) != "" else ""
	badge.add_theme_color_override("font_color", badge_info["color"])
	badge.visible = badge.text != ""
	text_col.add_child(badge)
	var buttons := HBoxContainer.new()
	buttons.name = "Buttons"
	buttons.add_theme_constant_override("separation", 6)
	text_col.add_child(buttons)
	if kind == "backup":
		var restore_btn := Button.new()
		restore_btn.name = "RestoreButton"
		restore_btn.text = tr("Restore")
		restore_btn.pressed.connect(_on_restore_pressed.bind(slot, int(entry.get("index", 1))))
		buttons.add_child(restore_btn)
	else:
		var load_btn := Button.new()
		load_btn.name = "LoadButton"
		load_btn.text = tr("Load")
		load_btn.pressed.connect(_on_load_pressed.bind(entry))
		buttons.add_child(load_btn)
	return panel


func _on_load_pressed(entry: Dictionary) -> void:
	# Fire-and-forget on purpose; `loaded` reports the result.
	load_entry(entry)


func _on_restore_pressed(slot: int, index: int) -> void:
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		return
	var err: Error = sm.restore_backup(slot, index)
	if err == OK:
		_set_status(tr("Backup %d restored into slot %d.") % [index, slot])
	else:
		_set_status(tr("Could not restore backup %d: %s") % [index, error_string(err)])
	refresh()


func _focus_first() -> void:
	if _rows_box == null:
		return
	for row in _rows_box.get_children():
		var btn := row.find_child("LoadButton", true, false) as Button
		if btn == null:
			btn = row.find_child("RestoreButton", true, false) as Button
		if btn != null and not btn.disabled:
			btn.grab_focus()
			return
	var close_btn := get_node_or_null("%CloseButton")
	if close_btn is Button:
		(close_btn as Button).grab_focus()


func _set_status(text: String) -> void:
	if _status_label != null:
		_status_label.text = text


func _on_slot_event(_slot: int) -> void:
	refresh()
