# Ready-made save / load / pause menus

Drop-in menus for Savestead. They are **optional**: the core addon works
without them, and they work without touching any core file. Everything here
talks to `SaveManager` only through its public API.

> **Lite edition:** the menus detect Lite through the manager's public
> `get_slot_limit()` (1 in Lite, 0 = no maximum in Full) and adapt: slot
> rows are capped to slot 1 whatever `slot_count` says, the timeline
> filters out autosave slots above 1 and backups beyond the one Lite
> keeps, and the **Copy**, **Export** and share-code **Import** controls
> are hidden. Calling the underlying copy/export/import functions
> directly in Lite is still refused by the manager/transfer layer with
> an explicit error — hiding the buttons does not unlock them.

| Scene | Class | What it does |
|---|---|---|
| `save_menu.tscn` | `SSSaveMenu` | One row per slot: **Save / Load / Rename / Delete / Copy / Export** (Copy/Export hidden in Lite), plus an inline backup list |
| `load_menu.tscn` | `SSLoadMenu` | One row per slot: **Load** (+ **New Game** in the chosen empty slot), plus **New Game**, **Continue** and share-code **Import** (Import hidden in Lite) |
| `pause_menu.tscn` | `SSPauseMenu` | Example pause menu that opens the two menus above |
| `profile_menu.tscn` | `SSProfileMenu` | Pick or create a player profile — **Full edition only (not in Lite)** |
| `timeline_menu.tscn` | `SSTimelineMenu` | One chronological list: manual saves + autosaves + backups (slot 1 only in Lite) |
| `sync_conflict_menu.tscn` | `SSSyncConflictMenu` | Cloud-sync conflict: keep mine / theirs / both — **Full edition only (not in Lite)** |
| `title_menu.tscn` | `SSTitleMenu` | Title screen: Continue + New Game + Load + Settings + Quit |
| `slot_menu_base.gd` | `SSSlotMenuBase` | Shared row-building / refresh / load logic (subclass it for your own menu) |
| `save_slot_label.gd` | `SSSaveSlotLabel` | A Label that shows one slot ("Continue (Night 3)") with no code |
| `save_live_value.gd` | `SSSaveLiveValue` | A Label that shows one live flag / custom / global value, no code |
| `save_button_action.gd` | `SSSaveButtonAction` | A Button that IS one save action (save / load / new game / continue / delete / quick-save), no code |
| `save_panel_toggle.gd` | `SSSavePanelToggle` | A Button that shows / hides any panel (toggle / show-only / hide-only), no code |
| `save_toasts.gd` | `SSSaveToasts` | Toast popups for achievements and named checkpoints |
| `themes/` | — | Ready-made `Theme` files — **Lite ships Dark/Gold only** (Fantasy/RPG and Sci-fi/Clean are Full-only) |

## 1. Setup (once)

1. Enable the Savestead plugin (this also registers the `SaveManager` autoload).
   The menus find the manager at `/root/SaveManager` — the same path the
   addon's own `SaveSlot` / `SaveAction` nodes use. If the autoload is missing
   a menu shows an error in its status line instead of crashing.
2. That's it. No other autoload, no project setting, no core file to edit.

## 2. Save menu

```gdscript
var save_menu: SSSaveMenu = preload("res://addons/save_slots/examples/ui/save_menu.tscn").instantiate()
add_child(save_menu)
save_menu.open()
```

Or drag `save_menu.tscn` into your own menu screen in the editor.

**Inspector options**

- `slot_count` (default 5) — rows for slots 1..N, even when empty. In Lite the rows are capped to slot 1 (see the Lite note above), whatever this is set to.
- `also_show_other_saves` — also list saves found in higher slot numbers.
- `change_scene_on_load` (default on) — load into the saved scene; off loads
  into the scene already running (which must then be the saved scene).
- `force_save` (default off) — pass `force=true` to `save_game`, so the menu
  can save anywhere even in **Save Points Only** mode. Note the plugin default
  is Anywhere, not Save Points Only — leave `force_save` off when your game
  only saves at `SavePoint` nodes.
