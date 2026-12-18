# API reference

Every `SaveManager` function and signal in Savestead Lite.
Lite has one slot, one profile and one backup. Functions
marked **Full** exist in the code but return a clear error
in Lite. Everything else works as written.

Most functions return an `Error`. `OK` means it worked.
Slot `-1` means the slot being played right now.

## Good to know

- The trash never empties itself. There is no expiry date and no
  size limit. Call `empty_trash()` now and then if your game
  deletes the slot often.
- Restoring or importing over the slot being played is refused
  while the session is live. Call `end_session()` first.
- Old saves from before profiles existed move into
  `profiles/default/` by themselves, once. Nothing is overwritten.
- Renamed a scene after shipping? `register_scene_alias(old, new)`
  at startup keeps old saves loading.
- A damaged or edited save fails its checks, and the backup
  restores instead. The player keeps playing.
- Full-only calls in Lite return a clear error. They never fail
  silently, and there is no setting that turns them on.

## Start, save, load

| Call | Returns | What it does |
|---|---|---|
| `new_game(slot)` | Error | Start a session in a slot. Writes nothing yet; the first save does. |
| `save_game(slot = -1)` | Error | Queue a save. OK means accepted, not yet on disk. |
| `await save_game_async(slot = -1)` | Error | Save and wait for the real result. Use before quitting or showing "Saved!". |
| `save_game_staged(slot = -1)` | Error | Save spread across frames, so a big save does not hitch one frame. |
| `save_current_state()` | Error | Save the current slot as it is now. |
| `save_current_state_staged()` | Error | Same, spread across frames. |
| `save_at_point(position = null, data = {})` | Error | Save with a respawn position, like a save point does. |
| `save_at_point_staged(position = null, data = {})` | Error | Same, spread across frames. |
| `load_game(slot, change_scene = true)` | Error | Load a slot. Watch the `loaded` signal too. |
| `load_game_async(slot)` | Error | Load spread across frames. Progress comes through `load_progress`. |
| `is_async_load_active()` | bool | True while an async load is running. |
| `await continue_game()` | Error | Load the most recent save. For a Continue button. |
| `reload_last_save()` | Error | Load the current slot again from disk. |
| `end_session()` | void | Stop playing the current slot. Autosave stops with it. |
| `end_run(reason = "")` | Error | End the run, for roguelike and Ironman style games. |
| `schedule_save(slot = -1, delay = 0.0)` | int | Ask for a save soon instead of right now. Returns a request id. |
| `set_autosave(seconds)` | void | Change the autosave interval at runtime. 0 turns it off. |
| `get_autosave_slots()` | Array | Slots autosave rotates through. |
| `set_autosave_slots(slots)` | void | Set the slots autosave rotates through. |
| `prewarm()` | void | Do first-save setup early, for example on a loading screen. |

## Slots

| Call | Returns | What it does |
|---|---|---|
| `has_save(slot)` | bool | True if the slot has a save. |
| `get_slot_info(slot)` | Dictionary | What a slot card shows: name, date, playtime, thumbnail, summary. |
| `list_slots()` | Array | Info for every slot that exists. |
| `get_slot_ids()` | Array[int] | Slot numbers that exist. |
| `get_discovered_slot_ids()` | Array[int] | Slot numbers found on disk. |
| `get_discovered_slot_count()` | int | How many slots were found on disk. |
| `get_slot_count()` | int | How many slots exist. |
| `get_slot_limit()` | int | Slot limit of this edition. 1 in Lite. |
| `get_max_slot_count()` | int | Highest slot number allowed. |
| `get_last_slot()` | int | The slot played most recently. |
| `get_slot_name(slot)` | String | The name the player gave the slot. |
| `set_slot_name(slot, text)` | Error | Name a slot. |
| `set_slot_summary(text)` | void | The extra line on the slot card, for example "Level 3". |
| `copy_slot(from_slot, to_slot)` | Error | Copy one slot over another. |
| `delete_slot(slot)` | Error | Delete a slot. It goes to the trash folder first. |
| `delete_slot_permanently(slot)` | Error | Delete a slot for good, skipping the trash. |
| `format_date(unix_time)` | String | Format a save date for display. Local time is a setting. |
| `format_playtime(seconds = -1)` | String | Format playtime for display, for example "2h 15m". |

