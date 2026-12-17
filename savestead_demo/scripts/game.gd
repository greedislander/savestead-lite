extends Node
## Savestead Showcase — "Sunny Vale": game root and screen router.
##
## This is the ONLY job of demo.tscn (open it and look): CurrentScreen
## holds exactly one screen at a time — the main menu
## (scenes/ui/main_menu.tscn) or the level
## (scenes/levels/level_1.tscn) — swapped behind the TransitionLayer
## fade. Overlays (slots / settings / help / pause / confirm / win,
## one scene each in scenes/ui/) are instanced into OverlayLayer on
## demand and freed when closed; no hidden panels sit in the tree.
## The world, gameplay and save-node glue live in the level
## (scripts/levels/level_1.gd); this script owns the shell flow a
## SaveAction does not: slot selection, profiles, fades, the
## overwrite/restore confirms, and Continue/New Game (they need
## all of that at once). The rest of the menus is nodes, the way
## the README teaches: SaveSlotList + SaveSlot build and fill the
## slot cards, a SaveAction under each card's Delete button and
## under pause Save Now performs those operations, and
## SaveSettingControl / SaveFolderButton run the settings screen.
## What stays in code here: new_game / load_game / save_game
## (F5, win, quit-to-menu) / set_autosave / restore_backup, the
## cards' composite info line + Lite lock, and applying volume /
## fullscreen (setting nodes store, the game applies).
##
## The same scenes ship in both editions. Full: 3 slots + profiles.
## Lite (get_slot_limit() == 1): slot 1 only, slots 2-3 shown locked,
## profile button locked, no Full-only path called.
## WARNING: this demo uses your REAL save slots in this project.
## New Game, delete and backup restore ask first, but do not run it
## in a project whose saves you care about.
## Delete this savestead_demo/ folder to remove it; nothing depends on it.

const MENU_SCENE := preload("res://savestead_demo/scenes/ui/main_menu.tscn")
const LEVEL_SCENE := preload("res://savestead_demo/scenes/levels/level_1.tscn")
const SLOTS_SCENE := preload("res://savestead_demo/scenes/ui/slots_screen.tscn")
const SETTINGS_SCENE := preload("res://savestead_demo/scenes/ui/settings_screen.tscn")
const HELP_SCENE := preload("res://savestead_demo/scenes/ui/help_screen.tscn")
const PAUSE_SCENE := preload("res://savestead_demo/scenes/ui/pause_screen.tscn")
const CONFIRM_SCENE := preload("res://savestead_demo/scenes/ui/confirm_screen.tscn")
const WIN_SCENE := preload("res://savestead_demo/scenes/ui/win_screen.tscn")

var current_slot := 1
var level: Node2D  # the level instance while playing, else null
var menu_screen: Control  # the menu instance while in the menu, else null
# Overlay instances while open (null when closed) — handy for tests.
var slots_screen: Control
var settings_screen: Control
var help_screen: Control
var pause_screen: Control
var confirm_screen: Control
var win_screen: Control

var _overlays: Array = []  # stack of [name, instance]
var _busy := false  # a transition / load is running
var _manual_save_pending := false
var _last_manual_save_ok := false
var _confirm_action := ""
var _confirm_slot := 1
var _confirm_delete_action: Node  # the card's SaveDeleteAction, while its confirm is open

## "menu" | "play" | name of the top overlay (pause/slots/...).
var mode: String:
	get:
		if not _overlays.is_empty():
			return _overlays.back()[0]
		return "play" if level != null else "menu"

@onready var current_screen: Node = $CurrentScreen
@onready var overlay_layer: CanvasLayer = $OverlayLayer
@onready var toast: Control = $OverlayLayer/Toast
@onready var fade: ColorRect = $TransitionLayer/Fade



## The SaveManager autoload, looked up lazily instead of named directly:
## naming it would make this script fail to parse in a project where the
## Savestead plugin is not enabled yet (the autoload is registered on
## enable), flooding a first-time buyer's editor with parse errors before
## they have done anything. The lookup parses either way; _ready()
## reports one clear error if the plugin really is not enabled.
var _sm_cache: Node = null


