extends "res://savestead_demo/scripts/ui/screen_base.gd"
## Main menu screen. Buttons are wired to these signals in
## main_menu.tscn; game.gd decides what each one does.

signal continue_pressed
signal new_game_pressed
signal slots_pressed
signal profile_pressed
signal settings_pressed
signal help_pressed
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
