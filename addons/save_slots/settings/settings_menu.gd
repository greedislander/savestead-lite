class_name SSSettingsMenu
extends Control
## SSSettingsMenu — ready-made options screen for SSSaveGameSettings .
##
## The ready-made options menu: volume sliders
## (Master / Music / SFX), fullscreen, V-Sync, key / joypad / mouse rebinding
## with reset, and a Reset All button. Drop the scene in, bind a
## SSSaveGameSettings, done:
##
## var menu: SSSettingsMenu = preload("res://addons/save_slots/settings/settings_menu.tscn").instantiate()
## add_child(menu)
## var settings := SSSaveGameSettings.new()
## settings.load()
## menu.bind(settings)
##
## The menu never invents settings of its own: every row reads and writes the
## bound SSSaveGameSettings, and every change is applied live (volumes you can
## hear, bindings you can press) and emitted on `settings_changed` — the game
## saves the file when it wants to (usually on `closed`).
##
## Optional like every ready-made menu: the core addon never loads this file,
## and a game that builds its own options screen uses SSSaveGameSettings
## directly instead. All strings go through tr() like the other menus.
## Headless note: the display rows still build and report values, but
## apply_display() is a no-op without a real display (see SSSaveGameSettings).

const GameSettings = preload("res://addons/save_slots/settings/game_settings.gd")

## Emitted after any change the player makes (volume, display, rebind, reset).
signal settings_changed
## Emitted when the player presses Close (the menu also hides itself).
signal closed

var settings: GameSettings

var _volume_sliders := {}
var _volume_labels := {}
var _fullscreen_check: CheckButton
var _vsync_option: OptionButton
var _rebind_buttons := {}
var _awaiting_action := StringName("")
var _built := false


func _ready() -> void:
	# A covering menu for thumbnails: saves made while this is visible
	# use the cached gameplay frame, never a picture of this menu.
	add_to_group("savestead_thumbnail_menu")
	if not _built:
		_build_ui()
	if settings != null:
		refresh()


## Attach the logic object (creates a default one when null) and refresh.
## The menu does NOT load or save the file: the game owns that.
func bind(gs: GameSettings) -> void:
	settings = gs if gs != null else GameSettings.new()
	if not _built:
		_build_ui()
	refresh()


func _ensure_settings() -> GameSettings:
	if settings == null:
		settings = GameSettings.new()
	return settings


func _build_ui() -> void:
	_built = true
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	var vbox := VBoxContainer.new()
	vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
	vbox.add_theme_constant_override("separation", 10)
	scroll.add_child(vbox)
	_build_audio(vbox)
	_build_display(vbox)
	_build_controls(vbox)
	var reset_btn := Button.new()
	reset_btn.name = "ResetButton"
	reset_btn.text = tr("Reset All to Defaults")
	reset_btn.pressed.connect(_on_reset_pressed)
	vbox.add_child(reset_btn)
	var close_btn := Button.new()
	close_btn.name = "CloseButton"
	close_btn.text = tr("Close")
	close_btn.pressed.connect(_on_close_pressed)
	vbox.add_child(close_btn)


func _section(parent: Control, title: String) -> VBoxContainer:
	var label := Label.new()
	label.text = tr(title)
	label.add_theme_font_size_override("font_size", 20)
	parent.add_child(label)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	parent.add_child(box)
	return box


func _build_audio(parent: Control) -> void:
	var box := _section(parent, "Audio")
	for bus in GameSettings.KNOWN_BUSES:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		box.add_child(row)
		var name_label := Label.new()
		name_label.text = tr(bus)
		name_label.custom_minimum_size = Vector2(80, 0)
		row.add_child(name_label)
		var slider := HSlider.new()
		slider.name = "Volume_" + bus
		slider.min_value = 0
		slider.max_value = 100
		slider.step = 1
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.value_changed.connect(_on_volume_changed.bind(bus))
		row.add_child(slider)
		_volume_sliders[bus] = slider
		var value_label := Label.new()
		value_label.custom_minimum_size = Vector2(48, 0)
		row.add_child(value_label)
		_volume_labels[bus] = value_label


func _build_display(parent: Control) -> void:
	var box := _section(parent, "Display")
	_fullscreen_check = CheckButton.new()
	_fullscreen_check.name = "FullscreenCheck"
	_fullscreen_check.text = tr("Fullscreen")
	_fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	box.add_child(_fullscreen_check)
	var vsync_row := HBoxContainer.new()
	vsync_row.add_theme_constant_override("separation", 8)
	box.add_child(vsync_row)
	var vsync_label := Label.new()
	vsync_label.text = tr("V-Sync")
	vsync_label.custom_minimum_size = Vector2(80, 0)
	vsync_row.add_child(vsync_label)
	_vsync_option = OptionButton.new()
	_vsync_option.name = "VSyncOption"
	_vsync_option.add_item(tr("Disabled"), GameSettings.VSync.DISABLED)
	_vsync_option.add_item(tr("Enabled"), GameSettings.VSync.ENABLED)
	_vsync_option.add_item(tr("Adaptive"), GameSettings.VSync.ADAPTIVE)
	_vsync_option.item_selected.connect(_on_vsync_selected)
	_vsync_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vsync_row.add_child(_vsync_option)