func _sm() -> Node:
	if _sm_cache == null or not is_instance_valid(_sm_cache):
		_sm_cache = get_node_or_null("/root/SaveManager")
	return _sm_cache

func _is_lite() -> bool:
	return _sm().get_slot_limit() == 1


func _ready() -> void:
	if _sm() == null:
		push_error("Sunny Vale demo: the SaveManager autoload is missing. Enable Savestead in Project > Project Settings > Plugins, then run the demo again.")
		return
	# Saves made when this demo lived inside the addon
	# (addons/save_slots/demo/) still Continue from its new home.
	_sm().register_scene_alias(
		"res://addons/save_slots/demo/demo.tscn",
		"res://savestead_demo/demo.tscn")
	_sm().register_scene_alias(
		"res://addons/save_slots/demo/scenes/levels/level_1.tscn",
		"res://savestead_demo/scenes/levels/level_1.tscn")
	_sm().saved.connect(_on_saved)
	_sm().save_failed.connect(_on_save_failed)
	_load_settings()
	_show_menu()
	# Debug-build hooks only (--demo-shot/--demo-test), in their own
	# script so the shipped game code stays clean. That script ships
	# in the Dev package only (Release/Lite demos do not include it),
	# so it is loaded by path here, never preloaded: a preload of a
	# missing file would fail to parse in the sale packages. When the
	# file is absent the arguments are simply ignored. The hooks
	# refuse to run when a demo slot already has a save.
	if OS.is_debug_build():
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--demo-shot=") or arg == "--demo-test":
				var hook_path := "res://savestead_demo/scripts/demo_test_hook.gd"
				if ResourceLoader.exists(hook_path):
					var hook_script: GDScript = load(hook_path)
					if hook_script != null:
						var hook: Node = hook_script.new()
						hook.name = "DemoTestHook"
						add_child(hook)
						hook.run(arg)
				break


func _on_saved(slot: int) -> void:
	toast.show_toast(("Saved" if _manual_save_pending else "Autosaved")
		+ "  ·  slot %d" % slot, "save")
	if _manual_save_pending:
		_last_manual_save_ok = true
	_manual_save_pending = false


## A queued manual save (pause Save Now) that fails on disk must clear
## the pending flag and say so — otherwise the next Quit-to-Menu waits
## on a save that will never land and no failure is ever shown.
func _on_save_failed(slot: int, error: int) -> void:
	if _manual_save_pending:
		_last_manual_save_ok = false
		_manual_save_pending = false
		toast.show_toast("Save failed (%s)." % error_string(error), "check")


# ------------------------------------------------------------------ screens

func _swap_screen(instance: Node) -> void:
	for child in current_screen.get_children():
		child.queue_free()
	current_screen.add_child(instance)


func _fade_to(alpha: float, seconds: float) -> void:
	var tween := create_tween()
	tween.tween_property(fade, "modulate:a", alpha, seconds)
	await tween.finished


## Menu <-> level style transition: fade out, swap, fade in.
func _transition_to(swap: Callable) -> void:
	if _busy:
		return
	_busy = true
	await _fade_to(1.0, 0.22)
	swap.call()
	await get_tree().process_frame
	await _fade_to(0.0, 0.30)
	_busy = false


func _show_menu() -> void:
	_close_all_overlays()
	_sm().set_autosave(0.0)
	level = null
	menu_screen = MENU_SCENE.instantiate()
	_swap_screen(menu_screen)
	menu_screen.continue_pressed.connect(func() -> void: _continue_slot(current_slot))
	menu_screen.new_game_pressed.connect(_new_game)
	menu_screen.slots_pressed.connect(_show_slots)
	menu_screen.profile_pressed.connect(_on_profile_pressed)
	menu_screen.settings_pressed.connect(_show_settings)
	menu_screen.help_pressed.connect(_show_help)
	menu_screen.quit_pressed.connect(func() -> void: get_tree().quit())
	_refresh_menu()


