# Quick start

Zero to a working save. Five minutes.

Lite has one slot, one profile and one backup. The steps below use
slot 1, so nothing changes between Lite and Full here.

## 1. Install

1. Copy `addons/save_slots` into your project's `addons` folder.
2. Enable Savestead in **Project > Project Settings > Plugins**.
3. A setup wizard opens once. Press **Apply setup**, then **Close**.

That is it. Enabling the plugin adds the `SaveManager` autoload.
The wizard creates the F5 quicksave and F9 quickload actions.

If the wizard does not open, use
**Project > Tools > Savestead > Setup Wizard…**.

## 2. Add a menu button

Your game needs one button that starts a game. In code:

```gdscript
func _on_new_game_pressed() -> void:
	SaveManager.new_game(1)
	get_tree().change_scene_to_file("res://levels/intro.tscn")

func _on_continue_pressed() -> void:
	var err: int = await SaveManager.continue_game()
	if err != OK:
		print("Could not continue: ", error_string(err))
```

Use your own first scene path.

No code version: put a `SaveAction` node under a button.
Set **What To Do** to *Start a new game in this slot*.
Connect its `succeeded` signal to your scene change.

`new_game(1)` starts the session. It does not write a file yet.
The first save does that.

## 3. Save the player position

Add a `SaveProperties` node to the player.
Add `position` to its **Properties** list.

Then give it a UUID. Save the scene and close its tab.
Run **Project > Tools > Savestead > Generate missing UUIDs**.

A `SaveProperties` node without a UUID saves nothing.
This is the step most people miss.

## 4. Try it

1. Press Play. Press New Game.
2. Move the player. Press **F5** to save.
3. Quit. Press Continue.

You should be back where you saved.

To see the save, open the **Save Inspector** panel at the bottom
of the editor and select slot 1. The file itself is at
`user://saves/profiles/default/slot_1.sav`.

## Common first mistakes

- **Saving before starting a game.** `save_game()` with no session
  writes nothing. Call `new_game(1)` or `load_game(1)` first.
- **No UUID on `SaveProperties`.** Nothing is saved. See step 3.
- **Expecting the load to move the player.** It does not, unless
  `position` is in the player's `SaveProperties` list.
- **Showing "Saved!" too early.** `save_game()` only queues the
  write. Use `await SaveManager.save_game_async()` when you need
  the file on disk before you continue.
- **Changing the protection keys after release.** The keys are
  created once and live in `project.godot`. Changing them makes
  old saves unreadable. Back them up from
  **Project > Tools > Savestead > Back up protection keys…**.

## Next steps

- Story state: `SaveManager.set_flag("keys", 3)`, read with
  `get_flag()`. Or use `SaveFlagSetter` with no code.
- Your own data: `SaveManager.set_custom("inventory", {...})`
  in `about_to_save`. Read it back in `loaded`.
- Every node, with pictures: [nodes guide](nodes-guide.md).
- More slots and profiles are in the Full edition.
