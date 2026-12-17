extends "res://savestead_demo/scripts/ui/screen_base.gd"
## Help / Confirm / Win screens share this tiny script: they only
## report button presses and let game.gd fill their labels.

@warning_ignore("unused_signal")
signal primary_pressed
@warning_ignore("unused_signal")
signal secondary_pressed

@onready var title_label: Label = $Center/Panel/VBox/Title
@onready var body_label: Label = $Center/Panel/VBox/Body
@onready var primary_button: Button = $Center/Panel/VBox/Buttons/PrimaryButton
@onready var secondary_button: Button = $Center/Panel/VBox/Buttons/SecondaryButton


func fill(title: String, body: String, primary: String, secondary: String) -> void:
	title_label.text = title
	body_label.text = body
	primary_button.text = primary
	secondary_button.text = secondary
	secondary_button.visible = secondary != ""
