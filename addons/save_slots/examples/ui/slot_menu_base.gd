class_name SSSlotMenuBase
extends Control
const Util = preload("res://addons/save_slots/save_util.gd")
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
## Shared skeleton for the ready-made save/load menus (see examples/ui/README.md).
##
## A subclass only decides which buttons each slot row gets (see
## `_add_row_buttons`) and which extra header buttons it wires up (see
## `_connect_extra_buttons`). Everything else — building the rows from
## `SaveManager.get_slot_info()`, refreshing when saves change, loading a slot,
## status text — lives here, so a game can also subclass this directly for a
## differently-shaped menu without re-implementing the SaveManager wiring.
##
## The menu talks to SaveManager ONLY through its public API
## (`get_slot_info`, `get_slot_ids`, `has_save`, `load_game`, `continue_game`,
## `new_game`, `get_last_slot`, `format_playtime`). It needs no other autoload,
## no scene from the game, and no change to the addon's core files. It finds the
## manager at `/root/SaveManager` (the addon's own autoload name, same as
## SaveSlot/SaveAction use); if it is missing the menu shows an error status
## instead of crashing.

## A slot finished loading (also emitted by `continue_game()`).
## `err` is OK on success; anything else is the Error `load_game` returned.
signal loaded(slot: int, err: int)
## The menu was closed (Close button or `close()`). It only hides itself; the
## game decides what to show next.
signal closed

## How many slot rows to show: slots 1..slot_count, even when empty.
## In Lite the rows are capped to slot 1 whatever this says (see
## `_slot_limit`): Lite has no slot 2 to show, save to, or copy into.
@export_range(1, 1, 1) var slot_count := 1  # Lite: one slot
## Also show saves found in slot numbers above slot_count (e.g. a slot 9 saved
## by another menu). Off by default: the menu shows exactly 1..slot_count.
@export var also_show_other_saves := false
## Load into the saved scene (true) or into the scene already running (false).
## With false, the running scene must be the scene the slot was saved in —
## `load_game` refuses otherwise (see its error message).
@export var change_scene_on_load := true
## Title of a row whose slot has no save. SSLoadMenu sets this to "New Game"
## in its scene; SSSaveMenu keeps "Empty slot". Passed through `tr()`, like
## every other label in the menus (see menu_strings.gd).
@export var empty_slot_title := "Empty slot"
## A ready-made look for the whole menu (see examples/ui/themes/ — Dark/Gold,
## Fantasy/RPG, Sci-fi/Clean). Null keeps the project's default theme.
@export var menu_theme: Theme
## Layout of a slot row: thumbnail size, row margins and the gap
## between the thumbnail, the text and the buttons (defaults
## 96x54, 10/8, 12).
@export var thumbnail_size := Vector2(96, 54)
@export var row_margin_px := 10
@export var row_margin_vertical_px := 8
@export var row_separation_px := 12
## Show the player's local time for save dates instead of UTC.
## Default ON (local time) — the opposite default from a bare
## SaveManager.format_date() call, which defaults to UTC. Set false
## to show UTC in this menu.
@export var use_local_time := true  # local time by default; set false for UTC
## How save dates are written (tokens: {year} {month} {day} {hour} {minute}
## {second} {hour12} {ampm} — see SaveManager.format_date).
@export var date_wording := "{year}-{month}-{day} {hour}:{minute}:{second}"
## Show the completion progress bar on rows that report one. Hidden
## when the game has no `completion_flags` setting.
@export var show_progress_bar := true
## Show the coloured health badge on a row: Valid / Corrupted / Autosave.
@export var show_badge := true
## Esc / the `ui_cancel` action closes the menu. Turn off when the
## game handles `ui_cancel` itself while a menu is open.
@export var close_on_cancel := true
## Locale for this menu ("" = follow the game's current locale). Setting
## "ar" also flips the layout to RTL. All strings come from the single
## dictionary in menu_strings.gd, so a new locale needs no menu changes.
@export var locale := ""

