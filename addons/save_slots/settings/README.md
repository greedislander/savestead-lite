# Game settings side component

A ready-made options menu — volumes, fullscreen,
V-Sync and key rebinding — as an **optional** side component. It lives here, at the top level of the
addon (`addons/save_slots/settings/`), linked from the Setup Wizard and the
Save Inspector panel and documented in the README Quick Start. The core addon
never loads these files, and they never change any default behaviour: a game
that never touches them behaves exactly as before.

| File | Class | What it does |
| --- | --- | --- |
| `game_settings.gd` | `SSSaveGameSettings` | The logic: volumes, display, bindings + save/load |
| `settings_menu.gd` + `settings_menu.tscn` | `SSSettingsMenu` | The ready-made options screen for it |

## 1. Setup (three lines)

```gdscript
var settings := SSSaveGameSettings.new()
settings.load()    # player file, or defaults on first run
settings.apply()   # volumes + display + bindings -> the engine
```

To show the menu:

```gdscript
var menu: SSSettingsMenu = preload("res://addons/save_slots/settings/settings_menu.tscn").instantiate()
add_child(menu)
menu.bind(settings)
# ... on menu.closed (or whenever you like): settings.save()
```

The menu never saves the file itself — the game owns that (usually on
`closed`). Every change is applied live (volumes you can hear, bindings you
can press) and emitted on `settings_changed`.

## 2. Volumes

Stored linear (0.0–1.0, what a slider shows), applied as dB. Known buses:
`Master`, `Music`, `SFX`. A game without a Music/SFX bus simply skips that
bus on apply (reported in the `apply()` result) — no bus is created.

```gdscript
settings.set_volume("Music", 0.5)
settings.apply_volumes()
```

## 3. Display

`settings.fullscreen` (bool, default off) and `settings.vsync`
(`DISABLED` / `ENABLED` / `ADAPTIVE`, default enabled). Headless: `apply()`
skips the display part and says so in its report instead of pushing errors.

## 4. Bindings

The game OWNS its actions. Register each action once with its default keys,
and this file owns the CURRENT keys after that:

```gdscript
settings.register_action("jump")  # built-in default: Space
settings.register_action("dash", [some_input_event])
settings.apply_bindings()  # rewrites the InputMap actions, wholesale
```

`rebind(action, event)` replaces an action's keys with one event (the menu's
capture flow: press Rebind, press a key / joypad button / mouse button;
Escape cancels). `reset_binding(action)` / `reset_all_bindings()` restore
the registered defaults. Actions the game never registers are never
touched. Joypad MOTION is not a binding (sticks are axes, not buttons).
Godot's built-in `ui_*` actions cannot be registered or rebound here —
register your own action name instead, so a settings file can never
overwrite the built-ins.

Key events keep the PHYSICAL keycode (layout-independent: WASD stays WASD on
AZERTY) plus the logical keycode as a fallback.

## 5. The file

`user://settings/game_settings.json` — plain JSON on purpose (player
options, not a save: every game stores these in the clear). It lives outside
`user://saves/`, so cloud sync / trash / slot tooling never sees it. A
corrupt file loads defaults and reports `ERR_FILE_CORRUPT`; a missing file
is a first run (`OK` + defaults).

## 6. Lite

The settings system ships WHOLE in Lite (player options are part of a
trustworthy free save system, not a Full upsell — the same reasoning as
SavePoint2D/3D staying in Lite). See `SSSaveGameSettings.available_in_lite()`.

## 7. Tests

The `tests/` folder ships in the Dev package only — it is not in the Release or Lite packages.

The addon test suite covers the settings logic (volumes incl. a
real AudioServer check, display skip headless, event round-trips, rebind /
reset, save/load incl. corrupt and missing files) and the menu (slider moves
the setting live, rebind capture, Escape cancels, Reset All). Run:

```
godot --headless -s addons/save_slots/tests/run_tests.gd
```