- `menu_theme` — a ready-made `Theme` from `themes/` (or your own). Null keeps
  the project's default theme.
- Every ready-made menu joins the `savestead_thumbnail_menu` group, so
  a save made from inside it stores the cached gameplay frame as the
  slot thumbnail, never a picture of the menu. For your own menu, add
  its root to the same group (or call
  `SaveManager.capture_thumbnail_frame()` right before opening it).
- `thumbnail_size` (default 96×54), `row_margin_px` / `row_margin_vertical_px`,
  `row_separation_px` — the row layout, previously hard-coded.
- `use_local_time` (default **on**) — show save dates in the player's local time;
  clear it to show UTC instead (see §10). Note this is the opposite default
  from a bare `SaveManager.format_date()` call, which defaults to UTC.
- `date_wording` — how dates are written (tokens: `{year} {month} {day}`
  `{hour} {minute} {second} {hour12} {ampm}`).
- `show_progress_bar` / `show_badge` — the completion bar and the coloured
  health badge on each row (see §8).
- `locale` (default "" = the game's locale) — "ar" also flips the layout to
  RTL (see §9).

**Signals:** `saved(slot, err)`, `loaded(slot, err)`, `slot_deleted(slot)`,
`slot_renamed(slot)`, `slot_copied(from_slot, to_slot, err)`,
`exported(slot, path, err)`, `backup_restored(slot, index, err)`, `closed`.

**Behaviour notes**

- *Saving is async by default.* `save_game` returning `OK` means the write
  was accepted, not that the file is on disk. The menu shows
  "Saving…" first; `saved` fires and the status becomes "Saved to slot N."
  only when the write really finishes. A failure arrives as `save_failed`
  and shows in the status line.
- *Delete asks twice.* First press arms the button ("Sure?"), second press
  deletes. `delete_slot(slot)` moves the slot to the trash (recoverable from the Trash section at the bottom of the Save Inspector tab or with
  `restore_from_trash()`); `delete_slot_permanently(slot)` deletes immediately — use it when your own UI
  already asked.
- *Rename is `set_slot_name`.* SaveManager has no `rename_slot` function;
  renaming is `set_slot_name(slot, text)` and an empty name clears the custom
  name. The menu opens an inline editor in the row (Enter or OK confirms).
- *Copy* (Full edition; the button is hidden in Lite, where there is no
  second slot to copy into) writes the slot into the first empty slot
  (`copy_slot_to(from, to)` takes an explicit destination when your game
  has its own picker).
- *Export* (Full edition; the button is hidden in Lite and the transfer
  layer refuses it there) writes a `.ssave` file to `export_folder` (default
  `user://savestead_exports/`) and copies a one-line share code to the
  clipboard (see §7).
- *Backups:* the Backups button opens the row's backup list (newest first);
  Restore asks twice, like Delete, and calls `SaveManager.restore_backup`.
- Rows refresh themselves whenever saves change (`files_changed`,
  `slot_renamed`, `slot_deleted`, `saved`). A refresh never rebuilds while a
  rename editor is open — it waits until the editor closes.

## 3. Load menu

```gdscript
var load_menu: SSLoadMenu = preload("res://addons/save_slots/examples/ui/load_menu.tscn").instantiate()
add_child(load_menu)
load_menu.new_game_started.connect(_on_new_game_started)
load_menu.loaded.connect(_on_loaded)
load_menu.open()
```

**Signals:** `loaded(slot, err)`, `new_game_started(slot, err)`,
`imported(slot, err)`, `closed`.

**Behaviour notes**

- Empty rows are titled "New Game" and their Load button is disabled;
  corrupted rows show "Corrupted save" and cannot be loaded.
- **New Game** starts a game in the first empty slot (`SaveManager.new_game`),
  and every empty row has its own New Game button to start in THAT slot
  (`start_new_game(slot)`). It writes no file — your game must switch to
  gameplay in a `new_game_started` handler, and the first save happens there.
  Starting in a slot that already has a save is refused.
- **Continue** loads the newest save (`SaveManager.continue_game`).
- **Import** (Full edition; the import box is hidden in Lite and the
  transfer layer refuses it there): paste a one-line share code (see §7)
  and press Import — the save
  lands in the first empty slot after the same SHA + validator checks a normal
  load uses. `import_file(path)` does the same for a `.ssave` file.
- Loading with `change_scene_on_load` on replaces the menu's scene with the
  saved scene, so the menu disappears on a successful load — that is expected.

## 4. Pause menu (example)

Add `pause_menu.tscn` to your game scene and call `open()` when the game
pauses. By default the **Esc** key (`ui_cancel`) toggles it.

```gdscript
@onready var pause_menu: SSPauseMenu = $SSPauseMenu

func _unhandled_input(event: InputEvent) -> void:
    # Optional: open() is also wired to Esc inside the menu itself.
    if event.is_action_pressed("pause_game"):
        pause_menu.toggle_pause()
```

**Inspector options**

- `save_menu_scene` / `load_menu_scene` — the scenes opened by the Save/Load
  buttons (defaults: the ready-made ones). Point them at your own scenes to
  replace a menu; a replacement only needs a `closed` signal.
- `title_scene_path` — scene opened by "Quit to Title". Empty means only the
  `quit_requested` signal is emitted and your game decides.
- `pause_action` (default `ui_cancel`).
- `pause_tree` (default on) — pause the scene tree when the menu opens. Off is
  a "soft pause": the menu shows over a still-running game (e.g. multiplayer).
- `confirm_quit` (default off) — the first Quit press only arms the button
  ("Sure?"); the second press quits.

**Behaviour notes**

- The menu pauses the tree itself (when `pause_tree` is on) and runs with
  `process_mode = Always`, so its buttons work while paused. Gameplay nodes
  keep their default mode and freeze; a node that must keep running while
  paused needs its own `process_mode`.
- After a successful load from a sub-menu the game unpauses automatically
  (`resume()`); closing a sub-menu with Close returns to the pause buttons
  and the game stays paused. While a sub-menu is open, Esc closes the
  sub-menu instead of unpausing.

## 5. Making it your own

- **Look:** pick a ready-made `Theme` from `themes/` (`menu_theme` on any
  menu), or restyle with theme overrides / by editing the `.tscn` files. Row
  layout is built in `slot_menu_base.gd::_build_row` (thumbnail + title +
  badge + detail + progress bar + buttons); change it there and both menus
  follow. Row layout exports (`thumbnail_size`, `row_margin_px`,
  `row_separation_px`) cover the common tweaks without code.
- **Different buttons:** subclass `SSSlotMenuBase`, override
  `_add_row_buttons(buttons, slot, info)` (and `_connect_extra_buttons()` for
  header buttons). All the SaveManager wiring stays.
- **Different data in a row:** override `_title_for(slot, info)` /
  `_detail_for(slot, info)`; `info` is exactly what
  `SaveManager.get_slot_info(slot)` returns (`exists`, `corrupted`, `name`,
  `summary`, `location`, `playtime`, `date`, `thumbnail`, `scene`…).
- **Copying a slot:** `SSSaveMenu` has a Copy button (first empty slot) and
  `copy_slot_to(from, to)` for a destination picker. Full edition only —
  in Lite the button is hidden and a direct call is refused (no slot 2).
- **Slot counts:** all menus show 5 slots by default, and `SaveSlotList`
  (the card-list node) does too since 1.0. In Lite the ready-made menus
  cap themselves to slot 1 (via `get_slot_limit()`), whatever
  `slot_count` is set to.

## 6. Title screen, profiles, timeline, sync conflicts

- **Title screen** (`title_menu.tscn`): set `game_title`, connect `continued`
  / `new_game_started` / `settings_requested`. Continue loads the newest save;
  the label above it is a `SSSaveSlotLabel` ("Continue (Night 3)"). Settings
  only emits a signal — show your own options screen.
- **Profile picker** (`profile_menu.tscn`, **Full edition only — not in Lite**): `profile_changed` /
  `profile_created` / `profile_deleted`. Select switches the active profile
  (a hard session boundary in SaveManager); Create makes one from the LineEdit;
  Delete asks twice and cannot remove the default or the active profile.
  Deleting removes the profile from the list only — its files are kept.
- **Timeline** (`timeline_menu.tscn`): manual saves + autosaves + backups,
  newest first, each with date, thumbnail and playtime. The timeline reads
  the autosave slots from `SaveManager.get_autosave_slots()` — empty while
  the rotation is off (the default); enable it with
  `set_autosave_slots([101, 102, 103])` or the `autosave_slot_count`
  setting (rotation always starts at slot 90). Backup points restore in
  place; manual/autosave points load. In Lite the timeline shows slot 1
  only: autosave slots above 1 and backups beyond the single one Lite
  keeps are filtered out, so it never offers a point Lite would refuse.
- **Sync conflict** (`sync_conflict_menu.tscn`, **Full edition only — not in Lite**): call
  `show_conflict(slot, other_path)` when `SaveManager.sync_conflict` fires.
  It shows both saves side by side (date, device, playtime, thumbnail) and
  three choices — keep this device's save, keep the other, or keep both
  (copies this device's save into the first empty slot first, so nothing is
  lost). Connect `resolved(slot, choice, err)`.

## 7. Export / import saves from inside the game

**Full edition only.** In Lite the Export button and the Import box are
hidden, and `SaveTransfer.export_slot()` / `import_slot()` (which
`SSSaveShare` goes through) return `ERR_UNAUTHORIZED` — a direct call
from your own code is refused too, not silently ignored.

`SSSaveShare` (`save_share.gd`) builds on the existing `.ssave` transfer
envelope (base64 + SHA-256, validated by the game's own validator):

- `SSSaveShare.export_file(sm, slot)` → a `.ssave` file in
  `user://savestead_exports/`; `SSSaveShare.export_code(sm, slot)` → a one-line
  code (`SV2:…`, protected with the game's own keys when protection is on) the player can copy/paste anywhere.
  Legacy unprotected `SV1:…` codes import only while protection is off;
  with protection on they are refused (anyone can forge one).
- `SSSaveShare.import_code(sm, code, slot)` / `import_file(sm, path, slot)` →
  installs into an empty slot after the SHA + validator checks; a bad code
  returns an Error and writes nothing.
- The SSSaveMenu Export button does both at once (file + clipboard code); the
  SSLoadMenu Import box pastes a code into the first empty slot.

Export and import go through the manager's protected SV2 API when available (encrypted/signed with the game's
own keys when protection is on). Legacy SV1 codes import through the same guarded manager path, and only while
protection is off — with protection on an unprotected code is refused, never re-sealed. With protection off the
envelope is plain — there is nothing to protect it with.

## 8. Rich slot cards

Each row shows a coloured badge (**Valid** green / **Corrupted** red /
**Autosave** grey), a completion progress bar, the chapter, the difficulty
and the playtime — all from data the game already stores:

- Progress: the `completion_flags` project setting (the same one
  `SaveManager` uses for `completion`); no flags set means no bar.
- Chapter: `extra["chapter"]` passed to `save_game(slot, extra)`, otherwise
  the `location_names` chapter for the saved scene.
- Difficulty: `extra["difficulty"]` passed to `save_game(slot, extra)`.
  Example: `SaveManager.save_game(1, {"difficulty": "Hard", "chapter": "Night 3"})`.

`SSSaveSlotLabel` shows one slot on a title screen with no code:
`Continue ({name})` with a save, `New Game` without one (templates use
`{name}`, `{slot}`, `{chapter}`, `{playtime}`).
`SSSaveToasts` pops a toast whenever `SaveManager.unlock(id)` fires and
whenever a named checkpoint restores (`save_at_point(pos, {"name": "…"})`).
Its `max_toasts` export (default 3) is clamped to 1–20.

## 9. Languages, RTL, keyboard and gamepad

Every menu string goes through Godot's `tr()` with the English text as the
key. The single translation dictionary is `menu_strings.gd` (Arabic included);
`install_translations()` registers it, and the menus call it in `_ready`.
To add a language, add one dictionary there and one line in
`install_translations()` — no menu changes needed.

- `locale` on any menu ("ar" flips the layout to RTL); "" follows the game's
  locale.
- Keyboard/gamepad: opening a menu focuses its first usable button; arrows
  move focus, Enter activates, Tab moves between rows, Esc (`ui_cancel`)
  closes the menu (or the open sub-menu inside a pause menu). Focus is drawn
  by the theme's `focus` stylebox.

## 10. Local time

Save dates display in the player's local time by default in the menus
(`use_local_time` defaults to on; clear it on a menu to show UTC
instead). That is the opposite default from a bare
`SaveManager.format_date()` call, which defaults to UTC — pass
`local_time = true` there for local time. `get_slot_info()["date"]` is
also local time.

For a slot row (and a manual/autosave timeline point) the menu passes
the save's stored `utc_bias_minutes` from `get_slot_info()`, so the
local time shown is exact even across a daylight-saving change; only a
legacy save with no stored bias falls back to the current system bias.
Backup dates carry no stored bias, so they use the current bias and a
backup from across a DST change can display an hour off.

## 11. Tests

The `tests/` folder ships in the Dev package only — it is not in the Release or Lite packages, so these commands need that package (or your own copy of the tests).

`addons/save_slots/tests/menu_tests.gd` drives the three menus headless
through their own methods and through simulated button presses
(`button.pressed.emit()`), and checks the results in SaveManager
(save → file exists and verifies, load → state restored, rename, delete,
corrupted rows, Continue, scene-changing loads, pause open/resume/quit).
Run it in a project that has the addon enabled:

```
godot --headless -s addons/save_slots/tests/menu_tests.gd
```

Exit code 0 = all passed. It also exposes `run(tree, check)` in the same
style as the other suites, so it can be wired into `tests/run_tests.gd`
later with one `preload` + one call.

`addons/save_slots/tests/menu_tests_w3.gd` covers the additions the same
way (i18n/RTL, rich cards, Copy/Export/Backups, slot-picking New Game, pause
exports, profiles, sync conflicts, share codes, timeline, title screen,
labels, toasts, keyboard focus, themes, local time). It is already wired
into `tests/run_tests.gd`, right after `menu_tests.gd`. Full suite:

```
godot --headless -s addons/save_slots/tests/run_tests.gd
```

Visual check (Xvfb): `xvfb-run -a godot --path <proj> -s <script>` that
instantiates a menu, waits for `RenderingServer.frame_post_draw`, and saves
`root.get_texture().get_image()` — use it to screenshot the save menu (Dark/Gold),
the title screen and the Arabic RTL menu.

## No-code UI nodes

Three nodes for custom screens that need no script at all — they talk to
`SaveManager` only through its public API, like the menus above:

- **`SSSaveLiveValue`** (a Label): shows one live value — a flag, a custom
  value or a global value. Set `Value Source`, `Value Key` and `Template`
  (`{value}` / `{key}`, e.g. `Gold: {value}`); a missing key shows
  `Missing Text` (`—` by default) instead of breaking the HUD. Numbers
  follow `Value Format` (`%.0f` by default). Refreshes itself on the
  manager's save/load/flag signals, or call `refresh()` / read
  `current_value()`.
- **`SSSaveButtonAction`** (a Button): the button IS the action. Set `Action`
  (Save / Load / New Game / Continue / Delete / Quick Save / Quick Load)
  and `Slot Number` (`-1` = the slot being played; Load/Delete fall back to
  the last played slot). `Force Save` saves anywhere even in Save Points
  Only mode. The result arrives on `action_finished(action, err)`; a missing
  manager disables the button instead of crashing.
- **`SSSavePanelToggle`** (a Button): shows / hides any Control. Set
  `Target Panel` and `Toggle Behavior` (toggle / show-only / hide-only);
  `Hide Target On Ready` starts the panel closed. `toggle()` /
  `show_panel()` / `hide_panel()` are public for code, and `panel_toggled`
  reports the new state.

Related, in `settings/` (same idea, for player options rather than
saves): `SSSaveGameSettings` (volumes / fullscreen / V-Sync / rebinding logic)
with the ready-made `SSSettingsMenu` scene. See the main README.
