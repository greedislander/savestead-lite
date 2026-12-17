# Savestead Lite 1.0 — free edition

> The **Full manual** ships inside this package at `addons/save_slots/README.md`. It describes the Full edition; this file is the authority on what Lite cuts or refuses. Where the two disagree about Lite, this file wins.

**One save slot. One profile. One backup. A physically separate build.**

Lite is a real, shippable save system — not a demo that corrupts your game.
A jam game or a demo ships fine on it. What Lite will never be is a free
replacement for the Full edition: every limit below is enforced in
code (an explicit refusal, never a silent no-op), and the Full-only
implementation is not included in this package at all — there is no
constant or setting to flip that switches it on, and every cut is something
a growing game pays for.

**Requires Godot 4.4.1 or newer** (same as the Full edition). Verified 2026-12-16: fresh-install imports of the shipped Release and Lite packages exit 0 with 0 script errors on Godot 4.4.1 and 4.8, the demo save/load round-trip passes on both engines in both editions, and the editor GUI (plugin enable, setup wizard, the four bottom-panel tabs — Live/Logs showing the Full-only notice in Lite — the Tools menu incl. Generate missing UUIDs, and the SaveProperties Properties dropdown) was driven live in the Godot 4.4.1 and 4.5 editors.

**Full edition: $15** on itch.io: https://gon44.itch.io/savestead. Documentation: https://www.savestead.tech/docs. Upgrading changes
nothing in your game code: Lite saves open in Full as-is (same format,
same providers, same encryption).

## Demo (separate, deletable)

**Savestead Showcase — Sunny Vale**, a playable demo, ships in its own folder outside the
addon at `savestead_demo/demo.tscn` — the same scene as the Full
edition, limited to one slot and the default profile (slots 2-3 are shown
locked). Menu with Continue, slot cards with thumbnails and backups,
pause, settings, autosave and state that survives save/load, built as
readable scenes and nodes, genuinely using 9 of the 13 Savestead
nodes (the demo README explains the four absences). Live editing is
a Full-edition editor feature: in Lite the Live tab shows the
Full-only notice, so run the same demo in Full to edit health,
cherries, flags and inventory from the panel's Live tab while it
plays. A pictured guide to every node is in
`addons/save_slots/docs/nodes-guide.md`.
Delete the `savestead_demo/` folder to remove it; nothing else depends on it.

- **Documentation** — https://www.savestead.tech/docs
- **Lite (free, MIT)** — this edition is MIT-licensed; see
  `addons/save_slots/LICENSE`.
- **Full edition** — $15 on itch.io: https://gon44.itch.io/savestead

Platforms: Windows and Linux are tested, and Android was tested by the author on a real phone; macOS has not been tested on a real Mac, iOS is not verified on a real iOS device, and the web export was not re-verified for this build. Lite has no Steam/cloud sync code; Steam Auto-Cloud can still sync the
local save files itself (Project > Tools > Savestead > Steam Auto-Cloud
values). The Full edition's Steam bridge stays experimental and
mock-tested only (never verified against a real Steam client).

Settings: the everyday ones show first; the detail options stay hidden
until **Advanced Settings** is on. The Full-only settings
(world persistence, delta strategy, storage/cloud mode, autosave
rotation, per-profile global data, Ironman/New Game+) are not
registered in Lite at all. Checksum, crash recovery,
validate-on-save and verify-after-save are always on, not settings; save
slot-menu and `get_slot_info()` dates display in the player's local time (the ready-made menus default to local time too), while a bare `format_date()` call defaults to UTC (pass `local_time=true` for local time). Autosave writes slot 1 (rotation to dedicated slots is Full-only). Staged/autosave/async-load slice budgets adapt to the frame
time, autosaves defer whole frames under backpressure (bounded), and a
single large value is encoded/decoded in slices across frames;
`get_stage_report()` reports a per-operation `_summary`. Suite: the Full development suite gives 4,853 checks on Godot 4.8, 0 failing. Lite ships no test suite and no Full code; it is verified by fresh-install import, the demo round-trip and an unlock-attempt test (below).

## Quick Start (Lite)

1. Copy `addons/save_slots` into your project's `addons` folder, enable it in **Project > Project Settings > Plugins**, restart the editor. The Setup Wizard opens once — press **Apply setup** (Lite offers the Platformer preset only), then **Close**.
2. In your menu scene, put a `SaveAction` under a button (Start a new game in this slot, Slot Number = 1) and connect `succeeded` to your scene change. Add a `SaveProperties` node to the player, add `position` to its Properties array, and give it a UUID: save the scene, close its tab, then run **Project > Tools > Savestead > Generate missing UUIDs**. A `SaveProperties` without a UUID is never registered, so none of its data is saved — this is the step first-timers miss.
3. Play the menu scene, New Game, **F5** to quicksave. The **Save Inspector** bottom panel shows slot 1 filled. Quit, press **Continue**, and you are back where you saved.

