# Savestead 1.0

> **Lite edition — read this first.** This file is the **Full manual**, shipped inside the Lite package for reference. Lite enforces its limits in code (one slot, one profile, one backup, and the other cuts listed under "What Lite omits" below): where this manual describes a Full-only feature, Lite refuses it with an explicit error, never a silent no-op. The Lite limits, the exact Lite-vs-Full comparison, and the Lite quick start are in `README-LITE.md` at the root of the Lite package.

Savestead is a save system for Godot 4. It gives you save slots, autosave, rotating backups, protected save files, player
profiles, migrations for when your data changes, and persistence for the objects in your world. It also adds an editor panel
for inspecting saves and a project checker that catches the usual setup mistakes. Slot save files and their backups are AES-256 encrypted (when protection is on) and
HMAC-SHA256 signed; thumbnails and player settings are not encrypted (see [Protection keys](#protection-keys) and [Security](#security)).
The bottom panel has four tabs — **Save Inspector | Live | Logs | Project Check**. The Save Inspector edits save files on disk (slots, backups, migration dry-run, panel settings; Trash lives in the More menu as a dialog) and nothing else; the **Live** tab edits the running game's values, with undo and a change review before anything is written to disk, and a **Flags only** filter. Live refresh is push-driven plus a quiet poll that updates only changed rows — never a full rebuild, never a lost half-typed edit — and there is no Refresh button to press. Saved node states show the node's scene name instead of the raw `uuid:…` key (the key itself is unchanged and appears in the row tooltip). The full change history is in `CHANGELOG.md`.

It draws no menus of its own. You build your own screens and buttons, and Savestead's nodes connect them to the save logic —
or drop in the optional ready-made `SSSaveMenu` / `SSLoadMenu` / `SSPauseMenu` from `examples/ui/` (see
`examples/ui/README.md`). That keeps the look of your game entirely yours.

Copyright (c) 2026 gon44. This Lite edition is MIT-licensed: see `LICENSE`. (The Full edition is sold separately under a commercial licence.)

**Requires Godot 4.4.1 or newer.** Verified 2026-12-16: development suite 4,853 checks on Godot 4.8, 0 failing, plus focused regression suites for the save-replacement, share-code and node-result behaviour on Godot 4.8 and 4.4.1. Lite is a physically separate build: the Full-only implementation (world persistence, cloud/Steam sync, delta saves, .ssave transfer, extra slots/profiles/backups, live editing) is not included in the Lite package at all, so no setting or constant can switch it on; the cut APIs refuse with an explicit error; Lite is verified by fresh-install import, the demo round-trip, slot-1 save/load and an unlock-attempt test with edited constants and hostile settings. Fresh-install imports of the shipped Release and Lite packages exit 0 with 0 script errors on Godot 4.4.1 and 4.8, and the included demo's save/load round-trip passes on both engines in both editions. The editor GUI (plugin enable, Setup Wizard, all four bottom-panel tabs, Tools menu, Generate missing UUIDs, SaveProperties dropdown, running game with Live/Logs connected) was also driven live on Godot 4.4.1 and 4.5 in fresh projects. Platform testing: Windows and Linux are tested, and Android was tested by the author on a real phone; macOS has not been tested on a real Mac, iOS has not been verified on a real iOS device, and the web export was not re-verified for this build. Earlier Godot versions are not supported.

What Lite omits vs the full edition: every slot except slot 1; every
profile except the default (pre-existing profiles in `profiles.json`
are never loaded); rotating backups beyond 1; world persistence
(entities / regions / relationships); delta saves; cloud-sync
compare/resolve; `.ssave` export/import; custom serialization
providers; custom migrations (built-in format steps still run); the
live debugger bridge (and therefore live editing); whole-file GZIP
writing (Lite reads gzip saves but always stores plain); Ironman /
New Game+ / roguelike runs; the Profile Picker and sync-conflict
screen; every Setup Wizard preset except platformer; readable JSON slot export; the Fantasy/Sci-fi menu themes (Lite: Dark/Gold only); and autosave rotation slots.

Godot 4.4 note: the input-action picker hint (`PROPERTY_HINT_INPUT_NAME`, added in Godot 4.5) is written as its numeric value (43) in the code, so the addon loads on 4.4 — on 4.4 the Inspector shows a plain text field for the action name, and the picker appears on 4.5+.

## Quick Start — zero to first working save

1. Copy `addons/save_slots` into your project's `addons` folder. Enable it in **Project > Project Settings > Plugins** and restart the editor. Enabling adds an autoload called `SaveManager`, and your protection keys are created on first open — back them up before release (Project > Tools > Savestead > Back up protection keys…).
2. The **Setup Wizard** opens once on a fresh project. Press **Apply setup**, then **Close** — the defaults (save anywhere, autosave every 60 s, 3 rotating backups) already work. If it does not open, use **Project > Tools > Savestead > Setup Wizard…**. If no scene was open, the wizard could not add a save point — open a scene and run the wizard again, or add a `SavePoint2D`/`SavePoint3D` by hand later.
3. Add a `SaveAction` node under a button in your menu scene: What To Do = *Start a new game in this slot*, Slot Number = 1. Connect its `succeeded` signal to a script that changes to your first scene. (Or in code: `SaveManager.new_game(1)` then change scene yourself — Savestead never changes scenes for New Game.)
4. To save the player's position, add a `SaveProperties` node to the player and add `position` to its Properties array (click the array, Add Element, pick `position`). Then give the node its UUID: save the scene, close its tab, and run **Project > Tools > Savestead > Generate missing UUIDs** — a `SaveProperties` without a UUID is never registered, so none of its data is saved (the Scene dock shows a warning triangle on it, and the editor log says so). The editor fills the UUID in by itself only when the scene root has no script or a `@tool` script.
5. Set your menu scene as the Main Scene (**Project > Project Settings > Application > Run > Main Scene**), press Play, press New Game, press **F5** (quicksave). Check the **Save Inspector** bottom panel: select slot 1 and its contents show in the data table, with time and size in the status strip (there is no card view and no thumbnail in the panel — the thumbnail is the `slot_1.png` file, shown in-game on a `SaveSlot` card). Quit and press **Continue** to load it back.

Full details: [Start here](#start-here) below, and `docs/quick-start.md`.

### Demo (separate, deletable)

A playable demo, **Savestead Showcase — Sunny Vale**, ships in its own
folder OUTSIDE the addon at `savestead_demo/demo.tscn` in both the free Lite edition and the
Full edition. The same scene runs in both: Full shows three slot cards and
switchable profiles; Lite locks slots 2-3 and the profile button, matching
Lite. Main menu with Continue, slot cards with thumbnails/playtime/backups,
pause menu, settings, autosave, and editor Live editing in the Full edition (Lite shows a Full-only notice). State that visibly survives
save/load: player position, health, cherries, inventory, collected gems, the
opened chest/door/gate and pushed crates. Open the scene
and press F6 to play it; `savestead_demo/README.md` explains what to copy into your
own game. The demo genuinely uses 9 of the 13 Savestead nodes
(`SaveProperties`, `SaveFlagWatcher`, `SaveTrigger`, `SaveFlagSetter`,
`SaveAction`, `SaveSlot`, `SaveSlotList`, `SaveSettingControl`,
`SaveFolderButton`); `SavePoint2D`/`SavePoint3D`, `SaveSpawned` and
`SaveOneShot` have no genuine job in it, for the reasons the demo
README gives. Slot thumbnails show the last gameplay frame, never an
open pause/save menu (see the thumbnail note in `CHANGELOG.md`).
Health is shown as hearts only. A pictured, step-by-step guide to
installing the addon, the first save/load and every node is in
`docs/nodes-guide.md`.
**Warning: the demo uses your real save slots** in this project (slots 1-3 and profiles in Full; slot 1 in Lite) — New Game asks before overwriting an existing save, but do not point it at a project whose saves you care about. Collect cherries, collect any 3 of the 5 gems, open the chest for the
Brass Key, unlock the door and open the gate.
**Delete the `savestead_demo/` folder to remove it** — nothing else depends on it.
Demo art is SunnyLand by ansimuz (CC0) plus a few Kenney CC0 icons;
the demo font is Pixelify Sans (OFL). Credits and licences are in
`savestead_demo/ASSETS-CREDITS.txt`.

- **Documentation** — https://www.savestead.tech/docs
- **Lite (free, MIT)** — the free MIT-licensed edition (one slot,
  one profile, one backup).
- **Full edition** — $15 on itch.io:
  https://gon44.itch.io/savestead


## Start here

1. Copy `addons/save_slots` into your project's `addons` folder. Enable it in **Project > Project Settings > Plugins** and
   restart the editor. Enabling the plugin adds an autoload called `SaveManager`. The first time the project opens with the plugin
   on, your protection keys are created (see [Protection keys](#protection-keys)).
2. Open **Project > Project Settings > General > Savestead** to look at the options (five sections). Nothing there is required: the defaults work.
   Rows marked *(Advanced Settings)* need **Advanced Settings** turned on in the same window.
3. Decide how your game moves between scenes. Savestead never changes scenes for you when you start a game or go back to a menu:
   your game does that (an intro, a tutorial, a loading screen, whatever it needs). See [Scenes and players](#scenes-and-players).
   To save where a player or any other node stands, add a `SaveProperties` node to it and pick `position`.
4. In your menu scene, connect your buttons to the save logic. The quickest way is a `SaveAction` node under each button
   (details in [Nodes](#nodes)). For a list of save slots, use `SaveSlotList` with a card scene that contains a `SaveSlot`.
5. In your levels, add `SavePoint2D` or `SavePoint3D` where the player should be able to save.
6. Press Play on the menu scene.

Lite has no editor test slot: running a level directly from the editor (F6) does not create a test save. Use slot 1 through your menu or code.
In an exported game, saving with no active slot does nothing and writes a warning to the log. Start with `new_game()` or
`load_game()` first.

### Player options menu (settings + key rebinding)

Savestead ships a ready-made options menu — volumes (Master / Music / SFX), fullscreen, V-Sync and key / joypad / mouse
rebinding with reset — as an optional side component at `addons/save_slots/settings/`, linked from the Setup Wizard and the
Save Inspector panel. Three lines to use it:

```gdscript
var settings := SSSaveGameSettings.new()
settings.load()    # player file, or defaults on first run
settings.apply()   # volumes + display + bindings -> the engine
```

To show the menu, instantiate `addons/save_slots/settings/settings_menu.tscn` and `bind(settings)`; save the file yourself
(usually when the menu closes). The settings live in `user://settings/game_settings.json`, plain JSON, outside
`user://saves/`, so slot tooling never sees them. Full docs: `settings/README.md`.

### The smallest working menu

```
MainMenu (Control)
├── NewGame (Button)
│   └── SaveAction      What To Do = Start a new game in this slot, Slot Number = 1
└── Continue (Button)
    └── SaveAction      What To Do = Continue (load the last save)
                        Visible Only If = A save exists
```

A `SaveAction` does not change scenes. Connect its `succeeded` signal to a small script of yours that changes to your first scene
(or to the saved scene when you used *Continue* with `change_scene` off).

The same thing in code:

```gdscript
func _on_new_game_pressed() -> void:
	SaveManager.new_game(1)
	get_tree().change_scene_to_file("res://levels/intro.tscn")   # your own scene change

func _on_continue_pressed() -> void:
	var err: int = await SaveManager.continue_game()
	if err != OK:
		print("Could not continue: ", error_string(err))
```

`new_game(slot)` resets the session and makes that slot the one being played. It does not change the scene and it does not write the
slot file: the first save does, with the scene the player is in at that moment. `load_game(slot)` and `continue_game()` change to
the saved scene and restore the world. `continue_game()` loads the slot that was saved most recently. If you want to do the scene
change yourself (a loading screen, a fade), call `load_game(slot, false)`: switch to `SaveManager.get_slot_info(slot)["scene"]` first
and the data is restored into the scene that is running.

If a level scene **moved or was renamed** in an update, old saves still load: register the move once at startup with
`SaveManager.register_scene_alias("res://levels/old.tscn", "res://levels/new.tscn")`. It resolves the slot and respawn
scene paths (and `get_slot_info(slot)["scene"]`) before loading; the next save records the new path. With
`load_game(slot, false)`, the saved scene instanced inside the running shell/container scene also counts as the right world.

---

## What 1.0 includes

- **One slot meaning for `-1`.** `SaveSlot`, `SaveAction` and `SaveManager.save_game()` all read `-1` as "the slot being
  played right now". `0` cannot be stored in the Inspector — it becomes `-1` — and only *Save the game* can use `-1`
  on its own. See [Slot IDs and slot 0](#slot-ids-and-slot-0).
- **Setup Wizard.** Project > Tools > Savestead > Setup Wizard… — three questions, no code. Five presets (platformer, rpg,
  roguelike, sandbox, visual-novel) set the save settings in one go, add a SavePoint to your scene and create the
  quick-save / quick-load actions. **In Lite the wizard offers the Platformer preset only.** See [Editor tools](#editor-tools).
- **Steam Cloud bridge (experimental, mock-tested only).** Set `storage_mode` to *Platform cloud (Steam)* and saves are mirrored to Steam Remote Storage through the GodotSteam bridge (local mirror first, upload second). Without GodotSteam the game just saves locally. **Experimental: never verified against a real Steam client or App ID** — every Steam check in the suite runs against fake transports (a fake GodotSteam singleton, a local folder, an in-memory backend), never against Valve's servers, so "syncs through Steam" here means "the bridge code is written and mock-tested", not "proven to sync". **Steam must be initialized first:** the bridge tries `steamInitEx()` itself (no App ID is ever hardcoded — set yours in Project Settings > Steam > Initialization, GodotSteam 4.14+, or use `steam_appid.txt` while developing), and if your game initializes Steam itself *after* Savestead loads, call `refresh_steam_status()` afterwards so the bridge re-detects it. A failed init never loses a save: the bridge stays local and records the reason. Steam Auto-Cloud rules are the alternative — pick one, not both. There is no Savestead cloud service: Steam is Valve's service, reached through your game's own Steam account. See [Cloud and save location](#cloud-and-save-location).
- **C# wrapper.** `csharp/Savestead.cs` gives C# games a typed wrapper over the core API (not every GDScript function is wrapped; see `csharp/README-CSHARP.md` for the list and the `Call(...)` fallback). The wrapper was verified to compile with dotnet 8.0.428 + Godot.NET.Sdk 4.7.2 (0 errors, 0 warnings) and to run inside a real Godot .NET 4.7.2 project (headless, 27/27 runtime checks pass, 2026-12-06), and in a real exported .NET game (headless, 70/70 runtime checks pass, 2026-12-08); later hardening changes to the wrapper (typed getters that fall back instead of throwing on a stored value of another type, signal connection when `Manager` is assigned after `_Ready()`) were re-verified with a dotnet build on 2026-12-16 (Godot.NET.Sdk 4.7.2, 0 errors/warnings; runtime verification remains the 2026-12-08 run), so the `Call(...)` fallback below is a fallback, not the only tested path.
- **Migration dry run.** Right-click a save in the Save Inspector and choose **Migration dry run** to see exactly what the migrations would change
  before any load runs them. Nothing is written.
- **Panel settings.** The readable-export folder and the Logs tab's entry limit, in **Save Inspector > More > Panel settings…**. The export
  folder must stay a `user://` folder outside `user://saves/`.
- **Live timings in the Logs tab (Full edition).** In Full, save/load timings from the running game (last operation, average and slowest over the last 128 samples) are summarised in the Logs tab. **In Lite the debugger bridge is refused, so the Logs tab shows "not connected" and no live timings arrive there** — read them in code with `SaveManager.get_save_performance_report()` / `get_stage_report()` instead. Per-slot size, backups and spawned objects are in the Save Inspector. See [Editor tools](#editor-tools).
- **Documentation.** This file starts with the Quick Start. There is a [Glossary](#glossary), a
  [Checkpoint vs SaveProperties](#checkpoint-vs-saveproperties-position-when-to-use-which) guide with ready code, and a
  [Frequently asked questions](#frequently-asked-questions) section (deleting all saves while testing, renamed scenes,
  multiplayer, save-size limits, web/mobile, `set_flag` vs `set_custom` vs `set_global`, and the real pause action).
  The full list is in `CHANGELOG.md`.

### Optional extras

These optional additions round out the core — the core defaults do not change:

- **Game settings, ready-made** (`settings/`, optional side component). `SSSaveGameSettings` is the logic —
  Master / Music / SFX volumes, fullscreen, V-Sync and key / joypad / mouse rebinding with reset — and `SSSettingsMenu`
  (`settings/settings_menu.tscn`) is the ready-made options screen for it. Three lines to use
  (`SSSaveGameSettings.new()` → `load()` → `apply()`); the settings live in `user://settings/game_settings.json`, plain
  JSON, outside `user://saves/`, so slot tooling never sees them. The core addon never loads either file, and the old
  `SaveSettingControl` (one stored value, applies nothing itself) is untouched. The component lives at the
  top level of the addon (`settings/`), linked from the Setup Wizard and the Save Inspector
  panel and documented in the Quick Start above.
- **Whole-file GZIP** (Full edition only — Lite has no `compression` setting and always stores `none`; compressed saves still load). In the full edition it is an opt-in Advanced setting `compression`: `none` (the default) or `gzip`,
  which compresses every provider's bytes at the storage layer (`io/save_compression.gd`, `SSGZ` magic header).
  Uncompressed saves keep loading (per-file detection), and `verify()` / `restore_backup()` work on compressed files.
  Runtime API: `SaveManager.set_compression()` / `get_compression()` — in Lite, `set_compression("gzip")` is refused and `get_compression()` stays `"none"`. A save the providers already compressed (var_text /
  JSON pack small repetitive saves themselves) stays plain when gzip would not shrink it — that is by design, not a bug.
- **SaveTrigger.** Save / load / checkpoint on touch, key, timer or signal — not just on walking into an area
  like `SavePoint`: `MANUAL` (connect any signal to `trigger()`), `INPUT_ACTION`, `TIMER` (every N seconds) and
  `BODY_ENTERED` (under any Area2D / Area3D you already have). Same limits as SavePoint: cooldown, one-shot, optional
  `condition`. A trigger is a developer-placed device, so SAVE works even in Save Points Only mode.
- **No-code UI nodes** (`examples/ui/`, optional). `SSSaveLiveValue` (a Label showing one live flag / custom / global
  value), `SSSaveButtonAction` (a Button that IS the save / load / new-game / continue / delete / quick-save action) and
  `SSSavePanelToggle` (a Button that shows / hides any panel) — drop them in, pick values in the Inspector, no code.
- **Custom Resource data types.** Scripted Resources round-trip through
  saves when their script is registered (`SaveManager.register_resource_type(path)` / `SaveSerializer` allow-list; an
  unregistered type loads as null, never as a live object). See [Code reference](#code-reference).

**Contents**

0. [Quick Start](#quick-start--zero-to-first-working-save)
1. [Start here](#start-here)
2. [Glossary](#glossary)
3. [How it works](#how-it-works)
4. [Where saves are stored](#where-saves-are-stored)
5. [Slot IDs and slot 0](#slot-ids-and-slot-0)
6. [Protection keys](#protection-keys)
7. [Project Settings](#project-settings)
8. [Nodes](#nodes)
9. [Recipes](#recipes)
10. [Code reference](#code-reference)
11. [World persistence](#world-persistence)
12. [Migrations](#migrations)
13. [Cloud and save location](#cloud-and-save-location)
14. [Security](#security)
15. [Editor tools](#editor-tools)
16. [Frequently asked questions](#frequently-asked-questions)
17. [Troubleshooting](#troubleshooting)
18. [Release history](#release-history)
19. [Updating or removing Savestead](#updating-or-removing-savestead)
20. [License and support](#license-and-support)

---

## Glossary

Savestead is a framework-sized addon, so here are the words it uses, in one place. Every one of them is explained again
where it is used.

| Term | What it means |
| --- | --- |
| **Slot** | One save file = one playthrough. Numbered `1, 2, 3…`, no upper limit. `-1` means "the slot being played". `0` is not a slot. |
| **Shared data / global data** | Data that belongs to the player, not to one playthrough (unlocks, options, "beat the game"). Stored once in `global.sav`, survives New Game. See `set_global()`. |
| **Flag** | A named piece of story state saved with the slot (`boss_dead`, `keys = 3`). Set with `set_flag()`. |
| **Custom data** | Any dictionary of your own, saved with the slot, via `set_custom()`. |
| **Checkpoint** | The scene + optional position + your own data recorded at a save. On load Savestead only *reports* it (`checkpoint_restored`); your game moves the player. |
| **SavePoint** | A `SavePoint2D/3D` node in a level: a place where the player can save (in Save Points Only mode, the only place). |
| **Profile** | One player's own set of slots on a shared computer. Shared data stays common to all profiles. |
| **Backup** | A rotating older copy of a slot (`slot_1.sav.bak`, `.bak2`…). *Backup Count* (0–10; 0 = none) sets how many are kept. |
| **Migration** | Code that upgrades an old save to your game's new data shape when you raise *Save Version*. |
| **Delta save** | A save that writes only what changed since the last full save (`save_strategy = delta`). Smaller writes for big saves — choose it for write size, not to shorten a save (see [Responsiveness](#responsiveness)). Full edition only; Lite always writes full saves. |
| **World persistence** | Remembering persistent objects, regions, relationships and spawned objects across loads (not just the flags). |
| **Serialization provider** | The file format: `var_text`, `binary` or `json`. |
| **Background writes** | Every save writes on a background thread. `save_game()` returning `OK` means "accepted and queued", not "on disk" — `saved` fires when the write really finishes. `save_game_async()` awaits the real on-disk result. |
| **Vector clock / sync conflict** | The per-device history that tells whether the same slot changed on two devices (`compare_slot_with_file()`). |
| **Load pipeline** | The five ordered load phases (`prepare`, `build_world`, `restore_data`, `resolve_references`, `finalize`) your `add_load_step()` callbacks run in. Callbacks must be synchronous — no `await`. |
| **UUID / Save Id** | The unique id of a persistent node. Without a valid one the node is not registered and its data is not saved. |

---

## How it works

A few ideas explain most of the system.

**Slots.** A slot is one save file: one playthrough. Slots are numbered `1, 2, 3...`. The number is your choice and there is no upper
limit (see [Slot IDs and slot 0](#slot-ids-and-slot-0)).

**When a slot exists.** `new_game(slot)` starts the session but does not create the file. The slot appears in your slot list, and
`has_save()` becomes true, after its first save. This is on purpose: a player who starts a new game and quits before saving does not
overwrite the old save in that slot. If you want the slot to exist at once, call `SaveManager.save_game()` right after the first scene
is ready.

**What a slot contains.**
- *Flags and counters*: simple story state such as `boss_dead` or `keys = 3`.
- *States of registered nodes*: the properties you asked `SaveProperties` (or your own `_save_data()`) to remember.
- *Custom data*: any dictionary you store with `set_custom()`.
- *World state*: persistent objects, regions and spawned objects (see [World persistence](#world-persistence)).
- *Checkpoint*: the scene of the save, and optionally a position and a dictionary of your own data (room number, chapter...).
- *Play time*, a screenshot, and the slot's name and summary text for the menu.

**Shared data (all slots).** Some things belong to the player, not to one playthrough: unlocked levels, achievements, a "beat the
game" flag, options. These are stored once, survive New Game, and are saved automatically. See `set_global()`, `unlock()` and
player options in [Code reference](#code-reference).

**Profiles.** If several people share one computer, each can have a profile with their own slots. Shared data stays common to all
profiles. If you do not create profiles, everything lives in the default one and you never see them.

**Save modes.** In **Anywhere** mode (the default) any `SaveAction` or the quick-save key can save at any moment. In **Save Points Only**
mode the player can save only at `SavePoint2D/3D` nodes (a `SaveAction` set to "Save the game" is blocked unless you tick *Save Even
Away From Save Points*).

**Checkpoints.** A *checkpoint* belongs to the scene it was saved in, because that is the scene a load returns to. Inside it, the
position is optional. A *spatial* checkpoint stores a position (and maybe data). A *logical* checkpoint stores only your own data
(a chapter, a room number) and no position. State that does not belong to any scene (a story flag, the chosen difficulty) goes in
flags or `set_custom()` instead. A *save point* saves but leaves
the remembered checkpoint where it was. Pick one per `SavePoint` node with **Save Behavior**. After a load, Savestead does not move
any node: it emits `SaveManager.checkpoint_restored(position, data)` and your game decides what to do (place the player, open a
room, start a chapter). The position is `null` when the checkpoint has none.

### Checkpoint vs SaveProperties position: when to use which

There are two ways a load can put the player somewhere, and they do different things. Pick by what you need:

| | Checkpoint (`checkpoint_restored`) | `SaveProperties` with `position` |
| --- | --- | --- |
| What it does on load | Emits a signal with the saved position and your data. Savestead moves nothing. | Restores the node's `position` (2D) / `global_position` (3D) itself, like any other saved property. |
| When to use it | The respawn point is a *decision*: a checkpoint room, a chapter start, a "last safe ground" that is not exactly where the player stood. | The player (or any node) should be exactly where it stood when the game was saved. |
| What you write | A handler for the signal. | Nothing — just tick `position` in the node's properties. |
| Data besides position | Your own dictionary (`room`, `chapter`, difficulty…). | Only the node's own properties. |

Most games use both: `SaveProperties` + `position` on the player for exact restores, and a checkpoint for "respawn at the last
checkpoint" flows. Ready code for the checkpoint side:

```gdscript
# In an autoload or in your level script, once:
func _ready() -> void:
	SaveManager.checkpoint_restored.connect(_on_checkpoint_restored)

func _on_checkpoint_restored(position: Variant, data: Dictionary) -> void:
	if position != null and player != null:
		# 2D: player.global_position = position as Vector2
		player.global_position = position
	if int(data.get("chapter", 0)) > 0:
		show_chapter_card(int(data["chapter"]))
```

And to record a checkpoint when the player touches one (a checkpoint is written by saving — see
[Save points and checkpoints](#save-points-and-checkpoints)):

```gdscript
# A checkpoint is just a save whose respawn data you chose:
SaveManager.save_game(-1, {}, false, player.global_position, false, {"chapter": 3})
# -1 = the slot being played; the position and data travel with the save.
```

---

## Where saves are stored

Savestead writes into Godot's `user://` folder, in a subfolder called `saves`. Where `user://` is on disk depends on the platform:

| Platform | Typical location of `user://` |
| --- | --- |
| Windows | `%APPDATA%\Godot\app_userdata\<project name>\` |
| Linux | `~/.local/share/godot/app_userdata/<project name>/` |
| macOS | `~/Library/Application Support/Godot/app_userdata/<project name>/` |
| Android, iOS | The app's private storage (not browsable by the player) |
| Web | The browser's storage for the page |

The exact folder is the **Project Settings > Application > Config > Name**, unless you enabled a custom user directory in the
same section. To find the real path at runtime, call `SaveManager.get_save_folder()`. It returns the full path of the folder that
holds the saves, which you can show in an options screen. In the editor, **Save Inspector > More > Open saves folder** opens it.

What you will find inside `user://saves/`: **every profile — the first
(default) one included — keeps its saves in its own folder**,
`profiles/<id>/`. Nothing save-shaped sits in the `saves/` root itself.

```
saves/
  profiles.json            the list of profiles (names + active profile)
  profiles/
    default/               Player 1 (the default profile)
      slot_1.sav  slot_1.png  slot_1.sav.bak  slot_1.sav.sha256  ...
      global.sav           shared data (see below)
      .trash/              this profile's deleted slots
    <id>/                  every other profile, same shape
      slot_1.sav  ...
      .trash/
```

| File | What it is |
| --- | --- |
| `profiles.json` | The list of profiles. It stays in the root because it is the index *of* the profiles — it cannot live inside one of them. Names and the active profile only, no save data |
| `profiles/default/` | The default profile's folder (Player 1). The default profile cannot be deleted or purged, but its folder is a folder like any other |
| `profiles/<id>/` | Another profile's folder. `<id>` is a stable random id (the display name lives in `profiles.json`), so renaming a profile never moves its folder. `slot_2.sav` in `profiles/default/` and `slot_2.sav` in `profiles/<id>/` are two different profiles' slot 2, not copies |
| `slot_1.sav`, `slot_2.sav`, ... (inside a profile folder) | One file per slot |
| `slot_1.png` (or `.jpg` / `.webp`) | The slot's screenshot (when *Save Thumbnails* is on; the format follows the *Thumbnail Format* setting) |
| `slot_1.sav.bak`, `.bak2`, `.bak3`, ... | Rotating backups. `.bak` is the newest. How many are kept is the *Backup Count* setting (0 to 10, default 3; 0 = no backups). A slot only gains `.bak` backups after it has been saved over at least once |
| `slot_1.sav.delta` | Extra data file used when the save strategy is *delta* |
| `slot_1.sav.sha256` and similar | Checksum files used to verify each save |
| `global.sav` (inside `profiles/default/`) | Shared data for all slots and profiles (unlocks, shared flags). It is the default profile's file, used as the one shared file; with *Global Per Profile* on, each profile instead uses the `global.sav` in its own folder |
| `.trash/` (inside each profile folder) | That profile's deleted slots, kept recoverable until the trash is emptied (see *Trash* below) |

Small bookkeeping files may also sit in the root (`.install`,
`.savestead_setting_guard.json`, and `_unverified_*` quarantine folders
from key creation) — none of them is a save. Saves written by an older
build directly in the root (`saves/slot_1.sav`, `saves/global.sav`,
`saves/.trash/`) are moved into `profiles/default/` automatically the
first time the game or the editor panel sees the folder: nothing is
overwritten or deleted, and if a name already exists in
`profiles/default/` the old copy is archived inside
`profiles/default/.legacy_conflicts/` and the conflict is logged —
no save is ever left loose in the root next to the current copy.
Custom-template saves are recognised by their `.sav`/`.ssave`
extension and move in too; only a template with a foreign extension
is indistinguishable from a foreign file.

Player options (volume, language and so on, remembered with `SaveSettingControl`) are kept in `user://settings.save`, outside the
`saves` folder, because they are shared by all slots. The game-settings side component (`settings/`) keeps
its own file instead — `user://settings/game_settings.json` (volumes, fullscreen, V-Sync, key bindings) — for the same reason.

A few things worth knowing:

- Files with `.tmp`, `.txn`, `.stage` or `.old` in the name exist only while a write is in progress. If the game crashes in the
  middle of a save, Savestead completes or rolls back the write the next time it starts (crash recovery is always on; it is not a setting).
- Save files are encrypted and signed when protection is on (*Encrypt Saves* / *Sign Saves*), so they cannot be read or edited in a text editor. To look at
  one, use the Save Inspector, which opens saves for you (see [Editor tools](#editor-tools)).
- Do not copy `.sav` files by hand between computers if you use protection and your keys differ. Use the `.ssave` export and import
  in the Save Inspector, or `SaveManager.copy_slot()`.
- If you change the save folder (cloud modes), the paths above change. See [Cloud and save location](#cloud-and-save-location).

---

## Saving: fire-and-forget vs awaitable

Every save writes in the background. `save_game()` keeps its signature, but its contract is now honest: **`OK` means "accepted and queued for a background write", never "the save is on disk"**. The slot becomes current and the `saved` signal fires only when the write really completes; a later failure arrives via `save_failed`.

```gdscript
# Fire-and-forget (unchanged signature, honest contract):
var err: Error = SaveManager.save_game(slot)  # OK = accepted + queued

# Awaitable — returns the REAL on-disk result, exactly like load_game():
var err: Error = await SaveManager.save_game_async(slot)
if err == OK:
    show("Saved!")  # the bytes are on disk (and verified, see below)
else:
    show("Save failed: " + error_string(err))
```

Use `await save_game_async(...)` before showing "Saved!", quitting, or changing scenes. An awaited save is always verified on disk before it is published (verify-after-save is always on, not a setting), so the awaited result is the verified on-disk result; fire-and-forget saves skip that step. Quitting is the one exception: the quit save is forced to land before the process exits (`storage.wait_writes()` in `_notification()`).

For a large world, `save_game_async()` still prepares synchronously on the calling frame (snapshot, encoding, validation) — it buys certainty, not a shorter frame. The spread-across-frames manual save is `save_game_staged()`: same rules, same signals, same verified on-disk result, but capture and encoding spread across frames under a small time budget and validation/serialisation finish on a worker, with progress on the `save_progress` signal `(phase, fraction, done, total)`. Entity data is captured over that spread window (each entity consistent; the world may reflect a few frames of gameplay — pause first if you need a frozen instant). A second staged manual save while one is in flight returns `ERR_BUSY`; a synchronous save, a load, or a session reset supersedes it and its awaiter gets `ERR_SKIP` (cancelled). `save_current_state_staged()` and `save_at_point_staged()` are the staged twins of the helpers below.

## Async loads — `load_game_async()`

```gdscript
await SaveManager.load_game_async(slot, change_scene=true, batch_size=256) -> Error
```

A chunked main-thread load for the same transaction as `load_game()`: same 5 phases in the same order, same validation, same rollback snapshot, same commit point. It reports progress on the `load_progress` signal `(phase, fraction, current, done, total)` — `phase` is one of the five load phases, `fraction` is 0.0–1.0 within that phase, `current` is the step id / entity uuid / batch label just finished, `done`/`total` are that phase's counts — so a loading screen can repaint mid-load. Load-phase steps yield between steps; the `_apply` loop, `world.restore`'s per-node `_load_data` loop, and `_restore_spawned` run in batches of `batch_size` (default 256, matching `INCREMENTAL_NODES_PER_SNAPSHOT`; values < 1 clamp to 256).

The expensive prefix is spread too: with local storage and a built-in provider, the file read (including backups, provider fallbacks and the delta sidecar merge) and the built-in + world validation run on a worker thread over detached data; decode, the migration isolation copy, the rollback-snapshot capture, the persistent-tree scan, the `_apply`/`_load_data`/spawned-restore loops and the `parent_uuid` reparent pass (still only after ALL `_load_data`, so entity dependency ordering is unchanged) are chunked across frames under a time budget. Custom validation rules, the `save_validator` Callable, custom providers and cloud backends keep their main-thread steps (user code and cloud sync never run on a worker), and the scene change itself is engine cost. `load_game()` is unchanged and never emits `load_progress`. While an async load runs, a second load returns `ERR_BUSY`.

Wall time: the async path does the same work plus one frame yield per batch, so its total wall time is higher than the sync path. What it buys is responsiveness and progress events — the loading screen stays live — not a shorter total wait.

`move_world_entity()` parent links survive saves, and a load that reparents an entity keeps it registered, so its value keeps restoring on later loads.

There are no `async_mode`, `async_threshold_ms` or `incremental_nodes_per_snapshot` settings in 1.0: every save is a background write and there is no mode that changes what the return value means. A project that has any of those values stored in `project.godot` ignores them silently. An internal diagnostic threshold (`SaveManager.ASYNC_THRESHOLD_MS`) exists for a log line; it is not a setting.

---

## Slot IDs and slot 0

A slot number is any positive whole number: `1`, `2`, `3`, `10`, `500`. There is no ceiling, and the numbers do not have to be
consecutive. Savestead finds existing saves by their numbers, including unusual ones, so a game that uses slots 1, 2 and 9 works.

**`-1` means "the slot being played" — the same meaning everywhere.** `SaveManager.save_game()`, `SaveSlot` and
`SaveAction` all read it this way, so there is one rule to remember. A `SaveSlot` with `-1`
(the default) follows the running game and shows as empty when no game is running; a `SaveAction` with `-1` saves the slot
being played. Only *Save the game* can use `-1` on its own: *Load*, *New Game*, *Load or New Game*, *Delete* and *Rename*
need a real slot number, so with `-1` they fail and the `failed` signal fires — pick a number, or put the action inside a
slot card, where the card's number is used.

**Slot 0 is not a slot.** It is reserved for the shared data described above, so you cannot save, load, delete or rename "slot 0".
The Inspector cannot store `0` at all: assigning it becomes `-1`, and Project Check reports a scene that has a
stored `0` as an error with the fix.

| Where | What `-1` / `0` does |
| --- | --- |
| `SaveSlotList` | Never offers either. Cards are numbered from 1, and a `0` or `-1` in *Custom Slot Numbers* is ignored (a list cannot show "the slot being played", which changes). |
| `SaveSlot` | `-1` (the default) follows the slot being played; `0` becomes `-1` when assigned. |
| `SaveAction` | **Slot Number** starts at `-1`. Under a `SaveSlot` card the field is ignored and the card's number is used. For *Save the game*, `-1` means "save the slot the player is playing right now". For *Load*, *New game*, *Load or new game*, *Delete* and *Rename*, `-1` means you forgot to choose, so nothing happens and the `failed` signal fires. The editor warns about it. |

From code, `has_save(0)` returns false, `get_slot_info(0)` returns an empty result, `delete_slot(0)` and `set_slot_name(0, ...)` do
nothing, `new_game(0)` returns `ERR_INVALID_PARAMETER`, and `load_game(0)` fails and writes the reason to the log. Players never get
to slot 0, because the slot list does not offer it.

---

## Protection keys

Save files are encrypted and signed. Savestead creates the two protection keys for you, once, the first time the project is opened in
the Godot editor with Savestead enabled. They are stored in your `project.godot` and ship inside your exported game, so every copy of
your game uses the same keys and a save opens on any computer. A running game never creates keys, and existing keys are never replaced.

**What is actually protected.** Each save file (main file and rotating backups) is encrypted with **AES-256** through Godot's
`FileAccess.open_encrypted_with_pass` using your `encryption_password`, and signed with **HMAC-SHA256** (`SIG:` line) using your
`integrity_key`, bound to the file's own name — so a file copied or renamed into another slot fails its integrity check. A
SHA-256 checksum sidecar (`.sha256`) is kept beside each save, and large payloads are zstd-compressed before signing. Player
options in `user://settings.save` are HMAC-signed (not encrypted). This stops casual editing and detects corruption and
tampering; it is not a security boundary against a player who can extract the keys from the game package (see
[Security](#security)).

**Device binding.** With *Bind To Device* on, the keys are also tied to the machine: on platforms with a device id the id is
used directly; on platforms without one (web) a random 32-byte per-install secret is created once and stored in
`user://saves/.install`. A consequence to know: a save made in the editor (unbound) will not open in a device-bound build,
and a device-bound save will not open on another device — that is the point of the binding, but keep it in mind when moving
test saves around.

- Commit `project.godot` right after the first start, so your whole team shares the same keys.
- Do not change or regenerate the keys after release. Your players' old saves would become unreadable.
- Do not publish `project.godot` in a public repository: it contains your keys.
- You can set `encryption_password` and `integrity_key` yourself (for example from a private build pipeline). Savestead never
  overwrites keys that exist.
- If protection is on and the keys are missing, saving and loading are refused instead of running unprotected. Project Check reports
  missing keys. Reopening the project in the editor creates them.

**Back up your keys — losing them loses every old save.** The keys are random bytes with no other copy: one accidental
regeneration (new machine, fresh clone without `project.godot`, a passphrase experiment) silently invalidates every existing
player save. Project > Tools > Savestead offers the whole lifecycle: **Back up protection keys...** writes a JSON backup
(`user://savestead_key_backup.json` by default), **Export protection keys...** writes a human-readable copy for a password
manager, **Rotate protection keys...** generates fresh keys and migrates every save to them — including saves in the player's
custom save folder and saves written under a custom slot-name template or custom global name (discovered by content, since
the editor cannot see the template your game code set; an unverifiable save-shaped file blocks the rotation instead of being
stranded under the old keys) — and re-signs the player settings file (`settings.save`) to the new integrity key in the same
transaction (staged and verified first — any failure restores the originals and keeps the old keys), and **Restore protection keys from backup...** puts backed-up keys
back so saves written under them open again. Keep the backup somewhere safe (password manager, encrypted drive) — it holds
the keys in plaintext, like `project.godot` does — never in the shipped game and never in a public repo. If the keys are gone
entirely with no backup, the old saves cannot be opened: fresh keys are created for new saves, and the unverifiable old saves
are moved aside to `saves/_unverified_*` (never deleted) so they can be restored later if the keys turn up.

Encryption and integrity checks give you protection against corruption and casual editing. They are not a security boundary against
a player who can extract the game package (see [Security](#security)).

---

## Project Settings

Everything is in **Project > Project Settings > General > Savestead**, with Godot's own search box and revert arrows. The options are
grouped into five sections, so you only open the part you need. The everyday settings show first; the detail options stay hidden until **Advanced Settings** is turned on. The 2 protection keys (`encryption_password`, `integrity_key`) are generated for your project, stored in `project.godot`, and never shown. Safety behaviour that must never be off — checksum, crash recovery, validate-on-save, verify-after-save — is always on and is not a setting; slot-menu and `get_slot_info()` dates display in the player's local time (the ready-made menus default to local time too), while a bare `format_date()` call defaults to UTC — pass `local_time=true` for local time — and autosave writes slot 1 (rotation to dedicated slots is Full-only). Hovering a setting shows 'no description': Godot (checked on 4.4.1 and 4.8) drops the description an addon passes for custom settings, so no addon can change that hover today — Savestead passes the description anyway for future Godot versions, and shows the same descriptions in the editor (Savestead panel > More > Panel settings, and Project > Tools > Savestead > What each setting does, with a link to the online documentation at https://www.savestead.tech/docs). The tables below are the description for every setting. Rows marked *(Advanced Settings)* need **Advanced Settings** turned on in the same window.

### Scenes and players

There are no settings for these, on purpose. Games differ too much (an intro before the menu, several players, no player at all),
so Savestead leaves them to your game:

- **Starting a game:** call `new_game(slot)`, then change to whatever scene you want. Or connect to `new_game_started(slot)`.
- **Going back to a menu:** a `SaveAction` set to *End the session* (or `SaveManager.end_session()`) closes the session and emits
  `session_ended`. Change to your menu scene in a handler for that signal, or from the `succeeded` signal of the button.
- **Loading:** `load_game(slot)` changes to the saved scene. Pass `false` as the second argument to do it yourself.
- **Where players stand:** add a `SaveProperties` node to each player (one, two, or a whole party) and pick `position`. It is saved
  and restored like any other property. Games without a player node need nothing extra.

### General

| Setting | Default | What it does |
| --- | --- | --- |
| Save Mode | Anywhere (1) | *Anywhere*: any `SaveAction`, quick save or autosave can save. *Save Points Only*: saving happens at `SavePoint2D/3D` nodes. |
| Save Thumbnails | on | Store a screenshot of the **gameplay** with each save — never of an open save/pause menu: while a menu covers the screen the save uses the last cached gameplay frame (refreshed every `thumbnail_cache_interval_sec`, default 10 s (at most once a minute within the same scene); call `SaveManager.capture_thumbnail_frame()` right before opening your menu for the freshest frame). Give your own picture with `SaveManager.thumbnail_provider`. |
| Thumbnail Width *(Advanced Settings)* | 320 | Width of that screenshot in pixels. |
| Thumbnail Format *(Advanced Settings)* | `png` | The screenshot format: `png`, `jpg` or `webp`. |
| Thumbnail Quality *(Advanced Settings)* | 90 | Only used when the format is `jpg` or `webp`; ignored for `png`. |
| Thumbnail Height *(Advanced Settings)* | 0 | Height of that screenshot in pixels. 0 = keep the screenshot's aspect ratio. |
| Summary Template | empty | The extra line on a slot card. You can use `{location}`, `{playtime}`, `{completion}` and any flag or custom value by name, for example `Level {level} - {gold} gold`. |
| Completion Flags | empty | The flags that count toward the completion percentage. The percentage is the share of these flags that are set. |
| Declared Flags | empty | Your list of flag names. They appear in dropdowns, and Project Check reports names you mistyped. |
| Save Version | 1 | Raise it when your data shape changes, then register a migration (see [Migrations](#migrations)). |
| Serialization Provider *(Advanced Settings)* | `binary` | The save format: `binary` (default), `var_text` or `json` (readable JSON that keeps Godot types). Saves written in any format keep loading — the read path tries every provider. |

### Save Management

| Setting | Default | What it does |
| --- | --- | --- |
| Autosave Seconds | 60.0 | Save every 60 seconds while playing. 0 = off. The write is skipped when nothing changed, so 60 s costs almost nothing. |
| Autosave On Level | off | Save when a new level finishes loading. Scene changes caused by loading a save do not count. |
| Save On Quit | on | Save when the game closes (and when the app is backgrounded on mobile). Works in both modes — it is a documented exception to *Save Points Only* mode. |
| Backup Count | 3 (Lite: forced to 1) | Rotating backups kept per slot (0 to 10; 0 = none). Lite keeps exactly one backup. |
| Consume On Load *(Advanced Settings)* | off | A save can be loaded only once, then it is deleted. For roguelikes. |
| Quick Save Action | `savestead_quick_save` (F5) | The Input Map action for quick save. Created automatically when the plugin is enabled. Empty = no shortcut. Works in both modes — quick save/load are a documented exception to *Save Points Only* mode. |
| Quick Load Action | `savestead_quick_load` (F9) | The Input Map action for quick load. Created automatically when the plugin is enabled. Empty = no shortcut. |

> **F5/F9 collision warning:** enabling the plugin creates the `savestead_quick_save` (F5) and `savestead_quick_load` (F9) actions if they do not exist. If your game already uses F5/F9 for something else, both will fire — rebind or clear these actions in **Project > Project Settings > Input Map** (or set Quick Save/Load Action to your own action, or empty for no shortcut). Note F5 is also Godot's editor "run project" key; that only applies in the editor, not in your exported game.
| Autosave Slot Count (Full only; not registered in Lite) | 0 | 0 = autosave writes the current slot; above 0, autosaves rotate across that many dedicated slots. |
| Global Per Profile (Full only; not registered in Lite) *(Advanced Settings)* | off | Each profile keeps its own shared data (achievements, unlocks) instead of one file for all profiles. Changing it after saves exist does NOT move the old shared data — other profiles start empty. Project Check warns you. |
| Ironman Mode (Full only; not registered in Lite) *(Advanced Settings)* | off | Ironman run: the run save is deleted on death (recoverable from trash). |
| NGP Keep Flags (Full only; not registered in Lite) *(Advanced Settings)* | empty | The flags carried into a fresh run by New Game+. |

### World Persistence

| Setting | Default | What it does |
| --- | --- | --- |
| World Persistence (Full only; not registered in Lite) | on | Remember the state of persistent objects. |
| Auto Register Persistent *(Advanced Settings)* | on | Register nodes that are in the `persistent` group and have `_save_data()` automatically. |
| Location Names | empty | A dictionary from scene path to a display name for `{location}`. Without an entry the scene's file name is used. |

### Protection And Recovery

| Setting | Default | What it does |
| --- | --- | --- |
| Encrypt Saves | on | Encrypt save files with AES-256. Turn off for readable, modding-friendly saves — signing below still proves they were not tampered with. |
| Sign Saves | on | Sign save files with HMAC-SHA256. A changed file is detected on load and the newest valid backup is restored instead. |
| Encryption Passphrase *(Advanced Settings)* | empty | Your own passphrase (derives both the encryption and signing keys). Changing it after release re-keys the game and makes every old save unreadable — Project Check warns you. Leave empty to use the generated keys. |
| Bind To Device *(Advanced Settings)* | off | Tie saves to this computer. Ignored in every cloud mode and in the editor. |

The protection keys (`encryption_password` and `integrity_key`) are stored in `project.godot` and never shown in the Project Settings window.
Backups are set in *Save Management > Backup Count*. Deleted settings — `async_mode`, `async_threshold_ms`,
`incremental_nodes_per_snapshot`, `protect_saves`, `checksum_saves`, `crash_recovery`,
`validate_on_save`, `verify_after_save`, `display_local_time` and `autosave_slot_base` — are ignored if `project.godot` has them; nothing reads them (the safety four are always on).
(`protect_saves` does not exist: protection is exactly `encrypt_saves` + `sign_saves`.) The safety caps below are internal constants now, not choices: `max_entities` (1,000,000), `max_decode_items` (64,000,000 = entities x 64),
`max_save_bytes` (64 MB), `max_depth` (32) and `thumbnail_gap_ms` (internal). A cap that is ever hit logs a clear warning
instead of silently dropping data.

### Advanced

| Setting | Default | What it does |
| --- | --- | --- |
| Save Strategy *(Advanced Settings)* | `full` | `full` writes the whole save each time. `delta` writes only what changed since the last full save (smaller writes; choose it for write size, not to shorten a save — see [Responsiveness](#responsiveness)). Full edition only; Lite always writes full saves. |
| World Save Consistency *(Advanced Settings)* | `validated` | `validated` re-checks every live entity at save time (safest); `optimized` trusts dirty flags and skips re-checking entities you have not announced — you must call `mark_dirty()` for every change. See [World persistence](#world-persistence). |
| Storage Mode (Full only; not registered in Lite) | This computer only (0) | Where saves live (cloud integration). See [Cloud and save location](#cloud-and-save-location). |
| Log Level *(Advanced Settings)* | Auto (0) | *Auto* is debug in the editor and quieter in exported games. Levels: Auto, Debug, Info, Warning, Error. |

Save and load timings are recorded for the most recent samples. Read them with `SaveManager.get_save_performance_report()` (in the Full edition they are also summarised in the Logs tab of the bottom panel; in Lite the debugger bridge is refused, so the Logs tab shows "not connected" and the code API is the way to read them). There is no setting to turn this on or off. Per-stage timings (duplicate scan, snapshot, encode, validate, worker serialise/write/verify, read, decode, restore, …) are in `SaveManager.get_stage_report()` — use it to see which stage of a save or load took the time in your game. Each operation also carries a `_summary` (frame/slice averages, total stage work, the adaptive budget range actually used, and backpressure defers). Figures are cumulative since creation or the last `SaveManager.reset_performance_report()`, so reset before looking at one operation. Synchronous load stages are under `load`, async load under `async_load`; stage times are wall time including frame yields and worker waits.

## Responsiveness

Savestead does not quote save or load times: what a save costs depends on
your world, your data and the player's hardware, so a number from another
machine would not describe your game. What the addon does instead is spread
work out where spreading helps, and give you the tools to look at your own
game (see the timing reports above).

- **Manual saves prepare synchronously.** `save_game()` and
  `save_game_async()` capture, encode and validate on the calling frame so
  they can report a definite result; serialisation, compression,
  encryption, signing, the skip-if-unchanged fingerprint and the disk write
  run on the background storage worker. `save_game_async()` buys certainty
  about the on-disk result, not a shorter frame.
- **Staged saves and autosaves spread the prepare.** `save_game_staged()`,
  the timer autosave and the level-entry autosave capture and encode in
  small slices across frames, then fingerprint, delta-encode, serialise and
  compress on a background worker; only the atomic file write, backups and
  checksum bookkeeping stay exactly as they are for a manual save. Slice
  budgets adapt every frame to the observed frame time, shrinking when
  gameplay is already overrunning and growing when frames are light;
  timer/level autosaves can defer whole frames under backpressure (bounded,
  so they still complete) instead of starving gameplay. One large entity or
  custom value is encoded, decoded and detached in slices across frames too.
  This is not a zero-hitch guarantee: a single `_save_data()`/`_load_data()`
  callback or custom validation rule still runs as one unit, and spreading
  work out does not shorten the total — a staged save takes longer in wall
  time than a synchronous one. What it buys is that no single frame carries
  the whole prepare.
- **Async load spreads the load.** `load_game_async()` chunks decode,
  restore and the other load phases across frames and reports progress, so a
  loading screen stays live. It does the same work as `load_game()` plus
  frame yields, so its total wall time is higher; use sync for the shortest
  total wait, async when the player should see progress.
- **Delta is about write size.** `save_strategy = delta` writes only what
  changed since the last full save, so the bytes written are smaller. Choose
  it when write size matters (cloud sync, storage that fills up, frequent
  writes), not to shorten a save. Full edition only; Lite always writes full
  saves.
- **Optimized is about trust.** `world_save_consistency = optimized` skips
  re-checking entities you have not announced with `mark_dirty()`. The trade
  is strict: a change you never announce may not be saved, which is why
  `validated` — re-checking every live entity — is the default.
- **Protection is not the place to save effort.** Capturing and serialising
  your world is the work a save has to do either way; leave encryption and
  signing on.

The bigger and heavier your world, the more a save or load has to capture,
encode and write, and the more it belongs behind a loading screen or on the
staged/autosave path rather than in a gameplay frame. To see where your own
game's time goes, use `SaveManager.get_stage_report()` and
`SaveManager.get_save_performance_report()` (also summarised in the Logs
tab in the Full edition) on the hardware you ship to.

---

## Nodes

All nodes are in the **Add Node** dialog under their own names. Nodes that need something specific show a yellow warning in the
editor until it is set up.

| Node | Use it for |
| --- | --- |
| `SaveAction` | Making any button (or signal) save, load, start, continue, delete or rename |
| `SaveSlot` | Showing one slot's info on a card of your own design |
| `SaveSlotList` | Building a list of slot cards for you |
| `SavePoint2D`, `SavePoint3D` | Places in a level where the player can save |
| `SaveTrigger` | Saving / loading / checkpointing on touch, key, timer or any signal |
| `SSSaveLiveValue`, `SSSaveButtonAction`, `SSSavePanelToggle` | No-code UI: a live value label, a button that runs one save action, a button that shows / hides a panel |
| `SaveProperties` | Remembering properties of any node |
| `SaveSpawned` | Remembering objects created while the game runs |
| `SaveOneShot` | Things that happen once (a picked-up item, an opened door) |
| `SaveFlagSetter`, `SaveFlagWatcher` | Setting story flags, and reacting to them |
| `SaveSettingControl` | Remembering the value of any option control |
| `SaveFolderButton` | Letting the player choose where saves are kept |

### SaveAction

Put a `SaveAction` under anything: a button, a timer, an area, a plain node. It runs when a signal fires and then reports the result.

Fields:
- **What To Do**: *Nothing (only show or hide)*, *Save the game*, *Continue (load the last save)*, *Load this slot*, *Start a new game in
  this slot*, *Load it if it exists or else start a new game*, *Delete this slot*, *Rename this slot*, *End the session*,
  *End the run (delete this save and go to the menu)*, *Reload the last save (try again)*. Fields that do not apply to the chosen
  action are hidden.
- **Slot Number**: the slot to use (`-1` = the slot being played, the default). It is not needed inside a slot card, where the card's slot is used. See
  [Slot IDs and slot 0](#slot-ids-and-slot-0).
- **Name Field**: for *Rename*, the `LineEdit` that holds the new name.
- **Save Even Away From Save Points**: lets *Save the game* work in *Save Points Only* mode.
- **Ask Before Doing It**: instead of acting at once, the node emits `confirm_requested`. Show your own "Are you sure?" window, and
  call `confirm()` on the node when the player says yes.
- **Run When**: a node and one of its signals. The default is the parent's `pressed`, which is right for any button. Pick another
  node and signal to start the action from something else.
- **Show / Hide Rules**: **Visible Only If** *A save exists* or *No save exists*, applied to **Node To Show / Hide** (the parent by
  default). **Otherwise** either hides it or, for buttons, disables it. This is how you make a Continue button appear only when there
  is something to continue.

Signals: `succeeded`, `failed(error)`, `done(ok)`, `confirm_requested`. Connect a sound or an animation to `succeeded`, and a
message to `failed` — every action reports its real result, including *End the run* when the save cannot be deleted. From code you can call `trigger()` yourself.

### SaveSlot

Goes inside one slot card. It reads a slot and fills your labels.

- **Slot Number**: which slot this card shows (`-1` = the slot being played, the default). A `SaveSlotList` sets it for you.
- **Show This Slot's Info In**: drag your own nodes into the fields: title, location, playtime, completion, date, summary and
  picture. They can be `Label`, `RichTextLabel`, a `Button`, or any node with a `text` property. The picture is any node with a
  `texture` property. Empty fields fall back to child nodes named `Title`, `Location`, `Playtime`, `Completion`, `Date`, `Summary`
  and `Thumbnail`.
- **Show Parts Depending On The Slot**: nodes shown only when the slot has a save, is empty, or is corrupted.
- **Wording**: the text for each state. Defaults are `Save {slot}`, `New Game` and `Corrupted save`. The play time, date and
  completion text can be changed with `{hours}`, `{minutes}`, `{year}`, `{percent}` and so on. A name the player gave the slot wins
  over the default title.

Signals: `refreshed(info)` when the slot is read again, and `state_changed(state)` with `empty`, `used` or `corrupted`. If your card
has an `AnimationPlayer`, give animations those same three names and wire them to `state_changed`.

`info` is a dictionary with `exists`, `corrupted`, `name`, `summary`, `location`, `playtime`, `completion`, `date` and `thumbnail`.

### SaveSlotList

Creates one card per slot, inside a container you provide.

- **Put The Cards Inside**: your container (`VBoxContainer`, `GridContainer`, any `Container`).
- **Card Design**: your card scene. It must contain a `SaveSlot` somewhere inside.
- **Number Of Slots**: `4` shows slots 1 to 4, even when they are empty. Slot numbers themselves have no ceiling, but one list shows at most 1,000 cards.
- **Custom Slot Numbers** *(advanced)*: exact numbers instead, for example `1` and `3`.
- **Also Show Other Saves**: also show saves that exist in other numbers on disk, such as slot 9.
- **Select First Card**: puts keyboard and gamepad focus on the first card when the list appears.

It rebuilds itself when saves change or when the list becomes visible, and emits `rebuilt(slot_numbers)`.

Typical setup:

```
SlotScreen (Control)
├── Cards (VBoxContainer)
└── SaveSlotList        Put The Cards Inside = Cards, Card Design = slot_card.tscn, Number Of Slots = 4

slot_card.tscn
└── Card (PanelContainer)
    ├── Title (Label)
    ├── Playtime (Label)
    ├── Picture (TextureRect)
    ├── SaveSlot
    └── SelectButton (Button)
        └── SaveAction  What To Do = Load it if it exists or else start a new game
```

Because the labels are named `Title`, `Playtime` and so on, you do not have to drag them into the `SaveSlot` fields.

**How a `SaveAction` finds its card's `SaveSlot`.** The `SaveSlotList`, the `SaveAction` and the Project Check all use one rule. First, a
`SaveSlot` that sits next to the action or next to one of its parents (the layout above). Otherwise, the single `SaveSlot` found anywhere
inside the nearest parent that has one, so a `SaveSlot` inside its own row or container still works. If that parent holds several
`SaveSlot`s (for example, a button placed between two cards), nothing is chosen and the action uses its own **Slot Number**. A button
outside a card made by a `SaveSlotList` never takes that card's slot.

### SavePoint2D and SavePoint3D

An `Area2D` or `Area3D` where the player can save. Give it a `CollisionShape` child, or nothing can ever trigger it.

- **Trigger**: *On Button* (the player presses a key while inside) or *On Enter* (saves the moment the player walks in).
- **Interact Action**: the Input Map action for *On Button*, `ui_accept` by default. Pick one from the list.
- **Save Behavior**: *Save Point (save only)* keeps the old checkpoint. *Checkpoint (save and update respawn)* stores this one.
  Checkpoint is the default.
- **Respawn Offset**: shifts the checkpoint position away from the node's own position.
- **Who Can Use**: the `player` group by default. Only bodies in that group can trigger the save point. Set it to `"*"` to
  let any body use it (a player, a vehicle, a companion — and an enemy, so think twice with *On Enter*). A scene that stored an empty value also means the `player` group. The editor warns about `"*"` and about a stored
  empty value; Project Check warns about both too.
- **Who Can Use Groups**: an optional list of groups. When it is non-empty it **replaces** Who Can Use entirely — a body in
  any one listed group can use the point, and `"*"` in Who Can Use does not override the list. Leave it empty to use the
  single Who Can Use value above.
- **Checkpoint Data**: a dictionary of your own data stored with the checkpoint. It comes back in `checkpoint_restored`.
- **Prompt**: optional node of your own ("Press E to save"). It is hidden at the start and shown only while an accepted body is inside.

Signals: `accepted_body_entered(body)`, `accepted_body_exited(body)` and `saved_here`. They fire for every body allowed by **Who Can Use**.
Call `save_here()` to trigger it from code. With *On Enter* and **Who Can Use** set to `"*"`, anything that touches the save
point saves (enemies and projectiles included), so keep the default `player` group when other bodies can walk in.

### SaveTrigger

Save, load or checkpoint on an event, with no area and no physics body required — the node the demo's checkpoint flag uses (the demo fox is a plain `Node2D`, so a `SavePoint2D` area could never fire there).

- **Trigger Mode**: *MANUAL* (connect any signal to `trigger()`, or call it from code), *INPUT_ACTION* (an Input Map action), *TIMER* (every **Interval Seconds**), or *BODY_ENTERED* (put it under an `Area2D`/`Area3D` you already have).
- **Trigger Action**: *SAVE*, *LOAD* or *CHECKPOINT*. **Slot** `-1` means the slot being played.
- **Checkpoint Position / Checkpoint Data**: where respawn should happen and your own dictionary, reported back through `checkpoint_restored` on load. Savestead moves nothing itself.
- **Limits**: **Cooldown Seconds**, **One Shot** and an optional condition, the same idea as SavePoint. A trigger is a developer-placed device, so *SAVE* works even in Save Points Only mode.
- **Who Can Use / Who Can Use Groups**: for *BODY_ENTERED*, which bodies count (the `player` group by default).

It emits `triggered(action, slot, err)`. Use `SaveAction` for menu buttons and slot operations (delete, rename, new game, confirm flow); use `SaveTrigger` for world events, timers, keys and checkpoints.

### SaveProperties

Add it as a child of any node, then list the properties to remember, for example `health`, `coins`, `visible`, `position:x`. The
node whose properties are saved is the parent unless you change **Target**.

It can save numbers, text, booleans, vectors, colors, arrays, dictionaries and resources. It cannot save nodes: save an id or a path.

To add a property, click **Add Element** in the **Properties** list, then click the new empty row: a dropdown offers the target node's whole property names to choose from — Transform, script variables and Node properties — so you do not have to type names by hand. The dropdown lists whole names only: a single component such as `position:x` is typed by hand into the row (it is still saved and loaded exactly like a picked name). Picking is undoable like any other edit.

One SaveProperties can cover a small subtree: the dropdown also lists the target's children (up to 3 levels deep, 500 entries) as whole names, so you can pick a child's property — for example `Weapon/position`, or type `Weapon/position:x` by hand — instead of adding a second SaveProperties on the child. Do not list the same property in two SaveProperties: it is saved twice and the last one loaded wins.

- **Save Id**: optional stable name. Without it the node path is used.
- **UUID**: the permanent identity of this data. It is filled in for you as soon as the node is in the scene you are editing, and
  an existing UUID is never replaced. See [World persistence](#world-persistence).
- **Global Scope**: on means the same data in every level (player health, coins). Off ties it to this scene. Global scope needs a
  unique Save Id.

In debug builds, a misspelled property name is reported instead of silently saving nothing.

### SaveSpawned

For things created while the game runs: enemies, dropped items, placed blocks, projectiles you want to keep.

1. Add `SaveSpawned` as a **direct child of the root node** of the scene you spawn (for example `Enemy.tscn > Enemy > SaveSpawned`).
2. List the properties to remember. `global_position` is there by default.
3. Save and load. The objects are created again in the same level with their saved values.

An object removed with `queue_free()` is forgotten automatically. If you hide it some other way, call `forget()`, or set **Forget On
Signal** to a signal of the parent such as `died`. Spawned scenes obey the scene allowlist (see [Security](#security)).

### SaveOneShot

Makes its parent a thing that happens once: a collected item, a defeated boss, an opened door. After saving and loading, it stays
gone or changed.

- **Flag Id**: the name of the flag it uses. Empty means a unique name made from the scene and node path.
- **Action**: what happens to the parent when the flag is already set: *Free Parent*, *Hide Parent* or *Disable Parent*.
- **Parent Signal**: a signal of the parent that marks it done, such as `died`. Leave it empty to call `mark()` yourself.
- **Apply Action On Mark**: also apply the action at the moment it is marked.
- **Also Set Flags**: extra flags to set, for example `has_double_jump`.

### SaveFlagSetter and SaveFlagWatcher

A flag is a named value saved with the slot. `SaveFlagSetter` writes one and `SaveFlagWatcher` reacts to one. Neither needs code.

`SaveFlagSetter` fields: **Flag**, **Value**, **Add To Counter** (if not 0, the flag is a counter and this amount is added, for keys or
deaths), **Parent Signal** (what triggers it, such as `body_entered` or `pressed`), **Only Once**, and **Shared**. With *Shared* on,
the flag is kept for all slots, which is right for unlocked levels and achievements. You can also connect any signal to `apply()`.
With **Only Once** on, the setter fires at most once per save slot (or once globally when *Shared* is on), across sessions and
loads — per setter, not per flag: two setters sharing one flag (e.g. three key pedestals sharing the `keys` counter) each fire once. The state is stored in the save itself under the internal key `"_once_flags"`. Starting a new game (`new_game`) clears it,
so a fresh run can fire the setter again.

`SaveFlagWatcher` fields: **Flag**, **Source** (this slot, or the shared data), **At Least** (0 means just set; above 0 means the
counter must reach that number), **When Met** and **When Not Met**. The actions are *Nothing*, *Show*, *Hide*, *Enable*,
*Disable* or *Free* the parent. It emits `condition_changed(met)`.

Examples: a door that opens when `boss_dead` is set, or a wall that disappears when `keys` is at least 3.

### SaveSettingControl

Remembers the value of one control in your options menu. The choice is shared by all slots, saved automatically and put back in the
control the next time the game starts. It only stores the value: it never changes volume, screen mode or language by itself, so your
game stays in charge of what an option does.

Add it as a child of a `Slider`, `SpinBox`, `CheckBox` (or any toggle button), `OptionButton`, `TabBar`, `LineEdit`, `TextEdit` or
`ColorPickerButton`. Read the value with `SaveManager.get_user_setting("key")`, or connect its `value_changed(key, value)` signal and
apply it your way. From code, `get_value()` and `set_value()` work on the node. **Key** is the name the choice is saved under (empty =
the name of the control). The *First time* fields set what the control shows before the player chose anything.

```gdscript
func _ready() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(SaveManager.get_user_setting("MasterVolume", 1.0)))

func _on_master_volume_value_changed(key: String, value: Variant) -> void:   # SaveSettingControl.value_changed
	AudioServer.set_bus_volume_db(0, linear_to_db(float(value)))
```

For a custom widget, use the same storage without the node: `SaveManager.set_user_setting("language", locale)` and
`SaveManager.get_user_setting("language", "en")`. `set_user_setting()` returns `OK` only when the value was persisted; a refused key/value or a failed write returns an `Error` and stores nothing, and `SaveSettingControl` then puts the control back to the stored value instead of announcing a setting that would revert on the next start.

### SaveFolderButton

A `Button` that lets the player choose a folder for their saves, for example one synced by OneDrive, Dropbox, iCloud Drive or Google
Drive. It is meant for **Storage Mode** *Player's own cloud folder* (that mode suggests the cloud folder at startup), but the folder choice itself works in any mode. It hides itself on web and phones. Existing saves are copied
into the new folder, and nothing there is overwritten. Tick **Reset Instead** to make it return to the normal folder instead of choosing one.
Other fields: **Dialog Title**, **Copy Existing Saves**, **Show Folder In Tooltip**.

---

## Recipes

Each recipe says which nodes or calls to use. Combine them freely.

### Main menu with Continue and a slot screen

Use the layout from [Start here](#the-smallest-working-menu) for New Game and Continue. For a slot screen, build a `SaveSlotList` with
a card scene (see [SaveSlotList](#saveslotlist)). Inside the card, a `SaveAction` set to *Load it if it exists or else start a new
game* handles both an empty slot and a used one. Add a second button with a `SaveAction` set to *Delete this slot*. If you want an
"Are you sure?" first, tick **Ask Before Doing It**, open your own dialog on `confirm_requested`, and call `confirm()` on *Yes*.

### Pause menu

Use **Anywhere** save mode. In the pause menu add a button with a `SaveAction` set to *Save the game* (leave the slot at -1 to save the
slot being played), another set to *End the session* (connect its `succeeded` signal to your own change to the main menu). Connect `SaveManager.saved` to your own "Game Saved" message. With **Save
Points Only** mode the pause menu cannot save unless you tick *Save Even Away From Save Points* on that `SaveAction`.

The ready-made `SSPauseMenu` in `examples/ui/` toggles with the built-in **`ui_cancel`** action (Esc by default) — there is no
`pause_game` action in a fresh project. Its example code that checks `pause_game` assumes you created that action yourself in
**Project > Project Settings > Input Map**; if you have not, use `ui_cancel` (or create `pause_game` and point the menu's
`pause_action` at it).

### Save points and checkpoints

Drop `SavePoint2D` or `SavePoint3D` into a level and give it a `CollisionShape`. Choose **Save Behavior**: *Checkpoint* if dying
should return the player here, *Save Point* if dying should return to the last checkpoint and this only records progress. Use
**Trigger = On Enter** for automatic checkpoints, and **On Button** with a **Prompt** for "Press E to save".

### Levels loaded inside a container (additive scenes)

If your game keeps one main scene and loads its levels or chunks inside a node, tell Savestead once:

```gdscript
func _ready() -> void:
	SaveManager.watch_scene_container($Levels)
```

Every level added to that node is registered as soon as it is ready (including a level whose own root node is persistent), and the
levels already inside are registered at once. Registering the same level twice does nothing. When a level is removed, the state of
its persistent nodes is kept automatically. Without a container, you can call `SaveManager.scene_ready(level_root)` yourself.
`unwatch_scene_container($Levels)` stops watching. To load into this kind of game, run `load_game(slot, false)`: the running scene
must be the scene the slot was saved in, otherwise it returns `ERR_UNAVAILABLE` and changes nothing.

### Autosave and quick save

Turn on *Autosave Seconds* for a timer and *Autosave On Level* to save as each level loads. Set **Save Mode** to *Anywhere* and turn
pick Input Map actions under *Quick Save Action* and *Quick Load Action*. Connect `SaveManager.saved` to your own message or
animation to tell the player when it happened.

### Options menu

Build the controls you want (a slider, a checkbox, a dropdown) and add a `SaveSettingControl` under each one. Apply the values your
own way (see [SaveSettingControl](#savesettingcontrol)). Show the save folder with a label: `label.text = SaveManager.get_save_folder()`.

### Level select and unlocks

Unlocks should survive New Game, so store them in shared data. Put a `SaveFlagSetter` at the end of a level with **Shared** on, or
write it in code. Read it when you build the screen:

```gdscript
SaveManager.set_global("level_3_unlocked", true)        # when the level is finished
SaveManager.unlock("hard_mode")                         # same idea for named unlockables

if SaveManager.get_global("level_3_unlocked", false):   # when drawing the level select
	level_3_button.disabled = false
if SaveManager.is_unlocked("hard_mode"):
	hard_mode_button.show()
```

A `SaveFlagWatcher` with **Source = Shared all slots** can show or hide a button or a door by itself.

### Roguelike and "try again"

Turn on **Consume On Load**, so a save can be loaded only once. When the run ends, use a `SaveAction` set to *End the run*. It deletes
the save of the slot being played and ends the session; then change to your menu scene in a handler for `session_ended`. In code that
is `SaveManager.end_run()`. For a "Try again" after dying, use *Reload the last save* or `SaveManager.reload_last_save()`.

### Inventory, quests and anything of your own

Savestead does not know your game's data, so give it to Savestead when it is about to save:

```gdscript
func _ready() -> void:
	SaveManager.about_to_save.connect(_on_about_to_save)
	SaveManager.loaded.connect(_on_loaded)

func _on_about_to_save() -> void:
	SaveManager.set_custom("inventory", inventory.to_dictionary())
	SaveManager.set_slot_summary("Level %d - %d gold" % [level, gold])   # the line on the slot card

func _on_loaded(_slot: int) -> void:
	inventory.from_dictionary(SaveManager.get_custom("inventory", {}))
```

For objects in the world (a chest, an enemy, a door), prefer `SaveProperties`, `SaveSpawned` or `_save_data()` / `_load_data()` (see
[World persistence](#world-persistence)). Your game defines its own data layout and its own migrations.

### A "save before the boss" button, and restoring older versions

```gdscript
SaveManager.copy_slot(SaveManager.current_slot, 9)           # keep a copy in slot 9

for backup in SaveManager.get_backups(1):                    # [{index = 1 (newest), time = unix time}, ...]
	print(backup.index, " ", SaveManager.format_date(backup.time))
SaveManager.restore_backup(1, 1)                             # put the newest backup back as slot 1
```

### Several players on one computer

```gdscript
var profile = SaveManager.create_profile("Sara")
SaveManager.set_active_profile(profile.id)
```

After that, every slot call works on that profile's own saves. `list_profiles()`, `rename_profile()` and `delete_profile()` are
there for your profile screen. Shared data (`set_global`) stays common to all profiles.

### Co-op and companions

Savestead does not move players. Every character (the players, a companion, an ally) restores its own saved state and position
through a `SaveProperties` node or a `_save_data()` / `_load_data()` pair. Give each one the properties it needs: health, items,
transform. Use `checkpoint_restored(position, data)` when a checkpoint should decide where each of them continues.

### Reacting to saves without writing signal code

```gdscript
SaveManager.events.on("saved", func(slot): print("saved slot ", slot))
SaveManager.events.once("loaded", func(slot): print("first load of this run: ", slot))
```

---

## Code reference

Everything below is on the `SaveManager` autoload. Functions marked *await* take time (they change scenes) and should be awaited.

### Starting, saving and loading

| Call | What it does |
| --- | --- |
| `new_game(slot) -> Error` | Resets the session and makes the slot the one being played. Does not change the scene and does not write the file (the first save does). Emits `new_game_started(slot)`. |
| `load_game(slot, change_scene = true) -> Error` *(await)* | Loads a slot: changes to its scene (unless `change_scene` is false), restores the world and emits `checkpoint_restored` when the save has a checkpoint. With `change_scene = false` the running scene must be the saved one, or it returns `ERR_UNAVAILABLE` and changes nothing. |
| `watch_scene_container(node)`, `unwatch_scene_container(node)`, `scene_ready(root)` | Register levels loaded inside a container node (see the recipe on additive scenes). |
| `continue_game() -> Error` *(await)* | Loads the most recently saved slot. Returns `ERR_FILE_NOT_FOUND` when there is none. |
| `save_game(slot = -1, extra = {}, force = false, respawn_position = null, preserve_respawn = false, respawn_data = {}) -> Error` | Saves. `-1` means the slot being played. `force` saves even in *Save Points Only* mode. |
| `save_current_state()` | Saves without changing the stored checkpoint. |
| `save_at_point(position = null, data = {})` | Saves and stores a checkpoint: a position (a `Vector2`, a `Vector3` or `null`), a dictionary of your own data, or both. |
| `reload_last_save()` *(await)* | Loads the last save of the slot being played ("try again"). |
| `end_run()` | Deletes the save of the slot being played and ends the session (for roguelikes). Returns an `Error`: a failed delete is reported, never hidden behind success. |
| `end_session()` | Ends the session without saving or deleting anything and emits `session_ended`. Your game then shows its menu. |
| `schedule_save(slot = -1, delay = 0.0, priority = 0, reason = "manual")` | Queues a save for the current session. The save runs exactly when its due time arrives; a far-future scheduled save is never pulled forward by autosave ticks, and `set_autosave()` never defers it. A session boundary (`new_game()` / a successful `load_game()` / `end_session()` / profile or save-folder switch) drops the job instead of letting it write the next session's data into the old slot; a load that fails restores the old session and its scheduled jobs with it. A file operation that replaces the target slot (copy/import/restore/resolve/sync/delete) cancels the job only once it succeeds; a failed operation — or a cloud sync/refresh that replaced no file — keeps it. Scheduling a slot this edition refuses (in Lite, past its one slot) returns -1. |
| `set_autosave(seconds)` | Changes the autosave timer while the game runs. |
| `current_slot`, `playtime`, `session_active` | The slot being played, the play time in seconds, and whether a game is running. |

Saving and loading return an `Error`. There are no sync/async modes: every save writes in the background. **`OK` from `save_game()`
only means the save was accepted and queued for a background write** — the slot becomes current and the `saved` signal fires only once the write
actually finishes. If the background write fails, nothing is published and `save_failed` fires instead. Use `await save_game_async()` when you need
the real on-disk result (see [Saving: fire-and-forget vs awaitable](#saving-fire-and-forget-vs-awaitable)). For loads, `OK` means the load worked.
Common results are `ERR_INVALID_PARAMETER` (bad slot number), `ERR_UNCONFIGURED` (missing protection keys, or no slot to save to), `ERR_BUSY`
(another load is in progress), `ERR_UNAVAILABLE` (the running scene is not the saved one), and `ERR_FILE_NOT_FOUND`.

### Flags and counters (saved with the slot)

| Call | What it does |
| --- | --- |
| `set_flag(flag, value = true) -> Error` | Sets a flag. Any saveable value works. Returns `ERR_INVALID_DATA` and stores nothing if the value cannot be saved (a Node, another Object, a Callable). |
| `get_flag(flag, default = false)` | Reads a flag. |
| `has_flag(flag)` | True if the flag exists. |
| `add_to_counter(flag, amount = 1)` | Adds to a counter and returns the new value. A non-numeric value (for example the text `"abc"`) is treated as 0 and logs a warning. |

### Shared data (all slots, survives New Game)

| Call | What it does |
| --- | --- |
| `set_global(key, value) -> Error`, `get_global(key, default = null)` | Store and read a shared value. `set_global` returns `ERR_INVALID_DATA` and stores nothing for an unsavable value. |
| `has_global(key)`, `erase_global(key) -> Error` | Check and remove (`ERR_FILE_NOT_FOUND` when the key did not exist). |
| `add_to_global_counter(key, amount = 1)` | A shared counter. |
| `unlock(id) -> Error`, `is_unlocked(id)`, `get_unlocked()` | Named unlockables (`unlock` returns the refusal for an invalid id). |
| `save_global()`, `delete_global()` | Write shared data now (it also saves by itself), or erase all of it (`delete_global()` returns an `Error`; on failure the data is kept so you can retry). |

### Your own data in a slot

| Call | What it does |
| --- | --- |
| `set_custom(key, value) -> Error`, `get_custom(key, default = null)` | Any data of yours, saved with the slot. `set_custom` returns `ERR_INVALID_DATA` and stores nothing for an unsavable value. |
| `set_slot_summary(text)` | The line shown on the slot card. Set it before saving, for example in `about_to_save`. |

### Live editing while the game runs (the Live tab)

While the game runs in the editor, open the **Live** tab to edit the running game's save values
directly: pick a value, change it, and the change lands in the live session — with undo, and a review list of exactly what will be saved.
Nothing is written to disk until you press **Save to disk**, which runs the normal `save_game()` path (checksums, encryption and backups
all still apply). Turn on **Flags only** to see just the flags — the flags-only view. If the game stops with unsaved changes, the
review list is frozen and labelled as lost — it is never sent to a new session. The Save Inspector tab is for save files on disk instead.

The same API is available from code, on the `SaveManager` autoload:

| Call | What it does |
| --- | --- |
| `get_live_data()` | A deep copy of the live session data: `{"custom", "flags", "playtime"}`. Mutating it never touches live state. |
| `get_live_value(path)`, `list_live_keys(prefix = "")` | Read one value by dotted path (`"flags.boss_dead"`, `"custom.player.coins"`, `"playtime"`), or list every path under a prefix. |
| `set_live_value(path, value) -> Error` | Write one live value by dotted path. Intermediate dictionaries are created as needed. Marks the session dirty and emits `live_data_changed(path, value)`; does NOT write to disk. Returns `ERR_INVALID_DATA` for an unsavable value. |
| `live_data_changed(path, value)` | Signal emitted on every live edit. |

### Slots

| Call | What it does |
| --- | --- |
| `has_save(slot)` | True if the slot has a save. |
| `get_slot_info(slot)` | A dictionary: `exists`, `corrupted`, `name`, `summary`, `location`, `playtime`, `completion`, `date`, `thumbnail`. |
| `list_slots(fixed_slot_ids = [])`, `get_slot_ids(fixed_slot_ids = [])`, `get_discovered_slot_ids()` | The slots that exist, optionally together with numbers you always want. |
| `get_last_slot()` | The most recently saved slot, or -1. |
| `delete_slot(slot)` | Moves a slot to the trash (recoverable with `restore_from_trash()`); `delete_slot_permanently(slot)` destroys it. Both return an `Error`: `OK` only when the files really left the saves folder. If the move/removal fails, you get the error, no `slot_deleted` signal fires, and the slot name, save and any pending scheduled/staged save stay put so you can retry. Deleting the live slot ends its session; deleting it before its first save file exists returns `OK` with the session ended. |
| `copy_slot(from_slot, to_slot)` | Copies a slot: the slot file, its thumbnail, its name and its rotating backups. If a source backup is corrupt the copy is refused before the destination is touched, and every stale destination companion (extra backups, delta, thumbnails in every extension) is removed and verified gone before success is reported. |
| `get_slot_name(slot)`, `set_slot_name(slot, text) -> Error` | The name the player gave the slot (up to 24 characters). `OK` only when the name actually persisted. |
| `format_date(unix_time, wording, local_time = false, utc_bias_minutes = null)`, `format_playtime(seconds)` | Text for your own labels. `format_date()` shows **UTC by default**; pass `local_time = true` for the player's local time (with the save's stored `utc_bias_minutes` from `get_slot_info()` for an exact result across a daylight-saving change). This is the opposite default from the ready-made menus and `get_slot_info()["date"]`, which show local time by default. |
| `thumbnail_provider`, `slot_name_max_length` | Properties: `thumbnail_provider = func(slot): return my_image` gives the slot picture yourself (HUD hidden, a render, a fixed image). `slot_name_max_length` (24) is the longest name a player can type. |
| `capture_thumbnail_frame()`, `is_thumbnail_menu_open()`, `set_thumbnail_menu_open(open)`, `clear_thumbnail_cache()` | Thumbnails show gameplay, not menus. A menu counts as covering when it is in the `savestead_thumbnail_menu` group (the ready-made menus and the demo join it themselves — add your own menu root to the group), when you call `set_thumbnail_menu_open(true)`, or automatically: a visible full-screen mouse-blocking Control with a dim/background (or, while paused, several buttons). While a menu covers the screen, saves use the cached gameplay frame, refreshed every `thumbnail_cache_interval_sec` seconds (default 10.0, at most once a minute within the same scene, 0 = off) while no menu is open; `capture_thumbnail_frame()` refreshes it on demand, e.g. right before opening your menu. With no cached frame the slot keeps its previous thumbnail instead of gaining a picture of a menu. `thumbnail_menu_detection = false` turns the automatic detection off (group and override keep working). |

### Backups and health

| Call | What it does |
| --- | --- |
| `get_backups(slot)` | The older copies kept for a slot. |
| `restore_backup(slot, index = 1)` | Puts an older copy back. `1` is the newest. Returns an `Error`: a stale delta sidecar or thumbnail that cannot be removed is reported, not hidden. |
| `verify_save(slot)` | Checks the main save file without falling back to a backup. |
| `get_save_health(slot)`, `get_recovery_report()` | Compact diagnostics for a menu or a log. `get_save_health` returns `{"exists", "valid", "tampered", "backups", "recovery_events"}`; `tampered` is verified fresh for the slot asked about, and `recovery_events` is the session's whole recovery log (any slot), not this slot's status. |
| `recover_saves()` | Completes or rolls back writes left unfinished by a crash. |
| `prewarm()` | Warms the first-save path (provider, serializer, filename patterns) without writing anything. Called automatically after startup; call it yourself during a loading screen if you prefer. |

A load of a corrupted main file does not fail outright when a healthy backup exists: Savestead transparently restores from the
backup and the load succeeds (emitting `tamper_detected`). Use `verify_save(slot)` when you need to know whether the main file
itself is intact, without the backup fallback. A custom validation rule that rejects a save emits `validation_failed`, not
`tamper_detected` — a rejected game rule is not file tampering.

### Profiles

`create_profile(name)`, `list_profiles()`, `get_active_profile()`, `get_active_profile_id()`, `set_active_profile(id)`,
`rename_profile(id, name)`, `delete_profile(id)`, `purge_profile_files(id)`. Switching the active profile keeps the current
scene's registered nodes working (saving and loading continue in the same scene). `rename_profile` rejects a blank name and a
name already used by another profile (case-insensitive). The default profile cannot be deleted, and the
code API refuses the active profile too — switch first in code. (The Save Inspector and the ready-made
profile menu do that switch for you: deleting the profile you are standing on moves you to another
profile by itself, and Delete is disabled only when no other profile exists.) `delete_profile` removes the profile from the list and **keeps its save files**;
`purge_profile_files` deletes the folder and refuses the active and default profiles, like `delete_profile` does. If you
want the files gone too, call `purge_profile_files(id)` **before** `delete_profile(id)`: purge refuses unknown ids, so
after deletion the files can no longer be purged by id. A `global_scope` save id is shared across all scenes: using the same global id in two scenes makes the
two nodes overwrite each other, and Project Check reports it as an error.

### Player options

| Call | What it does |
| --- | --- |
| `set_user_setting(key, value) -> Error`, `get_user_setting(key, default = null)` | Options shared by all slots, restored on every start. `OK` only when persisted. |

### Files and cloud

`get_save_folder()`, `get_save_files()`, `set_save_folder(path, copy_existing = true)`, `reset_save_folder()`,
`refresh_from_cloud() -> Error`, `compare_slot_with_file(slot, other_path)`, `resolve_sync_conflict(slot, other_path, keep)`,
`sync_slot(slot)`. `sync_slot()` pulls the freshest cloud copy of one slot on demand (and pushes a newer local one) — it is the one
manager call that moves cloud bytes; plain reads (`get_slot_info`, `verify_save`) never sync.
`get_save_files()` also lists `user://settings.save` when it exists, so cloud sync does not lose the player's options.
`resolve_sync_conflict()` validates the winning save against the game's rules (built-in and custom) before writing it.
`set_save_folder(path, copy_existing = true)` refuses with `ERR_ALREADY_EXISTS` — copying nothing — when the chosen folder already holds a different save under the same name, so the player's current saves never silently appear reverted; identical files are fine. The same refusal protects a live session with `copy_existing = false` (and `reset_save_folder()`): if the destination folder already holds a different save in the slot being played, switching would let the next autosave silently overwrite it, so the switch is refused until `end_session()` — then switch and load that save. An empty destination, or one holding byte-identical files, switches during a session as before. Choosing the folder already in use (however the path is spelled), or `reset_save_folder()` while already on the default folder, is a no-op that keeps pending scheduled/staged saves. With `copy_existing = true` the whole save tree copies — every profile's saves and the Trash, not only the active profile's folder. Exports (`.ssave`, readable JSON, diagnostics, key backup/export) refuse targets inside the saves data, the project itself, or Savestead's own `user://` files (device id, sync records, UUID registry, panel/wizard/key/game-settings files) however the path is spelled, including through a symlinked folder; the same refusal covers caller-chosen game/panel-settings and wizard-flag paths, and a save folder spelled as the absolute project path. Choosing a save folder inside the existing save tree (for example inside the Trash or a profile folder), or one whose copy destination contains links below the chosen root, is refused the same way. A planted hard link at an export or staging path is unlinked, never written through, so it cannot destroy the save it aliases. Slot/thumbnail/global name templates that would render the same file — companion files (delta, backups) and other slot numbers included — or a name Savestead owns in the saves root (the key-migration manifest included) are refused, as is a folder-cloud mirror pointed anywhere inside the saves root. Deleting or trashing a slot removes/moves its key-migration stages, quarantine and staged-copy leftovers, out-of-range backups and the first backup's own companions (`.bak.tmp`, `.bak.delta`, `.bak.restore.previous`; stage/old/rotate/convert/checksum/delta companions included, and unique leftovers carrying a backup tail or a second quarantine stamp, companions of companions at any depth (`.bak.delta.tmp`, `.tmp.tmp`, `.stage.tmp`), case-variant companion names, single-stamp unique leftovers (`.quarantine_111`), repeated `.previous` / `.copy` tails, extra stamp groups (`.quarantine_1_2_3`) and stamp-less markers (`.savestead_tmp`, `.quarantine`, `.rotate`)) with it, replacing a slot (copy, import, resolving a sync conflict to the other copy, restoring a backup, or downloading it from the cloud) retires the previous occupant's such leftovers and its main-file staging copies (`.stage`, `.cloud_stage`, `.convert`, `.restore`) instead of leaving a full copy of the replaced save beside the new one, a folder copy refuses when two source names collide once case is folded, restoring from the Trash and a no-overwrite import refuse while any live file of the slot remains, and a folder copy refuses when the destination already holds a stale companion of a save being copied or sits inside the saves folder itself or contains it (the `user://` root included), and caller-chosen write destinations (folder copy, export, share, cloud folder, key backup) must be `user://` or absolute paths — a relative target, which would resolve against the project folder, is refused; folder copies carry thumbnails (empty ones and their companions included) and deep delta companions whatever the thumbnail template, and Trash entries whole. The `user://` root itself is refused as a save folder, Savestead's own `user://` file names and the `_unverified_*` key-quarantine folder are reserved names, and caller-chosen settings paths refuse the chosen save folder too. That refusal covers every companion of Savestead's own `user://` files (`settings.save.bak2`, `.delta`, `.quarantine_1_2`, `.restore.previous` included), and the same `user://`-or-absolute rule covers panel-settings and wizard-flag destinations, import and key-restore sources, and cloud upload/download paths. A slot-name template or global name that itself ends in a companion tail (`hero_%d.tmp`, `hero.stage`) is refused, as are `set_global()` / `erase_global()` on Savestead's own `_slot_names` / `_unlocked` shared entries, and `register_save_section()` on the envelope's own `sync` / `data` / `__ss_sections` keys. Panel-settings and wizard-probe reads refuse relative paths the same way their writes do, a folder copy or chosen save folder inside the share scratch (or exports/settings/UUID) folder is refused, as is any export, key backup/export, panel/game-settings or wizard-flag write, share export or folder-cloud mirror parked inside the share scratch folder (the next share export/import deletes `slot_<n>.ssave` / `import.ssave` there), and cloud sync judges primary saves by the configured name templates — a custom-extension template (`hero_%d.dat`, `shared.dat`) uploads, downloads and pulls like `.sav`, while non-save bookkeeping (`profiles.json`, `settings.save`) never syncs. Direct `SaveTransfer.export_slot()` calls refuse the share scratch folder the same way (only the manager/share internal staging may write there), key/panel/game-settings and wizard writes refuse the regenerable export names directly inside `user://savestead_exports/` (`slot_<n>.ssave`, `slot_<n>_readable.json` and the global/backup variants — the next share or readable export overwrites them; a unique name in that folder stays usable), exports refuse the readable-export names there, the panel readable-export folder setting refuses the share scratch folder, and `set_save_folder()` refuses a folder that contains the current save tree (its parent), which would leave the old tree inside the new save folder as a second copy delete/trash never look at. The readable-export names are regenerable in a custom panel export folder too (not only the default), an export parked under another slot's `slot_<n>.ssave` name in the exports folder is refused, a folder copy or folder-cloud mirror pointed exactly at Savestead's own exports/settings/UUID folders or at the panel export folder is refused, the panel export-folder setting falls back when it names the settings/UUID folder or a folder inside the chosen save folder, and `set_save_folder()` refuses the panel export folder itself or a folder containing it. A folder copy or folder-cloud mirror into another corner of a save tree — a sibling profile's folder or the Trash, in the default root or the chosen folder while a different profile/folder is active — is refused the same way, instead of parking the copy where a profile purge or emptying the Trash deletes it. Scheme spellings that are not the exact lowercase `user://` / `res://` (`USER://...`, `user:/...`) are refused the same way instead of resolving against the project folder, the readable-export names stay regenerable when the panel export folder is nested inside the default exports folder, panel diagnostic/readable exports refuse the chosen folder's corners too, and a cloud download destination or upload source in a save-tree corner, the share scratch or one of Savestead's own/panel folders is refused instead of parking or overwriting the live save's cloud copy.
See [Cloud and save location](#cloud-and-save-location).

### Signals

| Signal | When |
| --- | --- |
| `about_to_save()` | Just before a save is written. Put your data in with `set_custom()` here. |
| `saved(slot)`, `loaded(slot)` | After a save or a load. |
| `save_failed(slot, error)` | A save could not be written. |
| `new_game_started(slot)`, `slot_deleted(slot)`, `slot_renamed(slot)` | After those actions. |
| `flag_changed(flag, value)`, `global_changed(key, value)`, `user_setting_changed(key, value)` | When that data changes. |
| `tamper_detected(slot)` | A save failed its signature check. |
| `validation_failed(slot, errors)`, `migration_applied(applied)` | A load was rejected by a validation rule, or migrations ran. |
| `files_changed()` | Save files changed (hand them to your cloud code). |
| `sync_conflict(slot, other_path)` | The same slot changed on two devices. |
| `steam_sync_failed(path, error, reason)`, `steam_sync_conflict(path, verdict)` | A Steam cloud sync failed or conflicted (experimental Steam mode). |
| `live_data_changed(path, value)` | A live edit changed a save value while the game runs. |
| `save_folder_changed(path)` | The save folder moved. |
| `profile_added`, `profile_removed`, `profile_renamed`, `active_profile_changed` | Profile changes. |
| `load_phase_changed(phase)` | Progress through a load (see load steps below). |
| `save_skipped(slot)` | An autosave found nothing changed since the last write and skipped writing. |
| `save_progress(phase, fraction, done, total)`, `load_progress(phase, fraction, current, done, total)` | Staged-save / async-load progress for a loading screen. |
| `checkpoint_restored(position, data)` | A checkpoint save loaded; put the player back at `position`. |
| `duplicate_uuid_fixed(old_uuid, new_uuid, node_path)` | A duplicated node UUID was re-keyed (see Identity). |
| `session_ended()` | The session ended (quit to menu, death, end of run). |

### Extending Savestead

| Call | What it does |
| --- | --- |
| `register_migration(from_version, fn)` and `migrate_rename_*` | See [Migrations](#migrations). |
| `migrate_all_slots(apply = false)`, `migrate_global()` | Bulk-migrate every slot / the shared data file, with a dry-run report first. See [Migrations](#migrations). |
| `add_validation_rule(name, fn, severity = "error")` | Your own check on a save. `fn(data)` returns an empty string when fine, or a message. `"error"` rejects the load, `"warning"` only logs. |
| `add_load_step(phase, id, callback, depends_on = [])` | Your own step in the load pipeline. Phases: `prepare`, `build_world`, `restore_data`, `resolve_references`, `finalize`. |
| `register_resource_type(script)`, `restrict_scenes_to(prefixes)` | The allowlists described in [Security](#security). |
| `register_serialization_provider(provider)`, `set_serialization_provider(id)` | A custom save format. |
| `save_validator`, `cloud_pull` | Callable properties for server checks and cloud downloads. |

**What can be saved.** Numbers, text, booleans, vectors, colors, arrays (typed too), dictionaries (nested, any key type, typed
`Dictionary[K, V]` too), and Resources (custom Resource scripts must be registered, see Security). Nodes cannot be saved: save an id
or a path.

---

## Using Savestead from C#

Savestead is written in GDScript and works in a C# project through Godot's cross-language calls. `SaveManager` is an autoload, so:

```csharp
var save = GetNode("/root/SaveManager");
save.Call("new_game", 1);
save.Call("set_flag", "boss_dead", true);
var err = (Error)(long)save.Call("save_game");
save.Connect("saved", Callable.From((int slot) => GD.Print("saved ", slot)));
```

`await` on a GDScript coroutine is not available from C#: for `load_game` and `continue_game`, connect to the `loaded` signal (or
call `load_game(slot, false)` and change the scene yourself). Nodes such as `SaveProperties` and `SavePoint2D` work in the editor and
need no code. A typed C# wrapper **is** included: `csharp/Savestead.cs` forwards the core API to the autoload with typed
methods and C# signals (see `csharp/README-CSHARP.md`). The wrapper was verified to compile with dotnet 8.0.428 + Godot.NET.Sdk 4.7.2 (0 errors, 0 warnings) and to run inside a real Godot .NET 4.7.2 project (headless, 27/27 runtime checks pass, 2026-12-06), and in a real exported .NET game (headless, 70/70 runtime checks pass, 2026-12-08); the wrapper was rebuilt with dotnet on 2026-12-16 (Godot.NET.Sdk 4.7.2, 0 errors, 0 warnings; runtime verification remains the 2026-12-08 probe), so the `Call(...)` fallback above is a fallback, not the only tested path.

---

## World persistence

Savestead can remember the state of every persistent object in your world (enemies, doors, pickups, spawned objects), group them by
region, and restore them when the player loads.

There are three ways to make an object persistent:

- Add a **`SaveProperties`** child and list the properties to remember.
- Add **`SaveSpawned`** to a scene that is created while the game runs.
- Give the node your own `_save_data() -> Dictionary` and `_load_data(data: Dictionary)`, and put it in the `persistent` group (with
  *Auto Register Persistent* on it is registered for you), or call `SaveManager.register(node)`.

Every persistent node needs a unique id, a UUID. `SaveProperties` has a `uuid` field that is filled in for you as soon as the node is
in the scene you are editing (save the scene to keep it). A UUID that is already there is never replaced on the original node. If you copy a node, the copy is detected and given a new UUID automatically (the original keeps its UUID and saved data); save the scene to keep the fix. For scenes you do not open, use
**Project > Tools > Savestead > Generate missing UUIDs** to give ids to all the nodes at once (scenes are backed up before they are
changed). A node without a valid UUID is not registered, and Savestead logs an error that names it.

**Savestead does not write missing UUIDs by itself on startup.** When the project opens in the editor, the startup scan is
read-only: missing UUIDs are reported as a warning pointing at **Project > Tools > Savestead > Generate missing
UUIDs**, duplicate UUIDs in an open scene are auto-fixed on the copy (see below), and no scene file is changed until you save it. (A `SaveProperties` node still fills in its own UUID as soon as it is in the scene you
are editing — save the scene to keep it.) For scenes you do not open, use **Project > Tools > Savestead > Generate missing
UUIDs** to give ids to all the nodes at once (scenes are backed up before they are changed). A node without a valid UUID is not registered, and Savestead logs an error that names it.

**Two nodes sharing one UUID: auto-fixed, never a save error.** If two live persistent nodes carry the same UUID (usually a node duplicated in the editor, which copies the `uuid` field verbatim, or `duplicate()` at runtime), Savestead fixes it instead of refusing to save: the first node keeps the UUID and all data saved under it, and each later duplicate is given a new UUID, with a loud warning naming both nodes (log, editor warning, and the `duplicate_uuid_fixed(old_uuid, new_uuid, node_path)` signal). The replacement UUID is derived deterministically from the old UUID and the duplicate's place in the scene, so even if the scene file still carries the duplicated UUID, the next run derives the same replacement and the duplicate's saved data is found again — nothing is orphaned. In the editor the copy is re-keyed as soon as it enters the edited scene and the scene is marked unsaved; save the scene to make the fix permanent (renaming or moving the duplicate before saving the scene changes its derived UUID). The same fix runs at registration, at save time and at load time, so a duplicated node can never stop a save or a load.

### Dirty notifications and consistency modes

Every save goes through a commit barrier that guarantees the world data it writes is current: new entities are always captured,
explicitly dirty entities are captured again, and if a required entity cannot be captured the save fails (`save_failed`) instead of
writing stale data.

Project Setting `World Save Consistency` (`savestead/world_save_consistency`):

| Mode | When to use | Save-time cost |
| --- | --- | --- |
| `validated` (default) | Existing projects, or any project that does not announce every change. | One pass over all persistent entities (a fingerprint of each); unchanged entities are not rewritten. |
| `optimized` | Large worlds where every gameplay change calls `mark_dirty()`. | Only new, announced and poll-detected entities are captured. |

In `optimized` mode, a change that was never announced and that the background poll has not reached yet is **not** saved. Savestead
cannot detect arbitrary property changes on its own.

The internal `INCREMENTAL_NODES_PER_SNAPSHOT` constant (256, not a setting — the `incremental_nodes_per_snapshot` setting does not exist) is the budget of the background dirty poll (every 0.25s), not of the save itself: in
`validated` mode every save still scans all persistent entities, and `WorldStateManager.commit_barrier()` takes a `budget`
parameter that is intentionally not applied inside the barrier (polling there would capture node data twice). A runtime-spawned
object (`SaveSpawned`) that is freed — with `free()`, `queue_free()`, or by freeing its container — stays dead after the next
save + load. Leaving a level (scene change) is NOT a kill: the record is kept, and the object comes back when the level is
entered again.

```gdscript
# After changing anything your _save_data() returns:
health = 40
SaveManager.mark_dirty(self)          # or SaveManager.mark_dirty(uuid_string)
```

`mark_dirty()` returns `false` and does nothing for freed, unknown or removed entities, so it is always safe to call.
`SaveManager.get_last_world_barrier()` reports the mode, how many entities were captured, how many unannounced changes `validated`
mode had to repair, and any failure reasons. If a node is freed without being unregistered while a capture is still pending, saving
fails with `node_unavailable` until `forget_spawned()` or `unregister` is called for it.

Regions, relationships and moving entities between regions are available through `set_world_region()`, `get_world_region()`,
`set_current_world_region()`, `set_entity_region()`, `set_entity_relationship()`, `move_world_entity()` and
`get_world_state_health()`.

---

## Migrations

Your game will change after release, and old saves must still load. Raise **Save Version** in the Project Settings every time the
shape of your data changes. Then register a migration that upgrades a save from the old version.

The number you give is the version the **old save has**. A migration registered with `1` upgrades a version 1 save to version 2:

```gdscript
func _ready() -> void:
	# Saves made at version 1 had gold in custom["gold"]; version 2 stores it as cents.
	SaveManager.register_migration(1, func(d: Dictionary) -> Dictionary:
		d["custom"]["gold"] = int(d["custom"].get("gold", 0)) * 100
		return d)

	# Renames need no code:
	SaveManager.migrate_rename_flag(1, "bossdead", "boss_dead")
	SaveManager.migrate_rename_custom(1, "coins_old", "coins")
	SaveManager.migrate_rename_state(1, "level1.tscn::chest_a", "level1.tscn::chest_start")
```

Register migrations before the first load happens, for example in an autoload's `_ready()` that comes after `SaveManager`. Several
migrations for the same version run in the order you registered them. Every migration must return the dictionary. If it returns
anything else — or an empty dictionary, or a dictionary that dropped envelope keys — the migration fails clearly and the original save file is never touched. A
save from a newer version of your game than the one running is refused instead of being damaged.

**Guard the shape:** a migration runs on slot saves AND on `global.sav`, and the global envelope has no `custom` / `flags` / `states` sections — it carries the shared data under `d["data"]` instead. A callback that touches `d["custom"]` unguarded aborts with a runtime error on a global envelope, so the migration fails (the file is left untouched and the data loads unmigrated) and the rename never applies. Guard the shape first — `if not d.has("custom"): return d` — or use `migrate_rename_global()` for shared-data keys, which already does.

### Bulk migrate and shared-data migration

Loading a slot migrates that slot; shared data (`global.sav`) was never migrated at all, and checking every slot meant loading each
one. `migrate_all_slots(apply := false)` checks every discovered slot and reports per slot whether it changed, failed or was skipped —
call it with `apply = true` to actually write the migrated saves (dry-run first, always). `migrate_global()` migrates the shared data
file and writes it back at once — there is no dry-run for global data, and it first flushes any unsaved global changes; it returns
`{"ok", "exists", "applied", "changed", "changes", "error"}`. Both return a dictionary: `{"ok", "checked", "migrated", "failed", "skipped",
"slots"}`. Use them in the editor (the Save Inspector offers a migration dry run) or at startup after an update, before any load, to
prove every save migrates before your players find out it does not.

### Scene changes during a failed load

Savestead leaves scene changes to you at the start and end of a game. One exception: when `load_game()` changes scene and the load then
fails (a validation rule, a broken save), Savestead changes back to the scene that was running before, so a failed load never leaves
the player in a half-restored level. Call `load_game(slot, false)` to take over the scene change completely.

### Load pipeline callback contract

`prepare` callbacks given to `add_load_step()` must be side-effect-free: validate the supplied context and keep any preparation local
to the callback. If a callback fails, Savestead restores its manager, scene, world and registered-node state, but it cannot undo
arbitrary external effects such as network requests, file writes, or changes in unrelated systems. Later phases are tentative until
`finalize` succeeds and should also avoid irreversible external effects.

**Callbacks must be synchronous.** A load step callback may not contain `await`: the pipeline runs in the middle of the load
transaction and cannot wait for it. A callback that returns a non-`OK` error code (for example `ERR_FILE_NOT_FOUND`), or that
contains `await`, fails its phase with a clear error in `last_errors` instead of silently counting as a success. Do the async
work before the load (or in a signal handler after it) and keep the step itself a plain function returning `OK` / `true` / `""`
on success.

---

## Cloud and save location

Set **Storage Mode** in the Project Settings:

- **This computer only** (default): nothing is synced.
- **Player's own cloud folder**: add a `SaveFolderButton` to your options menu. The player picks a folder synced by OneDrive,
  Dropbox, iCloud Drive or Google Drive. Existing saves are copied, and nothing is overwritten. Not available on web and phones.
- **Platform cloud (Steam) — experimental, mock-tested only**: the GodotSteam bridge mirrors every save to Steam Remote Storage (local mirror first, upload second). Without GodotSteam the game just saves locally. **Experimental: never verified against a real Steam client or App ID** — the bridge's GodotSteam call shapes come from the GodotSteam documentation only, and its Steam/cloud checks (Full edition) run against fake transports — a fake GodotSteam singleton, a local folder, and an in-memory backend; none has ever touched a real Steam client, App ID, or Valve server. Until it has been verified against a real Steam client, treat Steam sync as unproven. **Steam must be initialized first:** the bridge tries `steamInitEx()` itself (no App ID is ever hardcoded — set yours in Project Settings > Steam > Initialization, GodotSteam 4.14+, or use `steam_appid.txt` while developing). If your game initializes Steam itself *after* Savestead loads, call `refresh_steam_status()` afterwards so the bridge re-detects it; a failed init never loses a save, the bridge just stays local and records the reason (Full edition only; that file is not shipped in Lite). **Steam Auto-Cloud is the alternative, not an addition**: leave Storage Mode on *This computer only* and add Auto-Cloud rules in Steamworks instead — Project > Tools > Savestead shows the exact root, folder and file patterns to type there. Check them against Valve's documentation. Pick the bridge *or* Auto-Cloud, never both. Savestead provides no cloud service of its own: the storage is Valve's Remote Storage under your game's Steam account.
- **Player's own cloud folder — code only, no Storage Mode value**: the folder backend (`SaveCloudFolderBackend`, `backend_id "folder"`) is complete and suite-tested (two-device mirror), but it is **not wired to any `storage_mode`** — there is no mode that selects it, and the manager picks the Steam bridge for mode 2 and local storage otherwise (`save_manager.gd`). Do not expect to pick it in Project Settings; it cannot be picked in 1.0. What *is* selectable is Storage Mode *Player's own cloud folder* (mode 1), which is different: it puts the saves themselves in the chosen folder instead of mirroring them. The folder *backend* keeps saves in `user://saves` and mirrors them, so the game still works when the sync service is paused. Wiring the backend to a mode is not part of 1.0. Until then, a game that wants folder mirroring must instantiate the backend by id in code (see `docs/cloud-backends.md`).
- **Your own cloud code (not a Storage Mode value)**: there is no fourth storage mode. Connect `SaveManager.files_changed` to your upload code (`get_save_files()` lists the files) and assign
  `SaveManager.cloud_pull` to your download code. `refresh_from_cloud()` re-reads the saves after a download and returns the download's Error (a `cloud_pull` Callable may return an Error or a bool), so a failed download never looks like a fresh refresh.

The protection keys are the same in every copy of your game, so a synced save opens on any computer, and the cloud company only
stores scrambled bytes. *Bind To Device* is ignored in every cloud mode. If two computers change the same slot, the platform or
folder service picks a winner, and the older copies stay in the backups.

### Same slot changed on two devices

Every save records which device saved it and how many times. If cloud sync gives you another copy of a slot, ask which one is newer:

```gdscript
var verdict = SaveManager.compare_slot_with_file(1, "user://downloaded_copy.save")
# "same", "a_newer" (this device is ahead), "b_newer" (the other copy is ahead),
# "diverged" (both changed: a real conflict) or "unknown" (older save without history)
```

`diverged` also emits `SaveManager.sync_conflict(slot, other_path)`. Show your own "Which save do you want to keep?" window, then
call `SaveManager.resolve_sync_conflict(slot, other_path, "mine")` or `"theirs"`. The choice you did not make is not lost: the
slot's rotating backups keep the replaced save. Older saves without history are never reported as conflicts.

Reading never downloads: opening a slot menu, listing slot info, or verifying a save (`verify_save()`, `get_save_health()`,
`get_slot_info()`) never contacts the cloud and never changes the local file — only `load_game()` and an explicit `sync_slot()` may
download, and only after comparing. (Local crash recovery is the one exception, and it is local only: if the primary file is corrupt
and a backup decodes, reading re-writes the primary from the backup. A healthy file's read is byte-identical.)

### Cloud support by platform — what works, what is unproven

| Platform | Local saves | Steam bridge (mode 2) | Player folder (mode 1) | Folder backend (mirror) |
|---|---|---|---|---|
| Windows / Linux | Works — tested (Linux: development suite, fresh-install imports and demo; Windows: run by the author) | **Unproven.** Code written + mock-tested (fake GodotSteam). Never run against a real Steam client or App ID. Without GodotSteam, or when Steam init fails, saves stay local and nothing is lost. | Works: saves live in the player-chosen folder (OneDrive / Dropbox / iCloud Drive / Google Drive); the sync service moves the files. | Complete + suite-tested, but **not selectable**: no `storage_mode` value picks it. Code-only. |
| macOS | Expected to work through the same `user://` code path, but **not tested on a real Mac** | **Unproven.** Code written + mock-tested (fake GodotSteam). Never run against a real Steam client or App ID, and not verified on macOS. Without GodotSteam, or when Steam init fails, saves stay local and nothing is lost. | Expected to work (saves live in the player-chosen folder), but **not verified on macOS** | Complete + suite-tested on Linux, but **not selectable**: no `storage_mode` value picks it. Code-only; not verified on macOS. |
| Web | Expected to work, **not re-verified for this build** (`user://` is the browser's storage for the page; clearing site data deletes saves) | **Does not apply.** No Steam transport on web: the bridge finds no Steam singleton and stays local. Never tested against Steam on web, and no web Steam run is planned — GodotSteam is a desktop bridge. | Not available (the game cannot open the saves folder; `SaveFolderButton` hides itself on web). | Not available on web. |
| Mobile (Android / iOS) | Android: works — tested by the author on a real Android phone (app's private storage, not browsable by the player). iOS: same `user://` code path, **not verified on a real iOS device** | **Experimental, mock-tested only** — same status as desktop: never verified against a real Steam client. Without Steam, saves stay local. | Not available (cloud folder not available on phones; `SaveFolderButton` hides itself). | Not available on mobile. |

Notes: Steam Auto-Cloud (Steamworks rules, not the bridge) is desktop only (and, like the rest of Savestead on macOS, has not been tested by the author on a real Mac). Cross-device sync is never Savestead's own doing: with the Steam bridge it is Valve's Remote Storage; with the folder modes it is the player's sync service (Dropbox / Drive / OneDrive / Syncthing) moving files. Savestead has no account system, no server, and no way to move a save between two devices by itself. A save made on one device appears on another only if the player (or Steam) moved the file there.

---

## Security

Save files are encrypted and signed, so Notepad and hand editing do not work, and a tampered file is detected and replaced by a
backup. The keys ship inside your game, so a determined person can extract them and forge a signed file. **No client-side scheme is
unbreakable**, so a loaded save is treated as untrusted input even when its signature is valid.

- **Encryption: AES-256.** Save files (main file and rotating backups) are written through Godot's
  `FileAccess.open_encrypted_with_pass` with your `encryption_password` whenever protection is on. Without a password the files
  are written plain (but still signed — see below).
- **Integrity: HMAC-SHA256 + checksum.** Every save carries a `SIG:` line: an HMAC-SHA256 of the payload, keyed by your
  `integrity_key` and bound to the file's own name, plus a `.sha256` checksum sidecar. A file whose signature does not verify
  is treated as corrupt and the newest healthy backup is used instead. Player options (`user://settings.save`) are HMAC-signed
  the same way, but not encrypted.
- **Resource allowlist.** A save can never create an object of a script type you did not register:
  `SaveManager.register_resource_type(MyItemResource)`. This applies to custom Resources inside saves and to `.tres` files with an
  attached script. Built-in resources with no custom script need no registration. A save can never load a script file (`.gd`, `.cs`)
  or a path that contains `..`.
- **Scene allowlist (optional).** `SaveManager.restrict_scenes_to(["res://levels/"])` rejects scene references outside those folders,
  including scenes in spawned-object records. Scene paths must always be `res://` scene files without `..`.
- **Limits.** Nesting depth, the number of values decoded, entries per section, key length and file size are all capped.
- **Profiles.** `profiles.json` is never trusted. Profile ids must be plain tokens, and a profile's folder is always rebuilt from
  its id, so an edited file cannot send saves or deletions outside `user://saves/profiles/`.

If cheating matters (competitive or online games), validate on a server. There is a hook for your own check:
`SaveManager.save_validator = func(data): return my_check(data)`.

---

## Editor tools

> **Lite:** the panel works in Lite, but profile switching/creation, export/import of saves and Live editing are
> Full-edition features — in Lite those controls refuse with an explicit Full-only notice. `README-LITE.md` is the
> authority on the cuts.

- **Project Settings > General > Savestead**: every option in five sections (General, Save Management, World Persistence, Protection And Recovery, Advanced), with Godot's own search and revert arrows.
- **Project > Tools > Savestead**: collect flag names from your scenes, scan UUIDs (report only), generate missing UUIDs, show the
  values to type in Steamworks Auto-Cloud, and create the protection keys.
- **The Savestead bottom panel** has four tabs: Save Inspector, Live, Logs and Project Check. It is a developer tool, not a
  menu for players. Where readable exports go and how many log entries the Logs tab keeps are panel
  settings, at the bottom of the Save Inspector tab (saved in `user://savestead_panel_settings.cfg`, editor-only, never shipped).

**Save Inspector.** A Save Explorer (profiles, slots and backups) beside an editable data table, with a search box, a **More** menu
(compare, export, import, restore, delete, open the saves folder) and a status strip. In the Profiles group, click a profile
to switch to it, **right-click** a profile for **Switch to this profile / Rename… / Delete…** (the Delete key on a
right-clicked profile opens the same confirmation), or use **+ New profile…** to create one. The default profile
cannot be deleted — the menu says why instead of ignoring the click. Deleting the ACTIVE profile is allowed:
the Inspector switches to another profile (the default preferred) by itself first, and Delete is disabled
only when no other profile exists to switch to. Deleting asks whether the profile's
save files go too: the safe default keeps them (only the profile is removed; the files stay on disk but no profile shows
them, and creating the same name again does not reconnect them), and ticking the box deletes them permanently, the custom
player save folder's copy included. Rename and create refuse a blank name and a name another profile already uses. The small arrow at the left end of the status
strip hides or shows the explorer, so the table can use the whole width. Drag the dividers between columns to resize them, and
double-click a folder row to open or close it.

**Project Check.** Scans your scenes and settings for the usual silent mistakes: no first level, a save
point without a `CollisionShape`, nothing that ever saves, duplicate Save Ids, wrong property names in `SaveProperties`, and unknown
flag names.

**Pre-export check (advisory only, not a gate).** When you export, Savestead runs Project Check and reports every problem loudly
in the Output/Export log. It **cannot stop the export**: Godot's export API provides no way to cancel one, so a build with
reported errors still exports. If it reports errors, fix them (the panel's Project Check lists them) and export again. A build
with reported errors is NOT ready to ship.

**Logs** (while the game runs). A short summary first (last save time and size, world health, recovered files), then the log, with
a severity filter, a search box and a report you can copy.

**Live** (while the game runs). Open the Live tab to edit the running game's save values in place: search, Undo, Revert selected / all (Revert and Discard live in the tab's More menu), Save to disk, and a review list of pending changes. Turn on **Flags only** to see just the flags — the flags-only view — and tick a box or edit a number or text to change the running game immediately (nothing is saved to disk until you press Save to disk). The tab refreshes itself — push-driven from the game plus a quiet poll that updates only changed rows — so there is no Refresh button. If the game stops with unsaved changes, the change list freezes and is discarded, never sent to a new session. The Save Inspector tab edits save files on disk instead. Because a game running from the editor holds its session in another process, the Inspector's file-changing actions (delete, restore, import, edit, trash, profile changes) refuse while a scene is playing — the running game's next autosave would otherwise overwrite or resurrect the change. Stop the game first, or use the Live tab. Creating, rotating or restoring protection keys (Project > Tools > Savestead) refuses while playing for the same reason: the running game keeps the old keys in memory.

**Save Inspector — Trash and panel settings.** The **Trash** list (More > Trash…) is where deleted saves can be restored
(`SaveManager.list_trash()` / `restore_from_trash()` / `empty_trash()`), and **More > Panel settings…** holds the **panel settings**: where readable exports go and how many log entries the Logs tab keeps, which tabs are shown (Save Inspector and Live are pinned) and the status-colour palette. Right-click a save in the explorer for the **Migration dry run**, which shows the before/after diff the migrations would produce without writing anything. Live save/load timings are summarised at the top of the Logs tab in the Full edition; in Lite the debugger bridge is refused, so the Logs tab shows "not connected" — use `get_save_performance_report()` in code. The per-slot sizes and backups are in the explorer.

### Moving a save between computers

In **Save Inspector > More**, choose **Export save file…**, **Import save file…** or **Export diagnostic JSON…**.

Transfers use the `.ssave` format. Export checks the selected slot before writing. Import checks the file and the original save
before installing it into a positive slot of the active profile. Existing export files and occupied destination slots ask for
confirmation. An import uses the normal write and backup rotation, and the transfer file is left unchanged. Protected saves stay
protected and need the matching project keys to be checked. Keys are never included in a transfer. Delta data is merged into the
imported save.

The diagnostic JSON is a small summary of the Savestead and Godot versions, safe save metadata, check results and protection status.
It contains no save contents, no keys, no secrets and no file paths.

---

## Frequently asked questions

**How do I delete all saves while testing?** In the editor, delete the contents of `user://saves/` (Save Inspector > More >
Open saves folder opens the active profile's folder, `saves/profiles/<id>/`), or in code call `SaveManager.delete_slot(slot)` for each slot — `get_slot_ids()` lists them. There is no
single "delete everything" call on purpose: a stray call in shipped code would wipe players. Deleting the whole
`saves/` contents also removes the shared data (`profiles/default/global.sav`) and the profile list (`profiles.json`);
player options are separate, in `user://settings.save`. Deleted saves go to the Trash (More > Trash… in the Save Inspector tab); only `delete_slot_permanently()` destroys a save outright, so keep a backup of saves you care about.

**I renamed a scene file after release — what happens to old saves?** Register the move once at startup and old saves
load as before: `SaveManager.register_scene_alias("res://levels/old.tscn", "res://levels/new.tscn")`. It resolves the
slot and respawn scene paths (and `get_slot_info(slot)["scene"]`) before loading, and the next save records the new
path. No migration is needed for a scene move; migrations are for when your *data shape* changes.

**Does Savestead work in multiplayer?** Saves are local and per-device: there is no server, no shared save, and no
multiplayer sync. Each player's game saves its own slots on its own machine. If your game is multiplayer, keep the
authoritative state (inventory, progress) on your server and use Savestead only for local things (options, local
checkpoints, single-player progress). Never trust a save a client sends you: saves are signed with keys that ship in the
game, so a player can forge one (see [Security](#security)).

**How large can a save get?** There is no fixed "maximum save size" setting. Read the timings from `get_save_performance_report()` (in the Full edition the Logs tab also summarises them, while in Lite it shows "not connected" because the debugger bridge is refused), so you can see what a save costs in your own game on your own hardware. The internal safety caps are: the world layer caps at 1,000,000 entities (an internal safety limit, not a setting — `MAX_ENTITIES_INTERNAL` in `save_manager.gd`), the serializer caps nesting at depth 32 and decoded values at 64,000,000 items (= 1,000,000 entities x 64, so a big world can never silently lose entities on load), and a single save file is capped at 64 MB of stored bytes on read — stored bytes, not uncompressed text: a compressed save whose text expands past 64 MB still loads, guarded instead by a separate unpacked-text limit (8x the stored cap, 512 MB). A cap that is ever hit logs a clear warning instead of silently dropping data. If save files get big or write size matters (cloud sync, storage that fills up), switch *Save Strategy* to `delta` (Full edition; smaller writes), or split rarely-changed data into `set_global()` (written once, not per slot).

**What works on macOS, Web and Mobile?** Windows, Linux, macOS, web and mobile use the same save code. Windows and Linux are tested, and Android was tested by the author on a real phone; macOS has not been tested on a real Mac, iOS was not verified on a real iOS device and the web export was not re-verified for this build, so treat those three as expected-to-work, not proven. Differences: on **web**, `user://` is the
browser's storage for the page (clearing site data deletes saves), there is no per-machine device id (first-run binding uses
a per-install secret instead), the player's own cloud folder is not available, and the game cannot open the saves folder.
On **mobile** (Android tested by the author on a real phone; iOS not verified on a real device), `user://` is the app's private storage (not browsable by the player) and the cloud folder is not available
either. Steam Auto-Cloud is desktop only. Nothing in Savestead needs a server.

**What is the practical difference between `set_flag`, `set_custom` and `set_global`?** `set_flag("boss_dead", true)` is for
small named story state that the completion percentage and Project Check understand (declared flags appear in dropdowns).
`set_custom("inventory", {...})` is for your own bigger data — a dictionary of anything saveable — with no flag semantics.
`set_global("level_3_unlocked", true)` is for data shared by all slots and profiles that survives New Game (unlocks,
options, achievements); it is saved automatically and immediately, not with the next slot save. Rule of thumb: a fact about
this playthrough that you might count or check by name — flag; a blob of your own data for this playthrough — custom; a
fact about the player that must survive starting over — global. All three return `Error` and store nothing for unsavable
values (a Node, another Object, a Callable).

**The SSPauseMenu example uses `pause_game` — does that action exist?** No, not in a fresh project. The real built-in action
is **`ui_cancel`** (Esc by default), which is what `SSPauseMenu.pause_action` defaults to. `pause_game` in the example is a
custom action you create yourself in **Project > Project Settings > Input Map**; if you have not created it, use `ui_cancel`.

---

## Troubleshooting

Most mistakes show up as a yellow warning on the node in the editor, or as a line in the Output panel and the Logs tab. Project Check
finds many of them before you run the game. These are the ones people meet most.

**Nothing happens on screen after New Game, or after ending the session.** Savestead never changes scenes for those two. Change the
scene yourself right after `new_game()`, in a handler for `new_game_started`, or from the `succeeded` signal of the `SaveAction`.

**Saving does nothing and the log says "no active slot".** In an exported game, saving needs a slot to save to. Call `new_game(slot)`
or `load_game(slot)` first, or give the `SaveAction` a slot number. Lite has no editor test slot; running a level directly from the editor does not save to a test slot.

**"Save protection is ON but no keys exist".** The keys are created the first time the project is opened in the editor with Savestead
enabled. Open it once in the editor and the keys appear in `project.godot`. Your exported game has them from then on.

**Old saves stopped loading after a change.** If the protection keys changed, saves made with the old keys cannot be read. Restore
the earlier `project.godot`. This is also why the keys should never be regenerated after release.

**"a second SaveManager was added" warning.** Only one `SaveManager` may run in a scene tree — two silently fight over saves. The
first manager in the tree wins; a second one logs this warning and does not register for debugger messages (the editor's live tools talk
to the first manager only). It still finishes starting up, and it still joins the live-manager group — that group is the key-rotation
channel, and keeping a working manager out of it would leave it on stale keys. Explicit calls on the duplicate keep working, but remove
it (a scene node, or a second autoload entry) and keep only one. `SaveManager.is_duplicate_manager` is true on the extra one if you need
to check in code.

**The slot list is empty.** Check that **Put The Cards Inside** is a visible container, that **Card Design** is a scene with a
`SaveSlot` inside it, that **Number Of Slots** is at least 1, and that **Custom Slot Numbers** does not contain only zeros or
negative numbers (those are ignored).

**A button does nothing.** If its `SaveAction` has no slot number (`-1` = "the slot being played") and is set to load, start, delete or rename, the action fails
and `failed` fires. Under a slot card the card's number is used. If it is *Save the game* in *Save Points Only* mode, tick **Save Even
Away From Save Points** or switch to *Anywhere*.

**The player is not where I saved.** Savestead does not move players. Add a `SaveProperties` node to the player and pick `position`,
or place the player yourself in a handler for `checkpoint_restored(position, data)`.

**A node's data is not saved ("was NOT registered").** The node has no valid UUID. Open its scene so the UUID is written, or run
**Project > Tools > Savestead > Generate missing UUIDs**. Project Check lists these nodes.

**A yellow warning says two nodes share a UUID.** You copied a node. Clear the UUID field on the copy and a new one appears.

**F5/F9 also trigger my own game action.** The plugin created `savestead_quick_save`/`savestead_quick_load` on F5/F9; rebind or clear them in the Input Map (see the collision warning under Project Settings).

**Quick save and quick load do nothing.** They need an Input Map action chosen under *Quick Save Action* /
*Quick Load Action* in the Project Settings. They work in both save modes (a documented exception to *Save Points Only* mode).

**"Slot N was not loaded because another load is still in progress".** Loading is already running. Wait for `loaded(slot)`, then try
again.

**A load fails with a version error.** The save was made by a newer version of your game, or by a newer version of Savestead.
Update the game or Savestead. The save file is left untouched.

**A save made in the editor will not open in a device-bound build (or the other way round).** With *Bind To Device* on, saves
are tied to the machine that made them. That is the point of the binding — test with the binding off, or test on the same
device/build that will ship.

**Loading a corrupted slot succeeds but the data looks older.** That is the transparent backup recovery: the main file was
corrupt, so Savestead restored the newest healthy backup and the load succeeded (with `tamper_detected` emitted). Use
`verify_save(slot)` to check the main file itself, or `restore_backup(slot, 1)` to pick a version explicitly.

**A `.ssave` import is rejected.** Imports run the game's own validation rules (built-in rules, your `save_validator`, and any
custom rules), exactly like a normal load. A file that breaks a rule is refused with `ERR_INVALID_DATA` and nothing is written.

If something here does not explain your problem, open the Logs tab while the game runs and read the first error. It names the node
or the setting involved.

---

## Release history

**1.0 is the first public release of Savestead.** It includes the Save Inspector profile right-click menu (switch / rename / delete). Everything in this file and in `CHANGELOG.md` describes 1.0.

## Updating or removing Savestead

**Updating within 1.x:** back up your protection keys first (Project > Tools > Savestead > Back up protection keys…), then replace the whole `addons/save_slots` folder with the new download's folder and re-enable the plugin if the editor asks. Your saves live in `user://` and your protection keys and settings live in `project.godot`, so replacing the addon folder does not touch either — never delete `project.godot` values to "start clean" after release, or old saves become unreadable (see [Protection keys](#protection-keys)).

**Removing:** disable Savestead in **Project > Project Settings > Plugins**, delete `addons/save_slots`, and remove the `SaveManager` autoload and the `savestead_quick_save` / `savestead_quick_load` Input Map actions if you no longer want them. Player saves in `user://` are left alone; delete them yourself only if you mean to.

## License and support

Savestead is licensed, not sold. The full terms are in `LICENSE`. In short:

- **Games:** use it in as many games as you like, commercial ones included. No royalties and no credit needed.
- **Source code:** you get the full source and can edit it for your own projects.
- **Per developer:** one license covers one individual developer (one seat per buyer). Each developer on a team needs their own copy — there is no studio or team tier.
- **Not allowed:** reselling or giving away Savestead (original or edited), or publishing its source in a public place.
- **Lite:** the free edition is MIT-licensed (see the `LICENSE` in the Lite package) — use, copy and redistribute it under the MIT terms. Lite does not license the Full edition, which stays under the commercial terms above.
- **Demo/examples:** copy and modify that code into your own games (commercial included); do not sell/give it away as a standalone asset or template.
- **Updates:** updates for 1.x are included, delivered by re-downloading from the store page you got Savestead from; no update server or account.
- **Support:** by email, best effort.

Shipping your exported game to players is always fine.

Support: support@savestead.tech

Created by gon44.