func _refresh_menu() -> void:
	if menu_screen == null:
		return
	var info: Dictionary = _sm().get_slot_info(current_slot)
	var usable: bool = _sm().has_save(current_slot) \
		and not bool(info.get("corrupted", false))
	var profile_text := "Profile: Default  (Lite: one profile)"
	if not _is_lite():
		var active = _sm().get_active_profile()
		profile_text = "Profile: %s — tap to switch" % (
			str(active.display_name) if active != null else "Default")
	menu_screen.refresh(usable, current_slot, profile_text, _is_lite(),
		"Sunny Vale — %s edition%s" % ["Lite" if _is_lite() else "Full",
			", one slot" if _is_lite() else ", 3 slots + profiles"])


func _enter_level() -> void:
	menu_screen = null
	level = LEVEL_SCENE.instantiate()
	level.current_slot = current_slot
	level.is_lite = _is_lite()
	_swap_screen(level)
	level.pause_requested.connect(_show_pause)
	level.toast_requested.connect(
		func(text: String, icon: String) -> void: toast.show_toast(text, icon))
	level.win_requested.connect(_on_win)
	level.quick_save_requested.connect(func() -> void: _manual_save())
	level.quick_load_requested.connect(_quick_load)
	_sm().set_autosave(20.0)


# ------------------------------------------------------------------ overlays

func _open_overlay(name: String, scene: PackedScene) -> Control:
	# Photograph the gameplay BEFORE the overlay covers it, so a save
	# made from the pause/slots screen shows the level, not the menu.
	if level != null and _overlays.is_empty():
		_sm().capture_thumbnail_frame()
	var instance: Control = scene.instantiate()
	overlay_layer.add_child(instance)
	_overlays.append([name, instance])
	if level != null:
		level.playing = false
	instance.play_enter()
	return instance


func _close_overlay() -> void:
	if _overlays.is_empty():
		return
	var entry: Array = _overlays.pop_back()
	entry[1].queue_free()
	match entry[0]:
		"slots": slots_screen = null
		"settings": settings_screen = null
		"help": help_screen = null
		"pause": pause_screen = null
		"confirm": confirm_screen = null
		"win": win_screen = null
	if _overlays.is_empty() and level != null:
		level.playing = true


func _close_all_overlays() -> void:
	while not _overlays.is_empty():
		_close_overlay()


func _show_slots() -> void:
	slots_screen = _open_overlay("slots", SLOTS_SCENE)
	slots_screen.back_pressed.connect(_close_overlay)
	slots_screen.card_select.connect(_on_card_select)
	slots_screen.card_continue.connect(_continue_slot)
	slots_screen.card_restore.connect(_on_card_restore)
	slots_screen.card_delete_confirm_requested.connect(_on_card_delete)
	slots_screen.card_delete_finished.connect(_on_card_delete_finished)
	slots_screen.cards_rebuilt.connect(_refresh_slots)
	_refresh_slots()  # subtitle now; cards fill on cards_rebuilt


func _refresh_slots() -> void:
	if slots_screen == null:
		return
	slots_screen.subtitle.text = "Lite: one slot — slots 2-3 are the Full edition." \
		if _is_lite() else "Read from the real save files — thumbnail, playtime, backups."
	for card in slots_screen.cards:
		_fill_card(card)


func _fill_card(card: PanelContainer) -> void:
	var slot: int = card.slot
	if _is_lite() and slot > 1:
		card.fill("locked", false,
			"Three slots, profiles and\nmore backups live in Full\n($15 on itch.io).", 0)
		return
	var info: Dictionary = _sm().get_slot_info(slot)
	var exists: bool = bool(info.get("exists", false)) and bool(_sm().has_save(slot))
	var corrupted := bool(info.get("corrupted", false))
	var backups: int = _sm().get_backups(slot).size()
	if corrupted:
		card.fill("corrupted", slot == current_slot,
			"This save is damaged.\nRestore a backup, delete it\n(trash, recoverable), or\nstart a New Game.",
			backups)
	elif not exists:
		card.fill("empty", slot == current_slot,
			"Select this slot and start\na New Game; this card is\nread from the real file.",
			backups)
	else:
		var summary := str(info.get("summary", "")).left(120)
		var playtime := clampf(float(info.get("playtime", 0.0)), 0.0, 3153600000.0)
		# Title + thumbnail are already on the card, put there by
		# its SaveSlot child; this line is the demo-specific extra.
		card.fill("saved", slot == current_slot,
			"%s\nPlaytime  %s\n%s\nBackups kept: %d" % [
				str(info.get("date", "")), _sm().format_playtime(playtime),
				summary if summary != "" else "(no summary on this save)", backups],
			backups)


