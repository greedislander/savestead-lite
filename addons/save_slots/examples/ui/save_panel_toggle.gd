class_name SSSavePanelToggle
extends Button
## SSSavePanelToggle — a Button that shows / hides a panel, no code .
##
## The third no-code UI node: point it at any Control (an inventory panel, a
## quest log, a settings page) and it toggles that panel's visibility when
## pressed. No script, no signal wiring:
##
## SSSavePanelToggle (Button, text "Inventory")
## └── Target Panel = <your Inventory Panel node>
##
## Modes: TOGGLE (show/hide), SHOW_ONLY (open, never close — a "show map"
## button) and HIDE_ONLY (a close button inside the panel itself). The panel
## starts hidden when `hide_target_on_ready` is on, so the toggle is the only
## way in. `toggle()` / `show_panel()` / `hide_panel()` are public for code
## that opens the same panel from elsewhere. A missing target disables the
## button instead of crashing; `panel_toggled(visible)` reports the result.

enum ToggleMode { TOGGLE, SHOW_ONLY, HIDE_ONLY }

## The panel this button controls (any Control: Panel, VBox, whole screen).
@export var target_panel: Control
## What a press does.
@export var toggle_behavior: ToggleMode = ToggleMode.TOGGLE
## Hide the panel when this button is ready (so it starts closed).
@export var hide_target_on_ready := true

## Emitted after every press (and every direct call): the panel's new state.
signal panel_toggled(visible: bool)


func _ready() -> void:
	pressed.connect(_on_pressed)
	if hide_target_on_ready and _target() != null:
		_target().hide()
	refresh_enabled()


## Grey out when there is no panel to toggle (never a crash on press).
func _target() -> Control:
	return target_panel if target_panel != null and is_instance_valid(target_panel) else null


func refresh_enabled() -> void:
	disabled = _target() == null


## The button press: toggle / show / hide, following toggle_behavior.
func _on_pressed() -> void:
	match toggle_behavior:
		ToggleMode.SHOW_ONLY:
			show_panel()
		ToggleMode.HIDE_ONLY:
			hide_panel()
		_:
			toggle()


## Flip the panel's visibility. Returns the new state (false = no target).
func toggle() -> bool:
	var panel := _target()
	if panel == null:
		return false
	if panel.visible:
		hide_panel()
	else:
		show_panel()
	return panel.visible if is_instance_valid(panel) else false


## Show the panel (no-op when already shown). Returns the new state.
func show_panel() -> bool:
	var panel := _target()
	if panel == null:
		return false
	panel.show()
	panel_toggled.emit(true)
	return true


## Hide the panel (no-op when already hidden). Returns the new state.
func hide_panel() -> bool:
	var panel := _target()
	if panel == null:
		return false
	panel.hide()
	panel_toggled.emit(false)
	return false
