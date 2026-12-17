extends Control
## Save/load notification pill. Owned by game.gd in the OverlayLayer
## so it shows over the menu, overlays and the level alike.
## Layout lives in scenes/ui/toast.tscn.

const ICONS := {
	"save": preload("res://savestead_demo/assets/ui/icon_save.png"),
	"gem": preload("res://savestead_demo/assets/props/gem_1.png"),
	"cherry": preload("res://savestead_demo/assets/props/cherry_1.png"),
	"key": preload("res://savestead_demo/assets/props/key.png"),
	"heart": preload("res://savestead_demo/assets/props/heart.png"),
	"check": preload("res://savestead_demo/assets/ui/icon_check.png"),
	"restore": preload("res://savestead_demo/assets/ui/icon_restore.png"),
}

var _tween: Tween

@onready var pill: PanelContainer = $ToastPill
@onready var icon: TextureRect = $ToastPill/Row/ToastIcon
@onready var label: Label = $ToastPill/Row/ToastLabel


func _ready() -> void:
	pill.modulate.a = 0.0


## Toasts pop up from the bottom, hold, then fade — the save/load
## feedback a real game gives instead of a debug label.
func show_toast(text: String, icon_name := "check") -> void:
	label.text = text
	icon.texture = ICONS.get(icon_name, ICONS["check"])
	if _tween != null and _tween.is_valid():
		_tween.kill()
	pill.pivot_offset = pill.size / 2.0
	pill.scale = Vector2(0.88, 0.88)
	pill.modulate.a = 0.0
	_tween = create_tween()
	_tween.set_parallel(true)
	_tween.tween_property(pill, "scale", Vector2.ONE, 0.30) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(pill, "modulate:a", 1.0, 0.16)
	_tween.chain().tween_interval(2.6)
	_tween.tween_property(pill, "modulate:a", 0.0, 0.45)