## Backups, trash, recovery

| Call | Returns | What it does |
|---|---|---|
| `get_backups(slot)` | Array | Backups kept for a slot, newest first. |
| `restore_backup(slot, index = 1)` | Error | Bring back a backup. Index 1 is the newest. |
| `list_trash()` | Array | Deleted slots waiting in the trash folder. |
| `restore_from_trash(trash_name)` | bool | Bring a deleted slot back from the trash. |
| `empty_trash()` | int | Delete the trash for good. Returns how many entries went, or -1. |
| `verify_save(slot)` | bool | Check a save file is intact, without loading it. |
| `recover_saves()` | int | Repair damaged saves from their backups. Returns how many. |
| `get_recovery_report()` | Array | What the last recovery did. |
| `get_save_health(slot)` | Dictionary | Health of one slot: checks, backup state, problems found. |

## Profiles

| Call | Returns | What it does |
|---|---|---|
| `create_profile(display_name)` | Dictionary | Make a new profile (a new player) and return it. |
| `list_profiles()` | Array | All profiles. |
| `get_active_profile()` | Dictionary | The profile being played. |
| `get_active_profile_id()` | String | Id of the profile being played. |
| `set_active_profile(id)` | bool | Switch to another profile. |
| `rename_profile(id, new_name)` | bool | Rename a profile. |
| `delete_profile(id)` | bool | Delete a profile. Switch away from it first in code. |
| `purge_profile_files(id)` | bool | Delete a profile and all its save files. |

## Your data: flags, custom, global

| Call | Returns | What it does |
|---|---|---|
| `set_flag(flag, value = true)` | Error | Set story state that belongs to one slot. |
| `get_flag(flag, default = false)` | Variant | Read a flag. |
| `has_flag(flag)` | bool | True if the flag was set. |
| `add_to_counter(flag, amount = 1)` | int | Add to a numeric flag and return the new value. |
| `set_custom(key, value)` | Error | Store your own data in the slot, for example an inventory. |
| `get_custom(key, default = null)` | Variant | Read your own data back. |
| `set_global(key, value)` | Error | Store data shared by all slots. Survives New Game. |
| `get_global(key, default = null)` | Variant | Read shared data. |
| `has_global(key)` | bool | True if the shared key was set. |
| `erase_global(key)` | Error | Remove one shared key. |
| `add_to_global_counter(key, amount = 1)` | int | Add to a shared counter and return the new value. |
| `save_global()` | Error | Write shared data to disk now. |
| `delete_global()` | Error | Delete all shared data. |
| `unlock(id)` | Error | Mark something unlocked, shared across slots. |
| `is_unlocked(id)` | bool | True if it was unlocked. |
| `get_unlocked()` | Array | Everything unlocked so far. |
| `set_user_setting(key, value)` | Error | Store a player option, like a volume level. |
| `get_user_setting(key, default = null)` | Variant | Read a player option. |

## Nodes and scenes

| Call | Returns | What it does |
|---|---|---|
| `register(node)` | void | Register a node so its state is saved. Nodes usually do this themselves. |
| `key_for(node)` | String | The save key of a registered node. |
| `scene_ready(root)` | void | Tell Savestead a scene finished loading, so state can be applied. |
| `watch_scene_container(container)` | void | Watch a container whose child scenes change, like a level holder. |
| `unwatch_scene_container(container)` | void | Stop watching that container. |
| `register_spawned(node)` | void | Remember an object created while the game runs. |
| `forget_spawned(node)` | void | Stop remembering a spawned object. |
| `register_scene_alias(old_path, new_path)` | void | You renamed or moved a scene. Old saves still find it. |
| `restrict_scenes_to(prefixes)` | void | Only allow saves to load scenes under these paths. |

## Live values (editor Live tab)

| Call | Returns | What it does |
|---|---|---|
| `get_live_data()` | Dictionary | All live values of the running game. |
| `get_live_value(path)` | Variant | Read one live value by path. |
| `set_live_value(path, value)` | Error | Change one live value while the game runs. |
| `list_live_keys(prefix = "")` | Array | Live value paths, optionally filtered. |

## Ironman, roguelike, New Game+