func _show_settings() -> void:
	settings_screen = _open_overlay("settings", SETTINGS_SCENE)
	settings_screen.back_pressed.connect(_close_overlay)
	# The SaveSettingControl children restore + persist the
	# controls; these two signals only ask us to apply the change.
	settings_screen.volume_changed.connect(_on_volume_changed)
	settings_screen.fullscreen_toggled.connect(_on_fullscreen_toggled)


func _show_help() -> void:
	help_screen = _open_overlay("help", HELP_SCENE)
	help_screen.fill("How to Play", HELP_BODY, "Back", "")
	help_screen.primary_pressed.connect(_close_overlay)


const HELP_BODY := """Run — A/D or arrows · Jump — Space / W / Up
Interact — E · Pause — Esc
Quick save — F5 · Quick load — F9

Collect cherries and any 3 of the 5 gems, open the
treasure chest for the Brass Key, unlock the tower
door, cross the checkpoint flag, push crates, mind
the spikes — then open the castle gate.

Savestead nodes do the saving: SaveProperties,
SaveFlagWatcher/Setter and SaveTrigger in the level;
SaveSlotList/SaveSlot, SaveAction, SaveSettingControl
and SaveFolderButton in the menus. (README has more.)

Live editing lives in the EDITOR, not in-game:
run this demo, open the Savestead panel's Live
tab, and edit custom.player.health,
custom.player.coins, custom.inventory or
flags.gate_open while you play. The next save
(F5 or autosave) persists the edit."""


func _show_pause() -> void:
	if level == null or pause_screen != null:
		return
	pause_screen = _open_overlay("pause", PAUSE_SCENE)
	pause_screen.resume_pressed.connect(_close_overlay)
	# Save Now is performed by the button's SaveNowAction child
	# (SaveAction, slot -1); we only react to the result. The
	# "Saved" toast comes from _on_saved when the write lands.
	var save_button: Button = pause_screen.get_node(
		"Center/Panel/VBox/SaveNowButton")
	var save_action: Node = save_button.get_node("SaveNowAction")
	# Mark the manual save pending at PRESS time, not on success:
	# the manager's `saved` signal fires before SaveAction's
	# `succeeded`, so setting the flag in the succeeded handler left
	# it stuck true after the save had already landed — and the next
	# Save & Main Menu then waited in _manual_save() for a `saved`
	# signal that only the next autosave would ever send, freezing
	# on the pause screen for seconds. _on_saved/_on_save_failed
	# clear the flag when the write really lands; the handlers
	# below clear it too, so it can never outlive the save.
	save_button.pressed.connect(func() -> void:
		_manual_save_pending = true)
	save_action.succeeded.connect(func() -> void:
		_last_manual_save_ok = true
		_manual_save_pending = false
		_close_overlay())
	save_action.failed.connect(func(error: int) -> void:
		_last_manual_save_ok = false
		if _manual_save_pending:
			_manual_save_pending = false
			toast.show_toast("Save failed (%s)." % error_string(error), "check"))
	pause_screen.load_pressed.connect(_quick_load)
	pause_screen.slots_pressed.connect(_show_slots)
	pause_screen.settings_pressed.connect(_show_settings)
	pause_screen.quit_menu_pressed.connect(func() -> void:
		if await _manual_save():
			_transition_to(_show_menu))


