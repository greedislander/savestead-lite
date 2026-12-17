# Savestead Lite

A save system for Godot 4: one slot, one profile, one backup, and the
editor tools to see what is actually in the save.

This is the free edition of Savestead. It is a complete save system for
a small game, not a trial that stops working. The limits are one slot,
one profile and one backup; everything else below is included.

![Sunny Vale, the included demo](addons/save_slots/docs/images/demo-gameplay.png)

![Save Inspector in the Godot editor](addons/save_slots/docs/images/save-inspector.webp)

**Download:** [Savestead Lite 1.0 (.zip)](https://github.com/youssefkml/savestead-lite/releases/tag/v1.0)
— or clone this repo and open it in Godot to play the demo first.

## What you get

- Save points (`SavePoint2D` / `SavePoint3D`), checkpoints and respawn
- Autosave, quicksave/quickload (F5/F9), save on quit
- Node state with `SaveProperties`, flags, counters and custom data
- Save slot menus with thumbnails, ready to drop into a menu scene
- A settings menu: volumes, fullscreen, V-Sync, key rebinding
- Save Inspector panel in the editor, so you can read a save without
  running the game
- AES-256 encryption, HMAC signing, checksums and crash recovery.
  If a save file is damaged, the backup is restored instead of the
  player losing everything
- Deleted saves go to a trash folder first, so a misclick is undoable

## Install

Requires Godot **4.4.1 or newer**.

1. Copy `addons/save_slots` into your project's `addons` folder.
2. Enable **Savestead Lite** in Project > Project Settings > Plugins.
3. The setup wizard opens once. Press **Apply setup**, then Close.

That adds the `SaveManager` autoload and creates the F5/F9 actions.
Nothing else to configure before your first save.

## Quick start

Start a game, save it, continue it:

```gdscript
func _on_new_game_pressed() -> void:
	SaveManager.new_game(1)
	get_tree().change_scene_to_file("res://levels/intro.tscn")

func _on_continue_pressed() -> void:
	var err: int = await SaveManager.continue_game()
	if err != OK:
		print("Could not continue: ", error_string(err))
```

To keep the player's position, add a `SaveProperties` node to the
player, put `position` in its Properties list, then run
Project > Tools > Savestead > Generate missing UUIDs. That last step
matters: a `SaveProperties` node without a UUID saves nothing.

Prefer no code? Put a `SaveAction` node under a button and pick what
it does in the inspector.

The full walkthrough is in
[addons/save_slots/docs/quick-start.md](addons/save_slots/docs/quick-start.md),
and every node is pictured in
[addons/save_slots/docs/nodes-guide.md](addons/save_slots/docs/nodes-guide.md).

## Demo

`savestead_demo/` is a small playable game (Sunny Vale) with a menu,
continue, pause, settings and autosave, built mostly from Savestead
nodes. Clone this repo, open the project in Godot and press play, or
read the scenes to see how the pieces connect.

It sits outside `addons/` on purpose. Delete the folder when you are
done with it; nothing else depends on it.

## Lite and Full

| | Lite (this repo) | Full |
|---|---|---|
| Save slots | 1 | Unlimited |
| Profiles | 1 | Unlimited |
| Backups | 1 | Rotating, up to 10 |
| World state (entities, regions) | — | Yes |
| Cloud / Steam sync | — | Yes |
| Delta saves | — | Yes |
| Live editor and debugger | — | Yes |
| Price | Free, MIT | $15 |

The exact list, including what Lite refuses and why, is in
[README-LITE.md](README-LITE.md). Lite saves open in Full unchanged,
so upgrading later does not touch your game code or your players'
saves.

Full edition: https://www.savestead.tech/

## Platforms

Windows and Linux are tested. Android was tested on a real phone.
macOS has not been tested on a real Mac yet, and iOS and web are not
verified. If you ship on one of those and hit a problem, open an issue.

## Support

support@savestead.tech, or open an issue here.

## Licence

MIT. See [LICENSE](LICENSE). The licence covers this Lite edition;
the Full edition is sold separately.

Made by gon44.
