class_name SSLoadMenu
extends SSSlotMenuBase
## Ready-made load menu: one row per slot, click Load to continue that run.
##
## Use it as-is on a title screen: instance `load_menu.tscn`, connect
## `loaded`, `new_game_started` and `closed`. The header also offers
## "New Game" (first empty slot) and "Continue" (the newest save) — both are
## optional: hide them with `show_new_game_button` / `show_continue_button`.
## Every empty row also has its own "New Game" button, so the player picks
## WHICH slot a new game starts in instead of always taking the first
## empty one. Loading uses `SaveManager.load_game(slot, change_scene_on_load)`;
## with the default on, the menu's scene is replaced by the saved scene, which
## is why the menu does its status update only when it is still in the tree.
##
## Import: paste a one-line share code (see SSSaveShare) into the import
## box and press Import — the save lands in the first empty slot after the
## same SHA + validator checks a normal load uses. `import_from_file()` does
## the same for a `.ssave` file when the game has its own file picker.
##
## A New Game only starts the session (`SaveManager.new_game`) — it writes no
## file. Your game must switch to gameplay in a `new_game_started` handler
## (or right after calling `start_new_game()`), and the first save happens
## there.

## A new game was started in a slot (`err` is OK on success).
signal new_game_started(slot: int, err: int)
## A share code / file was imported into a slot (`err` is OK on success).
signal imported(slot: int, err: int)

## Show the "New Game" header button.
@export var show_new_game_button := true
## Show the "Continue" header button (loads the newest save).
@export var show_continue_button := true
## Show the share-code import box. Turn off when the game does not
## want players importing saves.
@export var show_import_box := true