**Where Lite saves:** the one (default) profile keeps its saves in
`user://saves/profiles/default/` — slot 1, its thumbnail, backup,
checksum, the shared `global.sav` and its `.trash/` all inside that
folder, exactly where Full keeps the default profile. The `saves/`
root holds only `profiles.json` (which Lite never writes) and small
bookkeeping. Saves an older build wrote directly in the root move
into `profiles/default/` automatically, losslessly (conflicts are
left in place and logged).

Lite limits that matter here: slot 1 only, one profile, one backup. Everything else in these three steps works exactly as in Full. Full details: `addons/save_slots/docs/quick-start.md` and the README's Start here.

## What Lite is in 1.0

One slot, one profile, one backup, with every cut feature in the table below refused by an explicit
error (never a silent no-op). Lite shares the Full 1.0 core save engine and editor work, in a physically separate build with the Full-only implementation removed: per-slot sizes in the Save Inspector, the migration dry run on a save's right-click menu, the panel settings (export folder, log
limit), the unified slot `-1` ("the slot being played") in `SaveSlot` and `SaveAction`, and the
trash view — deleting a slot trashes it in Lite too, and restore works from the panel. Live save/load timings in the Logs tab are **Full-only**: Lite refuses the debugger bridge, so the Logs tab shows a Full-only notice and no live timings arrive there — read them in code with `get_save_performance_report()` / `get_stage_report()`. Lite also
**never loads pre-existing profiles** listed in `profiles.json` (§ Profiles): a file carried over
from Full (or hand-written) cannot smuggle extra profiles — each one a second slot 1 — into Lite.

## Lite vs Full — exact comparison