| Call | Returns | What it does |
|---|---|---|
| `is_ironman()` | bool | True in Ironman mode: one save, death ends it. |
| `set_ironman_mode(enabled)` | void | Turn Ironman mode on or off. |
| `start_ironman_run(slot)` | Error | Start an Ironman run in a slot. |
| `on_player_death()` | Error | Call when the player dies. Ironman and roguelike rules apply. |
| `start_roguelike_run(slot)` | Error | Start a roguelike run. With consume-on-load, a save loads once. |
| `start_new_game_plus(slot, keep_flags = [])` | Error | New Game+ in a slot, keeping the flags you name. |

## Migrations and validation

| Call | Returns | What it does |
|---|---|---|
| `register_migration(from_version, fn)` | void | Convert old saves when your data shape changes. Raise `save_version` too. |
| `migrate_rename_flag(from_version, old, new)` | void | Rename a flag in old saves. |
| `migrate_rename_custom(from_version, old, new)` | void | Rename a custom key in old saves. |
| `migrate_rename_state(from_version, old, new)` | void | Rename a node-state key in old saves. |
| `migrate_rename_global(from_version, old, new)` | void | Rename a shared key in old saves. |
| `preview_migration(slot)` | Dictionary | See what a migration would do to a slot, without doing it. |
| `dry_run_migration(data)` | Dictionary | Test a migration on save data in memory. |
| `run_migration_dry_run(data)` | Dictionary | Same dry run, other name. |
| `migrate_all_slots(apply = false)` | Dictionary | Migrate every slot. Without `apply`, it only reports. |
| `migrate_global()` | Dictionary | Migrate the shared data. |
| `add_validation_rule(name, fn)` | int | Add your own check on save data. Returns a rule id. |
| `remove_validation_rule(id)` | bool | Remove a validation rule. |
| `validate_save(data)` | Array | Run the checks on save data and return problems found. |

## World state (Full)

| Call | Returns | What it does |
|---|---|---|
| `set_world_region(region_id, state)` **Full** | bool | Store what happened in a region. |
| `get_world_region(region_id)` **Full** | Dictionary | Read a region's stored state. |
| `set_current_world_region(region_id)` **Full** | void | Say which region the player is in now. |
| `register_world_entity(node)` **Full** | String | Track a world object, like a chest. Returns its id. |
| `mark_dirty(target)` **Full** | bool | Mark a world object changed, so it is written next save. |
| `set_entity_region(uuid, region_id)` **Full** | bool | Move a tracked object to another region. |
| `move_world_entity(uuid, region_id)` **Full** | bool | Move a tracked object, optionally under a parent. |
| `set_entity_relationship(uuid, relation, target_uuid)` **Full** | bool | Link two tracked objects, for example a key and its door. |
| `get_world_state_health()` **Full** | Dictionary | Problems found in the world state, if any. |
| `get_world_save_consistency()` **Full** | String | How world saves stay consistent: the current mode. |
| `get_last_world_barrier()` **Full** | Dictionary | Details of the last world-save checkpoint. |

## Save folder, cloud, Steam

| Call | Returns | What it does |
|---|---|---|
| `get_save_folder()` | String | Where saves live right now. |
| `set_save_folder(path, copy_existing = true)` | Error | Move saves to a folder the player picked. |
| `reset_save_folder()` | Error | Go back to the default save folder. |
| `get_save_files()` | PackedStringArray | Save files in the current folder. |
| `refresh_from_cloud()` | Error | Pull newer saves from the synced folder. |
| `sync_slot(slot)` | Error | Sync one slot with the other copy. |
| `compare_slot_with_file(slot, other_path)` | String | Which copy is newer: mine, theirs, or same. |
| `resolve_sync_conflict(slot, other_path, keep)` | Error | Settle a conflict: keep mine, theirs, or both. |
| `refresh_steam_status()` | bool | Check Steam Cloud again. Steam sync is experimental. |

## Share codes and files

| Call | Returns | What it does |
|---|---|---|
| `export_slot_to_string(slot)` | Dictionary | Make a share code from a slot. The code is in the result. |
| `import_slot_from_string(code, target_slot)` | Error | Load a share code into a slot. |
| `export_slot_to_file(slot, target_path)` | Error | Write a slot to a `.ssave` file the player can send. |
| `import_slot_from_file(source_path, target_slot)` | Error | Load a `.ssave` file into a slot. |

