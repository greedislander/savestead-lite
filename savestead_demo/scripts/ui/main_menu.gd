extends "res://savestead_demo/scripts/ui/screen_base.gd"
## Main menu screen. Buttons are wired to these signals in
## main_menu.tscn; game.gd decides what each one does.

@warning_ignore("unused_signal")
signal continue_pressed
@warning_ignore("unused_signal")
signal new_game_pressed
@warning_ignore("unused_signal")
signal slots_pressed
@warning_ignore("unused_signal")
signal profile_pressed
@warning_ignore("unused_signal")
signal settings_pressed
@warning_ignore("unused_signal")
signal help_pressed
@warning_ignore("unused_signal")
signal quit_pressed

@onready var continue_button: Button = $Center/Panel/VBox/Buttons/ContinueButton
@onready var profile_button: Button = $Center/Panel/VBox/Buttons/ProfileButton
@onready var edition_pill: Label = $Center/Panel/VBox/EditionPill


func refresh(can_continue: bool, slot: int, profile_text: String,
		profile_locked: bool, edition_text: String) -> void:
	continue_button.disabled = not can_continue
	continue_button.text = "Continue — slot %d" % slot if can_continue \
		else "Continue  (no save yet)"
	profile_button.text = profile_text
	profile_button.disabled = profile_locked
	edition_pill.text = edition_text
