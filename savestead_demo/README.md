# Savestead demo — Showcase: Sunny Vale

A small playable daytime platformer that ships in its own folder **outside the addon**,
in this `savestead_demo/` folder. It is built the way a real Godot game is
built — one scene per role, grouped folders, a theme and animation
resources — so opening it in the editor shows exactly how Savestead
is meant to be used: read the scene tree and see what saves what.
Every key node carries an editor note (select it and read the
description at the top of the Inspector). There is no code-built UI:
the screens are scenes, the saving is done by Savestead nodes, and
the GDScript around them is ordinary gameplay and menu glue (screen
routing, the level's game logic, card text) — the same shape your
own game would have, not a code-free trick.

The same scenes ship in both editions. **Full** shows three save
slots and switchable profiles. **Lite** runs the identical demo
limited to one slot and the default profile — slots 2–3 are shown
locked, and the demo never calls a Full-only path there (it detects
the edition with `SaveManager.get_slot_limit() == 1`).

**Where the demo saves:** like every Savestead game, each profile
keeps its saves in its own folder — the default profile (Player 1)
in `user://saves/profiles/default/`, Player 2 in
`user://saves/profiles/<id>/` — with thumbnails, backups, the
shared `global.sav` (in `profiles/default/`) and each profile's
own `.trash/` inside. The `saves/` root itself holds only
`profiles.json`, the profile list.

**To remove it:** delete this `savestead_demo/` folder. Nothing else in
Savestead depends on it.

> **Warning: the demo uses your real save slots** in this project
> (slots 1–3 and profiles in Full, slot 1 in Lite). New Game, delete
> and backup restore all ask first, and autosave/quick save write to
> the selected slot — do not run it in a project whose saves you
> care about.

## Run it

1. Enable Savestead in **Project > Project Settings > Plugins**
   (restart the editor if it asks; the setup wizard creates the
   protection keys). The demo's scripts look the `SaveManager`
   autoload up lazily, so opening the project before enabling shows
   no parse errors — but the demo only runs once the plugin is
   enabled, and says so clearly if it is not.
2. Open `savestead_demo/demo.tscn` and press **F6** (run
   current scene), or set it as your main scene temporarily.

## Play it

- **Run** — A/D or arrow keys · **Jump** — Space / W / Up
  (coyote time and jump buffering included)
- **Interact** — E · **Pause** — Esc (or the HUD Pause button)
- **Quick save** — F5 · **Quick load** — F9
- Run and jump across the grass platforms, collect cherries and any
  3 of the 5 gems, open the treasure chest for the Brass Key,
  unlock the tower door, cross the checkpoint flag, push crates
  where you like, mind the spikes and the chomping plant, then
  open the castle gate. Quit and press **Continue**: player
  position, health, cherries, inventory, gems, chest, door,
  checkpoint, gate and crates all come back.
- The objective banner at the top always tells you the next step;
  toasts confirm every save, autosave (every 20 seconds in play),
  checkpoint and pickup.
- **Save Slots** shows three cards read from the real save files:
  thumbnail (the gameplay where you saved — saving from the pause
  screen never stores a picture of the menu itself), date, playtime,
  the summary stamped into the save, and
  how many rotating backups are kept. Each card can select,
  continue, restore the newest backup, or delete the save (to the
  trash, recoverable from the editor panel) — restore and delete
  ask first. Continue is disabled when the selected slot is empty
  or corrupted, on the main menu and on the cards alike.
- **Settings** (volume, screen shake, fullscreen) are user
  settings: stored outside the slots, kept after quitting. The
  screen also has a save-folder row (choose a synced folder, or
  go back to the default; hidden on web/phones).

## Live editing lives in the editor

There is deliberately **no in-game Live panel** — live editing (Full edition) is
an editor feature of the addon, so the demo showcases it where it
belongs. Run the demo from the editor, open the Savestead panel's
**Live tab**, and edit the running game by dotted path:

- `custom.player.health` / `custom.player.coins` — the HUD hearts
  (health is hearts only, no HP bar or number) and cherry pill react
  immediately. (`coins` is the
  internal name for the cherry count, kept stable for the Live tab
  and older saves; players only ever see cherries.)
- `custom.inventory` — add or remove `"Brass Key"`.
- `flags.gate_open`, `flags.door_open`, `flags.chest_open`,
  `flags.lantern_1` … `flags.lantern_5` — the world reacts through
  its `SaveFlagWatcher` nodes (portcullis, door, chest lid, gems).
  The gem flags keep their internal `lantern_*` names so older
  saves stay compatible.

A live edit writes nothing to disk by itself; the next save (F5,
checkpoint or autosave) persists it.

## How the demo is built (scene map)

Start at `demo.tscn`. It is only the game root and screen router —
there is no world and no menu inside it:

```
demo.tscn                 Game root (scripts/game.gd)
├─ CurrentScreen          exactly ONE screen at a time:
│                         ui/main_menu.tscn OR levels/level_1.tscn,
│                         instanced/freed behind a fade
├─ OverlayLayer           overlays instanced on demand (slots,
│                         settings, help, pause, confirm, win)
│                         + the toast — never hidden panels
└─ TransitionLayer/Fade   the screen-swap fade

scenes/
├─ ui/          main_menu, slots_screen, slot_card, settings_screen,
│               help_screen, pause_screen, win_screen, confirm_screen,
│               hud (in-level), toast (notifications)
├─ levels/      level_1.tscn — the whole playable world:
│               Background, Terrain, Scenery, Structures,
│               Collectibles (Cherries, Gems), Crates, Enemies,
│               Player, Effects, UI/HUD
├─ actors/      player (the fox), opossum, eagle, frog
├─ objects/     cherry, gem, crate, chest, tower_door, castle_gate,
│               checkpoint_flag, spike_plant
└─ environment/ background (sky/sea), menu_backdrop

scripts/
├─ game.gd            routing, transitions, slots/profiles/settings
├─ levels/level_1.gd  gameplay + save glue (flags, custom data, HUD)
├─ actors/player.gd   fox movement, jumping, squash/stretch
├─ objects/           gem.gd (flag export), castle_gate.gd (portcullis)
├─ ui/                one small script per screen + hud + toast
└─ demo_test_hook.gd  Dev package only: debug-build verification
                      hooks (--demo-test / --demo-shot); not in
                      the Release/Lite demo, never in exports

assets/  characters/ enemies/ background/ tiles/ props/ ui/ fonts/
themes/  sunny_vale_theme.tres — one theme for every screen
```

Screens never hide/show each other: `game.gd` instances the menu or
the level into `CurrentScreen`, frees it on the next swap, and
instances overlays into `OverlayLayer` only while they are open
(settings can stack over pause, confirm over slots). Each screen
script is small and only emits signals; `game.gd` decides.
Restyle anything in the editor — colours, layout and animations
are data, not code.

## What each save node demonstrates

- `Player/SavePlayerPosition` (in `actors/player.tscn`) — a
  `SaveProperties` node saving `position`. That child node is the
  entire setup; there is no per-object save code.
- `Crate*/SaveCratePosition` and `Cherry*/SaveCherryCollected`
  (in `levels/level_1.tscn`, added per instance) — `SaveProperties`
  saving crate `position` / cherry `visible`, each with its own
  unique UUID. They deliberately do **not** live in `crate.tscn` /
  `cherry.tscn`: a save node baked into a base scene would be
  copied into every instance with the same UUID. Adding it per
  instance in the level is the pattern to copy for repeated
  objects. Select any crate or cherry in the level and look at its
  save child in the Inspector.
- Gems (`objects/gem.tscn`) — two `SaveFlagWatcher` nodes per gem
  hide the bright gem and show a grey ghost when its flag
  (`lantern_1`…`lantern_5`) is set. The flag is an export on the
  gem root, set per instance in the level — no editable-child
  overrides.
- Chest, tower door, castle gate (`objects/chest.tscn`,
  `tower_door.tscn`, `castle_gate.tscn`) — flags (`chest_open`,
  `door_open`, `gate_open`) plus `SaveFlagWatcher` nodes swapping
  lids/doors, lighting the three gem sockets (watching the
  `stars_collected` counter with `at_least` 1/2/3 — internal name
  kept for save compat), showing the shrine gem, and driving the
  portcullis animation through `condition_changed`.
- Checkpoint flag (`objects/checkpoint_flag.tscn`) — a
  `SaveTrigger` node (CHECKPOINT, manual) plus watchers that light
  the flag when `checkpoint_reached` is set. Crossing it calls
  `trigger()`; the respawn point and checkpoint data are set on
  the node itself.
- Health, cherries and inventory are custom data:
  `SaveManager.set_custom("player", {"health": 100, "coins": 0})`
  and `set_custom("inventory", [...])` — the same dotted paths the
  editor Live tab edits.
- Deaths — a `SaveFlagSetter` (`SaveDeathsCounter` on the level
  root, `parent_signal = "died"`, `add_to_counter = 1`) counts
  them into the `deaths` flag; `_die()` only emits `died`. The
  other flag writes (gems, chest, door, gate) stay in code
  because they are conditional gameplay — a key in the inventory,
  3 gems — not plain events a setter can express.
- The main menu's "Gate opener" badge carries a shared-source
  `SaveFlagWatcher` (`flag = "gate_opener"`, SHARED_ALL_SLOTS):
  opening the gate in any slot shows it in every slot, forever.
- Slot cards are nodes: a `SaveSlotList` in `slots_screen.tscn`
  instances `slot_card.tscn` once per slot (`number_of_slots = 3`)
  and rebuilds the cards when saves change; the `SaveSlot` child
  in each card fills its title and thumbnail from the real file.
  `game.gd` only adds the demo-specific parts (composite info
  line from `get_slot_info()` + `get_backups()`, selected badge,
  Lite lock overlay). The summary line is stamped into every
  save from `about_to_save` with `set_slot_summary()`, so a card
  always describes the file on disk, never the live state.
- `SaveAction` does the two menu operations whose meaning is
  exactly one slot operation: pause **Save Now**
  (`SaveNowButton/SaveNowAction`, Save the game, slot -1 = the
  slot being played; `game.gd` just closes the pause on
  `succeeded`) and each card's **Delete save**
  (`DeleteButton/SaveDeleteAction`, Delete this slot — the slot
  comes from the card's `SaveSlot` — with `ask_before_doing_it`,
  so the demo's own confirm screen shows first and Yes calls
  `confirm()` on the node).
- Settings are nodes too: a `SaveSettingControl` child under the
  volume slider / shake checkbox / fullscreen checkbox restores
  and persists each value outside the slots (same
  `demo_volume` / `demo_shake` / `demo_fullscreen` keys as
  before). The nodes store; `game.gd` only *applies* volume and
  fullscreen from their `value_changed` signal, and the level
  reads the shake setting itself. The folder row is two
  `SaveFolderButton` nodes (choose / use default), no code.
- What deliberately stays in code, and why: **Continue** and
  **New Game** need slot selection, profiles, fade transitions
  and the overwrite confirm together — more than a `SaveAction`
  owns, so forcing them into one would fight the shell. F5 quick
  save, the win/quit-to-menu saves, `new_game(slot)`,
  `load_game(slot, false)` for Continue without a scene change,
  `set_autosave(20.0)`, `restore_backup(slot, 1)`,
  `verify_save()` (editor panel / API), `unlock("gate_opener")`,
  and (Full only) `list_profiles()` / `create_profile()` /
  `set_active_profile()` are likewise shell code in `game.gd`.
- Nodes with no genuine job here, so they are absent on purpose:
  `SavePoint2D`/`SavePoint3D` (the fox is a plain `Node2D`, not a
  physics body, so an area could never fire — the checkpoint
  uses a `SaveTrigger` instead; and this is a 2D demo),
  `SaveSpawned` (nothing is created at runtime), `SaveOneShot`
  (no one-time-only object; cherries use the `SaveProperties`
  pattern consistently).

  The Setup Wizard is editor-only first-run setup — you meet it when
  you enable the plugin; it is not one of the 13 nodes and cannot
  appear in a running demo.

## Art, font and licences

- The world art (fox hero, opossum/eagle/frog, background, tiles,
  cherries, gems, crates, doors, trees, house and props in
  `assets/characters|enemies|background|tiles|props/`) is a subset
  of **SunnyLand** by ansimuz (Luis Zuno), free base pack,
  **CC0 1.0** — public domain; commercial use, modification and
  redistribution allowed, no attribution required. Only the
  sprites the demo uses are shipped, nearest-filtered. See
  `ASSETS-CREDITS.txt`.
- A few icons (heart, key, flags, castle stone in `assets/props/`
  and `assets/tiles/`) are from Kenney's **New Platformer Pack**
  (also CC0 1.0). See `ASSETS-CREDITS.txt`.
- The UI font is **Pixelify Sans**, licensed under
  the SIL Open Font License 1.1 — commercial use and redistribution
  allowed with the licence file, which ships at
  `assets/fonts/PixelifySans-OFL.txt`. See `ASSETS-CREDITS.txt`.
- The small white UI icons in `assets/ui/` (play, gear, lock,
  toggles, …) were drawn for this demo; the castle, tower, treasure
  chest, checkpoint flag, chomping plant and particle effects are
  scene nodes (`Polygon2D`/`CPUParticles2D`), not external assets.
- No Nintendo or Mario assets, names or characters are used.
  You may use and modify this demo's code and scenes in your own
  games (see the Savestead `LICENSE`).

## Get Savestead

- **Documentation** — https://www.savestead.tech/docs
- **Lite (free, MIT)** — the free MIT-licensed edition.
- **Full edition** — $15 on itch.io: https://gon44.itch.io/savestead
- **Support** — support@savestead.tech