var _rows: Dictionary = {} # slot -> PanelContainer (the row)
var _row_buttons: Dictionary = {} # slot -> {action: Button}
var _row_titles: Dictionary = {} # slot -> Label
var _row_badges: Dictionary = {} # slot -> Label
var _row_progress: Dictionary = {} # slot -> ProgressBar
var _rename_edits: Dictionary = {} # slot -> LineEdit
var _rename_open_slot := -1 # slot whose rename editor is open, or -1
var _refresh_pending := false
var _rows_box: VBoxContainer
var _status_label: Label


func _ready() -> void:
	# A covering menu for thumbnails: saves made while this is visible
	# use the cached gameplay frame, never a picture of this menu.
	add_to_group("savestead_thumbnail_menu")
	SSSaveMenuStrings.install_translations()
	SSSaveMenuStrings.apply_locale_to(self, locale)
	if menu_theme != null:
		theme = menu_theme
	# The project setting is the one source of truth for local-time
	# display; the export is the fallback. Read through Cfg.get_value():
	# dates are local time (with a
	# legacy flat-path fallback) — reading ProjectSettings directly with
	# the flat path never saw it, because migrate_legacy() clears that
	# path, so the setting had no effect on the menus at all.
	_ensure_skeleton()
	var sm := _manager()
	if sm != null:
		sm.files_changed.connect(_on_files_changed)
		sm.slot_renamed.connect(_on_slot_renamed)
		sm.slot_deleted.connect(_on_slot_deleted)
		sm.saved.connect(_on_manager_saved)
		sm.save_failed.connect(_on_manager_save_failed)
	var close_btn := get_node_or_null("%CloseButton")
	if close_btn is Button:
		(close_btn as Button).text = tr("Close")
		(close_btn as Button).pressed.connect(close)
	# The .tscn title ("Save Game" / "Load Game") is its own tr() key.
	var title_label := find_child("Title", true, false) as Label
	if title_label != null and title_label.text != "":
		title_label.text = tr(title_label.text)
	_connect_extra_buttons()
	_apply_lite_visibility()
	refresh()


## Show the menu again (also rebuilds the rows) and put keyboard/gamepad
## focus on the first usable button, so arrows + Enter work immediately
## (C11: buttons also answer Tab and the built-in ui_* focus actions).
func open() -> void:
	visible = true
	refresh()
	_focus_first()


func _unhandled_input(event: InputEvent) -> void:
	# Esc / ui_cancel is the Back button. The SSPauseMenu lets an open
	# sub-menu eat this first, so Esc closes the sub-menu instead of
	# unpausing the game.
	if not close_on_cancel or not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## Keyboard/gamepad focus on the first enabled button in the rows (or null
## when the menu has no buttons). Games call this after building custom
## header buttons too.
func _focus_first() -> void:
	for slot in _rows.keys():
		var buttons: Dictionary = _row_buttons.get(slot, {})
		for action in buttons:
			var b: Button = buttons[action]
			if b != null and not b.disabled:
				b.grab_focus()
				return
	var close_btn := get_node_or_null("%CloseButton")
	if close_btn is Button:
		(close_btn as Button).grab_focus()


## Hide the menu and tell whoever opened it. Does NOT free the menu: the game
## may open it again, and a SSLoadMenu that just loaded a game is freed anyway
## by the scene change (when change_scene_on_load is on).
func close() -> void:
	visible = false
	closed.emit()


