extends Control
## Shared entrance for every Sunny Vale menu screen: the panel pops in
## with a soft scale + fade. Layout, colours and buttons live in each
## screen's .tscn; this is the only behaviour they share.

@onready var panel: PanelContainer = $Center/Panel


func _ready() -> void:
	# A covering menu for thumbnails: a save made while any demo screen
	# is open uses the cached gameplay frame, never a picture of the menu.
	add_to_group("savestead_thumbnail_menu")


func play_enter() -> void:
	if panel == null:
		return
	await get_tree().process_frame
	panel.pivot_offset = panel.size / 2.0
	panel.scale = Vector2(0.94, 0.94)
	panel.modulate = Color(1, 1, 1, 0)
	var tween := create_tween().set_parallel(true)
	tween.tween_property(panel, "scale", Vector2.ONE, 0.28) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(panel, "modulate:a", 1.0, 0.18)
