extends "res://savestead_demo/scripts/ui/screen_base.gd"
## Settings screen. Persistence is done by the SaveSettingControl
## child under each control (see settings_screen.tscn): it restores
## the stored value when the screen opens and saves every change
## outside the save slots, so the choice survives quitting. This
## script only forwards volume/fullscreen so game.gd can apply them
## (a SaveSettingControl stores, it never applies); screen shake
## needs no forwarding — the level reads the setting itself. The
## save-folder row is two SaveFolderButton nodes, no code at all.

@warning_ignore("unused_signal")
signal back_pressed
@warning_ignore("unused_signal")
signal volume_changed(value: float)
@warning_ignore("unused_signal")
signal fullscreen_toggled(on: bool)

@onready var volume_slider: HSlider = $Center/Panel/VBox/VolumeRow/VolumeSlider
@onready var volume_value: Label = $Center/Panel/VBox/VolumeRow/VolumeValue
@onready var shake_check: CheckBox = $Center/Panel/VBox/ShakeRow/ShakeCheck
@onready var fullscreen_check: CheckBox = $Center/Panel/VBox/FullscreenRow/FullscreenCheck


func _ready() -> void:
	super()  # screen_base: register as a covering menu for thumbnails
	# The SaveSettingControl children already restored the controls
	# (children ready first); only the % label needs catching up.
	volume_value.text = "%d%%" % int(volume_slider.value)


## Connected in settings_screen.tscn to SaveVolumeSetting.value_changed
## (the setting is already saved when this fires).
func _on_volume_setting_changed(_key: String, value: Variant) -> void:
	volume_value.text = "%d%%" % int(value)
	volume_changed.emit(float(value))


## Connected in settings_screen.tscn to
## SaveFullscreenSetting.value_changed (already saved).
func _on_fullscreen_setting_changed(_key: String, value: Variant) -> void:
	fullscreen_toggled.emit(bool(value))
