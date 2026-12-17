class_name SSPauseMenu
extends Control
## Example pause menu that opens the ready-made SSSaveMenu / SSLoadMenu.
##
## Add `pause_menu.tscn` to your game scene (or instance it at runtime) and
## call `open()` when the game pauses — by default the Esc key (`ui_cancel`)
## toggles it. Resume unpauses; Save/Load open the matching menu on top of
## this one; Quit to Title emits `quit_requested` and, when `title_scene_path`
## is set, switches to that scene.
##
## Pausing: `open()` pauses the tree itself (`get_tree().paused = true`)
## only when `pause_tree` is on, and the menu runs with `process_mode =
## Always`, so its buttons keep working while paused. Turn `pause_tree` off
## for a "soft pause" (menu over a running game — e.g. multiplayer, where the
## world must not freeze). Your gameplay nodes keep the default `process_mode`
## (Inherit → Pausable), so they freeze when the tree pauses — if a node must
## keep running while paused, set its own process_mode, the menu does not
## touch it. `confirm_quit` makes the first Quit press arm the button
## ("Sure?") instead of quitting immediately.
##
## Nothing here touches SaveManager directly: saving/loading all happens
## inside the SSSaveMenu/SSLoadMenu instances it opens.

## The player chose "Quit to Title". Emitted before any scene change, so the
## game can clean up (or ignore it and handle the title screen itself when
## `title_scene_path` is empty).
signal quit_requested

## The SSSaveMenu scene opened by "Save Game". Defaults to the ready-made one;
## point it at your own scene (it must have a `closed` signal) to replace it.
@export var save_menu_scene: PackedScene = preload("res://addons/save_slots/examples/ui/save_menu.tscn")
## The SSLoadMenu scene opened by "Load Game". Same replacement rule as above.
@export var load_menu_scene: PackedScene = preload("res://addons/save_slots/examples/ui/load_menu.tscn")
## Scene to switch to on "Quit to Title". Empty means: only emit
## `quit_requested` and let the game decide.
@export var title_scene_path := ""
## Input action that toggles the pause menu (Esc by default).
@export var pause_action := "ui_cancel"
## Pause the scene tree when the menu opens. Off = the menu shows over
## a still-running game (soft pause, e.g. multiplayer).
@export var pause_tree := true
## Ask twice before quitting to title. The first Quit press arms the
## button ("Sure?"); the second press quits.
@export var confirm_quit := false

var _sub_menu: Control = null
var _button_panel: Control = null
var _quit_armed := false


func _ready() -> void:
	# A covering menu for thumbnails: saves made while this is visible
	# use the cached gameplay frame, never a picture of this menu.
	add_to_group("savestead_thumbnail_menu")
	SSSaveMenuStrings.install_translations()
	# Always, so _unhandled_input and the buttons work while the tree is paused.
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_button_panel = get_node_or_null("%ButtonPanel") as Control
	var title_label := find_child("Title", true, false) as Label
	if title_label != null and title_label.text != "":
		title_label.text = tr(title_label.text)
	var resume_btn := get_node_or_null("%ResumeButton")
	if resume_btn is Button:
		(resume_btn as Button).text = tr("Resume")
		(resume_btn as Button).pressed.connect(resume)
	var save_btn := get_node_or_null("%SaveButton")
	if save_btn is Button:
		(save_btn as Button).text = tr("Save Game")
		(save_btn as Button).pressed.connect(open_save_menu)
	var load_btn := get_node_or_null("%LoadButton")
	if load_btn is Button:
		(load_btn as Button).text = tr("Load Game")
		(load_btn as Button).pressed.connect(open_load_menu)
	var quit_btn := get_node_or_null("%QuitButton")
	if quit_btn is Button:
		(quit_btn as Button).text = tr("Quit to Title")
		(quit_btn as Button).pressed.connect(quit_to_title)


func _unhandled_input(event: InputEvent) -> void:
	# While a save/load sub-menu is open, Esc belongs to it (its own
	# ui_cancel closes it and returns here) — never toggle the pause menu
	# underneath it.
	if _sub_menu != null:
		return
	if event.is_action_pressed(pause_action):
		toggle_pause()
		get_viewport().set_input_as_handled()


## Pause the game and show the menu.
func open() -> void:
	if pause_tree:
		get_tree().paused = true
	visible = true
	_quit_armed = false
	_reset_quit_button()
	_show_panel()


## Unpause and hide. Also closes an open save/load sub-menu.
func resume() -> void:
	_close_sub_menu()
	if pause_tree:
		get_tree().paused = false
	visible = false


## Open if hidden, resume if shown.
func toggle_pause() -> void:
	if visible:
		resume()
	else:
		open()


## Open the save menu on top of this menu.
func open_save_menu() -> void:
	_open_sub_menu(save_menu_scene)


## Open the load menu on top of this menu.
func open_load_menu() -> void:
	_open_sub_menu(load_menu_scene)


## The sub-menu currently open, or null.
func get_sub_menu() -> Control:
	return _sub_menu


## Quit to the title: unpause, hide, tell the game, and switch scenes when
## `title_scene_path` is set. With `confirm_quit` on, the first call only
## arms the Quit button.
## Returns OK when the quit went ahead (or the confirm arm was set),
## or the scene-change Error. On failure the menu stays visible and
## paused and quit_requested does not fire — hiding/unpausing first
## and ignoring the Error stranded the player with no menu at all.
func quit_to_title() -> Error:
	if confirm_quit and not _quit_armed:
		_quit_armed = true
		var quit_btn := get_node_or_null("%QuitButton")
		if quit_btn is Button:
			(quit_btn as Button).text = tr("Sure?")
		return OK
	if title_scene_path != "":
		var err := get_tree().change_scene_to_file(title_scene_path)
		if err != OK:
			push_warning("SSPauseMenu: could not switch to the title scene '%s' (%s); staying in the pause menu." % [title_scene_path, error_string(err)])
			return err
	_quit_armed = false
	_reset_quit_button()
	_close_sub_menu()
	if pause_tree:
		get_tree().paused = false
	visible = false
	quit_requested.emit()
	return OK


func _reset_quit_button() -> void:
	var quit_btn := get_node_or_null("%QuitButton")
	if quit_btn is Button:
		(quit_btn as Button).text = tr("Quit to Title")


func _open_sub_menu(packed: PackedScene) -> void:
	if packed == null:
		push_warning("SSPauseMenu: no menu scene assigned.")
		return
	_close_sub_menu()
	var menu: Control = packed.instantiate()
	add_child(menu)
	_sub_menu = menu
	if _button_panel != null:
		_button_panel.visible = false
	if menu.has_signal("closed"):
		menu.closed.connect(_on_sub_menu_closed)
	if menu.has_signal("loaded"):
		menu.loaded.connect(_on_sub_menu_loaded)
	if menu.has_method("open"):
		menu.open()


func _close_sub_menu() -> void:
	if _sub_menu != null and is_instance_valid(_sub_menu):
		_sub_menu.queue_free()
	_sub_menu = null


func _show_panel() -> void:
	_close_sub_menu()
	if _button_panel != null:
		_button_panel.visible = true


func _on_sub_menu_closed() -> void:
	# Back to the pause buttons; the game stays paused.
	_show_panel()


func _on_sub_menu_loaded(_slot: int, err: int) -> void:
	# A load finished inside a sub-menu: a successful load means play
	# continues, so unpause. The sub-menu (and this menu) may already be
	# gone when the scene changed — guard everything.
	if err == OK and is_inside_tree():
		resume()