## Rebuild every slot row from the current save files. Called automatically
## when saves change; call it yourself after changing `slot_count`.
func refresh() -> void:
	if _rename_open_slot >= 0:
		# Do not rebuild under the player's fingers while they type a name.
		_refresh_pending = true
		return
	_refresh_pending = false
	if _rows_box == null:
		return
	for old in _rows.values():
		if is_instance_valid(old):
			_rows_box.remove_child(old)
			old.queue_free()
	_rows.clear()
	_row_buttons.clear()
	_row_titles.clear()
	_row_badges.clear()
	_row_progress.clear()
	_rename_edits.clear()
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing. Enable the Savestead plugin first."))
		return
	for slot in _slot_ids(sm):
		var info: Dictionary = sm.get_slot_info(slot)
		var row := _build_row(slot, info)
		_rows_box.add_child(row)
		_rows[slot] = row
	_apply_lite_visibility()


## The row Control for a slot (null if the slot has no row).
func get_row(slot: int) -> Control:
	return _rows.get(slot)


## The health badge Label of a slot's row ("Valid" / "Corrupted" / ""), or null.
func get_badge(slot: int) -> Label:
	return _row_badges.get(slot)


## The completion ProgressBar of a slot's row, or null (hidden when the slot
## reports no completion).
func get_progress_bar(slot: int) -> ProgressBar:
	return _row_progress.get(slot)


## One of the row's buttons ("save", "load", "rename", "delete", …), or null.
## In Lite the "copy"/"export" buttons exist but are hidden and disabled.
## Tests and games use this to press a button exactly like the player would.
func get_button(slot: int, action: String) -> Button:
	var buttons: Dictionary = _row_buttons.get(slot, {})
	return buttons.get(action)


## The title text currently shown for a slot's row ("" if it has no row).
func get_row_title(slot: int) -> String:
	var label: Label = _row_titles.get(slot)
	return label.text if label != null else ""


## Load a slot through SaveManager. Awaiting this is how a test (or a game
## that needs to know the result) waits for the load to finish; a button
## handler just calls it and lets it run.
func load_slot(slot: int) -> Error:
	var sm := _manager()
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
	# With change_scene_on_load the scene may have changed under us; the
	# menu itself survives only if it lives outside the old scene (e.g. under
	# the SSPauseMenu or the tree root). Never touch UI that may be gone.
	if not is_inside_tree():
		return err
	if err == OK:
		_set_status(tr("Loaded slot %d.") % slot)
	else:
		_set_status(tr("Could not load slot %d: %s") % [slot, error_string(err)])
	loaded.emit(slot, err)
	return err


## Load the newest save (SaveManager picks it). Returns its Error.
func continue_game() -> Error:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		return ERR_UNCONFIGURED
	var slot: int = sm.get_last_slot()
	if slot < 0:
		_set_status(tr("There is no save to continue yet."))
		loaded.emit(-1, ERR_FILE_NOT_FOUND)
		return ERR_FILE_NOT_FOUND
	return await load_slot(slot)


## The SaveManager autoload, or null when the plugin is not enabled.
func _manager() -> Node:
	return Util.manager(self)


## Highest slot number the edition allows, from the manager's public
## API: 1 in Lite, 0 = no maximum in Full. (get_max_slot_count() is the
## older alias for the same value.) 0 also when no manager is reachable,
## so a menu without a manager behaves as before and shows its error.
func _slot_limit(sm: Node) -> int:
	return 1  # Lite build: slot 1 only, whatever the exports say


## True in Lite (one slot only). There is no separate is-lite flag in
## the public API; the slot limit is the honest signal.
func _is_lite(sm: Node) -> bool:
	return _slot_limit(sm) == 1


## Hide the controls Lite refuses, so the menu never offers an action
## that can only fail: the share-code Import box (SSLoadMenu's header)
## here, and the per-row Copy/Export buttons in `_build_row`. Direct
## calls to the underlying copy/export/import functions are still
## refused by the manager/transfer layer in Lite.
func _apply_lite_visibility() -> void:
	if not _is_lite(_manager()):
		return
	var import_box := get_node_or_null("%ImportBox")
	if import_box is Control:
		(import_box as Control).visible = false


