class_name SSSaveMenu
extends SSSlotMenuBase
## Ready-made save menu: one row per slot with Save / Load / Rename / Delete /
## Copy / Export, plus an inline backup list per row.
##
## Use it as-is: instance `save_menu.tscn` (or add the scene to your own menu
## screen) and connect `saved`, `loaded`, `slot_deleted`, `slot_renamed` and
## `closed` if your game needs to react. Every action goes through the public
## SaveManager API only (plus `SSSaveShare` for export, which itself only uses
## the manager's public storage / provider members).
##
## Saving: `save_slot(slot)` calls `SaveManager.save_game(slot, {}, force_save)`.
## `force_save` passes force=true so the menu can save anywhere even in
## "Save Points Only" mode — which is NOT the default: the plugin default is
## Anywhere (`plugin.gd` registers `save_mode` as Anywhere).
## Leave `force_save` off when your game only saves at SavePoints.
## Saving is asynchronous by default:
## `save_game` returning OK means the write was accepted, and the
## `saved` signal (and the "Saved to slot N." status) only fire once the file
## is really on disk. A later failure arrives as `save_failed` and shows in
## the status line.
##
## Deleting asks twice: the first press arms the button ("Sure?"), the second
## press deletes. Renaming opens an inline editor in the row (Enter or OK
## confirms). There is deliberately no `rename_slot` in SaveManager — renaming
## is `set_slot_name(slot, text)` (an empty name clears the custom name).
## Copying writes the slot into the first empty slot (or the slot
## `copy_slot_to()` is given). Export writes a `.ssave` file and copies a
## one-line share code to the clipboard (see SSSaveShare). Restoring a backup
## asks twice, like deleting.

## A save finished writing to disk (or was refused: `err` != OK).
signal saved(slot: int, err: int)
## A slot was deleted.
signal slot_deleted(slot: int)
## A slot was renamed (or its custom name was cleared).
signal slot_renamed(slot: int)
## A slot was copied into another slot.
signal slot_copied(from_slot: int, to_slot: int, err: int)
## A slot was exported (file + share code). `path` is the `.ssave` file.
signal exported(slot: int, path: String, err: int)
## A backup was restored into its slot.
signal backup_restored(slot: int, index: int, err: int)

## Pass force=true to `save_game`, so the menu can save anywhere even in
## "Save Points Only" mode. Leave off when your game only saves at SavePoints.
@export var force_save := false
## Folder an exported `.ssave` file goes to (SSSaveShare default).
@export var export_folder := SSSaveShare.DEFAULT_EXPORT_FOLDER

var _armed_delete_slot := -1
var _armed_restore_slot := -1
var _armed_restore_index := -1
var _backup_boxes: Dictionary = {} # slot -> VBoxContainer (inline backup list)