## Thumbnails

| Call | Returns | What it does |
|---|---|---|
| `capture_thumbnail_frame()` | bool | Capture the current frame for the next save's picture. |
| `set_thumbnail_menu_open(open)` | void | Tell Savestead a menu is open, so menu screens are not captured. |
| `is_thumbnail_menu_open()` | bool | True while a menu is marked open. |
| `clear_thumbnail_cache()` | void | Forget captured frames. |

## Protection and settings in code

| Call | Returns | What it does |
|---|---|---|
| `is_encrypted()` | bool | True if saves are encrypted. |
| `is_signed()` | bool | True if saves are signed against tampering. |
| `is_protected()` | bool | True if either protection is on. |
| `refresh_keys()` | void | Re-read the protection keys from project settings. |
| `get_save_mode()` | int | Save anywhere, or save points only. |
| `set_compression(mode)` | void | Compression for save files: off, or a mode name from settings. |
| `get_compression()` | String | Current compression mode. |
| `set_game_namespace(ns)` | bool | Separate this game's saves when several games share a folder. |
| `get_game_namespace()` | String | Current save namespace. |
| `setting_guard_path()` | String | File that records setting changes between runs. |
| `get_setting_flip_warnings()` | Array | Warnings when a setting changed in a way that affects old saves. |

## Serialization and load steps (advanced)

| Call | Returns | What it does |
|---|---|---|
| `register_serialization_provider(provider)` | bool | Plug in your own save format provider. |
| `get_serialization_providers()` | Array | Providers available. |
| `set_serialization_provider(id)` | bool | Pick the active provider. |
| `register_save_section(section_name)` | bool | Add your own section to the save file. |
| `register_resource_type(script_or_path)` | bool | Allow a resource type to be saved. |
| `unregister_resource_type(script_or_path)` | void | Stop allowing that resource type. |
| `register_load_phase(phase_name)` | bool | Add a named phase to loading. |
| `add_load_step(phase, id, callback)` | bool | Run your code during a load phase. |
| `add_async_load_step(phase, id, callback)` | bool | Same, for async loads. |
| `get_save_performance_report()` | Dictionary | How long saves and loads took. |
| `get_stage_report()` | Dictionary | Per-stage timings of the last staged save or load. |
| `reset_performance_report()` | void | Clear the timing report. |

## Signals

| Signal | When |
|---|---|
| `saved(slot)` | A save finished writing. |
| `save_failed(slot, error)` | A save or load failed. Check the error. |
| `save_skipped(slot)` | A save was skipped because nothing changed. |
| `save_progress(phase, fraction, done, total)` | Progress of a staged save, for a progress bar. |
| `loaded(slot)` | A load finished. Read your custom data now. |
| `load_phase_changed(phase)` | Loading moved to a new phase. |
| `load_progress(phase, fraction, current, done, total)` | Progress of an async load. |
| `new_game_started(slot)` | A new game session started. Change scene here if you like. |
| `session_ended()` | The current session ended. |
| `checkpoint_restored(position, data)` | The player respawned at a checkpoint. |
| `about_to_save()` | Last chance to set custom data before writing. |
| `flag_changed(flag, value)` | A flag changed. |
| `global_changed(key, value)` | Shared data changed. |
| `user_setting_changed(key, value)` | A player option changed. |
| `live_data_changed(path, value)` | A live value changed, for example from the Live tab. |
| `slot_deleted(slot)` | A slot was deleted. |
| `slot_renamed(slot)` | A slot got a new name. |
| `files_changed()` | Save files on disk changed. Refresh your menus. |
| `tamper_detected(slot)` | A save failed its checks. The backup takes over. |
| `duplicate_uuid_fixed(old, new, node_path)` | Two nodes shared a UUID. One was given a new one. |
| `profile_added(profile)` | A profile was created. |
| `profile_removed(profile_id)` | A profile was deleted. |
| `profile_renamed(profile_id)` | A profile was renamed. |
| `active_profile_changed(profile_id)` | The active profile changed. |
| `save_folder_changed(path)` | Saves moved to another folder. |
| `sync_conflict(slot, other_path)` | The same slot changed in two places. Ask the player. |
| `steam_sync_failed(path, error, reason)` | Steam sync failed for a file. |
| `steam_sync_conflict(path, verdict)` | Steam has a different copy than this computer. |
| `migration_applied(applied)` | Old saves were converted. The list says what ran. |
| `validation_failed(slot, errors)` | Save data failed a check. |
| `async_save_write_finished(op_id, err)` | A background save write finished. |