func _ask_confirm(action: String, slot: int, title: String, body: String,
		yes: String) -> void:
	_confirm_action = action
	_confirm_slot = slot
	confirm_screen = _open_overlay("confirm", CONFIRM_SCENE)
	confirm_screen.fill(title, body, yes, "Cancel")
	confirm_screen.primary_pressed.connect(_on_confirm_yes)
	confirm_screen.secondary_pressed.connect(_on_confirm_no)


func _on_confirm_yes() -> void:
	var action := _confirm_action
	var slot := _confirm_slot
	_confirm_action = ""
	_close_overlay()  # the confirm itself; whatever was under it stays
	match action:
		"overwrite":
			current_slot = slot
			_start_new_game()
		"delete":
			# The card's SaveDeleteAction does the delete; its
			# succeeded/failed signals report back through
			# _on_card_delete_finished. Fall back to the API only
			# if the card was rebuilt while the confirm was open.
			if is_instance_valid(_confirm_delete_action):
				_confirm_delete_action.confirm()
			else:
				var err: Error = _sm().delete_slot(slot)
				_on_card_delete_finished(slot, err == OK, err)
			_confirm_delete_action = null
		"restore":
			# Savestead refuses to restore over the live session's slot
			# (the next autosave would overwrite the restored save).
			# From the menu no level is running, so end the leftover
			# session first; from pause, restoring the slot being
			# played ends the session and reloads the restored save.
			var reload_after := level != null and slot == current_slot
			if level == null or reload_after:
				_sm().end_session()
			var err: Error = _sm().restore_backup(slot, 1)
			_refresh_slots()
			_refresh_menu()
			if err == OK and reload_after:
				_close_all_overlays()
				_continue_slot(slot)
			toast.show_toast("Newest backup restored into slot %d — press Continue to load it." % slot
				if err == OK else "Could not restore the backup (error %d)." % err, "restore")


func _on_confirm_no() -> void:
	_confirm_action = ""
	_confirm_delete_action = null
	_close_overlay()


## Opening the gate wins the demo: save so it stays open, then the
## win overlay. Keep Playing drops you back into the level.
func _on_win() -> void:
	_manual_save()
	await get_tree().create_timer(1.1).timeout
	if level == null or not _overlays.is_empty():
		return
	win_screen = _open_overlay("win", WIN_SCENE)
	win_screen.fill("You opened the castle gate!",
		"Gems %d/%d · Cherries %d\n\nQuit and press Continue — the gate,\nthe chest, the door and every cherry\nare exactly as you left them.\nThat is Savestead doing its job." % [
			level._gem_count(), level.gem_nodes.size(),
			level.cherries],
		"Keep Playing", "Save & Main Menu")
	win_screen.primary_pressed.connect(_close_overlay)
	win_screen.secondary_pressed.connect(func() -> void:
		if await _manual_save():
			_transition_to(_show_menu))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode == KEY_ESCAPE and not _overlays.is_empty():
		get_viewport().set_input_as_handled()
		if mode == "confirm":
			_on_confirm_no()
		else:
			_close_overlay()


# ------------------------------------------------------------------ flow

func _new_game() -> void:
	if _sm().has_save(current_slot):
		_ask_confirm("overwrite", current_slot, "Overwrite slot %d?" % current_slot,
			"This demo uses your real slots.\nNew Game overwrites the slot-%d save\nin this project (the old one rotates\ninto the backups)." % current_slot, "Overwrite")
		return
	_start_new_game()


func _start_new_game() -> void:
	if _sm().new_game(current_slot) != OK:
		toast.show_toast("Savestead refused: open the project in the editor once so protection keys are created.", "check")
		return
	_transition_to(func() -> void:
		_close_all_overlays()
		_enter_level()
		level.reset_for_new_game()
		toast.show_toast("New game — collect 3 gems, find the key, open the gate. Autosave is on.", "gem"))


