extends Control
## In-level HUD: hearts (the one health display), cherry/gem/key pills, the objective
## banner and the pause button. Layout/styling live in hud.tscn +
## themes/sunny_vale_theme.tres; level_1.gd feeds it values with
## set_values(). No save code here — the values come from SaveManager
## custom data / flags in the level. Toasts are separate (toast.tscn,
## owned by game.gd) so they also show over the menu.

@warning_ignore("unused_signal")
signal pause_pressed

@onready var hearts: Array = $TopBar/HeartsPill/Row/Hearts.get_children()
@onready var cherry_label: Label = $TopBar/CherryPill/Row/CherryLabel
@onready var cherry_pill: PanelContainer = $TopBar/CherryPill
@onready var gem_icons: Array = $TopBar/GemPill/Row/Gems.get_children()
@onready var gem_label: Label = $TopBar/GemPill/Row/GemLabel
@onready var gem_pill: PanelContainer = $TopBar/GemPill
@onready var key_icon: TextureRect = $TopBar/KeyPill/Row/KeyIcon
@onready var key_label: Label = $TopBar/KeyPill/Row/KeyLabel
@onready var slot_label: Label = $SlotPill/SlotLabel
@onready var objective_pill: PanelContainer = $ObjectivePill
@onready var objective_label: Label = $ObjectivePill/ObjectiveLabel

var _objective := ""


func _ready() -> void:
	$TopBar/PauseButton.pressed.connect(func() -> void: pause_pressed.emit())


func set_values(health: int, cherries: int, gems: int, gem_total: int,
		has_key: bool, slot: int, edition: String) -> void:
	for i in hearts.size():
		var filled := health > i * 20
		hearts[i].modulate = Color.WHITE if filled else Color(0.45, 0.45, 0.45, 0.45)
	cherry_label.text = "× %d" % cherries
	for i in gem_icons.size():
		gem_icons[i].modulate = Color.WHITE if i < gems \
			else Color(0.5, 0.55, 0.6, 0.5)
	gem_label.text = "%d/%d" % [gems, gem_total]
	key_icon.modulate = Color.WHITE if has_key else Color(0.45, 0.45, 0.45, 0.5)
	key_label.text = "Brass Key" if has_key else "No key"
	slot_label.text = "Slot %d · %s" % [slot, edition]


func set_objective(text: String) -> void:
	if text == _objective:
		return
	_objective = text
	objective_label.text = text
	objective_pill.pivot_offset = objective_pill.size / 2.0
	var tween := create_tween()
	tween.tween_property(objective_pill, "scale", Vector2(1.06, 1.06), 0.14)
	tween.tween_property(objective_pill, "scale", Vector2.ONE, 0.22) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func pulse_cherries() -> void:
	_pulse(cherry_pill)


func pulse_gems() -> void:
	_pulse(gem_pill)


func _pulse(pill: PanelContainer) -> void:
	pill.pivot_offset = pill.size / 2.0
	var tween := create_tween()
	tween.tween_property(pill, "scale", Vector2(1.14, 1.14), 0.10)
	tween.tween_property(pill, "scale", Vector2.ONE, 0.24) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
