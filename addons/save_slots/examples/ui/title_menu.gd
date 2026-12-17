class_name SSTitleMenu
extends Control
## Ready-made title screen: game title + Continue + New Game + Load +
## Settings + Quit, wired to SaveManager.
##
## Instance `title_menu.tscn` as the title scene. Continue loads the newest
## save (`SaveManager.continue_game`); New Game starts a session in the first
## empty slot (`SaveManager.new_game`) — it writes no file, so the game must
## switch to gameplay in a `new_game_started` handler. Load opens the
## ready-made SSLoadMenu on top of this screen. Settings opens the
## ready-made SSSettingsMenu (volumes, display, key rebinding) and also
## emits `settings_requested`, so a game with its own options screen can
## set `settings_menu_scene` to null and handle the signal itself.
## Quit quits the game.
##
## The Continue row shows a `SSSaveSlotLabel` above the buttons: with a save it
## reads e.g. `Continue (Night 3)` with no code at all. Continue is
## disabled while there is no save to continue.

## The Continue button loaded the newest save (`err` is OK on success).
signal continued(slot: int, err: int)
## A new game was started in a slot (`err` is OK on success).
signal new_game_started(slot: int, err: int)
## The player pressed Settings (the ready-made options menu opens too,
## unless `settings_menu_scene` is null).
signal settings_requested
## The player's settings could not be written to disk (`err` is the
## Error); the change applies for this run but will not survive a
## restart. Without this the menu looked saved when it was not.
signal settings_save_failed(err: int)

const GameSettings = preload("res://addons/save_slots/settings/game_settings.gd")

## Title shown at the top of the screen.
@export var game_title := "My Game"
## The SSLoadMenu scene opened by "Load". It must have `closed` and `loaded`
## signals (the ready-made one does).
@export var load_menu_scene: PackedScene = preload("res://addons/save_slots/examples/ui/load_menu.tscn")
## The SSSettingsMenu scene opened by "Settings" (null = only emit
## `settings_requested` and let the game show its own options screen).
@export var settings_menu_scene: PackedScene = preload("res://addons/save_slots/settings/settings_menu.tscn")
## Load into the saved scene (true) or into the scene already running (false).
@export var change_scene_on_load := true
## Locale for this menu ("" = follow the game's current locale; "ar" also
## flips the layout to RTL — see menu_strings.gd).
@export var locale := ""

var _load_menu: Control = null
var _settings_menu: Control = null
## The settings this title screen owns: loaded once, bound into the
## options menu, saved on every change. Opening the menu unbound (the
## old behaviour) showed fresh defaults every time and threw every
## change away on close.
var _settings = null
var _continue_label: SSSaveSlotLabel


func _ready() -> void:
	# A covering menu for thumbnails: saves made while this is visible
	# use the cached gameplay frame, never a picture of this menu.
	add_to_group("savestead_thumbnail_menu")
	SSSaveMenuStrings.install_translations()
	SSSaveMenuStrings.apply_locale_to(self, locale)
	_continue_label = get_node_or_null("%ContinueLabel") as SSSaveSlotLabel
	var title_label := get_node_or_null("%TitleLabel") as Label
	if title_label != null:
		title_label.text = game_title
	var continue_btn := get_node_or_null("%ContinueButton")
	if continue_btn is Button:
		(continue_btn as Button).text = tr("Continue")
		(continue_btn as Button).pressed.connect(_on_continue_pressed)
	var new_game_btn := get_node_or_null("%NewGameButton")
	if new_game_btn is Button:
		(new_game_btn as Button).text = tr("New Game")
		(new_game_btn as Button).pressed.connect(_on_new_game_pressed)
	var load_btn := get_node_or_null("%LoadButton")
	if load_btn is Button:
		(load_btn as Button).text = tr("Load Game")
		(load_btn as Button).pressed.connect(_on_load_pressed)
	var settings_btn := get_node_or_null("%SettingsButton")
	if settings_btn is Button:
		(settings_btn as Button).text = tr("Settings")
		(settings_btn as Button).pressed.connect(_on_settings_pressed)
	var quit_btn := get_node_or_null("%QuitButton")
	if quit_btn is Button:
		(quit_btn as Button).text = tr("Quit")
		(quit_btn as Button).pressed.connect(_on_quit_pressed)
	refresh()