func _continue_slot(slot: int) -> void:
	if _busy:
		return
	_busy = true
	current_slot = slot
	await _fade_to(1.0, 0.22)
	_close_all_overlays()
	var entered_for_load := level == null
	if entered_for_load:
		_enter_level()
		level.playing = false
		await get_tree().process_frame
	else:
		level.current_slot = slot
		level.playing = true
	var err: Error = await _sm().load_game(slot, false)
	if level != null:
		level.playing = true
	await _fade_to(0.0, 0.30)
	_busy = false
	if err == OK:
		toast.show_toast("Welcome back — slot %d, exactly where you left it." % slot, "save")
	else:
		toast.show_toast("Could not load slot %d (error %d). A valid backup is restored automatically when one exists." % [slot, err], "check")
		# A failed load rolled back: only leave for the menu when this
		# load created the level. A quick-load failure during play
		# keeps the player in the level they were already in.
		if entered_for_load and level != null:
			_transition_to(_show_menu)


func _quick_load() -> void:
	if not _sm().has_save(current_slot):
		toast.show_toast("No save in slot %d yet — F5 saves first." % current_slot, "save")
		return
	_continue_slot(current_slot)


func _on_card_select(slot: int) -> void:
	current_slot = slot
	_refresh_slots()
	_refresh_menu()


func _on_card_delete(slot: int, action: Node) -> void:
	_confirm_delete_action = action
	_ask_confirm("delete", slot, "Delete slot %d?" % slot,
		"The save moves to the trash inside\nthe saves folder and can be restored\nfrom the editor panel.", "Delete")


func _on_card_delete_finished(slot: int, ok: bool, error: int) -> void:
	_refresh_slots()
	_refresh_menu()
	toast.show_toast("Slot %d deleted (recoverable from trash in the editor panel)." % slot
		if ok else "Could not delete slot %d (error %d)." % [slot, error], "check")


func _on_card_restore(slot: int) -> void:
	_ask_confirm("restore", slot, "Restore backup?",
		"The newest backup becomes slot %d's\nsave again. The current save rotates\ninto the backups, so this is undoable." % slot, "Restore")


func _on_profile_pressed() -> void:
	if _is_lite():
		return
	var profiles: Array = _sm().list_profiles()
	if profiles.size() < 2:
		if _sm().create_profile("Player 2") == null:
			toast.show_toast("Could not create a second profile.", "check")
			return
		profiles = _sm().list_profiles()
	var active_id: String = _sm().get_active_profile_id()
	var next_id := ""
	for i in profiles.size():
		if str(profiles[i].id) == active_id:
			next_id = str(profiles[(i + 1) % profiles.size()].id)
			break
	if next_id != "" and _sm().set_active_profile(next_id):
		current_slot = 1
		_refresh_menu()
	else:
		toast.show_toast("Could not switch profile.", "check")


# ------------------------------------------------------------------ settings

func _load_settings() -> void:
	_apply_volume(clampf(float(
		_sm().get_user_setting("demo_volume", 80.0)), 0.0, 100.0))


func _apply_volume(volume: float) -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(volume, 0.001) / 100.0))
	AudioServer.set_bus_mute(0, volume <= 0.0)


## The SaveSettingControl already saved the value; apply it.
func _on_volume_changed(value: float) -> void:
	_apply_volume(value)


## The SaveSettingControl already saved the value; apply it.
func _on_fullscreen_toggled(on: bool) -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(
			DisplayServer.WINDOW_MODE_FULLSCREEN if on
			else DisplayServer.WINDOW_MODE_WINDOWED)


## Explicit save that waits for the write before claiming success.
## force=true works even in 'Save Points Only' projects.
func _manual_save() -> bool:
	if _manual_save_pending:
		# A manual save is already in flight (e.g. pause Save Now):
		# wait for its real result instead of reporting failure to a
		# Quit-to-Menu / Save & Main Menu caller, which used to
		# swallow the click and stay in the level.
		while _manual_save_pending:
			await get_tree().process_frame
		return _last_manual_save_ok
	_manual_save_pending = true
	# Staged: capture/encode spread across frames, so a manual save
	# never hitches one frame; awaited, so success means on disk.
	var err: Error = await _sm().save_game_staged(current_slot, {}, true)
	_last_manual_save_ok = err == OK
	if err != OK:
		_manual_save_pending = false
		toast.show_toast("Save failed (%s)." % error_string(err), "check")
		return false
	return true