## Save the current run into a slot. Returns the Error `save_game` returned
## (OK also covers "accepted, writing in the background" — see the note above).
func save_slot(slot: int) -> Error:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		saved.emit(slot, ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	_set_status(tr("Saving to slot %d…") % slot)
	var err: Error = sm.save_game(slot, {}, force_save)
	if err != OK:
		_set_status(tr("Could not save to slot %d: %s") % [slot, error_string(err)])
		saved.emit(slot, err)
	# On OK the `saved` signal (connected in _ready) reports the real finish.
	return err


## Delete a slot's save file (and its backups) right now, no confirmation.
## The Delete button asks twice first; call this when your own UI already asked.
func delete_slot(slot: int) -> void:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		return
	var err: Error = sm.delete_slot(slot)
	if err != OK:
		_set_status(tr("Slot %d could not be deleted.") % slot)
		refresh()
		return
	_set_status(tr("Slot %d deleted.") % slot)
	slot_deleted.emit(slot)
	refresh()


## Rename a slot. An empty name clears the custom name (the row goes back to
## "Save N"). SaveManager has no `rename_slot` — this is `set_slot_name`.
func rename_slot(slot: int, new_name: String) -> Error:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		return ERR_UNCONFIGURED
	var err: Error = sm.set_slot_name(slot, new_name)
	if err != OK:
		_set_status(tr("Slot %d could not be renamed: %s") % [slot, error_string(err)])
		refresh()
		return err
	var shown: String = sm.get_slot_name(slot)
	if shown == "":
		_set_status(tr("Slot %d name cleared.") % slot)
	else:
		_set_status(tr("Slot %d renamed to \"%s\".") % [slot, shown])
	slot_renamed.emit(slot)
	refresh()
	return OK


## Copy a slot into another slot (`SaveManager.copy_slot`). Returns its Error.
## The Copy button copies into the first empty slot; call this directly when
## the game has its own destination picker.
func copy_slot_to(from_slot: int, to_slot: int) -> Error:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		slot_copied.emit(from_slot, to_slot, ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	var err: Error = sm.copy_slot(from_slot, to_slot)
	if err == OK:
		_set_status(tr("Copied slot %d to slot %d.") % [from_slot, to_slot])
	else:
		_set_status(tr("Could not copy slot %d: %s") % [from_slot, error_string(err)])
	slot_copied.emit(from_slot, to_slot, err)
	refresh()
	return err


## Copy a slot into the first empty slot. Returns the destination slot, or -1
## when every slot is full (or the copy failed).
func copy_slot_to_first_empty(from_slot: int) -> int:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		return -1
	var dest := SSSaveMenuUtil.first_empty_slot(sm, _slot_ids(sm))
	if dest < 0:
		_set_status(tr("No empty slot — delete a save first."))
		slot_copied.emit(from_slot, -1, ERR_UNAVAILABLE)
		return -1
	if copy_slot_to(from_slot, dest) != OK:
		return -1
	return dest


## Export a slot: writes a `.ssave` file to `export_folder` and copies a
## one-line share code to the clipboard. Both go through the manager's
## protected export (SV2: code) via SSSaveShare when the manager offers it,
## so a shared code cannot be read by anyone who receives it; with
## protection off the envelope is plain. Returns the Error of the file export.
func export_slot(slot: int) -> Error:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		exported.emit(slot, "", ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	var file_result: Dictionary = SSSaveShare.export_file(sm, slot, export_folder)
	var code_result: Dictionary = SSSaveShare.export_code(sm, slot)
	if bool(file_result.get("ok", false)):
		var code := str(code_result.get("code", ""))
		if code != "":
			DisplayServer.clipboard_set(code)
			_set_status(tr("Exported slot %d to %s (code copied).") % [slot, str(file_result.get("path", ""))])
		else:
			# The file exported but no share code could be made: say so
			# instead of claiming a copy that never happened.
			_set_status(tr("Exported slot %d to %s (share code could not be created).") % [slot, str(file_result.get("path", ""))])
		exported.emit(slot, str(file_result.get("path", "")), OK)
		return OK
	var err: Error = int(file_result.get("error", ERR_FILE_CORRUPT))
	_set_status(tr("Could not export slot %d: %s") % [slot, error_string(err)])
	exported.emit(slot, "", err)
	return err


## Restore a backup into its slot (`SaveManager.restore_backup`, 1 = newest).
## The Restore button asks twice first; call this when your own UI already
## asked. Returns the Error `restore_backup` returned.
func restore_backup(slot: int, index: int = 1) -> Error:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		backup_restored.emit(slot, index, ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	var err: Error = sm.restore_backup(slot, index)
	if err == OK:
		_set_status(tr("Backup %d restored into slot %d.") % [index, slot])
	else:
		_set_status(tr("Could not restore backup %d: %s") % [index, error_string(err)])
	backup_restored.emit(slot, index, err)
	refresh()
	return err


## The inline backup list of a row (null when the row has none / is hidden).
func get_backup_box(slot: int) -> Control:
	return _backup_boxes.get(slot)


func _add_row_buttons(buttons: HFlowContainer, slot: int, info: Dictionary) -> void:
	var used := bool(info.get("exists", false))
	var corrupted := bool(info.get("corrupted", false))
	var save_btn := _make_button(tr("Save"), slot, "save")
	save_btn.pressed.connect(_on_save_pressed.bind(slot))
	buttons.add_child(save_btn)
	var load_btn := _make_button(tr("Load"), slot, "load", not used or corrupted)
	load_btn.pressed.connect(_on_load_pressed.bind(slot))
	buttons.add_child(load_btn)
	var rename_btn := _make_button(tr("Rename"), slot, "rename", not used or corrupted)
	rename_btn.pressed.connect(_on_rename_pressed.bind(slot))
	buttons.add_child(rename_btn)
	var copy_btn := _make_button(tr("Copy"), slot, "copy", not used or corrupted)
	copy_btn.pressed.connect(_on_copy_pressed.bind(slot))
	buttons.add_child(copy_btn)
	var export_btn := _make_button(tr("Export"), slot, "export", not used or corrupted)
	export_btn.pressed.connect(_on_export_pressed.bind(slot))
	buttons.add_child(export_btn)
	var sm := _manager()
	var has_backups := false
	if sm != null and used:
		has_backups = not (sm.get_save_health(slot).get("backups", []) as Array).is_empty()
	var backups_btn := _make_button(tr("Backups"), slot, "backups", not has_backups)
	backups_btn.pressed.connect(_on_backups_pressed.bind(slot))
	buttons.add_child(backups_btn)
	var delete_btn := _make_button(tr("Delete"), slot, "delete", not used)
	delete_btn.pressed.connect(_on_delete_pressed.bind(slot))
	buttons.add_child(delete_btn)


## The inline backup list under a row's buttons: one Restore button per
## backup, newest first. Hidden until the row's Backups button opens it.
func _add_extra_row_content(text_col: VBoxContainer, slot: int, info: Dictionary) -> void:
	var box := VBoxContainer.new()
	box.name = "BackupBox"
	box.visible = false
	box.add_theme_constant_override("separation", 4)
	text_col.add_child(box)
	_backup_boxes[slot] = box
	_fill_backup_box(slot, info)


func _fill_backup_box(slot: int, info: Dictionary) -> void:
	var box: VBoxContainer = _backup_boxes.get(slot)
	if box == null:
		return
	for old in box.get_children():
		old.queue_free()
	var sm := _manager()
	if sm == null:
		return
	var health: Dictionary = sm.get_save_health(slot)
	var backups: Array = health.get("backups", [])
	backups.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("index", 0)) < int(b.get("index", 0)))
	for backup in backups:
		var index := int(backup.get("index", 1))
		var when := SSSaveMenuUtil.format_date(sm, int(backup.get("time", 0)), date_wording, use_local_time)
		var label := tr("Backup %d") % index
		if when != "":
			label += " — " + when
		var btn := Button.new()
		btn.name = "RestoreBackup%dButton" % index
		btn.text = label
		btn.pressed.connect(_on_restore_pressed.bind(slot, index))
		box.add_child(btn)


func _on_save_pressed(slot: int) -> void:
	save_slot(slot)


func _on_load_pressed(slot: int) -> void:
	# Fire-and-forget on purpose: the button cannot await, and `loaded`
	# reports the result. A test calls `load_slot()` directly and awaits it.
	load_slot(slot)


func _on_rename_pressed(slot: int) -> void:
	_show_rename_editor(slot, true)


func _on_copy_pressed(slot: int) -> void:
	copy_slot_to_first_empty(slot)


func _on_export_pressed(slot: int) -> void:
	export_slot(slot)


func _on_backups_pressed(slot: int) -> void:
	var box: Control = _backup_boxes.get(slot)
	if box == null:
		return
	box.visible = not box.visible
	if box.visible:
		var sm := _manager()
		if sm != null:
			_fill_backup_box(slot, sm.get_slot_info(slot))


func _on_restore_pressed(slot: int, index: int) -> void:
	# Restoring overwrites the slot's current save: ask twice, like Delete.
	if _armed_restore_slot != slot or _armed_restore_index != index:
		_armed_restore_slot = slot
		_armed_restore_index = index
		var box: Control = _backup_boxes.get(slot)
		if box != null:
			var btn := box.find_child("RestoreBackup%dButton" % index, true, false)
			if btn is Button:
				(btn as Button).text = tr("Sure?")
		_set_status(tr("Press Restore again to replace slot %d.") % slot)
		return
	_armed_restore_slot = -1
	_armed_restore_index = -1
	restore_backup(slot, index)


func _on_delete_pressed(slot: int) -> void:
	if _armed_delete_slot != slot:
		_armed_delete_slot = slot
		var btn := get_button(slot, "delete")
		if btn != null:
			btn.text = tr("Sure?")
		_set_status(tr("Press Delete again to remove slot %d.") % slot)
		return
	_armed_delete_slot = -1
	delete_slot(slot)


func _apply_rename(slot: int, new_name: String) -> void:
	rename_slot(slot, new_name)


func _on_manager_saved(slot: int) -> void:
	# This is the real finish: in async mode `save_game` already returned OK
	# when it queued the write, and only this signal means the file is on disk.
	_set_status(tr("Saved to slot %d.") % slot)
	saved.emit(slot, OK)
	refresh()


func refresh() -> void:
	_armed_delete_slot = -1
	_armed_restore_slot = -1
	_armed_restore_index = -1
	_backup_boxes.clear()
	super.refresh()
