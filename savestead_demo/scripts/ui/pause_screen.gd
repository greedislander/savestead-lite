extends "res://savestead_demo/scripts/ui/screen_base.gd"
## Pause screen. Save Now needs no signal here: its SaveNowAction
## child (a SaveAction node, see pause_screen.tscn) saves the slot
## being played, and game.gd closes this screen on its succeeded
## signal. Note there is deliberately no in-game "Live" panel:
## live editing is an editor feature — open the Savestead panel's
## Live tab while this demo runs (see How to Play).

@warning_ignore("unused_signal")
signal resume_pressed
@warning_ignore("unused_signal")
signal load_pressed
@warning_ignore("unused_signal")
signal slots_pressed
@warning_ignore("unused_signal")
signal settings_pressed
@warning_ignore("unused_signal")
signal quit_menu_pressed
