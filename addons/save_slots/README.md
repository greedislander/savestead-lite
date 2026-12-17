# Savestead Lite

A save system for Godot 4.4.1 and newer. This free edition has one
save slot, one profile and one backup. Everything else a small game
needs is included: save points, autosave, menus with thumbnails,
encryption, crash recovery, and an editor panel for reading a save.

## Install

1. Copy `addons/save_slots` into your project's `addons` folder.
2. Enable **Savestead Lite** in Project > Project Settings > Plugins.
3. Press **Apply setup** in the wizard that opens once.

That adds the `SaveManager` autoload and the F5/F9 quicksave actions.

## First save

```gdscript
SaveManager.new_game(1)
# later, from your menu:
var err: int = await SaveManager.continue_game()
```

To save the player's position, add a `SaveProperties` node to the
player, put `position` in its Properties list, then run
Project > Tools > Savestead > Generate missing UUIDs. A
`SaveProperties` node without a UUID saves nothing, so do not skip
that step.

Prefer no code? Put a `SaveAction` node under a button and pick what
it does in the inspector.

## Docs

- [Quick start](docs/quick-start.md) — first save, menus, settings
- [Nodes guide](docs/nodes-guide.md) — every node, with pictures

## Lite and Full

Lite is free under MIT. The Full edition ($15, https://www.savestead.tech/)
adds unlimited slots and profiles, rotating backups, world state,
cloud and Steam sync, delta saves, and the live editor and debugger.
Lite saves open in Full unchanged.

## Platforms and support

Windows and Linux are tested. Android was tested on a real phone.
macOS has not been tested on a real Mac yet, and iOS and web are not
verified.

Support: support@savestead.tech

Made by gon44.