## Nodes

Full pictures and setup steps are in [nodes-guide.md](nodes-guide.md).

| Node | What it does |
|---|---|
| `SaveProperties` | Remember properties of a node, like the player's position. Needs a UUID. |
| `SaveSpawned` | Remember objects created while the game runs. |
| `SaveOneShot` | This parent is done forever: a picked-up item stays gone. |
| `SaveFlagSetter` | Write story state on an event, no code. |
| `SaveFlagWatcher` | React when story state changes. |
| `SaveAction` | Make any button save, load, or start a new game. |
| `SaveSlot` | Show one slot on a card of your design. |
| `SaveSlotList` | Build the slot card list for you. |
| `SavePoint2D / SavePoint3D` | A physical place to save, with respawn. |
| `SaveTrigger` | Save, load, or checkpoint on any event. |
| `SaveSettingControl` | Remember an options-menu value. |
| `SaveFolderButton` | Let the player choose the save folder. |

## Settings

In **Project > Project Settings > Savestead**. Everyday
settings show first. The rest appear with Advanced Settings on.
The generated protection keys are hidden on purpose. Do not edit them.

| Setting | What it does |
|---|---|
| `save_mode` | Save anywhere, or save points only. |
| `autosave_seconds` | Autosave interval. 0 is off. Skipped when nothing changed. |
| `autosave_on_level` | Save when a new level finishes loading. |
| `save_on_quit` | Save when the game closes. Works in both save modes. |
| `backup_count` | Rotating backups per slot, 0 to 10. |
| `consume_on_load` | A save loads once, then deletes itself. For roguelikes. |
| `quick_save_action / quick_load_action` | Input actions for quicksave and quickload. F5 and F9 by default. |
| `autosave_slot_count` | How many slots autosave rotates through. |
| `global_per_profile` | Shared data per profile instead of one for all. |
| `ironman_mode` | One save, death ends the run. |
| `ngp_keep_flags` | Flags New Game+ keeps by default. |
| `save_thumbnails` | Store a screenshot with each save. |
| `thumbnail_width / thumbnail_height` | Screenshot size. Height 0 keeps the aspect ratio. |
| `thumbnail_format / thumbnail_quality` | png, jpg or webp, and quality for jpg/webp. |
| `summary_template` | Extra line on a slot card. `{location}`, `{playtime}`, `{completion}` and your flags work. |
| `completion_flags` | Flags counted toward the completion percent. |
| `declared_flags` | Flags your game declares up front, for the editor tools. |
| `save_version` | Raise when your data shape changes, then register a migration. |
| `serialization_provider` | Which save format provider writes the file. |
| `world_persistence` | Remember entities and regions. Full only. |
| `auto_register_persistent` | Register nodes in the `persistent` group automatically. |
| `location_names` | Friendly names for places, shown on slot cards. |
| `encrypt_saves` | AES-256 encryption. Off gives readable, modding-friendly saves. |
| `sign_saves` | HMAC signing. A changed file is caught and the backup restores. |
| `bind_to_device` | Tie saves to this computer. Ignored in cloud modes and the editor. |
| `encryption_passphrase` | Your own passphrase instead of generated keys. Changing it after release locks old saves out. |
| `save_strategy` | Full writes, or delta writes of only what changed. Delta is Full only. |
| `storage_mode` | Where saves are stored: local, synced folder, or Steam. |
| `compression` | Compress save files to make them smaller. |
| `world_save_consistency` | How world state stays consistent during a save. |
| `log_level` | How much Savestead writes to the Logs tab. |
| `display_local_time` | Show save dates in the player's local time. |
| `validate_on_save / verify_after_save` | Check data before writing, and read it back after. Always safe to leave on. |
| `max_save_bytes / max_depth / max_decode_items / max_entities` | Safety limits for reading save files. Defaults fit normal games. |
| `thumbnail_gap_ms` | Smallest gap between thumbnail captures. |

Support: support@savestead.tech

Made by greedislander.