| Feature | Lite 1.0 | Full 1.0 | Why the line is here |
|---|---|---|---|
| Slot copying, bulk migration, editor test slot, cloud game namespace | **Refused / absent in Lite** | Full | These are Full workflow/cloud features; Lite refuses them explicitly. |
| Save slots | **1 (slot 1 only)** — any other slot refused with `ERR_INVALID_PARAMETER` (31) | Unlimited | A 2nd slot is a 2nd playthrough — the first thing a growing game needs, and the first upgrade a growing game needs. |
| Profiles | **1 (the default)** — `create_profile()` returns `null` | Unlimited | A 2nd profile is a 2nd slot 1 smuggled in; it would defeat the one-slot limit. |
| Pre-existing profiles in `profiles.json` | **Never loaded** — skipped in memory, file left byte-for-byte untouched so Full restores them on upgrade; `profiles.save()` never writes in Lite | Loaded normally | Lite always runs the default, whatever the file says. |
| Rename / delete / switch profile | Refused | Full API | Renaming/switching would rewrite `profiles.json` and destroy the skipped Full profiles — so Lite refuses instead of deleting user data. |
| Backups | **1 max** (0 = none; setting 5 still keeps one) | Rotating 0–10 (default 3) | **Decision: 1, not 0.** 0 backups would mean one corrupt save = total progress loss, and a free user would blame the addon, not the limit. 1 keeps the crash-safety promise (the newest save is always recoverable); the *history* — restoring from 2–10 saves back — is what Full sells. |
| Restore backup | Index 1 only; index ≥ 2 refused (31); restoring onto the live session's slot refused with `ERR_BUSY` — `end_session()` first | Any index | Same as above: one safety net, no history. |
| Delta saves | **Off** — always full saves, even if the project sets `save_strategy = delta`; no `.delta` sidecar is ever written | Full or delta | Delta writes only what changed since the last full save (smaller writes; choose it for write size, not to shorten a save — see Responsiveness below). A one-slot Lite game doesn't need it; a big open-world game may, for write size — and pays for it. |
| World persistence (entities / regions / relationships / tombstones) | **Off** — `set_world_region()` / `register_world_entity()` / `move_world_entity()` return `false`/`""`, `get_world_save_consistency()` returns `"disabled"` | On (`validated` / `optimized`) | The open-world layer is the flagship pro feature. Lite still saves plain node state (below), so only the world *graph* is cut. |
| Spawned objects (`SaveSpawned`) | **Kept** — restores via the legacy capture path, which does not need the world graph | Kept (world graph + legacy path) | Spawned restore is core save behaviour, not world tooling; cutting it would make Lite saves visibly wrong. |
| SavePoint2D / 3D, checkpoints, respawn | **Kept** | Kept | The signature feature. Lite must prove it, not hide it. |
| Autosave, quick save/load, save-on-quit, save-on-level | **Kept** | Kept | Core save behaviour; the trial must feel like the real thing. |
| Flags / counters, custom data, shared global data | **Kept** | Kept | Core save behaviour. |
| Thumbnails | **Kept** | Kept | Visual proof of the engine; sells the addon. |
| Validation (built-in rules + your own `add_validation_rule`) | **Kept** | Kept | Correctness, not a premium: a Lite save must still refuse corrupt data. |
| AES-256 encryption + HMAC-SHA256 signing, atomic writes, checksums, crash recovery | **Kept** | Kept | Trust. A free edition that loses saves or ships unsigned files would poison the product's reputation. |
| Serializers | Built-in 3 kept (`var_text` / `binary` / `json`); **custom providers refused** (`register_serialization_provider()` returns `false`) | 3 built-in + custom providers | Custom formats / modding hooks are pro-dev extensibility. Lite saves stay openable in Full (same 3 formats). |
| Migrations | Built-in 1→2 kept; **custom migrations refused** (`register_migration()`, `migrate_rename_*` are no-ops with an error) | Built-in + custom | A Lite game has one slot: a format change is a fresh start, not a migration problem. Games with live players and old saves pay for migrations. |
| Cloud sync (compare / resolve conflicts) | **Refused** — `compare_slot_with_file()` returns `"unknown"`, `resolve_sync_conflict()` and `sync_slot()` return `ERR_UNAUTHORIZED` (4) | Full vector-clock sync | Multi-device play is a released-game problem, not a jam-game problem. Refusing before touching any file means Lite can never overwrite a save by "resolving" wrongly. |
| `.ssave` transfer (export / import) | **Refused** — `SaveTransfer.export_slot()` / `import_slot()` return `ERR_UNAUTHORIZED` (4); panel Export/Import buttons refuse with a message | Full | Sharing save files between players/devices is a pro workflow. |
| Readable JSON slot export (panel) | **Refused** | Full | Same as above — it is an export path. (The diagnostic JSON report is still available: it inspects, it doesn't export a playable save.) |
| Debugger bridge (live flag editing while the game runs) | **Refused** — never registered; `_on_debugger_message()` returns `false`; the editor plugin does not install any capture, so the Logs and Live tabs show the Full-only notice | Full live editing | The single most "pro tool" feature in the addon. Lite users edit flags in code; Full users edit them live. |
| Editor panel (Save Inspector, Live, Logs, Project Check, diagnostic JSON) | **Kept**; "+ New profile…" row hidden, Export/Import refuse, profile right-click menu opens with every action disabled and labelled (Full adds switch / rename / delete) | Full | The panel is how a developer *evaluates* the addon — hiding it would hide the product. Only the cut features are hidden/refused inside it. |
| Pre-export check | **Kept** (advisory, as in Full) | Kept | — |
| `get_max_slot_count()` | Returns `1` | Returns `0` (no maximum) | Honest API: code asking the limit gets the Lite answer. |
| Game modes (Ironman / New Game+ / Roguelike) | **Refused** — `start_ironman_run()` / `start_new_game_plus()` / `start_roguelike_run()` return `ERR_UNAUTHORIZED` (4) | Full | Run modes are a released-game feature, not a jam-game one. |
| Setup Wizard presets | **platformer only** — any other preset is refused | All five presets | One preset proves the wizard; the rest are a reason to upgrade. |
| Ready-made menus | Save / Load / Pause / Timeline / Title kept, capped to slot 1 (the timeline also filters out autosave slots and backups beyond Lite's limits, and the Copy / Export / Import buttons are hidden); **Profile Picker and sync-conflict screen are Full-only** (scenes absent) | All menus | Profiles and cloud conflicts are Full problems. |
| Menu themes | **Dark/Gold only** — Fantasy / Sci-Fi themes absent | All three themes | One theme proves the look; the other two are Full-only. |
| Autosave rotation slots | `set_autosave_slots([101, 102])` drops both; `[1]` is kept | Full rotation | Autosave rotation across dedicated slots is a Full feature. |
| Trash | **Kept** — delete trashes, restore works from the panel | Kept | Deleting must stay recoverable in every edition. |
| Game settings system (`SSSaveGameSettings` + `SSSettingsMenu`) | **Kept whole** — volumes, fullscreen, V-Sync, key/joypad/mouse rebinding with reset | Kept | Player options are part of a trustworthy save system — same logic as keeping SavePoint2D/3D in Lite. |
| SaveTrigger (save / load / checkpoint on signal, key, timer, body-entered) | **Kept whole** — a basic save device like SavePoint | Kept | Cutting it would weaken "one slot that never loses data". |
| No-code UI nodes (`SSSaveLiveValue` / `SSSaveButtonAction` / `SSSavePanelToggle`) | **Kept whole** | Kept | Display/buttons over the public API; they open no Full feature. |
| Custom Resource data types (registered types round-trip) | **Kept whole** — part of the core serializer allow-list | Kept | Restricting it would break saving ordinary game data. |
| Whole-file GZIP compression | **Full-only for writing** — Lite always stores `none` (`set_compression("gzip")` is refused, `get_compression()` returns `"none"`); **compressed saves still load** (per-file auto-detect) | Opt-in `gzip` | Disk-space saving is a classic Pro feature; a one-slot Lite game gains almost nothing from it. |

## Responsiveness

Lite shares the Full edition's staged-save, autosave and async-load
pipeline: capture and encoding spread across frames in small slices whose
budgets adapt to the observed frame time, autosaves defer whole frames
under backpressure (bounded, so they still complete), and one large value
is encoded, decoded and detached in slices across frames. Async load buys a
responsive loading screen with progress events, not a shorter total wait;
spreading work out does not shorten the total. This is not a zero-hitch
guarantee: a single `_save_data()`/`_load_data()` callback still runs as one
unit. Lite has no world persistence, no delta saves and no `optimized`
consistency mode, and always writes full saves. Savestead does not quote
save or load times — what a save costs depends on your game and the
player's hardware; `get_save_performance_report()` / `get_stage_report()`
show the timings in your own game.

## Why Lite never loads pre-existing profiles

**The problem this prevents:** if Lite loaded every profile listed in
`user://saves/profiles.json`, a file carried over from Full (or hand-written)
would give Lite two or three profiles — each a second slot 1, defeating the
one-slot limit.

**How Lite enforces it (Lite tree only, `core/save_profile_manager.gd`):**

1. `_load_profiles()` installs **only the default profile** and never
   reads `profiles.json` at all; the active profile is always `default`,
   whatever the file says.
2. `save()` **never writes** in Lite. Writing would rewrite `profiles.json`
   with only the default and silently *delete* the skipped Full profiles
   from disk. Lite leaves the file byte-for-byte intact, so upgrading to
   Full restores those profiles exactly.
3. `create_profile()` returns `null`, `rename_profile()` returns `false`,
   `set_active_id()` accepts only re-activating the default; everything
   else returns `false` with an explicit `Savestead Lite: …` error.

In verification, a project seeded with a `profiles.json` containing `default` plus two extra profiles (one of them active) loads in Lite as **1 profile, active = `default`**; creating or switching profiles is refused, and the file on disk is left byte-for-byte identical, so upgrading to Full restores those profiles exactly. The same verification edits Lite's edition constants to Full-sized values and sets hostile project settings (`backup_count = 5`, `save_strategy = delta`, world persistence on, cloud/Steam storage mode, GZIP compression, autosave rotation slots): slot 2, extra profiles, backup 2, world, cloud, Steam, delta, transfer and GZIP writing still refuse, because that code is not in the package.

## Verification (Lite 1.0)

Verified 2026-12-16: the Full development suite gives 4,853 checks on
Godot 4.8, 0 failing. Lite is a physically separate build with the
Full-only implementation removed, so it is verified directly:
fresh-install imports of the shipped Release and Lite packages exit 0
with 0 script errors on Godot 4.4.1 and 4.8, the included demo's
save/load round-trip passes on both engines in both editions, slot 1
save/load and backup-1 restore work, and an unlock-attempt test —
edition constants edited to Full-sized values plus hostile project
settings (`backup_count = 5`, `save_strategy = delta`, world
persistence on, cloud/Steam storage mode, GZIP compression, autosave
rotation slots) — still cannot widen Lite: slot 2, extra profiles,
backup 2, world, cloud, Steam, delta, .ssave transfer and GZIP
writing refuse with an explicit error, because that code is not in
the package.

## Licence

Savestead Lite is MIT-licensed: use, copy, modify and redistribute it
under the MIT terms in `addons/save_slots/LICENSE`, keeping the
copyright and permission notices. The MIT licence covers this Lite
edition only; it does not license the Full edition, which is sold
separately under a commercial licence for individual developers.

## Upgrading to Full

Replace `addons/save_slots` with the Full edition's folder and re-enable
the plugin. Nothing in your game code changes: Lite saves open in Full
as-is (same format, same providers, same encryption), profiles skipped
by Lite in `profiles.json` load again, and the limits in the table above
lift. Full edition: $15 — see
https://gon44.itch.io/savestead and https://www.savestead.tech/docs.