## Re-read the newest save and update the Continue button + label.
func refresh() -> void:
	var sm := SSSaveMenuUtil.manager_of(self)
	var last := -1
	if sm != null:
		last = sm.get_last_slot()
	var continue_btn := get_node_or_null("%ContinueButton")
	if continue_btn is Button:
		(continue_btn as Button).disabled = last < 0
	if _continue_label != null:
		_continue_label.slot_number = maxi(last, 1)
		_continue_label.visible = last >= 0
		_continue_label.refresh()


## Continue the newest save (`SaveManager.continue_game`). Returns its Error.
func continue_game() -> Error:
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm == null:
		continued.emit(-1, ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	var slot: int = sm.get_last_slot()
	if slot < 0:
		continued.emit(-1, ERR_FILE_NOT_FOUND)
		return ERR_FILE_NOT_FOUND
	var err: Error = await sm.load_game(slot, change_scene_on_load)
	continued.emit(slot, err)
	return err


## Start a new game in the first empty slot (1..5). Returns the Error
## `new_game` returned.
func start_new_game() -> Error:
	var sm := SSSaveMenuUtil.manager_of(self)
	if sm == null:
		new_game_started.emit(-1, ERR_UNCONFIGURED)
		return ERR_UNCONFIGURED
	var slot := -1
	for candidate in range(1, 6):
		if not sm.has_save(candidate):
			slot = candidate
			break
	if slot < 0:
		new_game_started.emit(-1, ERR_UNAVAILABLE)
		return ERR_UNAVAILABLE
	var err: Error = sm.new_game(slot)
	new_game_started.emit(slot, err)
	return err


func _on_continue_pressed() -> void:
	# Fire-and-forget on purpose; `continued` reports the result.
	continue_game()


func _on_new_game_pressed() -> void:
	start_new_game()


func _on_load_pressed() -> void:
	if load_menu_scene == null:
		push_warning("SSTitleMenu: no load menu scene assigned.")
		return
	if _load_menu != null and is_instance_valid(_load_menu):
		return
	var menu: Control = load_menu_scene.instantiate()
	add_child(menu)
	_load_menu = menu
	if menu.has_signal("closed"):
		menu.closed.connect(_on_load_menu_closed)
	if menu.has_method("open"):
		menu.open()


func _on_load_menu_closed() -> void:
	if _load_menu != null and is_instance_valid(_load_menu):
		_load_menu.queue_free()
	_load_menu = null
	refresh()


func _ensure_settings():
	if _settings == null:
		_settings = GameSettings.new()
		var err: Error = _settings.load()
		if err != OK:
			push_warning("SSTitleMenu: player settings could not be loaded (%s); defaults are shown." % error_string(err))
		_settings.apply()
	return _settings


func _save_settings() -> void:
	if _settings == null:
		return
	var err: Error = _settings.save()
	if err != OK:
		push_warning("SSTitleMenu: player settings could not be saved (%s); they apply for this run only." % error_string(err))
		settings_save_failed.emit(err)


func _on_settings_pressed() -> void:
	settings_requested.emit()
	if settings_menu_scene == null:
		return
	if _settings_menu != null and is_instance_valid(_settings_menu):
		return
	var menu: Control = settings_menu_scene.instantiate()
	add_child(menu)
	_settings_menu = menu
	if menu.has_method("bind"):
		menu.bind(_ensure_settings())
	if menu.has_signal("settings_changed"):
		menu.settings_changed.connect(_save_settings)
	if menu.has_signal("closed"):
		menu.closed.connect(func() -> void:
			_save_settings()
			if _settings_menu != null and is_instance_valid(_settings_menu):
				_settings_menu.queue_free()
			_settings_menu = null)


func _on_quit_pressed() -> void:
	get_tree().quit()