func _build_controls(parent: Control) -> void:
	var box := _section(parent, "Controls")
	box.name = "ControlsBox"
	box.set_meta("controls_box", true)


## Rebuild the rebind rows for the currently registered actions. Called by
## refresh(): a game that registers a new action at runtime sees its row
## appear the next time the menu refreshes.
func _rebuild_control_rows() -> void:
	var box := find_child("ControlsBox", true, false) as VBoxContainer
	if box == null:
		return
	for child in box.get_children():
		child.queue_free()
	_rebind_buttons.clear()
	var gs := _ensure_settings()
	for action in gs.registered_actions():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		box.add_child(row)
		var name_label := Label.new()
		name_label.text = tr(str(action))
		name_label.custom_minimum_size = Vector2(140, 0)
		row.add_child(name_label)
		var btn := Button.new()
		btn.name = "Rebind_" + str(action)
		btn.text = gs.binding_text(StringName(action))
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_on_rebind_pressed.bind(StringName(action)))
		row.add_child(btn)
		_rebind_buttons[str(action)] = btn
		var reset_btn := Button.new()
		reset_btn.text = tr("Reset")
		reset_btn.pressed.connect(_on_rebind_reset_pressed.bind(StringName(action)))
		row.add_child(reset_btn)


## Re-read every row from the bound settings (call after the game registers
## actions or changes a value in code).
func refresh() -> void:
	var gs := _ensure_settings()
	for bus in _volume_sliders:
		var slider := _volume_sliders[bus] as HSlider
		slider.set_value_no_signal(gs.get_volume(bus) * 100.0)
		(_volume_labels[bus] as Label).text = "%d%%" % int(round(gs.get_volume(bus) * 100.0))
	if _fullscreen_check != null:
		_fullscreen_check.set_pressed_no_signal(gs.fullscreen)
	if _vsync_option != null:
		_vsync_option.select(gs.vsync)
	_rebuild_control_rows()
	for action in _rebind_buttons:
		var btn := _rebind_buttons[action] as Button
		btn.text = gs.binding_text(StringName(action)) if StringName(action) != _awaiting_action else tr("Press a key...")
		btn.disabled = StringName(action) == _awaiting_action


## The volume slider of a bus (tests / games that embed the menu).
func get_volume_slider(bus: String) -> HSlider:
	return _volume_sliders.get(bus, null)


## The rebind button of an action (tests / games that embed the menu).
func get_rebind_button(action: StringName) -> Button:
	return _rebind_buttons.get(String(action), null)


## True while the menu waits for the next key/button press (rebind capture).
func is_awaiting_rebind() -> bool:
	return _awaiting_action != StringName("")


func _on_volume_changed(value: float, bus: String) -> void:
	var gs := _ensure_settings()
	gs.set_volume(bus, value / 100.0)
	gs.apply_volumes()
	(_volume_labels[bus] as Label).text = "%d%%" % int(round(value))
	settings_changed.emit()


func _on_fullscreen_toggled(on: bool) -> void:
	var gs := _ensure_settings()
	gs.fullscreen = on
	gs.apply_display()
	settings_changed.emit()


func _on_vsync_selected(index: int) -> void:
	var gs := _ensure_settings()
	gs.vsync = _vsync_option.get_item_id(index)
	gs.apply_display()
	settings_changed.emit()


func _on_rebind_pressed(action: StringName) -> void:
	_awaiting_action = action
	refresh()


func _on_rebind_reset_pressed(action: StringName) -> void:
	var gs := _ensure_settings()
	gs.reset_binding(action)
	gs.apply_bindings()
	refresh()
	settings_changed.emit()


func _on_reset_pressed() -> void:
	var gs := _ensure_settings()
	gs.reset_all()
	gs.apply()
	refresh()
	settings_changed.emit()


func _on_close_pressed() -> void:
	hide()
	closed.emit()


## The capture itself. Any key / joypad button / mouse button press while a
## rebind is pending becomes the action's new (single) binding; Escape cancels
## instead of binding (a player must always be able to back out). Joypad
## MOTION is ignored: sticks are axes, not bindings.
func _unhandled_input(event: InputEvent) -> void:
	if _awaiting_action == StringName(""):
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		if k.keycode == KEY_ESCAPE and k.physical_keycode == KEY_ESCAPE:
			_awaiting_action = StringName("")
			refresh()
			return
		_capture(event)
	elif event is InputEventJoypadButton:
		if (event as InputEventJoypadButton).pressed:
			_capture(event)
	elif event is InputEventMouseButton:
		if (event as InputEventMouseButton).pressed:
			_capture(event)


func _capture(event: InputEvent) -> void:
	var gs := _ensure_settings()
	var action := _awaiting_action
	_awaiting_action = StringName("")
	if gs.rebind(action, event) == OK:
		gs.apply_bindings()
		refresh()
		settings_changed.emit()
	else:
		# A refused rebind changed nothing; emitting settings_changed
		# made the game save/apply as if the player had rebound.
		refresh()