## Slot numbers this menu shows: 1..slot_count, plus discovered saves above
## that range when also_show_other_saves is on. Capped/filtered to the
## edition's slot limit, so Lite shows slot 1 only — never rows for
## slots it would refuse to save to or load from.
func _slot_ids(sm: Node) -> Array[int]:
	var limit := _slot_limit(sm)
	var shown := slot_count if limit <= 0 else mini(slot_count, limit)
	var base: Array[int] = []
	for i in range(1, shown + 1):
		base.append(i)
	if also_show_other_saves:
		var found: Array = sm.get_slot_ids(base)
		if limit <= 0:
			var all: Array[int] = []
			for slot in found:
				all.append(int(slot))
			return all
		var kept: Array[int] = []
		for slot in found:
			if int(slot) >= 1 and int(slot) <= limit and not kept.has(int(slot)):
				kept.append(int(slot))
		kept.sort()
		return kept
	return base


## The skeleton the .tscn provides (%SlotRows, %StatusLabel). When the script
## is attached to a bare Control instead, build a minimal equivalent so the
## menu still works instead of erroring.
func _ensure_skeleton() -> void:
	_rows_box = get_node_or_null("%SlotRows") as VBoxContainer
	if _rows_box == null:
		var scroll := ScrollContainer.new()
		scroll.set_anchors_preset(PRESET_FULL_RECT)
		scroll.size_flags_vertical = SIZE_EXPAND_FILL
		add_child(scroll)
		_rows_box = VBoxContainer.new()
		_rows_box.name = "SlotRows"
		_rows_box.unique_name_in_owner = true
		_rows_box.add_theme_constant_override("separation", 8)
		scroll.add_child(_rows_box)
	# Rows must take the scroll view's full width (not collapse to their
	# minimum content width now that the buttons wrap in an HFlowContainer).
	_rows_box.size_flags_horizontal = SIZE_EXPAND_FILL
	_status_label = get_node_or_null("%StatusLabel") as Label
	if _status_label == null:
		_status_label = Label.new()
		_status_label.name = "StatusLabel"
		_status_label.unique_name_in_owner = true
		_status_label.text = " "
		add_child(_status_label)


func _set_status(text: String) -> void:
	if _status_label != null:
		_status_label.text = text


