# Quick Start — zero to first working save

The shortest path. If you only read one doc, read this one.

## The "I just want it to work" defaults

You do not need to choose anything. These are already the defaults, and
the Setup Wizard applies them for you:

- **Save anywhere** (not save-points-only) — the player can save at any
  moment.
- **Autosave every 60 s** (skipped when nothing changed).
- **1 backup** for slot 1 (Lite keeps one backup; rotating backup history is Full).
- **Plain node state** — Lite saves `SaveProperties` / `_save_data()`
  state; the world-persistence graph (entities / regions) is Full.
- **Full saves** (not delta), **encryption + signing on**, **thumbnails
  on**, **save-on-quit on**.
- **Quicksave F5 / quickload F9** (created for you if they do not exist — if your game already uses F5/F9, both will fire; rebind or clear them in the Input Map).
- **Slot 1** — Lite has exactly one slot, one profile, one backup.

Do not open Project Settings on your first run. Every setting already has a working default (the detail options stay hidden until Advanced Settings is on); the settings exist for
tuning later, not for setup.

## The path: 3 steps, one decision (which you can skip)

### Step 1 — Enable the plugin, let the wizard run

1. Copy `addons/save_slots` into your project's `addons` folder.
2. Enable it in **Project > Project Settings > Plugins**. Enabling
   adds an autoload called `SaveManager` and writes it into
   `project.godot`, so standalone runs and exports find it too;
   disabling the plugin removes it again. Your protection keys are
   created on first open (see "Protection keys" in the README — back
   them up before release).
   Enable the plugin before **running** the demo. The demo's own
   scripts look the autoload up lazily, so opening the project first
   shows no parse errors; but a script of *yours* that names
   `SaveManager` directly will show "SaveManager not declared" until
   the plugin is enabled and the autoload exists. That is the
   missing autoload, not a broken install: enable the plugin and the
   errors clear.
3. **The Setup Wizard opens by itself, once, on a fresh project.**
   (It opens only when the project has never shown it *and* has no
   saves yet; dismissing it never nags again. It never opens in a
   headless editor.) If it does not open — or to open it again later —
   use **Project > Tools > Savestead > Setup Wizard…**.
4. In the wizard, press **Apply setup**. Then **Close**.

That is the whole decision: in Lite the wizard offers exactly one
preset, Platformer (save anywhere, 60 s autosave), pre-filled, with
"Add a save point to the open scene" and "Create quicksave actions:
F5 save, F9 load" ticked. **You can press Apply without touching
anything.** (The other presets — RPG, roguelike, visual novel,
sandbox — are Full-edition.)

What Apply actually did: wrote the five preset settings, created the
F5/F9 Input Map actions, and (if a scene was open) added a
`SavePoint2D/3D` where your player is — or where the editor is
looking — and told you which one in the result line. If no scene was
open it says so; open a scene and run the wizard again, or add a save
point by hand later.

### Step 2 — The smallest working menu (copy this)

The wizard sets up saving. It does **not** create a menu — your game
still needs one button that starts a game. This is the whole menu:

```
MainMenu (Control)
├── NewGame (Button)
│   └── SaveAction      What To Do = Start a new game in this slot, Slot Number = 1
└── Continue (Button)
    └── SaveAction      What To Do = Continue (load the last save)
                        Visible Only If = A save exists
```

A `SaveAction` does not change scenes. Connect its `succeeded`
signal to a small script that changes to your first scene (or to the
saved scene for Continue). The same thing in code, if you prefer it:

```gdscript
func _on_new_game_pressed() -> void:
	SaveManager.new_game(1)
	get_tree().change_scene_to_file("res://levels/intro.tscn")  # your first scene

func _on_continue_pressed() -> void:
	var err: int = await SaveManager.continue_game()
	if err != OK:
		print("Could not continue: ", error_string(err))
```

`new_game(1)` starts the session and makes slot 1 the slot being
played. It does **not** write the file — the first save does.

### Step 3 — Play, save, verify (60 seconds)