## Start a new game. With no argument (or -1) it takes the first empty slot
## (1..slot_count), as before; pass an explicit empty slot to start there —
## that is what the per-row "New Game" buttons do. Returns the Error
## `new_game` returned. When the chosen slot already has a save, or every
## slot is full, nothing starts and the status line says so.
func start_new_game(slot := -1) -> Error:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		new_game_started.emit(-1, ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	if slot < 0:
		for candidate in _slot_ids(sm):
			if not sm.has_save(candidate):
				slot = candidate
				break
		if slot < 0:
			_set_status(tr("No empty slot — delete a save first."))
			new_game_started.emit(-1, ERR_UNAVAILABLE)
			return ERR_UNAVAILABLE
	elif sm.has_save(slot):
		_set_status(tr("Slot %d already has a save.") % slot)
		new_game_started.emit(-1, ERR_ALREADY_EXISTS)
		return ERR_ALREADY_EXISTS
	var err: Error = sm.new_game(slot)
	if err == OK:
		_set_status(tr("New game started in slot %d.") % slot)
	else:
		_set_status(tr("Could not start a new game: %s") % error_string(err))
	new_game_started.emit(slot, err)
	return err


## Import a one-line share code (see SSSaveShare) into the first empty slot.
## Returns the destination slot, or -1 on failure. Use `import_code_to()`
## to pick the destination slot yourself.
func import_code(code: String) -> int:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		imported.emit(-1, ERR_UNCONFIGURED)
		return -1
	var dest := SSSaveMenuUtil.first_empty_slot(sm, _slot_ids(sm))
	if dest < 0:
		_set_status(tr("No empty slot — delete a save first."))
		imported.emit(-1, ERR_UNAVAILABLE)
		return -1
	return import_code_to(code, dest)


## Import a one-line share code into a chosen (empty) slot. Returns the slot,
## or -1 on failure.
func import_code_to(code: String, target_slot: int) -> int:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		imported.emit(-1, ERR_UNCONFIGURED)
		return -1
	var err: Error = SSSaveShare.import_code(sm, code, target_slot)
	if err == OK:
		_set_status(tr("Imported into slot %d.") % target_slot)
	else:
		_set_status(tr("Could not import: %s") % error_string(err))
	imported.emit(target_slot if err == OK else -1, err)
	refresh()
	return target_slot if err == OK else -1


## Import a `.ssave` file into the first empty slot (or a chosen one with
## `import_file_to()`). Returns the destination slot, or -1 on failure.
func import_file(path: String) -> int:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		imported.emit(-1, ERR_UNCONFIGURED)
		return -1
	var dest := SSSaveMenuUtil.first_empty_slot(sm, _slot_ids(sm))
	if dest < 0:
		_set_status(tr("No empty slot — delete a save first."))
		imported.emit(-1, ERR_UNAVAILABLE)
		return -1
	return import_file_to(path, dest)


## Import a `.ssave` file into a chosen (empty) slot. Returns the slot,
## or -1 on failure.
func import_file_to(path: String, target_slot: int) -> int:
	var sm := _manager()
	if sm == null:
		_set_status(tr("SaveManager autoload is missing."))
		imported.emit(-1, ERR_UNCONFIGURED)
		return -1
	var err: Error = SSSaveShare.import_file(sm, path, target_slot)
	if err == OK:
		_set_status(tr("Imported into slot %d.") % target_slot)
	else:
		_set_status(tr("Could not import: %s") % error_string(err))
	imported.emit(target_slot if err == OK else -1, err)
	refresh()
	return target_slot if err == OK else -1


func _add_row_buttons(buttons: HFlowContainer, slot: int, info: Dictionary) -> void:
	var used := bool(info.get("exists", false))
	var corrupted := bool(info.get("corrupted", false))
	# The Load button is always present (disabled when there is nothing
	# loadable — empty or corrupted), as.
	var load_btn := _make_button(tr("Load"), slot, "load", not used or corrupted)
	load_btn.pressed.connect(_on_load_pressed.bind(slot))
	buttons.add_child(load_btn)
	if not used and not corrupted:
		# Empty row: start a new game IN THIS SLOT — the player picks
		# the slot instead of always getting the first empty one.
		var new_game_btn := _make_button(tr("New Game"), slot, "new_game")
		new_game_btn.pressed.connect(_on_new_game_pressed.bind(slot))
		buttons.add_child(new_game_btn)


func _on_load_pressed(slot: int) -> void:
	# Fire-and-forget on purpose: the button cannot await, and `loaded`
	# reports the result. A test calls `load_slot()` directly and awaits it.
	load_slot(slot)


func _connect_extra_buttons() -> void:
	var new_game_btn := get_node_or_null("%NewGameButton")
	if new_game_btn is Button:
		(new_game_btn as Button).text = tr("New Game")
		(new_game_btn as Button).visible = show_new_game_button
		(new_game_btn as Button).pressed.connect(_on_new_game_pressed.bind(-1))
	var continue_btn := get_node_or_null("%ContinueButton")
	if continue_btn is Button:
		(continue_btn as Button).text = tr("Continue")
		(continue_btn as Button).visible = show_continue_button
		(continue_btn as Button).pressed.connect(_on_continue_pressed)
	var import_box := get_node_or_null("%ImportBox")
	if import_box is Control:
		(import_box as Control).visible = show_import_box
	var import_edit := get_node_or_null("%ImportCodeEdit")
	if import_edit is LineEdit:
		(import_edit as LineEdit).placeholder_text = tr("Paste save code…")
		(import_edit as LineEdit).text_submitted.connect(_on_import_submitted)
	var import_btn := get_node_or_null("%ImportButton")
	if import_btn is Button:
		(import_btn as Button).text = tr("Import Save")
		(import_btn as Button).pressed.connect(_on_import_pressed)


func _on_new_game_pressed(slot: int) -> void:
	start_new_game(slot)


func _on_continue_pressed() -> void:
	# Fire-and-forget on purpose, same as the row Load buttons.
	continue_game()


func _on_import_pressed() -> void:
	var edit := get_node_or_null("%ImportCodeEdit") as LineEdit
	var code := edit.text.strip_edges() if edit != null else ""
	if code == "":
		_set_status(tr("Paste a save code first."))
		return
	import_code(code)


func _on_import_submitted(_text: String) -> void:
	_on_import_pressed()