## One row: thumbnail + title + detail + progress bar + badge + the
## subclass's buttons. Built in code (not in the .tscn) because the number of
## rows depends on slot_count. Layout comes from the exports
## (`thumbnail_size`, `row_margin_px`, `row_separation_px`); the look comes
## from `menu_theme`.
func _build_row(slot: int, info: Dictionary) -> Control:
	var panel := PanelContainer.new()
	panel.name = "SlotRow%d" % slot
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", row_margin_px)
	margin.add_theme_constant_override("margin_top", row_margin_vertical_px)
	margin.add_theme_constant_override("margin_right", row_margin_px)
	margin.add_theme_constant_override("margin_bottom", row_margin_vertical_px)
	panel.add_child(margin)
	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", row_separation_px)
	margin.add_child(hbox)
	var thumb := TextureRect.new()
	thumb.name = "Thumbnail"
	thumb.custom_minimum_size = thumbnail_size
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	var tex: Variant = info.get("thumbnail")
	if tex is Texture2D:
		thumb.texture = tex
	hbox.add_child(thumb)
	var text_col := VBoxContainer.new()
	text_col.size_flags_horizontal = SIZE_EXPAND_FILL
	text_col.add_theme_constant_override("separation", 4)
	hbox.add_child(text_col)
	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 8)
	text_col.add_child(title_row)
	var title := Label.new()
	title.name = "Title"
	title.text = _title_for(slot, info)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	title_row.add_child(title)
	_row_titles[slot] = title
	# Coloured health badge (Valid green / Corrupted red / Autosave grey).
	var badge := Label.new()
	badge.name = "Badge"
	var badge_info: Dictionary = SSSaveMenuUtil.badge_for(info)
	badge.text = tr(str(badge_info["text"])) if str(badge_info["text"]) != "" else ""
	badge.add_theme_color_override("font_color", badge_info["color"])
	badge.visible = show_badge and badge.text != ""
	title_row.add_child(badge)
	_row_badges[slot] = badge
	var detail := Label.new()
	detail.name = "Detail"
	detail.text = _detail_for(slot, info)
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_col.add_child(detail)
	# Completion progress bar, from the `completion_flags` setting
	# (SaveManager._completion). Hidden when the game reports no completion.
	var completion := SSSaveMenuUtil.completion_of(info)
	var bar := ProgressBar.new()
	bar.name = "ProgressBar"
	bar.min_value = 0.0
	bar.max_value = 100.0
	bar.value = clampf(completion, 0.0, 100.0)
	bar.show_percentage = true
	bar.custom_minimum_size = Vector2(0, 14)
	bar.visible = show_progress_bar and completion >= 0.0
	text_col.add_child(bar)
	_row_progress[slot] = bar
	var buttons := HFlowContainer.new()
	buttons.name = "Buttons"
	buttons.add_theme_constant_override("h_separation", 6)
	buttons.add_theme_constant_override("v_separation", 6)
	text_col.add_child(buttons)
	_row_buttons[slot] = {}
	_add_row_buttons(buttons, slot, info)
	if _is_lite(_manager()):
		# Copy needs a second slot and Export is a Full-edition
		# transfer; hide both rather than offer a guaranteed refusal.
		for action in ["copy", "export"]:
			var lite_btn: Button = (_row_buttons[slot] as Dictionary).get(action)
			if lite_btn != null:
				lite_btn.visible = false
				lite_btn.disabled = true
	_add_extra_row_content(text_col, slot, info)
	_add_rename_editor(text_col, slot, info)
	return panel


## Subclasses add their buttons here (SSSaveMenu: Save/Load/Rename/Delete,
## SSLoadMenu: Load only). Base menus have no per-row buttons.
func _add_row_buttons(_buttons: HFlowContainer, _slot: int, _info: Dictionary) -> void:
	pass


## Subclasses add extra per-row content here (SSSaveMenu: the inline backup
## list). Called after the buttons, before the rename editor.
func _add_extra_row_content(_text_col: VBoxContainer, _slot: int, _info: Dictionary) -> void:
	pass


## Subclasses wire header buttons here (SSLoadMenu: New Game / Continue).
func _connect_extra_buttons() -> void:
	pass


## The hidden rename editor under a row's buttons. The base builds it for
## every row; only SSSaveMenu ever reveals it (its Rename button calls
## `_show_rename_editor`). On SSLoadMenu it stays hidden and costs nothing.
func _add_rename_editor(text_col: VBoxContainer, slot: int, info: Dictionary) -> void:
	var edit_box := HBoxContainer.new()
	edit_box.name = "RenameBox"
	edit_box.visible = false
	edit_box.add_theme_constant_override("separation", 6)
	text_col.add_child(edit_box)
	var edit := LineEdit.new()
	edit.name = "RenameEdit"
	edit.size_flags_horizontal = SIZE_EXPAND_FILL
	edit.placeholder_text = tr("Slot name… (Enter to confirm)")
	edit.text = str(info.get("name", ""))
	edit.text_submitted.connect(_on_rename_submitted.bind(slot))
	edit_box.add_child(edit)
	_rename_edits[slot] = edit
	var ok := Button.new()
	ok.name = "RenameConfirmButton"
	ok.text = tr("OK")
	ok.pressed.connect(_on_rename_ok_pressed.bind(slot))
	edit_box.add_child(ok)


## The LineEdit where a slot's new name is typed (null if the row has none).
func get_rename_edit(slot: int) -> LineEdit:
	return _rename_edits.get(slot)