1. Set the menu scene as the Main Scene (**Project Settings > Application > Run > Main Scene**) — or open the menu scene and use Play One Scene (**F6**) — then press **Play**.
2. Press **New Game**. Your first scene loads.
3. If the player must keep their exact position, add a
   `SaveProperties` node to the player, add `position` to its
   Properties array, and give it a UUID: save the scene, close its
   tab, then run **Project > Tools > Savestead > Generate missing
   UUIDs**. A node without a UUID is never registered, so nothing of
   it is saved — this is the step first-timers miss.
4. Press **F5** (quicksave). Or walk into the save point the wizard
   added.
5. Verify it worked — open the **Save Inspector** bottom panel and
   select slot 1: its contents show in the data table, with time and
   size in the status strip (there is no card view and no thumbnail in
   the panel — the thumbnail is the `slot_1.png` file, shown in-game on
   a `SaveSlot` card). Or check the file exists:
   `user://saves/profiles/default/slot_1.sav` — every profile, the default included, saves in `saves/profiles/<id>/` (Save Inspector > More > Open saves folder).
6. Quit and press **Continue**: the game loads slot 1 and puts you
   back where you saved.

Done. That is a working save system. Everything after this is optional.

## What to do next (only when you need it)

| You want… | Do this |
|---|---|
| The player to keep their exact position | Add a `SaveProperties` node to the player and add `position` to its Properties array — then give it a UUID: save the scene, close its tab, run **Project > Tools > Savestead > Generate missing UUIDs** (a node without a UUID is never registered, so nothing of it is saved). (Checkpoints only *report* a respawn — see "Checkpoint vs SaveProperties" in the README.) |
| A checkpoint / respawn point | Drop a `SavePoint2D/3D` in the level, Save Behavior = *Checkpoint*. Dying returns the player there via `checkpoint_restored`. |
| Story state (keys, boss dead) | `SaveManager.set_flag("keys", 3)` in code, or a `SaveFlagSetter` node with no code. Read it with `get_flag()`. |
| Your own data (inventory, gold) | `SaveManager.set_custom("inventory", {...})` in `about_to_save`; read it back in `loaded`. |
| More slots | Full edition: `SaveSlotList` + a card scene with a `SaveSlot` inside. Lite has slot 1 only — a `SaveSlotList` in Lite shows that one slot. |
| Options menu (volume, rebinding) | Instantiate `addons/save_slots/settings/settings_menu.tscn` (3 lines — see README "Player options menu"). Not needed for saving. |
| Steam cloud | Full edition (experimental bridge, mock-tested only). In Lite, saves stay on this computer; Steam Auto-Cloud can still sync the local files from Steamworks with no code. |
| Another preset | Re-run the wizard and pick one, or change the five settings by hand. Presets only ever touch `save_mode`, `autosave_seconds`, `backup_count`, `world_persistence`, `save_strategy`. |

## Things that confuse first-timers (so they do not cost you an hour)

- **Saving with no active slot does nothing.** In an exported game,
  `save_game()` with no session writes a warning, not a file. Always
  `new_game(1)` or `load_game(1)` first. Lite has no editor test
  slot: running a level directly with F6 still needs that call.
- **`save_game()` returning OK means "accepted and queued", not "on
  disk".** Saves write in the background. Use `await
  save_game_async()` before showing "Saved!" or quitting.
- **Savestead never changes scenes for New Game / End Session.** You
  do that (see Step 2). `load_game()` *does* change to the saved
  scene.
- **A load never moves the player by itself.** Either add `position`
  to the player's `SaveProperties` (and give it a UUID — see Step 3),
  or handle `checkpoint_restored(position, data)` yourself.
- **"No save point" is not an error in Anywhere mode.** Save points
  only gate saving in Save Points Only mode.
- **Do not touch the protection keys after release.** They are created
  once, live in `project.godot`, and changing them makes every old
  save unreadable. Back them up (Project > Tools > Savestead > Back up
  protection keys…).

## If you are on Lite (Full edition: skip this section)

- The wizard offers **one preset: Platformer**. The other four are
  Full-edition; the window only ever shows platformer.
- **Slot 1 only, one profile, one backup.** The quick start above
  already uses slot 1, so nothing changes.
- World persistence and delta saves are not in Lite at all (the code
  is physically absent, not switched off): Lite writes full saves of
  plain node state. Your first save works exactly the same; the
  world *graph* (entities / regions) is a Full feature.
- No live editing in Lite: the Live tab
  shows a Full-only notice.