## Show (or hide) the rename editor for a slot. Does nothing on menus whose
## rows have no rename button — the editor simply stays hidden.
func _show_rename_editor(slot: int, show_editor: bool) -> void:
	var row: Control = _rows.get(slot)
	if row == null:
		return
	var edit_box := row.find_child("RenameBox", true, false)
	if edit_box == null:
		return
	edit_box.visible = show_editor
	if show_editor:
		_rename_open_slot = slot
		var edit: LineEdit = _rename_edits.get(slot)
		if edit != null:
			edit.grab_focus()
			edit.select_all()
	else:
		if _rename_open_slot == slot:
			_rename_open_slot = -1
			if _refresh_pending:
				refresh()


func _on_rename_submitted(_new_text: String, slot: int) -> void:
	# text_submitted passes the typed text; read the field either way so the
	# OK button and the Enter key share one path.
	_confirm_rename(slot)


func _on_rename_ok_pressed(slot: int) -> void:
	_confirm_rename(slot)


func _confirm_rename(slot: int) -> void:
	var edit: LineEdit = _rename_edits.get(slot)
	var new_name := edit.text if edit != null else ""
	_show_rename_editor(slot, false)
	_apply_rename(slot, new_name)


## Subclasses perform the rename (SSSaveMenu: SaveManager.set_slot_name).
## The base has no rename action, so this is a no-op here.
func _apply_rename(_slot: int, _new_name: String) -> void:
	pass


func _title_for(slot: int, info: Dictionary) -> String:
	if bool(info.get("corrupted", false)):
		return tr("Corrupted save")
	if bool(info.get("exists", false)):
		var slot_name := str(info.get("name", ""))
		return slot_name if slot_name != "" else tr("Save %d") % slot
	return tr(empty_slot_title)


func _detail_for(slot: int, info: Dictionary) -> String:
	if bool(info.get("corrupted", false)):
		return tr("Slot %d — this save is damaged and cannot be loaded.") % slot
	if not bool(info.get("exists", false)):
		return tr("Slot %d is empty.") % slot
	var sm := _manager()
	var parts: Array[String] = []
	# Local time when `use_local_time` is on, UTC otherwise. The
	# stored bias from get_slot_info() is passed through, so the date is
	# exact even across a DST change.
	var date := SSSaveMenuUtil.format_date(sm, int(info.get("timestamp", 0)), date_wording, use_local_time, info.get("utc_bias_minutes", null))
	if date != "":
		parts.append(date)
	if sm != null:
		parts.append(sm.format_playtime(float(info.get("playtime", 0.0))))
	# Chapter (extra["chapter"] or the location_names chapter) and the
	# difficulty the game stored with save_game(slot, {"difficulty": ...}).
	var chapter := SSSaveMenuUtil.chapter_of(info)
	if chapter != "":
		parts.append(chapter)
	var difficulty := SSSaveMenuUtil.difficulty_of(info)
	if difficulty != "":
		parts.append(tr("Difficulty: %s") % difficulty)
	var health: Dictionary = sm.get_save_health(slot) if sm != null else {}
	var backups: Array = health.get("backups", [])
	if not backups.is_empty():
		parts.append(tr("Backups: %d") % backups.size())
	return "  •  ".join(parts)


func _make_button(text: String, slot: int, action: String, disabled := false) -> Button:
	var b := Button.new()
	b.name = action.capitalize() + "Button"
	b.text = text
	b.disabled = disabled
	(_row_buttons[slot] as Dictionary)[action] = b
	return b


func _on_files_changed() -> void:
	refresh()


func _on_slot_renamed(_slot: int) -> void:
	refresh()


func _on_slot_deleted(_slot: int) -> void:
	refresh()


func _on_manager_saved(_slot: int) -> void:
	refresh()


func _on_manager_save_failed(slot: int, err: int) -> void:
	_set_status(tr("Save to slot %d failed: %s") % [slot, error_string(err)])
