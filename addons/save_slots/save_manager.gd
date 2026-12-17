extends Node
## Autoload "SaveManager" - the main API. It is split into modules:
##
## core/save_logger.gd logging and error reports
## core/save_events.gd all events and callbacks
## core/save_ids.gd UUIDs and stable object keys
## core/save_versioning.gd save versions (format + your game version)
## core/save_data.gd save data structure (the envelope)
## core/save_migrator.gd upgrading old saves
## core/save_validator.gd checks before loading
## core/save_profile.gd player profile model
## core/save_profile_manager.gd player profile management
## serialization/save_serializer.gd value encoding/decoding
## serialization/save_provider.gd serialization provider interface
## serialization/var_text_provider.gd default text format
## serialization/binary_provider.gd binary format
## serialization/provider_registry.gd active provider selection
## io/save_storage.gd files: atomic writes, backups, async
##
## This file only wires them together - to change a specific feature, go straight to its module.

# ====================== Signals (public API) ======================

signal saved(slot: int)
## An autosave was skipped because nothing changed since the last write .
## save_game() still returns OK for a skip (back-compat); connect to this signal
## — or events.on("save_skipped") — to tell a skipped autosave from a real write.
signal save_skipped(slot: int)
## A duplicated node carried an already-used UUID: the original kept it
## (and its saved data), the duplicate was given `new_uuid`. Also logged
## as a warning naming both nodes. Save the scene in the editor to make
## the fix permanent.
signal duplicate_uuid_fixed(old_uuid: String, new_uuid: String, node_path: String)
signal loaded(slot: int)
signal save_failed(slot: int, error: int)
signal new_game_started(slot: int)
## The session ended (end_session() or end_run()). Take the player back to YOUR menu here.
signal session_ended()
## A load finished and the slot had a checkpoint. `position` is a Vector2/Vector3 or null, `data` is what you passed to save_at_point().
## Put your player(s) there. Savestead never moves anything by itself.
signal checkpoint_restored(position: Variant, data: Dictionary)
signal slot_deleted(slot: int)
signal flag_changed(flag: String, value: Variant)
## live in-editor editing — emitted whenever live session data
## changes through set_live_value(), set_flag() or set_custom(). `path` is
## the dotted live-data path ("flags.gold", "custom.player.coins",
## "playtime"); `value` is the new value. Nothing is written to disk by
## the edit itself.
signal live_data_changed(path: String, value: Variant)
## Emitted before saving: fill SaveManager.custom with your data here.
signal about_to_save()
## A save file failed its integrity check or could not be read.
signal tamper_detected(slot: int)
## A player option (volume, fullscreen...) changed.
signal user_setting_changed(key: String, value: Variant)
## Shared data (set_global) changed.
signal global_changed(key: String, value: Variant)
signal slot_renamed(slot: int)
## Any file was saved/copied/deleted - upload it to the cloud here.
signal files_changed()
## Another copy of a slot (for example from cloud sync) was changed independently of this one.
signal sync_conflict(slot: int, other_path: String)
## the Steam Cloud bridge could not upload a save.
## The local save is safe — this is never also a save_failed.
signal steam_sync_failed(path: String, error: int, reason: String)
## the Steam Cloud bridge found a remote copy that
## conflicts with the local one. "diverged"/"unknown" are also forwarded to
## the sync-conflict UI (see _on_steam_sync_conflict); "a_newer" is
## informational — the bridge already healed it by re-uploading the local copy.
signal steam_sync_conflict(path: String, verdict: String)
signal save_folder_changed(path: String)
## Events for profiles, migration and validation.
signal profile_added(profile: Dictionary)
signal profile_removed(profile_id: String)
signal profile_renamed(profile_id: String)
signal active_profile_changed(profile_id: String)
signal migration_applied(applied: Array)
signal validation_failed(slot: int, errors: Array)
signal load_phase_changed(phase: String)
## emitted by load_game_async() as the batched
## load advances, so a loading screen can show real progress. `phase` is
## one of the five load phases ("prepare", "build_world", "restore_data",
## "resolve_references", "finalize"); `fraction` is 0.0–1.0 WITHIN that
## phase; `current` is the step id / entity uuid / batch label just
## finished ("" at a phase boundary); `done`/`total` are the counts for
## that phase's unit (steps, registered nodes, world nodes, spawned
## records). The synchronous load_game() never emits this signal.
## Fraction ranges are fixed so the bar never jumps backwards:
## prepare 0–1 (steps); build_world steps 0–0.7, spawned restore
## 0.7–1; restore_data _apply 0–0.4, world restore 0.4–0.8, steps
## 0.8–1; resolve_references / finalize 0–1 (steps).
signal load_progress(phase: String, fraction: float, current: String, done: int, total: int)
## emitted by the staged save pipeline (save_game_staged() and the
## staged autosave) as capture spreads across frames. `phase` is one of
## "capture", "encode", "build", "validate", "worker", "write";
## `fraction` is 0.0–1.0 within that phase; `done`/`total` are the
## phase's counts (entities/nodes/records). The synchronous save_game()
## never emits this signal.
signal save_progress(phase: String, fraction: float, done: int, total: int)
## Internal: one staged save reached a terminal state (written, failed
## or cancelled). save_game_staged() awaits its token on this signal.
signal _staged_save_finished(token: int, err: int)
## Internal: an async-load worker job (read/validate) finished.
signal _load_worker_finished(job: Dictionary)
## Internal: one background save operation finished. Emitted by
## _on_storage_write_finished() with the operation id from
## _queue_background_write() and the real on-disk Error. save_game_async()
## awaits this; it is not part of the public API.
signal async_save_write_finished(op_id: int, err: int)

# ====================== Constants & modules ======================

const SaveVersion = preload("res://addons/save_slots/core/save_version.gd")
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
const Keys = preload("res://addons/save_slots/editor/save_keys.gd")
const SlotLimits = preload("res://addons/save_slots/core/save_slot_limits.gd")
const Util = preload("res://addons/save_slots/save_util.gd")
const SaveLogger = preload("res://addons/save_slots/core/save_logger.gd")
const SaveEvents = preload("res://addons/save_slots/core/save_events.gd")
const SaveIds = preload("res://addons/save_slots/core/save_ids.gd")
const SaveVersioning = preload("res://addons/save_slots/core/save_versioning.gd")
const SaveData = preload("res://addons/save_slots/core/save_data.gd")
const SaveMigrator = preload("res://addons/save_slots/core/save_migrator.gd")
const SaveValidator = preload("res://addons/save_slots/core/save_validator.gd")
const SaveProfileManager = preload("res://addons/save_slots/core/save_profile_manager.gd")
const SaveSerializer = preload("res://addons/save_slots/serialization/save_serializer.gd")
const ProviderRegistry = preload("res://addons/save_slots/serialization/provider_registry.gd")
const SaveStorage = preload("res://addons/save_slots/io/save_storage.gd")
const SaveCompression = preload("res://addons/save_slots/io/save_compression.gd")
const LoadDependencyManager = preload("res://addons/save_slots/core/load_dependency_manager.gd")
const SaveScheduler = preload("res://addons/save_slots/core/save_scheduler.gd")
const PerformanceMonitor = preload("res://addons/save_slots/core/save_performance_monitor.gd")
const SaveSpawned = preload("res://addons/save_slots/save_spawned.gd")

const THUMB_GAP_MS := 60000  # Autosave refreshes the thumbnail at most once a minute. Internal constant now — nobody needs to tune this.
## the caps are internal safety constants now, not
## Project Settings — a buyer must never guess how many entities their game
## will have, and a too-low cap must never silently drop data. Values are the
## old registered range tops / defaults: entities 1,000,000 (the old range
## top), decode items 64,000,000 (= entities x 64, the old floor rule),
## stored bytes 64 MB (the old default), depth 32 (the old default). A cap
## that is ever hit logs a clear warning (registries, serializer, storage)
## instead of silently dropping data.
const MAX_ENTITIES_INTERNAL := 1000000
const MAX_DECODE_ITEMS_INTERNAL := 64000000  # = MAX_ENTITIES_INTERNAL x 64
const MAX_SAVE_BYTES_INTERNAL := 67108864  # 64 MB
const MAX_DEPTH_INTERNAL := 32
## editor test saves (F6 / save_game() with no active slot while
## running from the editor) go here — NEVER to slot 1, which is a real
## player slot. Slot 99 is a normal numbered slot, so it is visible in the
## inspector and can be deleted like any other.
## The old `async_mode` / `async_threshold_ms` settings are
## gone. Saves ALWAYS write in the background now; there is no mode that
## changes what save_game() returns mid-game. This constant survives only as an
## internal diagnostic threshold: a save whose snapshot+serialise pipeline
## exceeds it gets a debug log line (behaviour is identical either way).
const ASYNC_THRESHOLD_MS := 25.0
## The old `incremental_nodes_per_snapshot` setting is gone —
## the validated commit barrier must check every live entity (see
## WorldStateManager.commit_barrier), so a budget there would silently drop
## unannounced changes. The poll / snapshot budgets are fixed internal
## constants now, not a user setting.
const INCREMENTAL_NODES_PER_SNAPSHOT := 256
## at or below this registry size, unregistering erases from the
## Array immediately (exact legacy behaviour, trivial cost). Above it,
## removals are dead-marked and the Array is compacted later in one
## O(N) pass — erasing each exiting node from a large Array is
## O(N^2) memmove on a mass unload.
const REGISTRATION_DEFER_MIN := 512
## default chunk size for load_game_async().
## Per-node restore loops (_apply, world.restore_batched, spawned restore)
## and load-phase steps yield one frame after each batch of this many
## units. 256 matches INCREMENTAL_NODES_PER_SNAPSHOT. A caller may pass
## its own batch_size to load_game_async(); values < 1 clamp to this.
const ASYNC_LOAD_BATCH_SIZE := 256
const ASYNC_LOAD_BUDGET_USEC := 5000  # starting per-frame work budget for load_game_async() slices (decode/capture/restore); adapted per frame in
const ASYNC_LOAD_BUDGET_MIN_USEC := 1000
const ASYNC_LOAD_BUDGET_MAX_USEC := 8000
const LOCAL_DIR := "user://saves/"
const USER_SETTINGS_PATH := "user://settings.save"

## Public modules - use them from anywhere:
## SaveManager.logger.warn("my_game", "...") / SaveManager.events.on("saved", fn) ...
var logger  # SaveLogger
var events  # SaveEvents
var profiles  # SaveProfileManager
var serialization  # ProviderRegistry
var storage  # SaveStorage (Node)

var save_version := 1
var encryption_password := ""
var current_slot := -1
var playtime := 0.0
var session_active := false
## Session generation bumped at every
## session boundary — end_session(), _reset_session() (new_game, profile
## switch), load start, deleting the live slot. _queue_background_write()
## stamps each queued save with the generation live at queue time, and
## _after_successful_save() only publishes the session (current_slot /
## session_active) when the completing save's generation still matches.
## A save queued before the session ended must never re-activate it when
## its background write finishes: without this, save_game() then
## end_session() then a scene change to the menu let the finished write
## resurrect the session, and the next scene change autosaved the slot
## with the MENU scene recorded — loading it dropped the player into the
## menu instead of the level. The file bookkeeping in
## _after_successful_save() (fingerprint, thumbnail, summary cache) still
## runs for a stale save: the bytes really did land on disk.
var _session_epoch := 0
var _restored_trash_slot := -1  # slot of the in-flight trash restore (cache invalidation)
var flags := {}      # story flags / counters
var states := {}     # state of registered nodes, key -> Dictionary
var respawn := {}    # {scene, optional position (Vector2/Vector3), optional data (your Dictionary)}
var custom := {}     # your own data (inventory, settings...), saved with the slot
var spawned := {}    # records of runtime-spawned objects (see SaveSpawned)
var world_state := {"version": 2, "current_region": "", "entities": {}, "regions": {}, "relationships": {}, "tombstones": {}}  # Lite: always this empty envelope section (world persistence is Full-only and not in this build)
var user_settings := {}  # player options shared by all slots: key -> {v}
## Optional: func(data: Dictionary) -> bool. Return false to reject a save when loading.
var save_validator: Callable
## Platform SDK clouds: download the newest files here (called at startup and by refresh_from_cloud()).
var cloud_pull: Callable  # Lite: never called (no cloud backend in this build)
## Optional: func(slot: int) -> Image. Gives the slot thumbnail yourself (HUD hidden, a render, a fixed picture). Return null to skip.
## Without it the thumbnail is a screenshot of the game window — of the
## GAMEPLAY, not of an open save/pause menu: while a menu covers the
## screen (see is_thumbnail_menu_open()) the save uses the last cached
## gameplay frame instead of photographing the menu.
var thumbnail_provider: Callable
## How often (seconds) the last-gameplay thumbnail frame is refreshed
## while no menu covers the screen, so a save made from inside a menu
## still shows the game. The refresh is one viewport readback, so it is
## deliberately infrequent; 0 turns the periodic refresh off (then call
## capture_thumbnail_frame() yourself right before opening your menu).
var thumbnail_cache_interval_sec := 10.0
## Automatic menu detection for thumbnails: a visible full-screen
## Control that blocks the mouse and carries a dim/background (or,
## while the tree is paused, several buttons) counts as a menu. Turn off if your HUD
## looks like that to the detector; the "savestead_thumbnail_menu"
## group and set_thumbnail_menu_open() keep working either way.
var thumbnail_menu_detection := true
## Cached last-gameplay thumbnail frame (already thumbnail-sized) and
## the session epoch it was captured in. A cache from an older session
## (new game, load, profile switch, end_session) is never reused.
var _thumb_cache: Image = null
var _thumb_cache_epoch := -1
var _thumb_cache_scene := ""  # scene the cached frame was captured in
var _thumb_cache_elapsed := 0.0
var _thumb_menu_open_override := false
## Longest slot name the player can type (see set_slot_name).
var slot_name_max_length := 24
var slot_summary := ""
## Data shared by ALL slots and profiles (unlocks, achievements). See set_global / get_global.
var global_data := {}
var _global_dirty := false
## vector clock of the global.sav envelope last loaded or
## written by this manager. save_global() ticks it into the
## envelope so the cloud compare can order two globals (they
## carried no clock/timestamp, so a differing cloud global
## always compared DIVERGED and never downloaded).

var _migrator  # SaveMigrator
## old saved-scene path -> current path (register_scene_alias).
## A level that moved or was renamed in an update keeps loading
## instead of bricking every existing save with ERR_UNAVAILABLE.
var _scene_aliases: Dictionary = {}
var _validator  # SaveValidator
var _registered: Array = []
## O(1) membership index for `_registered`. The Array stays the
## source of truth (order + direct reads by tests/tools); the Dictionary only
## answers "is this node registered?" without a linear scan, which made
## register() O(N^2) at 100k entities (~223-578s). `_registered_set_size`
## tracks the Array size the index was last built from: any direct external
## mutation of `_registered` (tests clear it directly) changes the size, and
## the next membership probe rebuilds the index instead of trusting it.
var _registered_set: Dictionary = {}
var _registered_set_size := 0
## uuid -> registered node, for O(1) duplicate-UUID detection in register().
var _registered_by_uuid: Dictionary = {}
## deferred compaction: nodes removed from a large registry are
## erased from `_registered_set` / `_registered_by_uuid` immediately
## (membership is always exact) but only dead-marked here; their slot
## stays in `_registered` until _compact_registrations() rebuilds the
## Array from the set's keys (insertion order = registration order).
## Compaction runs before every internal read of the Array as a live
## list (save/load/capture/profile/region/scene checks) and, aged two
## _process frames, on its own — so a mass scene unload pays one O(N)
## rebuild instead of N erases. The dirty poll is the one reader that
## does not flush (it is budget-bound); it receives the dead sets and
## skips them. Direct external readers of `_registered` may therefore
## see exited nodes for up to two frames after a mass removal from a
## large registry; `_is_registered()` is always exact.
var _registered_dead: Dictionary = {}
var _registered_dead_frames := 0
## True while `_registered` may hold dead or duplicate slots (a
## re-registered node's old slot) even if the dead set is empty.
var _registered_stale := false
var _loading := false
## Scheduled saves parked for the load transaction in flight: cleared
## from the scheduler so none can fire mid-load, restored verbatim
## (re-stamped to the live epoch) when the load fails and the old
## session is rolled back, discarded when the load commits.
var _load_scheduler_snapshot: Dictionary = {}
## true only while load_game_async() is inside
## its transaction. load_game() never sets it. _async_current_phase is the
## phase the in-flight async load is emitting progress for.
var _async_load := false
var _async_current_phase := ""
## adaptive async-load budget: starts at ASYNC_LOAD_BUDGET_USEC and
## is re-steered every frame yield from the observed frame interval
## (PerformanceMonitor.adapt_budget_usec), inside
## [ASYNC_LOAD_BUDGET_MIN_USEC, ASYNC_LOAD_BUDGET_MAX_USEC]. Loads
## never defer a frame outright (loading screen is waiting); they
## shrink to the floor when frames run long.
var _async_budget_usec := ASYNC_LOAD_BUDGET_USEC
var _async_resume_usec := 0  # when the current load slice resumed
var _poll_budget_usec := 2000  # adaptive dirty-poll budget (see _process)
var _poll_defers := 0
## fraction range the current phase's steps cover (see
## _run_load_phase_batched), and the last fraction emitted per phase —
## _emit_async_progress() never lets a bar go backwards.
var _async_step_lo := 0.0
var _async_step_hi := 1.0
var _async_last_frac := {}
var _declared: Variant = null     # PackedStringArray, read once
var _warned_flags := {}
# There is no legacy autosave Timer (_autosave_timer / _on_autosave):
# the scheduler owns autosaves, and no caller referenced either symbol.
var _spawned_live: Array = []
## Same O(1) membership index for `_spawned_live` (see above).
var _spawned_live_set: Dictionary = {}
var _spawned_live_set_size := 0
## Same deferred compaction for `_spawned_live` (see above), plus a
## uid -> node index so _has_live_spawned() is O(1): it runs twice per
## spawned record during restore, where the old linear scan over
## `_spawned_live` made restoring N spawned objects O(N^2).
var _spawned_dead: Dictionary = {}
var _spawned_dead_frames := 0
var _spawned_stale := false
var _spawned_by_uid: Dictionary = {}
## Spawned exits whose kill-vs-unload decision is still pending (see
## _resolve_spawned_exit): uid -> {"node": WeakRef, "root": WeakRef}.
var _pending_spawned_exit := {}
var _last_scene: Node
var _summary_cache := {}  # slot -> {stamp, info}
var _sync_clocks := {}  # Lite: no sync clocks are written; kept so cache-invalidation/rollback code is shared
var _mac_key := ""
var _from_autosave := false
var _last_thumb := {}
var _save_dir := LOCAL_DIR + "profiles/default/"   # the active profile's folder (see storage_mode in Settings)
var _loaded_scene: Node
var _pending_async_slots := {}  # path -> ordered operation records (kept until every write completes)
var _next_async_op_id := 1  # ids handed out by _queue_background_write(), awaited by save_game_async()
# non-fatal _load_data failures on the LEGACY states
# path (_apply()). Same contract as world.last_restore_warnings: a returned
# Error is recorded here and the load continues. Cleared at the start of
# each load transaction; the transaction merges the world's list into this
# one and logs a warning summary.
var last_restore_warnings: Array = []
var _scene_transition_id := 0
var _last_autosaved_transition_id := -1
var load_pipeline
var scheduler
var performance
var _dirty_poll_elapsed := 0.0
var _last_world_barrier: Dictionary = {}
var _last_save_fingerprint := {}  # slot -> fingerprint of the last written save (timestamp excluded); autosave skips a write when it matches
var _last_save_stamp := {}  # slot -> md5 stamp of the files the fingerprint was recorded against; an external replace/corrupt must not skip
var _pending_save_fingerprint := {}  # slot -> fingerprint of the save in flight; committed to _last_save_fingerprint only by _after_successful_save()
var _autosave_rotation := 0  # next rotating autosave slot index
## an explicit rotating-autosave list set by
## set_autosave_slots(). Empty = use the autosave_slot_count
## settings instead (the default source of truth).
var _autosave_slots_override: Array = []
var _warned_summary_tokens := {}  # summary template tokens already warned about
var _warned_quicksave_mode0 := false  # the quick-save exception is logged once
var _rotating_autosave_slots := {}  # slots whose in-flight save is a rotating autosave: completion must not steal current_slot
## Staged autosave state (see _start_staged_autosave): the timer/level
## autosave captures across frames and prepares on a worker so it never
## hitches a frame. Empty = no staged autosave in flight.
var _staged_autosave: Dictionary = {}
var _staged_thread: Thread = null
## graveyard: large detached Dictionaries whose nested values would
## otherwise free in one cascade frame (staged encoded/unencoded
## sections, retired world sections, replaced live sections on load).
## Keys are erased a few per frame in _process under a small budget.
## Entries are [dictionary, keys, index]; the data is unreachable and
## never read again — only its freeing is spread.
var _graveyard: Array = []
## profiler accuracy: real frame intervals (tick-measured in
## _process) attributed to the operations active during that frame,
## including completion frames (worker-done, write completion,
## thumbnail, freeing) that slice recording never saw. _perf_grace
## keeps a finished op attributed for a few more frames so its
## completion/freeing frames count toward its frame figures.
var _perf_last_frame_usec := 0
var _perf_prev_ops: Array = []
var _perf_grace: Dictionary = {}  # op -> frames remaining
## op that owns the graveyard's pending freeing. Frames keep
## attributing to it while the graveyard is non-empty — the old
## short grace expired long before a large save's retired sections
## finished freeing, so those frames were invisible internally
## while an external frame timer still saw them.
var _perf_graveyard_op := ""
var _poll_last_slice_ms := 0.0
var _poll_adapt_pending := false  # adapt poll budget on the frame that contained the slice
var _poll_node_cap := 128  # adaptive poll node cap (16..256)
## shared deadline + adaptive chunk size across every section of
## one async rollback capture (see _snapshot_compact_chunked).
var _capture_deadline_usec := 0
var _capture_chunk_size := 8
var _next_staged_token := 1  # tokens handed out by save_game_staged(), awaited on _staged_save_finished
var _pending_level_transition := -1  # level-entry autosave deferred behind a staged manual save
var _load_worker_thread: Thread = null  # async-load read/validate worker, joined on completion
## Bumped whenever a save write is queued or a staged autosave is
## cancelled. A staged autosave that finishes preparing after a newer
## save was queued drops itself instead of overwriting newer data.
var _save_generation := 0
## Duplicate-UUID fixes already reported, so register/barrier/restore
## reporting the same fix twice logs/signals it once.
var _reported_uuid_fixes := {}
var _web_visibility_callback = null  # JavaScriptBridge callback kept alive while on the web

## true when this manager started while another
## SaveManager was already live in the tree. See _check_duplicate_manager().
var is_duplicate_manager := false
## The warning logged for a duplicate manager ("" when this is the only one).
var duplicate_manager_message := ""


## a scene tree may run exactly ONE SaveManager.
## Two managers silently fight: both autosave, both answer save points, and
## their deferred _apply() calls overwrite each other's loads. The FIRST
## manager in the tree wins. A later one is flagged here and logs a loud
## warning telling the user to remove it, and it does NOT register for
## debugger messages — so the editor's live tools only ever talk to the
## first manager.
##
## What the duplicate DOES still do, deliberately: it completes _ready
## normally (storage, settings, keys) AND it still joins the
## "savestead_live_manager" group. The group is a live-service channel,
## not activation: key rotation refreshes every manager in it, and a
## manager doing real work with stale keys corrupts saves — that is
## exactly the stale-keys corruption, and withholding the group
## reintroduces it: after rotation the unrefreshed manager goes
## "File corrupt". So the guard refuses the SILENCE, not the service:
## explicit calls on a duplicate keep working — the test harness creates
## throwaway managers next to the autoload on purpose, and they must keep
## working. Hard-blocking a duplicate's save/load belongs to the
## save/load paths, not to registration.
##
## Test scaffolding is deliberately NOT special-cased: a throwaway manager
## is flagged exactly like a real duplicate (the warning is harmless log
## output in tests), because no signal distinguishes a harness manager from
## a real second manager in a shipped game — both are live in the tree.
## The flag is what distinguishes them: tests read is_duplicate_manager;
## a shipped game should have none.
func _check_duplicate_manager() -> void:
	if get_tree() == null:
		return
	for other in get_tree().get_nodes_in_group("savestead_live_manager"):
		if other != self and is_instance_valid(other):
			is_duplicate_manager = true
			duplicate_manager_message = "Savestead: a second SaveManager (%s) was added while another SaveManager (%s) is already live in this scene tree. Only one SaveManager may run at a time — two managers silently fight over saves. Remove the duplicate SaveManager (scene node or autoload) and keep only one." % [str(get_path()), str((other as Node).get_path())]
			# logger.warn routes to push_warning too (see SaveLogger), so
			# this is both the log warning and the editor notice.
			logger.warn("manager", duplicate_manager_message)
			return


func _init() -> void:
	# logger/events existed only after _ready(), so data APIs
	# on a not-yet-in-tree manager aborted on logger.error/events.emit
	# and returned OK for refused writes.
	logger = SaveLogger.new()
	events = SaveEvents.new()


## Drain queued/async storage writes while the storage is still alive:
## it is RefCounted now, and its PREDELETE can only wait for the active
## worker task, not start queued jobs.
func _exit_tree() -> void:
	if storage != null and storage.has_method("wait_writes"):
		storage.wait_writes()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if logger == null:
		logger = SaveLogger.new()
	if events == null:
		events = SaveEvents.new()
	_check_duplicate_manager()
	# Lite: no debugger bridge, no world manager, no cloud/Steam
	# backend — those modules are not in this build at all. Storage
	# is always the plain local SaveStorage, whatever any project
	# setting says.
	profiles = SaveProfileManager.new(logger)
	serialization = ProviderRegistry.new()
	_migrator = SaveMigrator.new(logger)
	_validator = SaveValidator.new()
	load_pipeline = LoadDependencyManager.new()
	scheduler = SaveScheduler.new()
	performance = PerformanceMonitor.new()
	storage = SaveStorage.new(logger)
	if storage is Node:
		add_child(storage)  # the Steam bridge is a Node; plain SaveStorage is RefCounted, held by this var
	storage.write_finished.connect(_on_storage_write_finished)
	var chosen := str(_setting("serialization_provider", "binary"))
	if serialization.has(chosen):
		serialization.set_active(chosen)
	else:
		logger.error("serialization", "unknown serialization provider '%s' in Project Settings > Savestead > serialization_provider. Falling back to var_text explicitly. Pick var_text / binary / json." % chosen)
		serialization.set_active("var_text")
	_refresh_storage_setup()
	_setup_web_autosave()
	save_version = SaveVersioning.game_version()
	_setup_keys()
	_load_user_settings()
	_resolve_save_dir()
	_load_global()
	for _flip_warning in get_setting_flip_warnings():
		logger.warn("settings", str(_flip_warning))
	load_pipeline.add_step("prepare", "validate_input", func(_context): return true)
	load_pipeline.add_step("build_world", "scene_ready", func(_context): return true)
	load_pipeline.add_step("restore_data", "state_applied", func(_context): return true)
	load_pipeline.add_step("resolve_references", "world_registry", func(_context): return true)
	load_pipeline.add_step("finalize", "session_ready", func(_context): return true)
	scheduler.configure(float(_setting("autosave_seconds", 60.0)))
	logger.info("manager", "Savestead Lite %s ready (provider=%s, profile=%s)" % [SaveVersion.addon_version(), serialization.get_active_id(), profiles.get_active_id()])
	add_to_group("savestead_live_manager")
	call_deferred("prewarm")


var _prewarmed := false


## Warm the first-save path: provider encode/decode, serializer,
## filename patterns and hashing, on a tiny in-memory envelope.
## Writes nothing, emits nothing, no-op after the first call.
## Called deferred from _ready().
func prewarm() -> void:
	if _prewarmed or storage == null or serialization == null:
		return
	_prewarmed = true
	var provider = serialization.get_active()
	if provider != null and provider.has_method("serialize"):
		var ctx := {"path": _slot_path(1), "ikey": _mac_key}
		var bytes: Variant = provider.serialize(
				{"version": 2, "scene": "", "data": {}}, ctx)
		if typeof(bytes) == TYPE_PACKED_BYTE_ARRAY and provider.has_method("deserialize"):
			provider.deserialize(bytes, ctx)
	SaveSerializer.encode({"version": 2, "scene": "", "data": {}})
	if storage.has_method("get_slot_ids"):
		storage.get_slot_ids()
	if storage.has_method("slot_file_names"):
		storage.slot_file_names(1)
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(PackedByteArray([0]))
	h.finish()


func _on_debugger_message(message: String, data: Array) -> bool:
	# LITE EDITION: the debugger bridge is disabled (see _ready()). Refuse
	# every message — including snapshot requests — so a stale capture can
	# never make Lite look like it live-edits flags.
	push_error("Savestead Lite: live debugger editing is a Full-edition feature.")
	return false


func _set_runtime_flag_from_debugger(flag: String, value: bool) -> void:
	push_error("Savestead Lite: live debugger editing is a Full-edition feature.")
	return


## Same rules as above, for numbers and text too: the flag must already exist and keep its type
## (a number stays a number, text stays text), so a slip in the editor can never create or break a flag.
func _set_runtime_value_from_debugger(flag: String, value: Variant) -> void:
	push_error("Savestead Lite: live debugger editing is a Full-edition feature.")
	return


func _send_debugger_snapshot() -> void:
	# LITE EDITION: no debugger bridge — never send a snapshot. (Kept as a
	# no-op so _set_runtime_flag_from_debugger() callers stay valid.)
	return


func _runtime_flags_snapshot() -> Dictionary:
	return {}


## Shared (all-slot) values for the editor to show read-only. Savestead's own entries (names starting with _) are left out.
func _runtime_globals_snapshot() -> Dictionary:
	return {}


func _process(delta: float) -> void:
	# profiler accuracy: attribute the REAL previous frame interval
	# (tick-measured; delta is capped and slice recording never saw
	# completion/thumbnail/freeing frames) to every operation that was
	# active during it. Poll defers no longer record other work's long
	# frames as poll frames (sync save/load frames seen while the
	# poll was deferred).
	var now_usec := Time.get_ticks_usec()
	var frame_ms := float(now_usec - _perf_last_frame_usec) / 1000.0 \
		if _perf_last_frame_usec > 0 else delta * 1000.0
	_perf_last_frame_usec = now_usec
	# adapt the poll budget only on the frame interval that
	# actually contained the last poll slice (the poll runs every
	# 0.25 s, so adapting at poll time paired the current frame
	# interval with a slice from ~15 frames earlier).
	if _poll_adapt_pending:
		_poll_adapt_pending = false
		_poll_budget_usec = PerformanceMonitor.adapt_budget_usec(
			_poll_budget_usec, 500, 2000, frame_ms, _poll_last_slice_ms, _adaptive_target_ms())
	# idle fast path — with no operation active or in grace,
	# the attribution block allocated a Dictionary + an ops Array
	# EVERY frame of gameplay just to record nothing. _perf_prev_ops
	# only ever holds ops that were active last frame, so empty
	# prev + empty grace + nothing staged/loading/freeing means
	# there is provably nothing to attribute (every operation
	# start goes through _perf_begin_op, which seeds prev).
	if performance != null and frame_ms > 0.0 and not _perf_prev_ops.is_empty():
		var attributed := {}
		for op in _perf_prev_ops:
			attributed[op] = true
		for op in _perf_active_ops():
			attributed[op] = true
		for op in attributed:
			performance.record_frame(str(op), frame_ms, -1.0, 0)
	# keys() allocated an Array every frame even with no grace
	# active (the idle common case's fast paths missed).
	for op in _perf_grace.keys() if not _perf_grace.is_empty() else []:
		_perf_grace[op] = int(_perf_grace[op]) - 1
		if int(_perf_grace[op]) <= 0:
			_perf_grace.erase(op)
	# aged deferred compaction (see _registered_dead). Never during
	# a load transaction — entry-point flushes and the post-load frames
	# cover it, and the load's own lists stay stable while it runs.
	if not _loading:
		_compact_registrations_if_aged()
	if session_active and not _loading:
		playtime += delta
		_dirty_poll_elapsed += delta
	# A staged save is PAUSED, not cancelled, while a load runs: if
	# the load fails and rolls back, the capture resumes against the
	# restored session; the commit cancels it (see _commit_load_state).
	if not _staged_autosave.is_empty() and not _loading:
		_staged_autosave_step(frame_ms)
	# Spread freeing of retired sections; never stack it on a frame
	# that already ran a staged capture slice.
	# ...and never on the thumbnail-capture frame either: the
	# viewport readback already owns that frame.
	if (_staged_autosave.is_empty() or str(_staged_autosave.get("phase", "")) == "worker") \
			and int(_staged_autosave.get("thumbnail_frame", -1)) != Engine.get_process_frames():
		_process_graveyard(1500)
	elif _pending_level_transition >= 0 and not _loading and session_active \
			and _pending_level_transition == _scene_transition_id:
		# A level-entry autosave deferred behind a staged manual save:
		# run it now that the manual save finished (same scene check as
		# _autosave_after_level, which re-validates everything).
		var pending_transition := _pending_level_transition
		_pending_level_transition = -1
		_autosave_after_level(get_tree().current_scene, pending_transition)
	if scheduler != null:
		scheduler.tick(delta)
		if session_active and current_slot >= 1 and scheduler.interval_seconds > 0.0 and not scheduler.has_pending_reason("autosave"):
			scheduler.request(current_slot, scheduler.interval_seconds, -10, "autosave", _session_epoch)
		# Due jobs must be popped on every frame, not only right after a request is queued;
		# otherwise a pending autosave (or schedule_save call) is never run.
		if not _loading:
			for job in scheduler.pop_due():
				# an autosave job is only valid
				# while its session is live. The request above is gated on
				# session_active, but this pop is not — so a job requested
				# in a level and still pending when the player quits
				# (end_session) firing on the menu would record the
				# menu scene into the live slot; the write, queued after
				# the session ended, would even pass the epoch guard in
				# _after_successful_save and resurrect the session, and
				# the autosave-on-level then fired again on the next scene
				# change, so the slot ended up pointing at the slot screen
				# itself and loading it showed "Loaded slot N" without
				# opening the game. Drop the stale job: the next session
				# requests its own. Manual schedule_save() jobs are
				# explicit and keep running.
				# A job queued under an earlier session must never
				# write the current session's data into its slot (or
				# resurrect the ended session). Manual jobs included:
				# schedule_save() then new_game()/load_game()/
				# end_session() drops the job, it does not retarget it.
				if int(job.get("epoch", _session_epoch)) != _session_epoch:
					continue
				if str(job.get("reason", "")) == "autosave" and (not session_active or current_slot < 1 or int(job.get("slot", -1)) != current_slot):
					continue
				_from_autosave = str(job.get("reason", "")) == "autosave"
				var target_slot := int(job["slot"])
				if _from_autosave:
					# Timer autosave: staged across frames + worker prepare,
					# never one long frame (see _start_staged_autosave).
					var rotating := not get_autosave_slots().is_empty()
					if rotating:
						target_slot = _next_autosave_slot()
					_start_staged_autosave(target_slot, rotating)
					_from_autosave = false
					continue
				# with rotating autosave slots enabled, the timer
				# autosave writes a dedicated rotating slot instead of the
				# slot being played, so an autosave can never overwrite the
				# player's manual save. Manual schedule_save() jobs are
				# untouched (reason != "autosave").
				if _from_autosave and not get_autosave_slots().is_empty():
					target_slot = _next_autosave_slot()
					_rotating_autosave_slots[target_slot] = true
				# an autosave preserves the checkpoint respawn
				# (like save_current_state()); a manual schedule_save() job
				# keeps save_game()'s default and may move it. Without this
				# every autosave silently rewrote respawn to "current scene,
				# no position", so dying after an autosave respawned the
				# player at the autosave-time spot instead of the checkpoint
				# — even when the autosave itself was skipped as unchanged.
				save_game(target_slot, {}, true, null, _from_autosave)
				_from_autosave = false
	var cur := get_tree().current_scene
	if cur != _last_scene:
		if not _staged_autosave.is_empty() and str(_staged_autosave.get("kind", "")) == "level" \
				and _staged_autosave.get("scene_node") != cur:
			_cancel_staged_autosave("the scene changed again before it finished")
		_last_scene = cur
		_scene_transition_id += 1
		var transition_id := _scene_transition_id
		scene_ready(cur)
		# This setting controls saves independently of persistent-world scanning.
		# Scene changes made by load_game()/rollback are not gameplay transitions.
		if cur != null and not _loading and bool(_setting("autosave_on_level", false)):
			_autosave_after_level.call_deferred(cur, transition_id)
	_tick_thumbnail_cache(delta)
	# skip the ops-Array allocation on idle frames (see the
	# attribution fast path at the top of _process): prev is already
	# empty and nothing became active, so it stays empty.
	if not _perf_prev_ops.is_empty() or not _staged_autosave.is_empty() \
			or _async_load or _loading or not _perf_grace.is_empty() \
			or (_perf_graveyard_op != "" and not _graveyard.is_empty()):
		_perf_prev_ops = _perf_active_ops()



## queue a large detached Dictionary for spread freeing (see
## _graveyard). Small dictionaries free immediately as before.
## Arrays retire too (duplicate-scan candidates, barrier targets,
## entity key lists — freeing 4 x 50k containers in the slice that
## finished the scan was a prime suspect in the 50k phone slice),
## and `op` keeps the freeing frames attributed to their operation
## until the graveyard drains (see _perf_graveyard_op).
func _queue_graveyard(section: Variant, op := "") -> void:
	if op != "":
		_perf_graveyard_op = op
	if typeof(section) == TYPE_DICTIONARY and (section as Dictionary).size() > 512:
		# keys() is O(N) and queueing happens ~15x in the
		# worker-done / capture-complete frame (every section of the
		# same N entities), stacking 15 keys() walks into one frame
		# — stacking those walks into the completion frame.
		# Defer the keys list to _process_graveyard, where each one
		# is built as its own isolated unit.
		_graveyard.append([section, false, 0])
	elif typeof(section) == TYPE_ARRAY and (section as Array).size() > 512:
		_graveyard.append([section, null, 0])


func _process_graveyard(budget_usec: int) -> void:
	if _graveyard.is_empty():
		return
	var graveyard_t0 := Time.get_ticks_usec()
	var deadline := graveyard_t0 + budget_usec
	while not _graveyard.is_empty():
		var entry: Array = _graveyard[0]
		var i := int(entry[2])
		if entry[1] == null:
			# Array: null elements out in chunks so each element's
			# refcount drop spreads; the empty shell then frees cheap.
			var arr: Array = entry[0]
			while i < arr.size():
				arr[i] = null
				i += 1
				if (i & 15) == 0 and Time.get_ticks_usec() >= deadline:
					entry[2] = i
					_record_graveyard_slice(graveyard_t0, budget_usec)
					return
		else:
			var section: Dictionary = entry[0]
			if typeof(entry[1]) == TYPE_BOOL:
				# Build this entry's keys list alone in this slice,
				# then yield — never stack it with the erase walk or
				# the next entry's keys() .
				entry[1] = section.keys()
				if Time.get_ticks_usec() >= deadline:
					_record_graveyard_slice(graveyard_t0, budget_usec)
					return
			var keys: Array = entry[1]
			while i < keys.size():
				section.erase(keys[i])
				i += 1
				if (i & 15) == 0 and Time.get_ticks_usec() >= deadline:
					entry[2] = i
					_record_graveyard_slice(graveyard_t0, budget_usec)
					return
		_graveyard.pop_front()
		if Time.get_ticks_usec() >= deadline:
			break
	_record_graveyard_slice(graveyard_t0, budget_usec)
	if _graveyard.is_empty():
		_perf_graveyard_op = ""


func _record_graveyard_slice(t0: int, budget_usec: int) -> void:
	if performance != null and _perf_graveyard_op != "":
		performance.record_slice(_perf_graveyard_op,
			float(Time.get_ticks_usec() - t0) / 1000.0, budget_usec)


## profiler accuracy: operations whose main-thread work should be
## attributed the current frame interval. Staged saves stay attributed
## through worker completion + write completion via _perf_grace;
## async loads through their return + freeing frames.
func _perf_active_ops() -> Array:
	var ops: Array = []
	if not _staged_autosave.is_empty():
		ops.append(str(_staged_autosave.get("op", "autosave")))
	if _async_load:
		ops.append("async_load")
	elif _loading:
		ops.append("load")
	for op in _perf_grace:
		if int(_perf_grace[op]) > 0 and not ops.has(op):
			ops.append(op)
	if _perf_graveyard_op != "" and not _graveyard.is_empty() \
			and not ops.has(_perf_graveyard_op):
		ops.append(_perf_graveyard_op)
	return ops


func _perf_grace_op(op: String, frames := 3) -> void:
	_perf_grace[op] = maxi(int(_perf_grace.get(op, 0)), frames)


## a new operation ends the previous operation's completion
## attribution. Without this, a sync save/load that blocks the main
## thread before the grace frames could tick down would have its
## whole long frame attributed to the previous staged/async op.
func _perf_begin_op(op: String) -> void:
	# flush the pending frame interval to the OUTGOING ops first.
	# A caller resuming on process_frame can begin the next op before
	# _process attributes the previous op's completion frame; clearing
	# grace/prev first credited that whole interval to the new op and
	# the finished op lost its worst frame from its own report.
	var now_usec := Time.get_ticks_usec()
	if performance != null and _perf_last_frame_usec > 0:
		var frame_ms := float(now_usec - _perf_last_frame_usec) / 1000.0
		if frame_ms > 0.0:
			var attributed := {}
			for prev_op in _perf_prev_ops:
				attributed[prev_op] = true
			for grace_op in _perf_grace:
				if int(_perf_grace[grace_op]) > 0:
					attributed[grace_op] = true
			for attributed_op in attributed:
				performance.record_frame(str(attributed_op), frame_ms, -1.0, 0)
	_perf_last_frame_usec = now_usec
	_poll_adapt_pending = false  # frame clock reset: slice no longer in the measured interval
	_perf_grace.clear()
	_perf_prev_ops = [op]

# ====================== Event wiring ======================

## Every event emission goes through here: registered callbacks + the typed signals.
func _emit_event(name: StringName, args: Array = []) -> void:
	if events != null:
		events.emit(name, args)
	match name:
		"about_to_save": about_to_save.emit()
		"saved":
			if logger != null:
				logger.info("save", "Slot %d saved successfully." % int(args[0]))
			saved.emit(int(args[0]))
		"save_skipped":
			if logger != null:
				logger.debug("save", "Autosave skipped for slot %d: nothing changed since the last write." % int(args[0]))
			save_skipped.emit(int(args[0]))
		"save_failed":
			var error_code := int(args[1])
			if logger != null:
				logger.error("save", "Saving slot %d failed (error %d: %s). Check the save folder is writable and has free space, then inspect the storage error above." % [int(args[0]), error_code, error_string(error_code)])
			save_failed.emit(int(args[0]), error_code)
		"loaded":
			if logger != null:
				logger.info("load", "Slot %d loaded successfully." % int(args[0]))
			loaded.emit(int(args[0]))
		"new_game_started":
			if logger != null:
				logger.info("save", "New Game started in slot %d. The slot file is written on the first save." % int(args[0]))
			new_game_started.emit(int(args[0]))
		"session_ended": session_ended.emit()
		"checkpoint_restored": checkpoint_restored.emit(args[0], args[1])
		"slot_deleted": slot_deleted.emit(int(args[0]))
		"flag_changed":
			flag_changed.emit(str(args[0]), args[1])
			_send_debugger_snapshot()
		"tamper_detected": tamper_detected.emit(int(args[0]))
		"user_setting_changed": user_setting_changed.emit(str(args[0]), args[1])
		"global_changed": global_changed.emit(str(args[0]), args[1])
		"slot_renamed": slot_renamed.emit(int(args[0]))
		"files_changed": files_changed.emit()
		"save_folder_changed": save_folder_changed.emit(str(args[0]))
		"profile_added": profile_added.emit(args[0])
		"profile_removed": profile_removed.emit(str(args[0]))
		"profile_renamed": profile_renamed.emit(str(args[0]))
		"active_profile_changed": active_profile_changed.emit(str(args[0]))
		"migration_applied": migration_applied.emit(args[0])
		"validation_failed": validation_failed.emit(int(args[0]), args[1])


func _run_load_phase(phase: String, context: Dictionary) -> bool:
	load_phase_changed.emit(phase)
	if load_pipeline == null:
		return true
	# the async runner awaits add_async_step() callbacks for
	# real; synchronous steps behave exactly as before.
	var ok: bool = await load_pipeline.run_phase_async(phase, context)
	if not ok:
		for error in load_pipeline.last_errors:
			logger.error("load_pipeline", "%s: %s" % [phase, error])
	return ok


## register a custom load phase (see LoadDependencyManager.register_phase).
func register_load_phase(phase_name: String) -> bool:
	return load_pipeline != null and load_pipeline.register_phase(phase_name)


## add a load step whose callback contains `await`. It is run
## (and awaited) by the load transaction; run_phase() refuses it.
func add_async_load_step(phase: String, id: String, callback: Callable, depends_on: Array = []) -> bool:
	return load_pipeline != null and load_pipeline.add_async_step(phase, id, callback, depends_on)


# ====================== Keys ======================

## True when "Protect save files" is ON but the keys are missing. Saving and loading are refused
## in that state (see _keys_block()): the game never runs with protection that only looks active.
var protection_blocked := false
## false until _setup_keys() has run. Before that, protection_blocked
## is still its initial false even when keys turn out to be missing, so
## crash recovery must stay deferred (see _refresh_storage_setup()).
var _keys_resolved := false


## encryption and signing are separate settings now.
## the `protect_saves` master switch is gone: turning it off turned
## BOTH off while the editor showed encrypt_saves / sign_saves as ON —
## protection that looked active while actually off.
## Encryption now follows `encrypt_saves` alone and signing follows
## `sign_saves` alone, so "signed but unencrypted" (readable,
## tamper-evident) and "encrypted but unsigned" are both possible. Either
## half can be off alone. A stale `protect_saves` value left in an old
## project.godot is ignored.
func is_encrypted() -> bool:
	return bool(_setting("encrypt_saves", true))


func is_signed() -> bool:
	return bool(_setting("sign_saves", true))


func _setup_keys() -> void:
	_keys_resolved = true
	encryption_password = ""
	_mac_key = ""
	protection_blocked = false
	var want_enc := is_encrypted()
	var want_sign := is_signed()
	if not want_enc and not want_sign:
		_refresh_storage_setup()
		return
	# Optional developer passphrase (Project Settings > Savestead >
	# encryption_passphrase): when set, BOTH keys are derived from it with
	# Keys.kdf() and the stored encryption_password / integrity_key are
	# ignored. BREAKING, documented: a passphrase re-keys the game, so saves
	# written with the old keys can no longer be opened — set the passphrase
	# before release, or re-encrypt old saves first. The passphrase itself
	# lives in project.godot like the generated keys do; it is a developer
	# convenience, not a secret store — do not publish it.
	var passphrase := str(_setting("encryption_passphrase", "")).strip_edges()
	var pw := ""
	var ik := ""
	if passphrase != "":
		if want_enc:
			pw = Keys.kdf(passphrase, "savestead-enc-v1")
		if want_sign:
			ik = Keys.kdf(passphrase, "savestead-mac-v1")
	else:
		pw = str(_setting("encryption_password", ""))
		ik = str(_setting("integrity_key", ""))
	if want_enc and pw == "":
		protection_blocked = true
		logger.error("keys", "Save encryption is ON (encrypt_saves) but no encryption key exists, so saving and loading are disabled. Savestead creates the keys automatically the first time the project is opened in the Godot editor with the plugin enabled; a running game never creates them, so every copy of your game uses the same keys. Open the project in the editor once, set an encryption_passphrase, or turn encryption off on purpose in Project Settings > General > Savestead.")
		_refresh_storage_setup()
		return
	if want_sign and ik == "":
		protection_blocked = true
		logger.error("keys", "Save signing is ON (sign_saves) but no integrity key exists, so saving and loading are disabled. Open the project in the editor once with the Savestead plugin enabled (the keys are created automatically), set an encryption_passphrase, or turn signing off on purpose in Project Settings > General > Savestead.")
		_refresh_storage_setup()
		return
	var bind := _device_secret() if _bind_enabled() else ""
	if _bind_enabled() and bind == "":
		protection_blocked = true
		logger.error("keys", "Device binding is enabled, but Savestead could not obtain a device/install secret. Saving and loading are blocked instead of silently using unbound keys.")
		_refresh_storage_setup()
		return
	if bind == "":
		encryption_password = pw if want_enc else ""
		_mac_key = ik if want_sign else ""
	else:
		encryption_password = Keys.kdf(pw, "enc|" + bind) if want_enc else ""
		_mac_key = Keys.kdf(ik, "mac|" + bind) if want_sign else ""
	_refresh_storage_setup()


## Re-read the protection keys from Project Settings and re-apply them
## to the storage layer . Key rotation / restore changes the
## keys AND the files on disk, but this manager cached its keys at
## _ready — without this, every save/load after a rotation failed with
## an MD5 mismatch until restart, and new saves were written with the
## OLD keys while project.godot held the NEW ones. Keys.rotate_keys() /
## restore_keys() / migrate_saves() call this on every live manager (the
## "savestead_live_manager" group) as soon as the new keys commit, so
## rotation is safe to keep using immediately, with no restart.
func refresh_keys() -> void:
	_setup_keys()
	logger.info("keys", "Protection keys reloaded from Project Settings (live key refresh).")


func _bind_enabled() -> bool:
	return bool(_setting("bind_to_device", false)) and _storage_mode() == 0 and not OS.has_feature("editor")


## Test seam for the device id: null (the default) means "ask the
## OS" (OS.get_unique_id()); any String pretends the OS returned exactly
## that, including "" — the web-like case where the OS has no device id.
## Tests set it, production code never does. Always reset it to null after
## a test, or later device binding in the same process uses the fake id.
var _test_unique_id: Variant = null


## The OS device id, through the test seam above.
func _os_unique_id() -> String:
	if _test_unique_id != null:
		return str(_test_unique_id)
	return OS.get_unique_id()


func _device_secret() -> String:
	var id := _os_unique_id()
	if id != "":
		return "dev:" + id
	# Platforms without a device id (web...): a random secret created once per install.
	# The first run may not have created user://saves yet. Create it before
	# attempting to persist the per-install fallback secret.
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LOCAL_DIR)) != OK:
		logger.error("keys", "Could not create the local save directory for the install secret.")
		return ""
	var path := LOCAL_DIR + ".install"
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			# the secret is 64 hex chars; read bounded, and
			# only accept the shape generation writes.
			var old := f.get_as_text().strip_edges() if f.get_length() <= 4096 else ""
			f.close()
			if old.length() >= 32 and old.length() <= 256:
				return "ins:" + old
	# No usable secret yet: first clean run, or the stored file was short/corrupt.
	# Generation must NOT live inside the file-exists check above, or a fresh
	# install (no .install file at all) can never create one and device binding
	# blocks every save/load.
	if Util.existing_nonfile_entry(path):
		logger.error("keys", "Install secret refused: a non-file entry squats on the secret file.")
		return ""
	var fresh := Crypto.new().generate_random_bytes(32).hex_encode()
	_unlink_share_link(path)
	var w := FileAccess.open(path, FileAccess.WRITE)
	if w == null:
		logger.error("keys", "Could not persist the install secret used for device binding.")
		return ""
	w.store_string(fresh)
	w.flush()
	var write_error := w.get_error()
	w.close()
	if write_error != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		logger.error("keys", "Install secret write failed (error %d)." % write_error)
		return ""
	return "ins:" + fresh


# ====================== Settings ======================

func _setting(key: String, default: Variant) -> Variant:
	# Lite: these Full-edition settings do not exist in this build.
	# Returning the Lite value keeps a stale project.godot entry
	# (carried over from Full) inert instead of half-applied.
	match key:
		"backup_count":
			return 1
		"world_persistence", "ironman_mode", "global_per_profile":
			return false
		"save_strategy":
			return "full"
		"world_save_consistency":
			return "disabled"
		"storage_mode", "autosave_slot_count":
			return 0
		"compression":
			return "none"
		"ngp_keep_flags":
			return PackedStringArray()
	return Cfg.get_value(key, default)


func _refresh_storage_setup() -> void:
	if storage == null:
		return
	# Never attempt crash recovery before the keys are resolved or
	# while protection is blocked: without the correct keys, recovery
	# cannot validate pending encrypted payloads and would delete
	# .tmp/.txn files that may be the only copy. Recovery is deferred,
	# not skipped: setup() below runs it once keys resolve, and
	# storage.set_dir() runs it when the save dir is resolved/changed.
	# Checksum + crash recovery are always on (not settings): turning
	# either off only ever hid corruption.
	storage.recovery_enabled = _keys_resolved and not protection_blocked
	storage.checksum_enabled = true
	# the thumbnail format setting is passed through so
	# the storage names the thumbnail file with the real extension
	# (slot_N.jpg / .webp, not just .png). Both SaveStorage and the Steam
	# bridge implement set_thumbnail_format(); the storage also reads the
	# setting itself as a fallback.
	storage.set_thumbnail_format(str(_setting("thumbnail_format", "png")))
	# the serializer's depth/item limits are internal constants now (applied below).

	# LITE EDITION: whole-file GZIP is Full-only. Lite always
	# stores "none" (see SaveCompression.compression_for_edition(true, ...)):
	# the setting is not even registered in Lite (see plugin.gd), so the
	# push below is a hard "none", never the project value. READS are
	# unaffected — the storage layer auto-detects compressed files, so a
	# save written by Full with gzip on still loads in Lite.
	storage.set_compression("none")
	# the serializer's depth/item limits are
	# internal constants now (MAX_DEPTH_INTERNAL / MAX_DECODE_ITEMS_INTERNAL
	# above), not settings. The item cap is entities x 64: every entity
	# costs a few dozen decoded items, so 64M covers the
	# 1,000,000-entity cap with margin for denser
	# games — the coupling is baked into the constants themselves.
	SaveSerializer.max_depth = MAX_DEPTH_INTERNAL
	SaveSerializer.max_decode_items = MAX_DECODE_ITEMS_INTERNAL
	# the remaining numeric limits are internal
	# constants now (MAX_SAVE_BYTES_INTERNAL / MAX_ENTITIES_INTERNAL above).
	# max_save_bytes is the one effective save-size cap: the storage layer
	# (local and, through the bridge, Steam) and the binary provider read
	# it from here, so a save the manager warns about is refused by the
	# same number on read and on write. max_entities is the one effective
	# entity cap: the world registry and the save validator read it from
	# here, so registration, snapshots, restores and validation all agree.
	storage.set_max_read_bytes(_max_save_bytes())
	var binary_provider = serialization.get_provider("binary")
	if binary_provider != null and binary_provider.has_method("set_max_bytes"):
		binary_provider.set_max_bytes(_max_save_bytes())
	if _validator != null:
		_validator.max_world_entities = _max_entities_setting()
	storage.setup(_save_dir, encryption_password, _mac_key, serialization.get_active(),
		1)

## Number of save slots discovered on disk right now (renamed from
## the misleading get_slot_count() — this counts existing saves, not a limit
## and not the number of slots a game may use).
func get_discovered_slot_count() -> int:
	return get_discovered_slot_ids().size()


## Back-compat alias for get_discovered_slot_count(). Kept so existing games
## keep compiling; new code should use the honest name.
func get_slot_count() -> int:
	return get_discovered_slot_count()


## Highest slot number the edition allows (LITE EDITION: the maximum is 1).
## Renamed from the misleading get_max_slot_count(), which returned 0 meaning
## "unlimited" — the opposite of what the name promises.
func get_slot_limit() -> int:
	return 1


## Back-compat alias for get_slot_limit(). Kept so existing games keep
## compiling; new code should use the honest name.
func get_max_slot_count() -> int:
	return get_slot_limit()


## 0 = save points only, 1 = anywhere (the default). This is the SINGLE
## source of truth for the default: plugin.gd registers 1, and the README
## agrees.
func get_save_mode() -> int:
	return int(_setting("save_mode", 1))


## whole-file GZIP for saves ("none" | "gzip").
## Runtime override of the `compression` Project Setting; "none" is the
## default and keeps old saves byte-identical. Changing it affects later
## writes only — saves already on disk keep loading either way
## (magic-header detection in io/save_compression.gd).
func set_compression(mode: String) -> void:
	# LITE EDITION: GZIP is Full-only — a runtime override to
	# "gzip" is refused and the mode stays "none". Reads of compressed
	# saves still work (auto-detect in the storage layer).
	if str(mode) != "none":
		push_error("Savestead Lite: whole-file GZIP compression is a Full-edition feature (Lite always stores plain saves; compressed saves still load).")
	if storage != null and storage.has_method("set_compression"):
		storage.set_compression("none")


## the compression mode in force for later writes.
func get_compression() -> String:
	if storage != null and storage.has_method("get_compression"):
		return str(storage.get_compression())
	return "none"


## Encryption + anti-edit signature. Keys are created explicitly by the developer (created automatically when the project is
## opened in the editor). With protection ON and no keys, saving/loading are refused, never silently unprotected.
## this is now the OR of the two separate settings — see
## is_encrypted() / is_signed().
func is_protected() -> bool:
	return is_encrypted() or is_signed()


## Text shown on the slot card. Set it before a save (e.g. in `about_to_save`).
func set_slot_summary(text: String) -> void:
	slot_summary = text


func _render_summary(scene_path: String) -> String:
	if slot_summary != "":
		return slot_summary
	var tpl := str(_setting("summary_template", ""))
	if tpl == "":
		return ""
	var re := RegEx.new()
	re.compile("\\{([^{}]+)\\}")
	var out := tpl
	for m in re.search_all(tpl):
		var token := m.get_string(1).strip_edges()
		var value := _summary_value(token, scene_path)
		# an unknown token must not vanish silently as "".
		# Warn once per token so a typo in the template is found, not guessed at.
		if value == "" and not ["playtime", "location", "completion", "scene", "slot", "profile", "date"].has(token) \
				and not flags.has(token) and not custom.has(token) and not _warned_summary_tokens.has(token):
			_warned_summary_tokens[token] = true
			if logger != null:
				logger.warn("summary", "unknown summary token {%s} in summary_template; it was replaced with an empty string. Known tokens: {playtime} {location} {completion} {scene} {slot} {profile} {date}, or a flag/custom key." % token)
		out = out.replace(m.get_string(0), value)
	return out


func _summary_value(key: String, scene_path: String) -> String:
	match key:
		"playtime":
			return format_playtime()
		"location":
			return _location_name(scene_path)
		"completion":
			var c := _completion()
			return ("%d%%" % int(round(c))) if c >= 0.0 else ""
		# extra tokens.
		"scene":
			return scene_path.get_file().get_basename()
		"slot":
			return str(current_slot) if current_slot >= 1 else ""
		"profile":
			return profiles.get_active_id() if profiles != null else "default"
		"date":
			return format_date(int(Time.get_unix_time_from_system()))
	if flags.has(key):
		return str(flags[key])
	if custom.has(key):
		return str(custom[key])
	return ""


# ====================== Flags ======================

func _check_flag(flag: String) -> void:
	if _declared == null:
		_declared = Util.declared_flags()
	if _declared.is_empty() or not OS.is_debug_build() or _warned_flags.has(flag) or Util.is_internal(flag):
		return
	if _declared.has(flag):
		return
	# unbounded distinct forged names grew this set forever.
	if _warned_flags.size() >= 4096:
		return
	_warned_flags[flag] = true
	var near := Util.closest(flag, _declared)
	logger.warn("flags", "'%s' is not in the declared flag list (Saves > Settings > Flags).%s" % [flag, ("  Did you mean '%s'?" % near) if near != "" else ""])


## keys are section keys in the save file — the validator
## refuses empty/>512-char keys at LOAD, so accepting them here
## wrote saves that could never load again. Control characters
## break the dotted live-data paths and log lines too.
static func _key_is_savable(key: String) -> bool:
	if key == "" or key.length() > 512:
		return false
	for i in key.length():
		var c := key.unicode_at(i)
		if c < 32 or c == 127:
			return false
	return true


## containers crossing the public set/get boundary are
## deep-copied. Before this, set_global("inv", dict) stored the
## caller's Dictionary by reference (later caller mutation changed
## live state with no event and no dirty mark, so it might never
## persist — or persist something never set), and get_global()
## handed out the live container (caller mutation bypassed
## validation, events and the dirty flag entirely). Same for
## custom / flags / user settings. Scalars pass through; Resources
## inside a container stay shared, as duplicate(true) leaves them.
static func _copy_container(value: Variant) -> Variant:
	if typeof(value) == TYPE_DICTIONARY:
		return (value as Dictionary).duplicate(true)
	if typeof(value) == TYPE_ARRAY:
		return (value as Array).duplicate(true)
	return value


func set_flag(flag: String, value: Variant = true) -> Error:
	if not _key_is_savable(flag):
		logger.error("save", "flag name is empty, over 512 characters, or contains control characters; not stored")
		return ERR_INVALID_DATA
	_check_flag(flag)
	if _savable_or_error("flag", flag, value) != OK:
		return ERR_INVALID_DATA
	flags[flag] = _copy_container(value)
	_emit_event("flag_changed", [flag, _copy_container(value)])
	live_data_changed.emit("flags." + flag, _copy_container(value))
	return OK


## Refuses (with a clear logged error) a value the serializer cannot store,
## instead of accepting it silently and failing later in save_game().
## Returns OK when the value is storable.
func _savable_or_error(what: String, key: String, value: Variant) -> Error:
	if typeof(value) == TYPE_CALLABLE or typeof(value) == TYPE_SIGNAL:
		logger.error("save", "%s '%s' was not stored: a %s cannot be saved; store plain data (numbers, text, vectors, arrays, dictionaries) instead." % [what, key, "Callable" if typeof(value) == TYPE_CALLABLE else "Signal"])
		return ERR_INVALID_DATA
	if typeof(value) == TYPE_OBJECT and value != null and not (value is Resource):
		logger.error("save", "%s '%s' was not stored: a %s Object cannot be saved; store its id or path instead." % [what, key, (value as Object).get_class()])
		return ERR_INVALID_DATA
	var checked := SaveSerializer.encode_checked(value)
	if not bool(checked.get("ok", false)):
		logger.error("save", "%s '%s' was not stored: the value cannot be serialized (%s)." % [what, key, str(checked.get("error", "unknown error"))])
		return ERR_INVALID_DATA
	return OK


func get_flag(flag: String, default: Variant = false) -> Variant:
	_check_flag(flag)
	return _copy_container(flags.get(flag, default)) if flags.has(flag) else default


func has_flag(flag: String) -> bool:
	return flags.has(flag)


func add_to_counter(flag: String, amount: int = 1) -> int:
	var v := _counter_add(flags.get(flag, 0), "flag '%s'" % flag)
	v = _counter_sum(v, amount)
	if set_flag(flag, v) != OK:
		return _counter_add(flags.get(flag, 0), "flag '%s'" % flag)
	return v


## int64 addition wraps silently (counter at INT64_MAX + 1
## became INT64_MIN). Saturate instead.
static func _counter_sum(current: int, amount: int) -> int:
	if amount > 0 and current > 9223372036854775807 - amount:
		return 9223372036854775807
	if amount < 0 and current < -9223372036854775808 - amount:
		return -9223372036854775808
	return current + amount


## The shared int() conversion warns: a flag holding
## text such as "abc" silently became 0 and then grew, hiding the real mistake.
## Still converts (callers depend on getting a number back), but says so loudly.
func _counter_add(current: Variant, label: String) -> int:
	match typeof(current):
		TYPE_INT:
			return int(current)
		TYPE_BOOL:
			return 1 if current else 0
		TYPE_FLOAT:
			# int(NaN/INF/1e30) wraps to INT64_MIN.
			if not is_finite(float(current)):
				logger.warn("flags", "add_to_counter: %s holds a non-finite number; treating it as 0." % label)
				return 0
			return int(clampf(float(current), -9223372036854775808.0, 9223372036854774784.0))
		TYPE_STRING:
			var text := str(current)
			if text.is_valid_int() or text.is_valid_float():
				var parsed := text.to_float()
				if not is_finite(parsed):
					logger.warn("flags", "add_to_counter: %s holds non-finite text '%s'; treating it as 0." % [label, text.left(64)])
					return 0
				return int(clampf(parsed, -9223372036854775808.0, 9223372036854774784.0))
			logger.warn("flags", "add_to_counter: %s holds non-numeric text '%s'; treating it as 0. Set it to a number first." % [label, text.left(64)])
			return 0
		_:
			logger.warn("flags", "add_to_counter: %s holds a %s, not a number; treating it as 0. Set it to a number first." % [label, type_string(typeof(current))])
			return 0


# ====================== Node registration ======================
## Membership-index helpers. Every internal mutation of
## `_registered` / `_spawned_live` goes through these so the Array and its
## O(1) index never drift apart. `_sync_registration_sets()` is the safety
## net for direct external writes to the Arrays (tests do
## `manager._registered.clear()`): a size change means "rebuild from the
## Array", which is always the source of truth. All probes are O(1) after
## the (amortised) rebuild; the rebuild itself is O(N) but runs at most once
## per external mutation, never once per registered node.
func _sync_registration_sets() -> void:
	if _registered.size() != _registered_set_size:
		# retire the old sets instead of clear() (50k-entry
		# freeing cascade when a size drift forces a rebuild).
		_queue_graveyard(_registered_set)
		_queue_graveyard(_registered_by_uuid)
		# a direct external mutation of the Array wins over any
		# pending dead marks — the Array is the source of truth, so
		# the marks are dropped and membership is rebuilt from it.
		_queue_graveyard(_registered_dead)
		_registered_dead = {}
		_registered_dead_frames = 0
		_registered_set = {}
		_registered_by_uuid = {}
		for n in _registered:
			if is_instance_valid(n):
				_registered_set[n] = true
				var n_uuid := SaveIds.ensure_uuid(n)
				if n_uuid != "" and not _registered_by_uuid.has(n_uuid):
					_registered_by_uuid[n_uuid] = n
		_registered_set_size = _registered.size()
		_registered_stale = _registered.size() != _registered_set.size()
	if _spawned_live.size() != _spawned_live_set_size:
		_queue_graveyard(_spawned_live_set)
		_queue_graveyard(_spawned_dead)
		_spawned_dead = {}
		_spawned_dead_frames = 0
		_spawned_live_set = {}
		_spawned_by_uid = {}
		for n in _spawned_live:
			if is_instance_valid(n):
				_spawned_live_set[n] = true
				var n_uid := _spawned_uid_of(n)
				if n_uid != "" and not _spawned_by_uid.has(n_uid):
					_spawned_by_uid[n_uid] = n
		_spawned_live_set_size = _spawned_live.size()
		_spawned_stale = _spawned_live.size() != _spawned_live_set.size()


## The uid a spawned node is indexed under: its `uid` property when it
## has one (SaveSpawned keeps it synced with `uuid`), else the UUID
## meta mirror. Never assigns identity and never errors on a node
## without either (unlike ensure_uid, which is a registration step).
func _spawned_uid_of(node: Node) -> String:
	if not is_instance_valid(node):
		return ""
	if SaveIds.UID_PROPERTY in node:
		return str(node.get(SaveIds.UID_PROPERTY))
	return str(node.get_meta(SaveIds.META_KEY, ""))


func _is_registered(node: Node) -> bool:
	_sync_registration_sets()
	return _registered_set.has(node)


func _is_spawned_live(node: Node) -> bool:
	_sync_registration_sets()
	return _spawned_live_set.has(node)


## rebuild `_registered` from the membership set, dropping every
## dead-marked slot in one O(N) pass. Dictionary key order is
## insertion order, i.e. registration order (a node re-registered
## after removal sits at the end, exactly as erase+append left it).
## The Array is REPLACED, never mutated or graveyard-nulled: aliases
## already handed out (world.restore's argument, COW duplicates) keep
## the stable list they were given, and the old Array frees cheaply
## in C++ when the last alias drops. The dead-mark Dictionary itself
## retires through the graveyard like other large containers.
func _compact_registered() -> void:
	if _registered_dead.is_empty() and not _registered_stale:
		return
	_queue_graveyard(_registered_dead)
	_registered_dead = {}
	_registered_dead_frames = 0
	_registered_stale = false
	_registered = _registered_set.keys()
	_registered_set_size = _registered.size()


func _compact_spawned() -> void:
	if _spawned_dead.is_empty() and not _spawned_stale:
		return
	_queue_graveyard(_spawned_dead)
	_spawned_dead = {}
	_spawned_dead_frames = 0
	_spawned_stale = false
	_spawned_live = _spawned_live_set.keys()
	_spawned_live_set_size = _spawned_live.size()


## Flush pending dead marks now. Every internal reader that treats
## `_registered` / `_spawned_live` as the live list calls this first
## (save, staged save, load capture/apply/restore, rollback, profile
## switch, region snapshot, scene check), so no exited node is ever
## captured, applied, restored or resurrected through a stale slot.
## These are all O(N) operations already; one keys() pass is noise
## next to them. Membership probes deliberately do NOT flush — they
## run inside iterations and exit handlers, where replacing the
## Array would be the unsafe move.
func _compact_registrations() -> void:
	if _registered_dead.is_empty() and _spawned_dead.is_empty() \
			and not _registered_stale and not _spawned_stale:
		return
	# Resolve any direct external Array mutation first: it drops the
	# dead marks and rebuilds membership from the Array, after which
	# there is nothing left to compact.
	_sync_registration_sets()
	_compact_registered()
	_compact_spawned()


## Aged flush from _process: dead marks compact on their own after
## two frames, so the Arrays are clean again shortly after a mass
## unload even if nothing saves or loads, and dead-mark memory is
## bounded in time. Two frames (not one) keeps a single frame's
## worth of exits from paying a rebuild the next frame's exits would
## immediately stale; a continuous trickle of exits from a huge
## registry still compacts every two frames — that keys() pass is
## the price of an always-clean Array, and it replaces the O(N)
## erase every one of those exits used to pay.
func _compact_registrations_if_aged() -> void:
	if not _registered_dead.is_empty() or _registered_stale:
		_registered_dead_frames += 1
		if _registered_dead_frames >= 2:
			_sync_registration_sets()
			_compact_registered()
	if not _spawned_dead.is_empty() or _spawned_stale:
		_spawned_dead_frames += 1
		if _spawned_dead_frames >= 2:
			_sync_registration_sets()
			_compact_spawned()


func _registration_add(node: Node) -> void:
	# Always append, even when re-registering a dead-marked node whose
	# old slot is still in the Array: the duplicate slot is dropped by
	# the next compaction (keys() of the set cannot duplicate), every
	# live-list reader flushes first, and assuming the old slot exists
	# would lose the node if the removal was for a node that was never
	# in the Array. The poll may see the node twice until compaction;
	# its fingerprint check makes the second sighting a no-op.
	_registered.append(node)
	_registered_set[node] = true
	_registered_set_size = _registered.size()
	if _registered_dead.erase(node):
		_registered_stale = true  # old slot + new append: compact to dedupe
	var node_uuid := SaveIds.ensure_uuid(node)
	if node_uuid != "":
		_registered_by_uuid[node_uuid] = node


func _registration_remove(node: Node) -> void:
	_registered_set.erase(node)
	var node_uuid := SaveIds.ensure_uuid(node) if is_instance_valid(node) else ""
	if node_uuid != "" and _registered_by_uuid.get(node_uuid) == node:
		_registered_by_uuid.erase(node_uuid)
	if _registered_dead.has(node):
		return
	if _registered_dead.is_empty() and _registered.size() <= REGISTRATION_DEFER_MIN:
		_registered.erase(node)
		_registered_set_size = _registered.size()
	else:
		# Dead-mark only. `_registered_set_size` keeps tracking the
		# (unchanged) Array size, so _sync_registration_sets() does
		# not mistake pending compaction for external mutation.
		_registered_dead[node] = true
		_registered_stale = true


func _spawned_add(node: Node) -> void:
	_spawned_live.append(node)
	_spawned_live_set[node] = true
	_spawned_live_set_size = _spawned_live.size()
	if _spawned_dead.erase(node):
		_spawned_stale = true
	var node_uid := _spawned_uid_of(node)
	if node_uid != "":
		_spawned_by_uid[node_uid] = node


func _spawned_remove(node: Node) -> void:
	_spawned_live_set.erase(node)
	var node_uid := _spawned_uid_of(node)
	if node_uid != "" and _spawned_by_uid.get(node_uid) == node:
		_spawned_by_uid.erase(node_uid)
	# A node already freed at removal time cannot report its uid, so
	# its index entry can go stale; _has_live_spawned() validates
	# against the live set and erases stale entries it meets, and a
	# re-registration under the same uid overwrites the entry.
	if _spawned_dead.has(node):
		return
	if _spawned_dead.is_empty() and _spawned_live.size() <= REGISTRATION_DEFER_MIN:
		_spawned_live.erase(node)
		_spawned_live_set_size = _spawned_live.size()
	else:
		_spawned_dead[node] = true
		_spawned_stale = true


func _rebuild_registration_sets() -> void:
	_registered_set_size = -1
	_spawned_live_set_size = -1
	_sync_registration_sets()


## async twin of _rebuild_registration_sets() for the async
## rollback: the membership rebuild was two O(N) GDScript loops in
## one unit. Same end state as _sync_registration_sets() after a
## forced rebuild (dead marks dropped, Array is source of truth);
## only the loops yield under the async budget.
func _rebuild_registration_sets_batched() -> void:
	_queue_graveyard(_registered_set)
	_queue_graveyard(_registered_by_uuid)
	_queue_graveyard(_registered_dead)
	_registered_dead = {}
	_registered_dead_frames = 0
	_registered_set = {}
	_registered_by_uuid = {}
	var deadline := Time.get_ticks_usec() + _async_budget_usec
	var done := 0
	for n in _registered:
		done += 1
		if is_instance_valid(n):
			_registered_set[n] = true
			var n_uuid := SaveIds.ensure_uuid(n)
			if n_uuid != "" and not _registered_by_uuid.has(n_uuid):
				_registered_by_uuid[n_uuid] = n
		if (done & 31) == 0 and Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
	_registered_set_size = _registered.size()
	_registered_stale = _registered.size() != _registered_set.size()
	_queue_graveyard(_spawned_live_set)
	_queue_graveyard(_spawned_dead)
	_spawned_dead = {}
	_spawned_dead_frames = 0
	_spawned_live_set = {}
	_spawned_by_uid = {}
	done = 0
	for n in _spawned_live:
		done += 1
		if is_instance_valid(n):
			_spawned_live_set[n] = true
			var n_uid := _spawned_uid_of(n)
			if n_uid != "" and not _spawned_by_uid.has(n_uid):
				_spawned_by_uid[n_uid] = n
		if (done & 31) == 0 and Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
	_spawned_live_set_size = _spawned_live.size()
	_spawned_stale = _spawned_live.size() != _spawned_live_set.size()

## Nodes call this (SaveProperties does it automatically). The node needs
## _save_data() -> Dictionary and _load_data(data: Dictionary).
func register(node: Node) -> void:
	# O(1) membership probe (`node in _registered` was a linear scan
	# that made registering N nodes O(N^2)).
	if _is_registered(node):
		return
	# A duplicated node carries the original's UUID: the already-registered
	# original keeps it (and its saved data); the incoming duplicate is
	# re-keyed deterministically and registered under its new UUID.
	var incoming_uuid := SaveIds.ensure_uuid(node)
	if incoming_uuid != "" and _registered_by_uuid.has(incoming_uuid):
		var other: Variant = _registered_by_uuid[incoming_uuid]
		if is_instance_valid(other) and other != node and _is_registered(other) and SaveIds.ensure_uuid(other) == incoming_uuid:
			_report_uuid_fixes(SaveIds.resolve_duplicates([other, node]))
	if key_for(node) == "":
		# the rejection is already an error in the log; it is
		# ALSO a push_warning so it shows up in the editor's warnings, not
		# only in the output log a developer may never open.
		var msg := "Node %s was NOT registered: it has no valid serialized UUID, so it would not be saved. Give it a unique serialized UUID (Project Check lists the nodes that need one)." % str(node.get_path())
		logger.error("uuid", msg)
		push_warning("Savestead: " + msg)
		return
	_registration_add(node)
	node.tree_exiting.connect(_on_node_exiting.bind(node), CONNECT_ONE_SHOT)
	_apply.call_deferred(node)


## Log + signal duplicate-UUID auto-fixes (once per fix). The original
## node and its saved data are never touched; see SaveIds.
func _report_uuid_fixes(fixes: Array) -> void:
	for fix in fixes:
		if typeof(fix) != TYPE_DICTIONARY:
			continue
		var key := str(fix.get("old_uuid", "")) + "->" + str(fix.get("new_uuid", "")) + "@" + str(fix.get("node_path", ""))
		if _reported_uuid_fixes.has(key):
			continue
		_reported_uuid_fixes[key] = true
		logger.warn("uuid", "Duplicate UUID auto-fixed: %s on %s (already used by %s): the original keeps its UUID and saved data; the duplicate was given a new UUID %s and will save under it. Save the scene in the editor to make the fix permanent." % [str(fix.get("old_uuid", "")), str(fix.get("node_path", "")), str(fix.get("kept_path", "")), str(fix.get("new_uuid", ""))])
		duplicate_uuid_fixed.emit(str(fix.get("old_uuid", "")), str(fix.get("new_uuid", "")), str(fix.get("node_path", "")))


## Unique key of a node: "uuid::<UUID>" or "global::<save_id>", or "" if the node has no valid identity
## (see core/save_ids.gd). A path-derived key is never produced for writing.
func key_for(node: Node) -> String:
	return SaveIds.key_for(node, _scene_root(node))


## per-node opt-out for world persistence. The node-side
## `world_persistent` export lives on SaveProperties / SaveSpawned;
## the manager side is here: a node whose `world_persistent` property is
## false is still registered for its own state, but is never auto-registered
## into the world registry and is skipped by the persistent-tree scan.
## The probe is explicit — `has_method("is_world_persistent")` — so a node
## that merely happens to carry a `world_persistent` property (or metadata)
## without the opt-out method is never treated as opted out. Nodes without
## the method are unaffected.
func _is_world_opted_out(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if not node.has_method("is_world_persistent"):
		return false
	return not bool(node.is_world_persistent())


func _scene_root(node: Node) -> Node:
	if not is_inside_tree():
		# The manager is alive but not inside a tree (e.g. the
		# SaveManager autoload was detached while registered nodes
		# still exist): there is no scene root to walk to. Return the
		# node itself — key_for() only needs the root for the legacy
		# path (SaveIds.key_for ignores it for UUID/global keys), and
		# no caller ever touches a null tree. The check must be
		# is_inside_tree(), not get_tree() == null: calling get_tree()
		# itself on a node outside the tree already prints
		# "Parameter data.tree is null". Without this guard the call
		# faults with that error plus "Invalid access to property or
		# key 'root' on a base object of type 'null instance'"
		# whenever a registered node's tree_exiting fires on a
		# detached manager.
		return node
	var tree_root := get_tree().root
	var n := node
	while n.get_parent() != null and n.get_parent() != tree_root:
		n = n.get_parent()
	return n


func _on_node_exiting(node: Node) -> void:
	var was_registered: bool = _is_registered(node)
	if not _loading and was_registered and is_instance_valid(node) and node.has_method("_save_data"):
		var final_state: Variant = node._save_data()
		var exit_key := key_for(node)
		if exit_key != "":
			states[exit_key] = final_state
	_registration_remove(node)


## _load_data() return-value contract on the legacy
## states path (see WorldStateManager._record_load_data_result()). A
## returned Error is recorded in last_restore_warnings (key + node path +
## error) with a logger warning, and the load continues.
func _record_apply_result(result: Variant, key: String, node: Node) -> void:
	if typeof(result) == TYPE_INT and int(result) != OK:
		# States keys are "uuid::<uuid>" for UUID-keyed nodes; the warning
		# names the bare uuid, matching world.last_restore_warnings.
		var _uuid := str(key)
		if _uuid.begins_with("uuid::"):
			_uuid = _uuid.substr(6)  # "uuid::" is 6 chars
		last_restore_warnings.append({"reason": "load_data_failed", "uuid": _uuid, "path": str(node.get_path()), "error": int(result)})
		logger.warn("world", "Savestead: _load_data() for %s (%s) returned error %d (%s); the node was skipped and the load continues." % [_uuid, str(node.get_path()), int(result), error_string(int(result))])


func _apply(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return
	var key := key_for(node)
	if key == "":
		return
	if states.has(key) and node.has_method("_load_data"):
		# a returned Error is recorded in
		# last_restore_warnings (see _record_apply_result()).
		var _apply_result: Variant = node._load_data(states[key])
		_record_apply_result(_apply_result, key, node)
	elif node.has_method("_load_data"):
		# READ-ONLY compatibility with saves written before UUID keys existed (path-based). The data is
		# applied once and is re-saved under the UUID key; nothing is ever written under the old key.
		var old_key := SaveIds.legacy_key_for(node, _scene_root(node))
		if states.has(old_key):
			var _apply_old_result: Variant = node._load_data(states[old_key])
			_record_apply_result(_apply_old_result, old_key, node)


## Savestead notices a new level by itself when the game changes `current_scene`. If your game loads levels some other way
## (inside a container node, additively...), call `watch_scene_container(container)` once, or call this with each new
## level's root node once it is in the tree. Calling it twice for the same level does not register anything twice.
func scene_ready(root: Node) -> void:
	if root == null or not is_instance_valid(root):
		return
	if bool(_setting("auto_register_persistent", true)):
		_scan_persistent_tree(root)
	# Spawned-object restore is core Lite behaviour (legacy path).
	# During a load transaction the transaction restores them itself.
	if not _loading:
		_restore_spawned.call_deferred(root)


## Levels loaded inside a container node (additive scenes, streamed chunks, a "Levels" node...): call this once with that
## container. Every level added to it afterwards is registered as soon as it is ready, and the levels already inside are
## registered now. A level that is removed saves the state of its persistent nodes by itself, so there is no call for that.
func watch_scene_container(container: Node) -> void:
	if container == null or not is_instance_valid(container):
		return
	var entered := Callable(self, "_on_container_child_entered")
	if not container.child_entered_tree.is_connected(entered):
		container.child_entered_tree.connect(entered)
	for child in container.get_children():
		_on_container_child_entered(child)


## Stops watching a container (the levels already registered stay registered).
func unwatch_scene_container(container: Node) -> void:
	if container == null or not is_instance_valid(container):
		return
	var entered := Callable(self, "_on_container_child_entered")
	if container.child_entered_tree.is_connected(entered):
		container.child_entered_tree.disconnect(entered)


func _on_container_child_entered(child: Node) -> void:
	# A level's own children are not ready when it enters the tree: wait for it.
	if child.is_node_ready():
		scene_ready(child)
	elif not child.ready.is_connected(scene_ready.bind(child)):
		child.ready.connect(scene_ready.bind(child), CONNECT_ONE_SHOT)


func _scan_persistent_tree(root: Node) -> void:
	if root == null:
		return
	# One tree walk, not two: the duplicate scan and the registration
	# candidates are the same node list (root included — a level whose
	# root node is persistent counts too; register() ignores a node it
	# already has).
	var scan_nodes: Array = [root]
	scan_nodes.append_array(root.find_children("*", "", true, false))
	_report_uuid_fixes(SaveIds.resolve_duplicates(scan_nodes))
	for node in scan_nodes:
		# a node with world_persistent == false opts out of the
		# automatic world registry (its own SaveProperties state still saves).
		if node.is_in_group("persistent") and node.has_method("_save_data") and not _is_world_opted_out(node):
			register(node)
	# Record AFTER registration so the first save in this scene hits
	# the dup-scan cache instead of re-walking the whole level.
	_dup_scan_shape = _tree_shape()


## Batched twin of _scan_persistent_tree() for load_game_async(): same
## node list, same duplicate fixes, same registration order, spread
## across frames under a time budget so scanning a 50k-node scene is
## not one long frame inside the load.
func _scan_persistent_tree_batched(root: Node, budget_usec: int) -> void:
	if root == null:
		return
	# build the node list with a sliced DFS (same pre-order as
	# find_children) — the C++ whole-tree walk was one unbounded
	# unit inside the async load, and the scan containers freed in
	# one cascade at return.
	var scan_nodes: Array = []
	var stack: Array = [[root, 0]]
	var deadline := Time.get_ticks_usec() + _async_budget_usec
	var visited := 0
	while not stack.is_empty():
		var frame: Array = stack[stack.size() - 1]
		var frame_node: Node = frame[0]
		var child_index := int(frame[1])
		if child_index == 0:
			scan_nodes.append(frame_node)
		if child_index < frame_node.get_child_count():
			frame[1] = child_index + 1
			stack.append([frame_node.get_child(child_index), 0])
		else:
			stack.pop_back()
		visited += 1
		if (visited & 31) == 0 and Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
	var dup_state := SaveIds.begin_resolve_duplicates(scan_nodes)
	while not SaveIds.resolve_duplicates_step(dup_state, _async_budget_usec):
		await _async_yield_frame()
	_report_uuid_fixes(dup_state["fixes"])
	_queue_graveyard(dup_state.get("candidates"), "async_load")
	_queue_graveyard(dup_state.get("candidate_uuids"), "async_load")
	_queue_graveyard(dup_state.get("seen"), "async_load")
	_queue_graveyard(dup_state.get("taken"), "async_load")
	deadline = Time.get_ticks_usec() + _async_budget_usec
	for i in scan_nodes.size():
		var node: Variant = scan_nodes[i]
		if is_instance_valid(node) and node.is_in_group("persistent") and node.has_method("_save_data") and not _is_world_opted_out(node):
			register(node)
		if (i & 15) == 0 and i > 0 and Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
	_queue_graveyard(scan_nodes, "async_load")


## Captures everything a save needs. Returns OK only when the world snapshot passed the
## commit barrier (see WorldStateManager.commit_barrier); otherwise the save must NOT be
## written, because the world data could be stale or incomplete.
func _snapshot_all() -> Error:
	_flush_pending_spawned_exits()
	_compact_registrations()
	# Lite capture: plain node state + spawned records, read fresh
	# from every live node. There is no world graph in this build.
	for n in _registered:
		if is_instance_valid(n) and n.is_inside_tree() and n.has_method("_save_data"):
			var captured: Variant = n._save_data()
			var legacy_key := key_for(n)
			if legacy_key != "":
				states[legacy_key] = captured
	for n in _spawned_live:
		if not is_instance_valid(n) or not n.is_inside_tree():
			continue
		var rec := _spawn_record(n)
		if not rec.is_empty():
			spawned[SaveIds.ensure_uid(n)] = rec
	return OK
# ====================== Runtime-spawned objects ======================

## Called by SaveSpawned. The node must be a direct child of the root of a
## scene that was instanced at runtime (enemy.tscn, block.tscn, ...).
func register_spawned(node: Node) -> void:
	# O(1) membership probe (`node in _spawned_live` was a linear scan).
	if _is_spawned_live(node):
		return
	SaveIds.ensure_uid(node)
	_pending_spawned_exit.erase(SaveIds.ensure_uid(node))  # rebirth cancels a pending kill decision
	_spawned_add(node)
	node.tree_exiting.connect(_on_spawned_exiting.bind(node), CONNECT_ONE_SHOT)


## The object is gone for good (died, collected): don't bring it back.
func forget_spawned(node: Node) -> void:
	if is_instance_valid(node):
		var exit_callback := Callable(self, "_on_spawned_exiting").bind(node)
		if node.tree_exiting.is_connected(exit_callback):
			node.tree_exiting.disconnect(exit_callback)
	_pending_spawned_exit.erase(SaveIds.ensure_uid(node))
	spawned.erase(SaveIds.ensure_uid(node))
	_spawned_remove(node)


func _spawn_record(node: Node, captured_data: Variant = null) -> Dictionary:
	var p := node.get_parent()
	if p == null or p.scene_file_path == "":
		logger.warn("spawned", "SaveSpawned must be a direct child of the ROOT node of the spawned scene.")
		return {}
	var holder := p.get_parent()
	if holder == null:
		return {}
	var root := _scene_root(node)
	if holder != root and not root.is_ancestor_of(holder):
		return {}
	var level := root.scene_file_path if root.scene_file_path != "" else str(root.name)
	return {
		"scene": p.scene_file_path,
		"level": level,
		"parent": str(root.get_path_to(holder)),
		"data": captured_data if typeof(captured_data) == TYPE_DICTIONARY else node._save_data(),
	}


func _on_spawned_exiting(node: Node) -> void:
	# forget_spawned() removes the node from this live set and disconnects its
	# callback. The membership guard also protects against a signal already queued
	# for delivery when the node was explicitly forgotten.
	if not _is_spawned_live(node):
		return
	_spawned_remove(node)
	if _loading or not is_instance_valid(node):
		return
	# Capture the final state now, while the node is still alive — but decide
	# "killed" vs "level unloading" LATER, in _resolve_spawned_exit. At this
	# moment the two are indistinguishable: tree_exiting fires while the node is
	# still in the tree, and change_scene_to_file() frees the old scene
	# immediately (its root is neither queued nor out of the tree yet), exactly
	# like free() on a single enemy. The old check (parent.is_queued_for_
	# deletion) therefore only caught queue_free() on the enemy itself; free(),
	# or freeing the container that holds it, was misread as "level unloading"
	# and the killed object was resurrected on the next load.
	var uid := SaveIds.ensure_uid(node)
	var rec := _spawn_record(node)
	if not rec.is_empty():
		spawned[uid] = rec
	_pending_spawned_exit[uid] = {"node": weakref(node), "root": weakref(_scene_root(node))}
	_resolve_spawned_exit.call_deferred(uid)


## Decide, one idle frame after a spawned node left the tree, whether it was
## killed (forget it) or its level went away (keep its record). Deferred because
## only a frame later is a freed level root observably gone. _snapshot_all()
## flushes pending decisions first, so a save in the same frame still sees the
## resolved state.
func _resolve_spawned_exit(uid: String) -> void:
	var pending: Dictionary = _pending_spawned_exit.get(uid, {})
	_pending_spawned_exit.erase(uid)
	if pending.is_empty() or _loading:
		return
	if _has_live_spawned(uid):
		return  # re-registered meanwhile (e.g. restored by a load)
	var node_ref: Variant = pending.get("node")
	var node = node_ref.get_ref() if node_ref is WeakRef else null
	var root_ref: Variant = pending.get("root")
	var root = root_ref.get_ref() if root_ref is WeakRef else null
	if root == null or not is_instance_valid(root) or not root.is_inside_tree() or root.is_queued_for_deletion():
		return  # the whole level went away: keep the record for the next visit
	if is_instance_valid(node):
		if not _spawned_exit_is_dying(node, root):
			if node.is_inside_tree():
				# Still alive in the tree: it was reparented, not killed.
				_spawned_add(node)
				node.tree_exiting.connect(_on_spawned_exiting.bind(node), CONNECT_ONE_SHOT)
			return  # removed from the tree but alive (pooled?): keep the record
	# The level is still running and the object is gone (free(), queue_free(),
	# or its container was freed): forget it for good.
	spawned.erase(uid)


## True when the node (or an ancestor up to the scene root) is queued for
## deletion: queue_free() on the object itself or on any container holding it.
## A queued node reports is_queued_for_deletion() only for itself, so the walk
## up to the root is what catches a freed container.
func _spawned_exit_is_dying(node: Node, root: Node) -> bool:
	var cursor: Node = node
	while is_instance_valid(cursor):
		if cursor.is_queued_for_deletion():
			return true
		if cursor == root:
			break
		cursor = cursor.get_parent()
	return false


## Resolve every pending spawned-exit decision now (before a save captures).
func _flush_pending_spawned_exits() -> void:
	for uid in _pending_spawned_exit.keys():
		_resolve_spawned_exit(str(uid))


func _has_live_spawned(id: String) -> bool:
	# O(1) uid index instead of a linear scan — this runs twice
	# per spawned record during restore (O(N^2) at N spawned).
	if id == "":
		return false
	_sync_registration_sets()
	var node: Variant = _spawned_by_uid.get(id)
	if node == null or not is_instance_valid(node) or not _spawned_live_set.has(node):
		if node != null:
			_spawned_by_uid.erase(id)  # stale entry (see _spawned_remove)
		return false
	return _spawned_uid_of(node) == id


func _restore_spawned(scene: Node) -> void:
	_restore_spawned_batched(scene, false, 0)


## spawned-restore loop, chunked for async
## loads — same instantiation order (spawned.keys()), same tombstone /
## level / duplicate guards, with progress and one frame yield between
## batches. The sync wrapper above calls this with async_mode=false, so
## the sync path is the loop load_game() always ran.
func _restore_spawned_batched(scene: Node, async_mode := false, batch_size := 0) -> void:
	if not is_instance_valid(scene):
		return
	var level := scene.scene_file_path if scene.scene_file_path != "" else str(scene.name)
	var _spawn_ids: Array = spawned.keys()
	var _spawn_done := 0
	var _spawn_deadline := Time.get_ticks_usec() + _async_budget_usec
	var _spawn_tombstones: Dictionary = world_state.get("tombstones", {}) if typeof(world_state.get("tombstones")) == TYPE_DICTIONARY else {}
	for raw_id in _spawn_ids:
		var id := str(raw_id)
		_spawn_done += 1
		# Scene instantiation is the expensive step: check the time
		# budget every record (the batch count alone let 256
		# instantiations hitch one frame).
		if async_mode and _spawn_done < _spawn_ids.size() and ((batch_size > 0 and _spawn_done % batch_size == 0)
				or Time.get_ticks_usec() >= _spawn_deadline):
			_emit_async_progress("build_world", 0.7 + 0.3 * (float(_spawn_done) / float(maxi(1, _spawn_ids.size()))), id, _spawn_done, _spawn_ids.size())
			await _async_yield_frame()
			_spawn_deadline = Time.get_ticks_usec() + _async_budget_usec
		if _spawn_tombstones.has(str(id)):
			continue
		if not SaveIds.is_uuid(id) or typeof(spawned[raw_id]) != TYPE_DICTIONARY:
			continue
		var rec: Dictionary = spawned[raw_id]
		if str(rec.get("level", "")) != level or _has_live_spawned(id):
			continue
		if typeof(rec.get("data", {})) != TYPE_DICTIONARY:
			logger.warn("spawned", "spawned entity has invalid restoration data: " + id)
			continue
		var scene_path := str(rec.get("scene", ""))
		var scene_problem: String = _validator.scene_path_problem(scene_path)
		if scene_problem != "" or not ResourceLoader.exists(scene_path):
			logger.warn("spawned", "spawned scene missing or invalid: " + scene_path)
			continue
		var ps := load(scene_path) as PackedScene
		if ps == null:
			continue
		var inst := ps.instantiate()
		var marker: Node = null
		for c in inst.get_children():
			if c is SaveSpawned:
				marker = c
				break
		if marker == null:
			# Do not insert an unmarked instance: it cannot participate in the
			# SaveSpawned lifecycle and must not be left in the scene tree.
			inst.free()
			continue
		# SaveSpawned._ready() runs during add_child(), so identity and data must
		# be assigned after discovery but before insertion into the live tree.
		marker.set("uuid", id)
		marker.set("uid", id)
		marker.set("restore_data", await _duplicate_batched(rec["data"]) if async_mode \
			else (rec["data"] as Dictionary).duplicate(true))
		var holder := scene.get_node_or_null(NodePath(str(rec.get("parent", "."))))
		# parent path must stay inside the level scene
		if holder == null or not (holder == scene or scene.is_ancestor_of(holder)):
			holder = scene
		if _has_live_spawned(id):
			inst.free()
			continue
		holder.add_child(inst)
		if not _has_live_spawned(id):
			logger.warn("spawned", "restored entity was not registered: " + id)
			if is_instance_valid(inst) and not inst.is_queued_for_deletion():
				inst.queue_free()
	if async_mode:
		# Always close the build_world range, even with zero
		# spawned records (otherwise the phase caps at the 0.7 step
		# range and a loading bar never finishes).
		_emit_async_progress("build_world", 1.0, "", _spawn_ids.size(), _spawn_ids.size())


# ====================== Player options (your own, shared by all slots) ======================

## Returns OK only when the value was persisted; a refused key/value
## or a failed settings write returns an Error and stores nothing, so
## callers never apply a setting that reverts on the next start.
func set_user_setting(key: String, value: Variant) -> Error:
	# no key/value validation at all — a setting named
	# "_save_folder" overwrote the save-folder pointer, and an
	# unsavable value only failed later inside the settings write.
	if not _key_is_savable(key) or key == "_save_folder" or key == "_input":
		logger.error("settings", "user setting key is reserved, empty, over 512 characters, or contains control characters; not stored")
		return ERR_INVALID_PARAMETER
	if _savable_or_error("user setting", key, value) != OK:
		return ERR_INVALID_DATA
	var entry := {"v": _copy_container(value)}
	var had_previous := user_settings.has(key)
	var previous: Variant = user_settings.get(key, null)
	user_settings[key] = entry
	if not _save_user_settings():
		if had_previous:
			user_settings[key] = previous
		else:
			user_settings.erase(key)
		logger.error("settings", "could not persist user setting: " + key)
		return ERR_FILE_CANT_WRITE
	_emit_event("user_setting_changed", [key, value])
	return OK


func get_user_setting(key: String, default: Variant = null) -> Variant:
	var entry: Variant = user_settings.get(key, null)
	if typeof(entry) == TYPE_DICTIONARY and (entry as Dictionary).has("v"):
		return _copy_container((entry as Dictionary)["v"])
	return default


func _load_user_settings() -> void:
	var settings_path := USER_SETTINGS_PATH
	var backup_path := USER_SETTINGS_PATH + ".bak"
	var parsed: Variant = null
	if FileAccess.file_exists(settings_path):
		var f := FileAccess.open(settings_path, FileAccess.READ)
		if f != null:
			# settings are small; a planted multi-GB
			# settings.save was read whole at startup.
			if f.get_length() <= 16777216:
				parsed = _parse_settings_text(f.get_as_text())
			f.close()
	# Recover the last known-good settings if a previous atomic install was interrupted.
	if typeof(parsed) != TYPE_DICTIONARY and FileAccess.file_exists(backup_path):
		var backup_file := FileAccess.open(backup_path, FileAccess.READ)
		if backup_file != null:
			if backup_file.get_length() <= 16777216:
				parsed = _parse_settings_text(backup_file.get_as_text())
			backup_file.close()
			if typeof(parsed) == TYPE_DICTIONARY:
				logger.warn("settings", "recovered settings from backup after an interrupted write")
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var raw: Dictionary = SaveSerializer.decode(parsed)
	user_settings = {}
	# forged entries (control/huge keys, unsavable values, a
	# container _save_folder) were kept whole — one bad entry then
	# failed EVERY later _save_user_settings() encode, so no user
	# setting could ever persist again, and str(container) became
	# the save folder. Keep only what set_user_setting() accepts,
	# plus a plain-string _save_folder pointer.
	for k in raw:
		if user_settings.size() >= 4096:
			break
		var e: Variant = raw[k]
		if typeof(k) != TYPE_STRING or typeof(e) != TYPE_DICTIONARY or not (e as Dictionary).has("v"):
			continue
		var key := str(k)
		var value: Variant = (e as Dictionary)["v"]
		if key == "_save_folder":
			# same validation as set_save_folder() — a forged
			# relative/control-char folder pointer must not redirect
			# (or create) save folders at startup.
			if typeof(value) == TYPE_STRING and _valid_save_folder_path(str(value)):
				user_settings[key] = {"v": str(value).strip_edges()}
			continue
		if key == "_input" or not _key_is_savable(key):
			continue
		if typeof(value) == TYPE_CALLABLE or typeof(value) == TYPE_SIGNAL:
			continue
		if typeof(value) == TYPE_OBJECT and value != null and not (value is Resource):
			continue
		if not bool(SaveSerializer.encode_checked(value).get("ok", false)):
			continue
		user_settings[key] = {"v": value}


## Parse settings file text. Files carry a "SIG:<hex>" first line (HMAC-SHA256
## over the body, bound to "settings.save"; see Keys.make_sig). When an integrity
## key is configured, only a file whose signature verifies is accepted.
## the old unsigned-legacy acceptance is gone — it was a
## SIG-strip hole: deleting the SIG line and editing the body
## (including the custom save-folder pointer, which redirects every
## save) was accepted as a "pre-signing" file. Nobody has shipped
## with the legacy form, so there is nothing to stay compatible
## with; an unsigned file under a configured key is tampering,
## exactly like an unsigned save. When no key is configured there
## is nothing to verify against, so the body is parsed as-is.
func _parse_settings_text(text: String) -> Variant:
	var body := text
	if text.begins_with("SIG:"):
		var line_end := text.find("\n")
		if line_end < 0:
			return null
		var sig := text.substr(4, line_end - 4).strip_edges()
		body = text.substr(line_end + 1)
		if _mac_key != "":
			if not Keys.sig_equal(sig, Keys.make_sig(body, _mac_key, "settings.save")):
				logger.error("settings", "settings.save has a bad signature; ignoring it")
				return null
		# No key configured (protection off): nothing to verify against, so the
		# body is parsed as-is — same posture as unsigned saves with protection off.
	elif _mac_key != "":
		logger.error("settings", "settings.save is unsigned while an integrity key is configured; ignoring it (signature stripped, or written without protection)")
		return null
	return Keys.safe_parse(body)


func _save_user_settings() -> bool:
	# Stage and verify settings before replacing the live file. Keep a rollback copy
	# so a failed rename cannot leave the user's settings file missing.
	var temp_path := USER_SETTINGS_PATH + ".tmp"
	var backup_path := USER_SETTINGS_PATH + ".bak"
	var encode_result := SaveSerializer.encode_checked(user_settings)
	if not bool(encode_result.get("ok", false)):
		logger.error("settings", "User settings were not saved because serialization failed: %s" % str(encode_result.get("error", "unknown error")))
		return false
	# A FIFO/socket/directory on the settings file (or its
	# .tmp stage / .bak rollback companion) was renamed over
	# and destroyed while the setting reported saved.
	if Util.existing_nonfile_entry(USER_SETTINGS_PATH) \
			or Util.existing_nonfile_entry(temp_path) \
			or Util.existing_nonfile_entry(backup_path):
		logger.error("settings", "User settings were not saved: a non-file entry squats on the settings file or a companion")
		return false
	var serialized := var_to_str(encode_result["value"])
	if _mac_key != "":
		# Sign the settings like any other save file (HMAC bound to the file
		# name). Unsigned files do not load under a key (see _parse_settings_text).
		serialized = "SIG:" + Keys.make_sig(serialized, _mac_key, "settings.save") + "\n" + serialized
	_unlink_share_link(temp_path)
	var f := FileAccess.open(temp_path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(serialized)
	f.flush()
	var write_error := f.get_error()
	f.close()
	if write_error != OK:
		if FileAccess.file_exists(temp_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
		return false
	# Verify the staged file is readable and parses before installation.
	var verify_file := FileAccess.open(temp_path, FileAccess.READ)
	if verify_file == null:
		if FileAccess.file_exists(temp_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
		return false
	var parsed: Variant = _parse_settings_text(verify_file.get_as_text())
	verify_file.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
		return false
	var target_abs := ProjectSettings.globalize_path(USER_SETTINGS_PATH)
	var temp_abs := ProjectSettings.globalize_path(temp_path)
	var backup_abs := ProjectSettings.globalize_path(backup_path)
	var had_target := FileAccess.file_exists(USER_SETTINGS_PATH)
	if had_target and FileAccess.file_exists(backup_path):
		DirAccess.remove_absolute(backup_abs)
	if had_target and DirAccess.rename_absolute(target_abs, backup_abs) != OK:
		DirAccess.remove_absolute(temp_abs)
		return false
	if DirAccess.rename_absolute(temp_abs, target_abs) != OK:
		if had_target and FileAccess.file_exists(backup_path):
			DirAccess.rename_absolute(backup_abs, target_abs)
		if FileAccess.file_exists(temp_path):
			DirAccess.remove_absolute(temp_abs)
		return false
	if FileAccess.file_exists(backup_path):
		DirAccess.remove_absolute(backup_abs)
	return true


# ====================== Shared data (all slots, all profiles) ======================

func set_global(key: String, value: Variant) -> Error:
	return _set_global(key, value, false)


## "_slot_names" / "_unlocked" are Savestead's own entries in the
## shared data: a game set_global()/erase_global() on them wiped
## every slot name / unlock while reporting success. Only the
## slot-name and unlock writers may touch them.
func _set_global(key: String, value: Variant, internal: bool) -> Error:
	if not internal and key in ["_slot_names", "_unlocked"]:
		logger.error("save", "global key '" + key + "' is reserved for Savestead's own shared data; not stored")
		return ERR_INVALID_DATA
	if not _key_is_savable(key):
		logger.error("save", "global key is empty, over 512 characters, or contains control characters; not stored")
		return ERR_INVALID_DATA
	_check_flag(key)
	if _savable_or_error("global value", key, value) != OK:
		return ERR_INVALID_DATA
	global_data[key] = _copy_container(value)
	_emit_event("global_changed", [key, _copy_container(value)])
	_mark_global_dirty()
	return OK


func get_global(key: String, default: Variant = null) -> Variant:
	_check_flag(key)
	return _copy_container(global_data[key]) if global_data.has(key) else default


func has_global(key: String) -> bool:
	return global_data.has(key)


## Returns OK when the key existed and was erased (the shared file is
## flushed on the usual deferred schedule, like set_global), or
## ERR_FILE_NOT_FOUND when there was nothing to erase — a void return
## made a typo'd key indistinguishable from a real erase.
func erase_global(key: String) -> Error:
	if key in ["_slot_names", "_unlocked"]:
		logger.error("save", "global key '" + key + "' is reserved for Savestead's own shared data; not erased")
		return ERR_INVALID_DATA
	if not global_data.erase(key):
		return ERR_FILE_NOT_FOUND
	_emit_event("global_changed", [key, null])
	_mark_global_dirty()
	return OK


func add_to_global_counter(key: String, amount: int = 1) -> int:
	var v := _counter_sum(_counter_add(global_data.get(key, 0), "global '%s'" % key), amount)
	if set_global(key, v) != OK:
		return _counter_add(global_data.get(key, 0), "global '%s'" % key)
	return v


## Achievements / unlockable things: unlock("double_jump"), is_unlocked("double_jump").
## Returns OK when the id is unlocked (already-unlocked counts), or the
## refusal Error — a void return hid an invalid id, so the achievement
## silently never unlocked while the game celebrated it.
func unlock(id: String) -> Error:
	if not _key_is_savable(id):
		logger.error("save", "unlock id is empty, over 512 characters, or contains control characters; not unlocked")
		return ERR_INVALID_DATA
	_check_flag(id)
	var u := _unlocked_dict().duplicate()
	if not u.has(id):
		u[id] = true
		return _set_global("_unlocked", u, true)
	return OK


## a forged global.sav with _unlocked = [] / "x" / {id: {}}
## aborted unlock/is_unlocked/get_unlocked on the typed cast and
## bool(container). Only a real Dictionary of true values counts.
func _unlocked_dict() -> Dictionary:
	var raw: Variant = global_data.get("_unlocked", {})
	return raw if typeof(raw) == TYPE_DICTIONARY else {}


func is_unlocked(id: String) -> bool:
	var value: Variant = _unlocked_dict().get(id, false)
	return typeof(value) == TYPE_BOOL and bool(value)


func get_unlocked() -> Array:
	var out: Array = []
	for id in _unlocked_dict():
		if typeof(id) == TYPE_STRING and is_unlocked(id):
			out.append(id)
	return out


## Erase all shared data. Returns OK only when the files are actually
## gone: a failed delete used to clear the in-memory data and report
## nothing, then the file resurrected everything on the next launch.
## On failure the in-memory data is kept so the game can retry.
func delete_global() -> Error:
	# drain pending writes first (a queued global write would
	# resurrect the file after the delete), and delete through the
	# storage so a cloud backend removes its cloud copy + sync
	# record too — deleting only local files left the cloud copy
	# to be pulled straight back.
	if storage != null:
		storage.wait_writes()
	var first_error := OK
	if storage != null and storage.has_method("delete_file"):
		var err: Variant = storage.delete_file(_global_path())
		if typeof(err) == TYPE_INT and int(err) != OK:
			first_error = int(err)
	var d := DirAccess.open(_global_dir())
	if d != null:
		for f in _candidate_global_files():
			var candidate := _global_dir() + str(f)
			if d.file_exists(f) or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(candidate)):
				var err := d.remove(f)
				if err != OK and first_error == OK:
					first_error = err
			if d.file_exists(f) or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(candidate)):
				if first_error == OK:
					first_error = ERR_FILE_CANT_WRITE
	if first_error != OK:
		logger.error("global", "shared data could not be deleted (error %d); it was kept so the delete can be retried" % first_error)
		return first_error
	var removed_keys: Array = global_data.keys()
	global_data = {}
	_global_dirty = false
	# Notify consumers (including shared flag watchers) that their values were reset.
	for key in removed_keys:
		_emit_event("global_changed", [str(key), null])
	_emit_event("files_changed")
	return OK


## Written automatically (once per frame at most); call it yourself only if you want it right now.
func save_global() -> Error:
	if _keys_block("Global save"):
		return ERR_UNCONFIGURED
	DirAccess.make_dir_recursive_absolute(_global_dir())
	# global.sav carries the same envelope as slot saves —
	# the current game version plus the format stamp — so _load_global()
	# can run the migrator on it exactly like a slot load. Without the
	# version and stamp, a migrated global would be rewritten as v1 on
	# the next save and the migration would re-run (or strand) forever.
	var envelope := {"version": SaveVersioning.game_version(), "data": global_data,
			"timestamp": Time.get_unix_time_from_system()}
	SaveVersioning.stamp_envelope(envelope)
	var encode_result := SaveSerializer.encode_checked(envelope)
	if not bool(encode_result.get("ok", false)) or typeof(encode_result.get("value")) != TYPE_DICTIONARY:
		_global_dirty = true
		logger.error("global", "Global data was not saved because serialization failed: %s" % str(encode_result.get("error", "invalid serialized result")))
		return ERR_INVALID_DATA
	var snapshot: Dictionary = encode_result["value"]
	var gerr: Error = storage.write(_global_path(), snapshot)
	if gerr == OK:
		# Do not acknowledge the mutation until the durable write succeeds.
		_global_dirty = false
		_write_setting_guard()  # shared data is a save too.
		_emit_event("files_changed")
	else:
		# Keep it pending so a later retry or shutdown flush cannot lose it.
		_global_dirty = true
	return gerr


func _mark_global_dirty() -> void:
	if _global_dirty:
		return
	_global_dirty = true
	_flush_global.call_deferred()


## Flush a pending global write. Returns the write's Error (OK when
## nothing was pending). Folder switches MUST refuse on failure:
## _reload_global() clears the dirty flag, so proceeding would
## silently discard unsaved shared data.
func _flush_global() -> Error:
	if _global_dirty:
		return save_global()
	return OK


func _load_global() -> void:
	var raw := _read_save_file(_global_path())
	if raw.is_empty():
		return
	# global.sav runs the migrator, exactly like a slot load
	# (reading it raw would leave shared data with no upgrade path).
	# One deliberate difference from slot loads: a FAILED migration does
	# NOT drop the data. A slot load can be rejected — the player picks
	# another slot. Global data has no fallback slot, so dropping it would
	# silently lose achievements/unlocks for the session; instead the raw
	# data loads unmigrated (loudly logged) and the file is left untouched,
	# so a fixed migration can still upgrade it on the next launch.
	# Migrations that assume slot shape (d["custom"] / d["flags"]) fail
	# here by design — a global migration mutates d["data"]; see
	# migrate_rename_global(). Register migrations before the manager's
	# _ready, or call migrate_global() after registering them.
	var data: Dictionary = SaveSerializer.decode(raw)
	if data.is_empty():
		logger.error("global", "Global data could not be decoded; the previous in-memory global data is kept.")
		return
	var mig: Dictionary = _migrator.run(data)
	# the migrator now rejects empty/gutted results, but this
	# is the same validation backstop slot loads already have — a migrated
	# envelope that lost its shared "data" section can only ever load the
	# data unmigrated here, never replace it with nothing.
	if mig.is_empty() or not _valid_migrated_global(mig.get("data", {}), data):
		logger.error("global", "Global data migration failed; it was loaded unmigrated so no shared data is lost. Fix the registered migrations (a migration that assumes slot shape cannot run on global.sav — migrate d[\"data\"] instead) and call migrate_global() to retry.")
		var d: Variant = data.get("data", {})
		if typeof(d) == TYPE_DICTIONARY:
			global_data = (d as Dictionary).duplicate(true)
		return
	data = mig["data"]
	if not (mig["applied"] as Array).is_empty():
		logger.info("migration", "global.sav migrated: %s" % ", ".join(PackedStringArray(mig["applied"])))
	var d2: Variant = data.get("data", {})
	if typeof(d2) == TYPE_DICTIONARY:
		global_data = (d2 as Dictionary).duplicate(true)


## Backstop for _load_global() a migrated global envelope
## is only plausible when it is a Dictionary carrying the shared "data"
## section - and when the file's data was non-empty, the migrated data
## must be non-empty too. Anything else is treated as a failed migration.
static func _valid_migrated_global(migrated: Variant, original: Dictionary) -> bool:
	if typeof(migrated) != TYPE_DICTIONARY:
		return false
	var d := migrated as Dictionary
	if d.is_empty() or not d.has("data"):
		return false
	var data: Variant = d.get("data", null)
	if typeof(data) != TYPE_DICTIONARY:
		return false
	var orig_data: Variant = original.get("data", null)
	if typeof(orig_data) == TYPE_DICTIONARY and not (orig_data as Dictionary).is_empty() and (data as Dictionary).is_empty():
		return false
	return true


# ====================== Custom data ======================

func set_custom(key: String, value: Variant) -> Error:
	if not _key_is_savable(key):
		logger.error("save", "custom key is empty, over 512 characters, or contains control characters; not stored")
		return ERR_INVALID_DATA
	if _savable_or_error("custom value", key, value) != OK:
		return ERR_INVALID_DATA
	custom[key] = _copy_container(value)
	live_data_changed.emit("custom." + key, _copy_container(value))
	return OK


func get_custom(key: String, default: Variant = null) -> Variant:
	return _copy_container(custom[key]) if custom.has(key) else default


# ====================== Live editing ======================
## Live in-editor editing of save values while the game runs. The live
## data is the current session's saveable data — the `custom` dictionary,
## the `flags` dictionary and `playtime` — addressed by dotted paths:
## "custom", "custom.player.coins", "flags.boss_dead", "playtime". (Node
## state under "states" is edited through the nodes themselves, not here.)
## Keys that contain a literal "." cannot be addressed by dotted path.
## Edits change live session data ONLY: nothing is written to disk, and
## the next save (manual or autosave) persists them like any other change.
## Every edit marks the session dirty (the autosave skip-if-unchanged
## fingerprint for the slot being played is forgotten), so a live edit is
## never skipped as "unchanged", and emits live_data_changed.

## Deep copy of the current session's saveable data. Mutating the returned
## Dictionary never touches live state.
func get_live_data() -> Dictionary:
	return {"custom": custom.duplicate(true), "flags": flags.duplicate(true), "playtime": playtime}


## Dotted-path read: "flags.boss_dead", "custom.player.coins", "playtime",
## or a whole section ("custom", "flags"). Returns null for an unknown
## path (a stored null is indistinguishable from a missing key — use
## list_live_keys() to tell them apart).
func get_live_value(path: String) -> Variant:
	var parts := _live_path_parts(path)
	if parts.is_empty():
		return null
	match parts[0]:
		"custom":
			return _live_read(custom, parts.slice(1))
		"flags":
			return _live_read(flags, parts.slice(1))
		"playtime":
			if parts.size() == 1:
				return playtime
	return null


## Dotted-path write into live session data. Intermediate dictionaries are
## created as needed; writing through a non-dictionary is
## ERR_INVALID_PARAMETER. Whole-section writes ("custom" / "flags") need a
## Dictionary. "playtime" needs a finite, non-negative number. The value
## must be serializable (same rule as set_custom()); containers are
## deep-copied in, so later mutation of the caller's value cannot leak into
## live state. Marks the session dirty, emits live_data_changed, and does
## NOT write to disk.
func set_live_value(path: String, value: Variant) -> Error:
	var parts := _live_path_parts(path)
	if parts.is_empty():
		return ERR_INVALID_PARAMETER
	if parts[0] == "playtime":
		if parts.size() != 1 or (typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT):
			return ERR_INVALID_DATA
		if not is_finite(float(value)) or float(value) < 0.0:
			return ERR_INVALID_DATA
		playtime = float(value)
		_mark_live_dirty()
		live_data_changed.emit(path, value)
		return OK
	var section: Dictionary
	if parts[0] == "custom":
		section = custom
	elif parts[0] == "flags":
		section = flags
	else:
		return ERR_INVALID_PARAMETER
	if _savable_or_error("live value", str(parts[parts.size() - 1]), value) != OK:
		return ERR_INVALID_DATA
	if parts.size() == 1:
		if typeof(value) != TYPE_DICTIONARY:
			return ERR_INVALID_DATA
		var replacement := (value as Dictionary).duplicate(true)
		if parts[0] == "custom":
			custom = replacement
		else:
			flags = replacement
		_mark_live_dirty()
		live_data_changed.emit(path, value)
		return OK
	var stored: Variant = value
	if typeof(value) == TYPE_DICTIONARY:
		stored = (value as Dictionary).duplicate(true)
	elif typeof(value) == TYPE_ARRAY:
		stored = (value as Array).duplicate(true)
	var err := _live_write(section, parts.slice(1), stored)
	if err != OK:
		return err
	_mark_live_dirty()
	live_data_changed.emit(path, value)
	return OK


## Every dotted live-data path under `prefix` ("" = everything), including
## intermediate dictionary paths ("custom.player") so an editor can build
## a tree. Sorted. Unknown prefixes return [].
func list_live_keys(prefix: String = "") -> Array:
	var all: Array = []
	_collect_live_keys("custom", custom, all)
	_collect_live_keys("flags", flags, all)
	all.append("playtime")
	var clean := str(prefix).strip_edges()
	if clean == "":
		all.sort()
		return all
	var out: Array = []
	for key in all:
		var k := str(key)
		if k == clean or k.begins_with(clean + "."):
			out.append(k)
	out.sort()
	return out


## Forget the autosave skip-if-unchanged fingerprint for the slot being
## played, so a live edit is never skipped as "unchanged" by the next
## autosave. (Manual saves always write; this only matters for autosaves.)
func _mark_live_dirty() -> void:
	if current_slot >= 1:
		_last_save_fingerprint.erase(current_slot)
	_last_save_stamp.erase(current_slot)


func _live_path_parts(path: String) -> PackedStringArray:
	var parts := PackedStringArray()
	for part in str(path).split(".", false):
		var clean := part.strip_edges()
		if clean != "":
			parts.append(clean)
	return parts


func _live_read(section: Dictionary, parts: PackedStringArray) -> Variant:
	if parts.is_empty():
		return section.duplicate(true)
	var current: Variant = section
	for part in parts:
		if typeof(current) != TYPE_DICTIONARY or not (current as Dictionary).has(part):
			return null
		current = (current as Dictionary)[part]
	if typeof(current) == TYPE_DICTIONARY:
		return (current as Dictionary).duplicate(true)
	if typeof(current) == TYPE_ARRAY:
		return (current as Array).duplicate(true)
	return current


func _live_write(section: Dictionary, parts: PackedStringArray, value: Variant) -> Error:
	var current := section
	for i in range(parts.size() - 1):
		var part := parts[i]
		if not current.has(part):
			current[part] = {}
		elif typeof(current[part]) != TYPE_DICTIONARY:
			return ERR_INVALID_PARAMETER
		current = current[part]
	current[parts[parts.size() - 1]] = value
	return OK


func _collect_live_keys(base: String, section: Dictionary, out: Array) -> void:
	out.append(base)
	for k in section:
		var path := base + "." + str(k)
		out.append(path)
		var v: Variant = section[k]
		if typeof(v) == TYPE_DICTIONARY:
			_collect_live_keys(path, v as Dictionary, out)


# ====================== Migrations (implemented in core/save_migrator.gd) ======================

## Tell Savestead a saved scene moved or was renamed, so saves made
## in the old location still load:
##   SaveManager.register_scene_alias("res://levels/old.tscn",
##       "res://levels/new.tscn")
## Call it once at startup, before loading. It applies to the slot's
## scene and its respawn scene, to load_game() with or without a
## scene change, and to get_slot_info(slot)["scene"]. Aliases chain
## (old -> mid -> new); a cycle stops at the last distinct path.
## The save file itself is not rewritten — the next save records the
## new path. Works in Lite too: moving a level is not a migration.
func register_scene_alias(old_scene_path: String, new_scene_path: String) -> void:
	if old_scene_path == "" or new_scene_path == "" or old_scene_path == new_scene_path:
		return
	_scene_aliases[old_scene_path] = new_scene_path
	_summary_cache.clear()  # cached slot info may show the old path


## Resolve a saved scene path through the registered aliases.
func _resolve_saved_scene(scene_path: String) -> String:
	var resolved := scene_path
	var seen := {resolved: true}
	while _scene_aliases.has(resolved):
		var next := str(_scene_aliases[resolved])
		if next == "" or seen.has(next):
			break
		seen[next] = true
		resolved = next
	return resolved


## True when an instance of `scene_path` is already inside `root`
## (a level loaded into a shell/container scene). Restoring into it
## is restoring into the saved world, even though current_scene is
## the shell around it.
func _scene_instance_in_tree(root: Node, scene_path: String) -> bool:
	if root == null or scene_path == "":
		return false
	var stack: Array = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node != root and node.scene_file_path == scene_path:
			return true
		for child in node.get_children():
			stack.append(child)
	return false


## Several migrations for the same version are all run, in the order registered.
## `description` names the step in migration reports
## (migrate_all_slots() / migrate_global()); omit it for the default
## (the migrator records an empty description).
## LITE EDITION: custom migrations are refused — the built-in 1→2 migration
## still runs, so Lite loads old saves. Writing your own migration steps for
## your game's format versions is a Full-edition feature: a Lite game has one
## slot, so a format change is a fresh start, not a migration problem.
func register_migration(from_version: int, fn: Callable, description := "") -> void:
	push_error("Savestead Lite: custom migrations are a Full-edition feature (the built-in 1→2 migration still runs).")


func migrate_rename_flag(from_version: int, old_name: String, new_name: String) -> void:
	push_error("Savestead Lite: custom migrations are a Full-edition feature (the built-in 1→2 migration still runs).")


func migrate_rename_custom(from_version: int, old_name: String, new_name: String) -> void:
	push_error("Savestead Lite: custom migrations are a Full-edition feature (the built-in 1→2 migration still runs).")


func migrate_rename_state(from_version: int, old_key: String, new_key: String) -> void:
	push_error("Savestead Lite: custom migrations are a Full-edition feature (the built-in 1→2 migration still runs).")


## rename a key inside the SHARED data (global.sav), with no
## code. The slot renames above operate on slot sections that global.sav
## does not have, so they no-op on shared data; this one renames inside
## d["data"], the shared dictionary itself. A rename collision (both keys
## already exist) fails the migration loudly instead of silently choosing
## a merge policy. It goes through register_migration(), so in Lite it is
## refused like every other custom migration (the built-in format
## migration still runs on global.sav).
func migrate_rename_global(from_version: int, old_key: String, new_key: String) -> void:
	push_error("Savestead Lite: custom migrations are a Full-edition feature.")
	return


## verify — or apply — migrations for EVERY slot at once, so
## a buyer can prove all saves migrate before shipping an update instead
## of loading each slot by hand. Dry-run by default: nothing is written.
## With apply=true, each slot whose migration changed anything is rewritten
## with the migrated envelope (validated first, delta sidecar removed —
## the migrated full file replaces the base). Returns:
## {"ok": bool, "checked": int, "migrated": int, "failed": int,
## "skipped": int,
## "slots": {slot: {"ok": bool, "skipped": bool, "applied": [String],
## "changed": bool, "changes": [String], "error": String}}}
## "ok" is false when ANY slot failed to read or migrate. Per-slot "before"
## / "after" data is deliberately NOT included: a 100k-entity save would
## double the report's memory; "changes" is the capped human-readable list
## from the migrator's dry run. With apply=true the slot being played is
## SKIPPED (counted in "skipped", not "failed"): its live data is already
## migrated in memory, and rewriting its file from disk would discard
## unsaved live changes; save it normally instead.
## NOTE: run this AFTER registering migrations (the same rule as loading a
## slot). In Lite only the built-in format migration can apply — custom
## migrations are a Full-edition feature.
func migrate_all_slots(apply := false) -> Dictionary:
	push_error("Savestead Lite: bulk migration apply is a Full-edition feature.")
	return {"ok": false, "checked": 0, "migrated": 0, "failed": 0, "skipped": 0, "slots": {}, "error": "Savestead Lite: bulk migration is a Full-edition feature (the built-in 1 to 2 migration still runs on load)."}






## migrate the shared data (global.sav) NOW and persist the
## result, instead of waiting for the next load. Call it after registering
## migrations (the same rule as loading a slot) — in particular, call it
## after registering migrations that _load_global() at startup could not
## see yet, and before the first save_global() after that (an unmigrated
## save would strand the old shape at the new version). Unsaved in-memory
## global changes are flushed first so they are not clobbered. Returns
## {"ok": bool, "exists": bool, "applied": [String], "changed": bool,
## "changes": [String], "error": String}. When nothing changed, no file is
## written. A failed migration leaves the file (and the in-memory global
## data) untouched.
func migrate_global() -> Dictionary:
	push_error("Savestead Lite: custom migrations are a Full-edition feature.")
	return {"ok": false, "applied": [], "changed": false, "error": "Savestead Lite: custom migrations are a Full-edition feature (the built-in 1 to 2 migration still runs on load)."}


# ====================== Validation (implemented in core/save_validator.gd) ======================

## Add your own validation rule. severity: "error" (rejects the load) or "warning" (log only).
## The rule: func(data) -> String - "" means OK, anything else is the message.
func add_validation_rule(name: String, fn: Callable, severity := "error") -> int:
	return _validator.add_rule(name, fn, severity)


func remove_validation_rule(id: int) -> bool:
	return _validator.remove_rule(id)


## Manual check of any Dictionary (e.g. before accepting a save that came from a server).
func validate_save(data: Dictionary):
	return _validator.validate(data)


# ====================== Save safety ======================

## Verify the primary save file without falling back to a backup.
func verify_save(slot: int) -> bool:
	if not _valid_slot(slot):
		return false
	return storage.verify(_slot_path(slot))

## Recover unfinished transactions left by a crash.
func recover_saves() -> int:
	if _keys_block("Recovery"):
		return 0
	return storage.recover_pending_transactions()

## Detailed recovery events from the current session.
func get_recovery_report() -> Array:
	return storage.get_recovery_report()

## Compact health report useful for diagnostics or a save menu.
func get_save_health(slot: int) -> Dictionary:
	if not _valid_slot(slot):
		return {"exists": false, "valid": false, "error": ERR_INVALID_PARAMETER}
	var path := _slot_path(slot)
	var exists := FileAccess.file_exists(path)
	# Verify FIRST: verify() refreshes last_read_tampered for THIS file, so the
	# "tampered" flag below describes the slot asked about, not a stale read of
	# some other slot.
	var valid: bool = storage.verify(path) if exists else false
	var tampered: bool = storage.last_read_tampered if exists else false
	# "recovery_events" is the session's whole recovery log (any slot), not this
	# slot's recovery status — named so a diagnostics UI cannot mistake it.
	return {"exists": exists, "valid": valid,
		"tampered": tampered, "backups": storage.get_backups(slot),
		"recovery_events": storage.get_recovery_report()}

# ====================== Serialization providers ======================

## Register your own provider (extends serialization/save_provider.gd).
## Pass allow_replace=true to EXPLICITLY replace an existing provider with
## the same id , including a built-in.
## LITE EDITION: refused. Lite ships the three built-in providers
## (var_text, binary, json) and loads any save they wrote; writing your own
## provider — custom formats, custom encryption, modding hooks — is a
## Full-edition extensibility feature.
func register_serialization_provider(provider, allow_replace := false) -> bool:
	push_error("Savestead Lite: custom serialization providers are a Full-edition feature (built-in var_text / binary / json still work).")
	return false


## register a new save section (see SaveData.register_section).
func register_save_section(section_name: String) -> bool:
	return SaveData.register_section(section_name)


## Allow save files to recreate Resource objects of this script type (a script or its res:// path).
## Without registration a save can never create such an object (it loads as null). Built-in resources
## without a custom script need no registration; custom Resources (including scripted .tres files) do.
func register_resource_type(script_or_path: Variant) -> bool:
	return SaveSerializer.register_resource_type(script_or_path)


func unregister_resource_type(script_or_path: Variant) -> void:
	SaveSerializer.unregister_resource_type(script_or_path)


## Restrict which scenes a save file may load, e.g. restrict_scenes_to(["res://levels/"]).
## An empty list (the default) allows any scene in your project.
func restrict_scenes_to(prefixes: PackedStringArray) -> void:
	_validator.allowed_scene_prefixes = prefixes


func get_serialization_providers() -> Array:
	return serialization.list_providers()


func set_serialization_provider(id: String) -> bool:
	if not serialization.set_active(id):
		logger.error("serialization", "unknown provider '%s'; the active provider stays '%s'. Known providers: %s." % [id, serialization.get_active_id(), ", ".join(PackedStringArray(serialization.list_providers().map(func(e): return str(e.get("id", "")))) )])
		return false
	_refresh_storage_setup()
	return true

# ====================== Sessions ======================

## Bump the session generation: the session live now is not the session
## any previously queued save was queued under, so those completions must
## not publish it (see _session_epoch).
func _bump_session_epoch() -> void:
	_session_epoch += 1


func _reset_session() -> void:
	_cancel_staged_autosave("the session was reset")
	if scheduler != null:
		scheduler.clear()  # scheduled saves belong to the old session
	# A new session is about to start (new_game, profile switch): any save
	# queued under the old session must not publish it when it completes.
	_bump_session_epoch()
	# the loaded-scene marker belongs to
	# the session that loaded it. A stale marker survives into the new
	# session otherwise, and _autosave_after_level() compares the next
	# level against it — a scene that merely reuses the marker's identity
	# would silently lose its level-entry autosave.
	_loaded_scene = null
	# retire instead of clear() — a new game / profile switch
	# at 50k entities freed every section in one frame.
	_queue_graveyard(states); states = {}
	_queue_graveyard(flags); flags = {}
	respawn = {}
	_queue_graveyard(custom); custom = {}
	_queue_graveyard(spawned); spawned = {}
	slot_summary = ""
	playtime = 0.0
	if typeof(world_state.get("entities")) == TYPE_DICTIONARY:
		_queue_graveyard(world_state["entities"])
	world_state = {"version": 2, "current_region": "", "entities": {}, "regions": {}, "relationships": {}, "tombstones": {}}


## Starts a new game in a slot: resets the session and makes that slot the one being played.
## It does NOT change scenes: your game decides what comes next (intro, tutorial, first level...).
## it also deliberately does NOT write the slot file,
## and that is the correct behaviour, not an omission. The scene at call
## time is the pre-change scene — usually the title/menu the player just
## came from — so writing now would create a save whose stored scene IS
## that menu; loading it would drop the player back into the menu instead
## of the first level. The first save writes the file, with the scene the
## player is actually in at that moment. Do your own scene change right
## after calling it, or in a handler for `new_game_started`.
func new_game(slot: int) -> Error:
	if _keys_block("New game"):
		return ERR_UNCONFIGURED
	if _loading:
		return ERR_BUSY
	if not _valid_slot(slot):
		return ERR_INVALID_PARAMETER
	storage.wait_writes()
	_summary_cache.erase(slot)
	_reset_session()
	current_slot = slot
	session_active = true
	get_tree().paused = false
	_emit_event("new_game_started", [slot])
	return OK


## Puts the manager's own variables back to a snapshot taken before a new game or a load started.
func _apply_manager_snapshot(previous: Dictionary) -> void:
	current_slot = int(previous.get("slot", -1))
	session_active = bool(previous.get("active", false))
	playtime = float(previous.get("playtime", 0.0))
	flags = _snapshot_dict(previous.get("flags", {}))
	states = _snapshot_dict(previous.get("states", {}))
	respawn = _snapshot_dict(previous.get("respawn", {}))
	custom = _snapshot_dict(previous.get("custom", {}))
	spawned = _snapshot_dict(previous.get("spawned", {}))
	var ws_raw: Variant = previous.get("world_state", {})
	if typeof(ws_raw) == TYPE_DICTIONARY and (ws_raw as Dictionary).has("__ss_sections"):
		world_state = {}
		for key in ws_raw["__ss_sections"]:
			var section: Variant = ws_raw["__ss_sections"][key]
			world_state[key] = _snapshot_dict(section) if typeof(section) == TYPE_DICTIONARY or typeof(section) == TYPE_ARRAY or typeof(section) == TYPE_PACKED_BYTE_ARRAY else section
	else:
		world_state = _snapshot_dict(ws_raw)
	slot_summary = str(previous.get("summary", ""))


## async twin of _apply_manager_snapshot() — same end state,
## each section reassembled spread across frames (see
## _snapshot_dict_batched). The sync path above is unchanged.
func _apply_manager_snapshot_batched(previous: Dictionary) -> void:
	current_slot = int(previous.get("slot", -1))
	session_active = bool(previous.get("active", false))
	playtime = float(previous.get("playtime", 0.0))
	flags = await _snapshot_dict_batched(previous.get("flags", {}))
	states = await _snapshot_dict_batched(previous.get("states", {}))
	respawn = await _snapshot_dict_batched(previous.get("respawn", {}))
	custom = await _snapshot_dict_batched(previous.get("custom", {}))
	spawned = await _snapshot_dict_batched(previous.get("spawned", {}))
	var ws_raw: Variant = previous.get("world_state", {})
	if typeof(ws_raw) == TYPE_DICTIONARY and (ws_raw as Dictionary).has("__ss_sections"):
		world_state = {}
		for key in ws_raw["__ss_sections"]:
			var section: Variant = ws_raw["__ss_sections"][key]
			world_state[key] = await _snapshot_dict_batched(section) if typeof(section) == TYPE_DICTIONARY or typeof(section) == TYPE_ARRAY or typeof(section) == TYPE_PACKED_BYTE_ARRAY else section
	else:
		world_state = await _snapshot_dict_batched(ws_raw)
	slot_summary = str(previous.get("summary", ""))


## Returns true (and logs) when protection is ON but not configured.
func _keys_block(action: String) -> bool:
	if not protection_blocked:
		return false
	logger.error("keys", "%s refused: save protection is ON but its keys are missing. Open the project in the Godot editor with the Savestead plugin enabled (the keys are created automatically), set an encryption_passphrase, or turn the missing half off in Project Settings > General > Savestead (encrypt_saves / sign_saves)." % action)
	return true


## Saves the current game to a slot. Fire-and-forget.
## Saves ALWAYS write in the background now — there is no
## `async_mode` setting anymore, so the meaning of this return value can no
## longer change mid-game. `OK` means "accepted and queued for a background
## write", NOT "the save is on disk". The `saved` signal fires (and
## current_slot / session_active are set) only when the write really
## completes; a later failure arrives via `save_failed`. If you need to know
## the save actually landed — before showing "Saved!", quitting, or changing
## scenes — `await save_game_async(...)` instead: it returns the real
## on-disk result, exactly like `load_game()` does.
func save_game(slot: int = -1, extra: Dictionary = {}, force := false, respawn_position: Variant = null, preserve_respawn := false, respawn_data: Dictionary = {}) -> Error:
	var prepared := _prepare_save(slot, extra, force, respawn_position, preserve_respawn, respawn_data)
	if int(prepared.get("error", ERR_BUG)) != OK:
		return int(prepared["error"])
	if bool(prepared.get("skipped", false)):
		return OK
	_perf_begin_op("save")  # only after validation — no phantom op for refused/skipped saves
	if performance != null:
		performance.begin("save")
	_queue_background_write(prepared, false)
	return OK  # `saved` is emitted when the background write finishes


## Awaitable save: the same save as save_game(), but the caller
## can `await` the REAL on-disk result instead of "accepted and queued".
## Returns OK only after the bytes are written (and, when the
## verified) — or the write's real Error
## (e.g. ERR_FILE_CANT_OPEN when the save folder is unusable). This is the
## API to use before showing "Saved!", quitting, or changing scenes.
## Like load_game(), this is a coroutine: call it with `await`.
func save_game_async(slot: int = -1, extra: Dictionary = {}, force := false, respawn_position: Variant = null, preserve_respawn := false, respawn_data: Dictionary = {}) -> Error:
	var prepared := _prepare_save(slot, extra, force, respawn_position, preserve_respawn, respawn_data)
	if int(prepared.get("error", ERR_BUG)) != OK:
		return int(prepared["error"])
	if bool(prepared.get("skipped", false)):
		return OK
	_perf_begin_op("save")  # only after validation — no phantom op for refused/skipped saves
	if performance != null:
		performance.begin("save")
	var op_id := _queue_background_write(prepared, true)
	# Wait for OUR operation's completion (operations are FIFO per path, so
	# another save to the same slot completing first must not wake us).
	var err := OK
	while true:
		var done: Array = await async_save_write_finished
		if int(done[0]) == op_id:
			err = int(done[1])
			break
	return err


## The save pipeline shared by save_game() and save_game_async(): every
## check, the world snapshot, the data build, the autosave skip, validation
## and serialisation — everything up to (but not including) the write
## itself. Returns a Dictionary:
## {"error": <Error>} — refused, nothing was queued (the failure was already logged / emitted)
## {"error": OK, "skipped": true} — autosave skipped: nothing changed since the last write
## {"error": OK, "slot": int, "write_path": String, "encoded": Dictionary, "delta": bool, "from_autosave": bool}
## — ready to hand to _queue_background_write()
## This function contains no await, so save_game() stays a plain (non-coroutine)
## function: GDScript requires every call of a function that awaits to itself
## use await, so the awaitable path MUST live in save_game_async(), not here.
## Encode a built save section by section instead of one whole-envelope
## encode_checked() walk. The whole-envelope form encoded every entity
## TWICE (world_state.entities[id].data and its states projection are
## the same Dictionary) and rebuilt every plain container. Here:
## - world entity records are shallow-detached (record dict copied, its
##   data is replace-not-mutate) and share-plain encoded: a walk, not a
##   deep copy, and the worker never sees a live record dict;
## - states entries reuse the encoded entity data (no second walk);
##   non-entity states (opt-out/global/legacy) copy-encode, because
##   they may alias live game data;
## - spawned records share-plain encode in world mode (fresh record,
##   detached data), copy-encode in legacy mode;
## - flags/custom/respawn/extra copy-encode (live manager/game dicts).
## Depth offsets match the whole-envelope walk exactly (entity record
## at depth 3, states/spawned entries at 2, sections at 1), so the
## nesting guard trips identically, and key order is preserved, so the
## encoded form — and its fingerprint — is identical to the old walk.
func _encode_save_data(unencoded: Dictionary, _world_enabled := false) -> Dictionary:
	var encoded: Dictionary = unencoded.duplicate(false)
	if typeof(unencoded.get("states")) == TYPE_DICTIONARY:
		var states_in: Dictionary = unencoded["states"]
		var encoded_states := {}
		for key in states_in:
			var r := SaveSerializer.encode_checked(states_in[key], 2)
			if not bool(r.get("ok", false)):
				return r
			encoded_states[key] = r["value"]
		encoded["states"] = encoded_states
	if typeof(unencoded.get("spawned")) == TYPE_DICTIONARY:
		var spawned_in: Dictionary = unencoded["spawned"]
		var encoded_spawned := {}
		for key in spawned_in:
			var r := SaveSerializer.encode_checked(spawned_in[key], 2, false)
			if not bool(r.get("ok", false)):
				return r
			encoded_spawned[key] = r["value"]
		encoded["spawned"] = encoded_spawned
	for key in encoded.keys():
		if key in ["states", "spawned"]:
			continue
		var value: Variant = encoded[key]
		if typeof(value) == TYPE_DICTIONARY or typeof(value) == TYPE_ARRAY or typeof(value) == TYPE_OBJECT:
			var r := SaveSerializer.encode_checked(value, 1)
			if not bool(r.get("ok", false)):
				return r
			encoded[key] = r["value"]
	return {"ok": true, "value": encoded}


## Roll back the respawn + sync-clock a save attempt applied before
## it knew whether the save would land. A validation failure, an
## autosave skip, a cancel or a failed write must leave both exactly
## as they were — otherwise dying respawns at a checkpoint that was
## never saved, and the sync clock claims a write that never
## happened. Only rolls back while the live values are still the
## ones this attempt applied (a newer save/session wins) and the
## session epoch is unchanged.
func _rollback_save_attempt(info: Dictionary) -> void:
	if info.is_empty() or int(info.get("epoch", -1)) != _session_epoch:
		return
	var slot := int(info.get("slot", -1))
	if respawn == (info.get("applied_respawn", {}) as Dictionary):
		respawn = (info.get("prior_respawn", {}) as Dictionary).duplicate(true)
	if slot >= 1 and (_sync_clocks.get(slot, {}) as Dictionary) == (info.get("applied_clock", {}) as Dictionary):
		if bool(info.get("had_clock", false)):
			_sync_clocks[slot] = (info.get("prior_clock", {}) as Dictionary).duplicate(true)
		else:
			_sync_clocks.erase(slot)


## Shape of the tree at the last whole-tree duplicate-UUID scan:
## [scene instance id, node count, registered count, spawned count].
var _dup_scan_shape: Array = []


func _tree_shape() -> Array:
	var scene := get_tree().current_scene if is_inside_tree() else null
	return [scene.get_instance_id() if scene != null else 0,
		get_tree().get_node_count() if is_inside_tree() else -1,
		_registered.size(), _spawned_live.size()]


## Nodes whose duplicate UUIDs a save must resolve. The snapshot only
## captures registered + spawned nodes, and register()/scene entry
## already resolve duplicates there — but a save also re-keys an
## UNregistered duplicate (a runtime duplicate() that never registered),
## which needs the whole tree. Charging every save for every plain
## node in the scene (find_children + three probes per node) made a
## manual save in a large level hitch for nodes that are not saved at
## all, so the whole-tree walk runs only when the tree shape changed
## since the last scan (scene entry scans once and records the shape);
## an unchanged tree resolves the registered + spawned set, exactly
## like the autosave barrier. A same-count node swap can defer an
## unregistered duplicate's re-key to its registration, where the
## registered original keeps its UUID.
func _dup_scan_nodes() -> Array:
	_compact_registrations()
	var shape := _tree_shape()
	if shape == _dup_scan_shape:
		var nodes: Array = _registered.duplicate()
		nodes.append_array(_spawned_live)
		return nodes
	_dup_scan_shape = shape
	var all_nodes: Array = [get_tree().root]
	all_nodes.append_array(get_tree().root.find_children("*", "", true, false))
	return all_nodes


func _prepare_save(slot: int, extra: Dictionary, force: bool, respawn_position: Variant, preserve_respawn: bool, respawn_data: Dictionary) -> Dictionary:
	# A manual (or awaited) save supersedes any staged autosave still
	# capturing/preparing — but only once this save is actually
	# prepared (see the OK returns below). Cancelling up front meant
	# a REFUSED manual save (invalid slot, save-points mode, missing
	# keys, failed validation) destroyed the pending staged autosave
	# along with reporting its own failure. This function is
	# synchronous, so no staged slice or worker completion can run
	# while it prepares; cancelling at the OK return is still in time.
	var pipeline_t0 := Time.get_ticks_usec()
	if _keys_block("Save"):
		return {"error": ERR_UNCONFIGURED}
	if slot < 0:
		if current_slot >= 1:
			slot = current_slot
		elif OS.has_feature("editor"):
			logger.warn("save", "no active slot. Start with new_game() or load_game() first (Lite has no editor test slot).")
			return {"error": ERR_UNCONFIGURED}
		else:
			logger.warn("save", "no active slot. Start with new_game() or load_game() first.")
			return {"error": ERR_UNCONFIGURED}
	if _loading:
		return {"error": ERR_BUSY}
	if not _valid_slot(slot):
		return {"error": ERR_INVALID_PARAMETER}
	if respawn_position != null and not _finite_pos(respawn_position):
		return {"error": ERR_INVALID_PARAMETER}
	if not respawn_data.is_empty() and not _respawn_data_ok(respawn_data):
		return {"error": ERR_INVALID_PARAMETER}
	if get_save_mode() == 0 and not force:
		logger.warn("save", "save mode is 'Save Points Only'. Use a SavePoint node (or force=true).")
		return {"error": ERR_UNAUTHORIZED}
	# Duplicate UUIDs never abort a save: the first live claimant keeps
	# its UUID and saved data, later duplicates are re-keyed
	# deterministically, warned about, and saved under their new UUID.
	var stage_t0 := Time.get_ticks_usec()
	_report_uuid_fixes(SaveIds.resolve_duplicates(_dup_scan_nodes()))
	stage_t0 = _stage("save", "dup_scan", stage_t0)
	var scene := get_tree().current_scene
	var scene_path := scene.scene_file_path if scene else ""
	var prior_respawn: Dictionary = respawn.duplicate(true)
	if respawn_position != null or not respawn_data.is_empty():
		respawn = _make_respawn(scene_path, respawn_position, respawn_data)
	elif get_save_mode() == 1 and not preserve_respawn:
		# Saving anywhere: the save belongs to the scene the player is in now. Where the player(s) stand is saved by
		# your own SaveProperties nodes, so no position is stored here.
		respawn = _make_respawn(scene_path, null, {})
	_emit_event("about_to_save")
	var snapshot_err := _snapshot_all()
	stage_t0 = _stage("save", "snapshot", stage_t0)
	if snapshot_err != OK:
		# Never write a save whose world data could not be fully captured.
		_rollback_save_attempt({"slot": slot, "epoch": _session_epoch,
			"prior_respawn": prior_respawn, "applied_respawn": respawn.duplicate(true),
			"had_clock": _sync_clocks.has(slot),
			"prior_clock": (_sync_clocks.get(slot, {}) as Dictionary).duplicate(true),
			"applied_clock": (_sync_clocks.get(slot, {}) as Dictionary).duplicate(true)})
		_emit_event("save_failed", [slot, snapshot_err])
		return {"error": snapshot_err}
	var had_sync_clock := _sync_clocks.has(slot)
	var prior_sync_clock: Dictionary = (_sync_clocks.get(slot, {}) as Dictionary).duplicate(true)
	var target_scene := scene_path if preserve_respawn else str(respawn.get("scene", scene_path))
	var data := _build_save_data(slot, target_scene, extra)
	var attempt_rollback := {"slot": slot, "epoch": _session_epoch,
		"prior_respawn": prior_respawn, "applied_respawn": respawn.duplicate(true),
		"had_clock": had_sync_clock, "prior_clock": prior_sync_clock,
		"applied_clock": (_sync_clocks.get(slot, {}) as Dictionary).duplicate(true)}
	stage_t0 = _stage("save", "build", stage_t0)
	# an autosave whose data is identical to what is already on
	# disk writes nothing. The timestamp is excluded from the comparison
	# (it changes on every save by definition). Manual saves always write.
	# the fingerprint is computed for EVERY save, not just
	# autosaves. Computing it only under _from_autosave meant a manual
	# save never recorded one — and the first autosave after it always
	# rewrote (nothing to compare against), which also meant the
	# save_skipped signal never fired in the manual-then-autosave sequence.
	# The skip itself still only applies to autosaves.
	# Encode first, then fingerprint the ENCODED form: it is plain data
	# (Resources already markers), so the staged autosave can compute the
	# identical fingerprint on a worker thread, and a resource-valued
	# property fingerprints by its saved form, not its object identity.
	var encode_result := _encode_save_data(data.to_dictionary())
	stage_t0 = _stage("save", "encode", stage_t0)
	if not bool(encode_result.get("ok", false)) or typeof(encode_result.get("value")) != TYPE_DICTIONARY:
		_rollback_save_attempt(attempt_rollback)
		logger.error("save", "Slot %d was not saved because serialization failed: %s" % [slot, str(encode_result.get("error", "serialized save is not a Dictionary"))])
		_emit_event("save_failed", [slot, ERR_INVALID_DATA])
		return {"error": ERR_INVALID_DATA}
	var encoded_full: Dictionary = encode_result["value"]
	# An autosave needs the fingerprint NOW (the skip check below); a
	# manual save only needs it recorded after the write succeeds, so
	# its fingerprint (var_to_bytes + SHA-256 over the whole save) is
	# computed by the storage worker instead of hitching this frame.
	var fingerprint_data: Dictionary = {}
	if _from_autosave:
		var fp := _save_fingerprint(encoded_full)
		# fingerprint alone skipped the write even when the slot
		# file was deleted / the profile or folder changed — the save
		# was never recreated.
		if str(_last_save_fingerprint.get(slot, "")) == fp and storage.file_exists(_slot_path(slot)) \
				and str(_last_save_stamp.get(slot, "")) == _slot_files_fingerprint(slot):
			logger.debug("save", "autosave skipped for slot %d: nothing changed since the last write." % slot)
			_cancel_staged_autosave("a manual save superseded it", false)
			_rollback_save_attempt(attempt_rollback)
			_emit_event("save_skipped", [slot])
			return {"error": OK, "skipped": true}
		# Committed only after the write really succeeds (see _after_successful_save).
		_pending_save_fingerprint[slot] = fp
	else:
		fingerprint_data = _fingerprint_data(encoded_full)
	stage_t0 = _stage("save", "fingerprint", stage_t0)
	var validation_err := _validate_before_save(data.to_dictionary(), slot)
	stage_t0 = _stage("save", "validate", stage_t0)
	if validation_err != OK:
		if _from_autosave:
			_pending_save_fingerprint.erase(slot)
		_rollback_save_attempt(attempt_rollback)
		_emit_event("save_failed", [slot, validation_err])
		return {"error": validation_err}
	# Lite always writes the full save (delta saves are Full-only
	# and the delta codec is not in this build).
	var payload := {"path": _slot_path(slot), "encoded": encoded_full, "delta": false}
	# the old `async_threshold_ms` setting survives only as the internal
	# ASYNC_THRESHOLD_MS diagnostic — a slow pipeline gets a debug line, and
	# nothing else: the write below runs in the background either way.
	var pipeline_ms := float(Time.get_ticks_usec() - pipeline_t0) / 1000.0
	if pipeline_ms > ASYNC_THRESHOLD_MS:
		logger.debug("save", "slot %d snapshot+serialise took %.1f ms (over the %d ms diagnostic threshold); the write still runs in the background either way." % [slot, pipeline_ms, int(ASYNC_THRESHOLD_MS)])
	# Prepared OK: now the staged save is superseded. No rollback of
	# its attempt — this save's payload (and its own rollback info)
	# already carries the respawn/clock state forward.
	_cancel_staged_autosave("a manual save superseded it", false)
	return {"error": OK, "slot": slot, "write_path": str(payload["path"]), "encoded": payload["encoded"],
		"delta": bool(payload["delta"]), "from_autosave": _from_autosave,
		"fingerprint_data": fingerprint_data, "rollback": attempt_rollback}


## Queues one prepared save with the storage worker and returns the
## operation id the caller can await on `async_save_write_finished`.
## `verify` (awaited saves only): when true and verification is
## on, the storage WORKER re-reads and verifies the file before
## reporting completion, so the awaited result is the verified on-disk
## result — the verify parse no longer hitches the completion frame.
## Fire-and-forget saves skip that step, exactly like the old path did.
func _queue_background_write(prepared: Dictionary, verify: bool) -> int:
	var write_path := str(prepared["write_path"])
	var fingerprint_data: Dictionary = prepared.get("fingerprint_data", {})
	var operation := {"slot": int(prepared["slot"]), "bytes": 0, "from_autosave": bool(prepared.get("from_autosave", false)),
		"id": _next_async_op_id, "verify": verify, "epoch": _session_epoch,
		"fp_from_worker": not fingerprint_data.is_empty(),
		"staged_token": int(prepared.get("staged_token", 0)), "rollback": prepared.get("rollback", {}),
		"op": str(prepared.get("op", "save"))}
	_next_async_op_id += 1
	if not _pending_async_slots.has(write_path):
		_pending_async_slots[write_path] = []
	(_pending_async_slots[write_path] as Array).append(operation)
	_save_generation += 1
	_begin_thumbnail(int(prepared["slot"]), bool(prepared.get("from_autosave", false)))
	storage.write_async(write_path, prepared["encoded"], fingerprint_data,
		verify)
	# Serialisation runs in the storage worker now; the byte count is
	# filled in at completion from storage.last_payload_size.
	operation["bytes"] = 0
	logger.debug("save", "slot %d queued for background write" % int(prepared["slot"]))
	return int(operation["id"])


# ====================== Staged save (no frame hitch) ======================
## One staged pipeline, three callers:
## - the timer autosave (kind "autosave", small slices, skip-if-unchanged),
## - the level-entry autosave (kind "level", small slices, records the
##   new level's scene, never skips),
## - save_game_staged() (kind "manual", small slices, awaitable, never
##   skips, verified like save_game_async()).
## Capture is spread across frames under a time budget (world commit
## barrier stepper / legacy per-node capture, then the detached
## states/entities/spawned projection + encoding, also spread, then the
## remainder-section encoding, also spread), custom validation rules run
## on the main thread in their own slice, and built-in validation +
## fingerprint + delta + provider serialisation + compression run on a
## background thread over detached plain data. Only the final atomic
## write queueing touches the main thread, through the same storage
## queue and completion handler as every other save — atomic writes,
## backups, checksum, encryption and the saved/save_skipped/save_failed
## signals are unchanged. save_game()/save_game_async() keep their
## synchronous-prepare contract exactly; this pipeline is the opt-in
## spread-across-frames path, and the capture-window semantics are the autosave's:
## each entity is captured consistently, the world as a whole may
## reflect a few frames of gameplay during the spread window.
##
## Safety guards:
## - A synchronous manual save, a load, or a session reset cancels the
##   staged save (a save_game_staged() awaiter then gets ERR_SKIP);
##   a staged save that finishes preparing after a newer save was queued
##   (generation changed) drops itself, so it can never overwrite newer
##   data with its older capture.
## - A second save_game_staged() while one is in flight returns
##   ERR_BUSY instead of cancelling the first awaiter; a staged manual
##   save supersedes a staged autosave/level save.
## - Detached data handed to the worker is never mutated afterwards:
##   user sections are deep-copied, entity records are
##   replace-not-mutate, encoding shares only plain containers, and the
##   validation input's section dictionaries are shallow copies.
## - A custom (non-built-in) serialization provider is never called on
##   the worker; its staged save prepares on the main thread in its own
##   slice instead (capture is still spread).

const STAGED_AUTOSAVE_BUDGET_USEC := 3000
const STAGED_LEVEL_BUDGET_USEC := 4000
const STAGED_MANUAL_BUDGET_USEC := 6000
## adaptive ranges around those starting budgets: the slice budget
## is re-steered every frame from the observed frame interval toward
## the frame target (PerformanceMonitor.adapt_budget_usec). Timer /
## level autosaves also defer whole frames under backpressure
## (bounded, then a floor slice); a manual staged save never defers.
const STAGED_BUDGET_RANGES := {
	"autosave": [500, 6000], "level": [750, 8000], "manual": [1000, 9000]}


## Incremental manual save: the same save as save_game_async() — same
## slot/respawn/save-mode rules, same signals, same verified on-disk
## result — but capture, encoding and validation preparation are spread
## across frames under a small time budget and finished on a worker, so no
## single frame carries the whole prepare. `await` it like
## save_game_async(); progress arrives on save_progress. Entity data is
## captured over the spread window (each entity consistent; the world
## may reflect a few frames of gameplay — pause gameplay first if you
## need a frozen instant, or use save_game_async()). Returns
## ERR_BUSY if another staged manual save is in flight or a load is
## running, ERR_SKIP if a synchronous save/load/session reset
## superseded it (cancelled), otherwise the real on-disk Error.
func save_game_staged(slot: int = -1, extra: Dictionary = {}, force := false, respawn_position: Variant = null, preserve_respawn := false, respawn_data: Dictionary = {}) -> Error:
	if _keys_block("Save"):
		return ERR_UNCONFIGURED
	if slot < 0:
		if current_slot >= 1:
			slot = current_slot
		elif OS.has_feature("editor"):
			logger.warn("save", "no active slot. Start with new_game() or load_game() first (Lite has no editor test slot).")
			return ERR_UNCONFIGURED
		else:
			logger.warn("save", "no active slot. Start with new_game() or load_game() first.")
			return ERR_UNCONFIGURED
	if _loading:
		return ERR_BUSY
	if not _valid_slot(slot):
		return ERR_INVALID_PARAMETER
	if respawn_position != null and not _finite_pos(respawn_position):
		return ERR_INVALID_PARAMETER
	if not respawn_data.is_empty() and not _respawn_data_ok(respawn_data):
		return ERR_INVALID_PARAMETER
	if get_save_mode() == 0 and not force:
		logger.warn("save", "save mode is 'Save Points Only'. Use a SavePoint node (or force=true).")
		return ERR_UNAUTHORIZED
	# An unsavable `extra` (a Callable, a live Object, ...) only
	# failed inside the staged worker — after this call had already
	# cancelled the pending staged autosave, so a refused staged
	# manual save destroyed it exactly like the refused save_game()
	# did. Judge extra up front, before superseding anything; the
	# synchronous save's encode check is the same test.
	if not extra.is_empty():
		var extra_check := SaveSerializer.encode_checked(extra)
		if not bool(extra_check.get("ok", false)):
			logger.error("save", "Slot %d was not saved because its extra data cannot be serialized (%s)." % [slot, str(extra_check.get("error", "invalid extra"))])
			_emit_event("save_failed", [slot, ERR_INVALID_DATA])
			return ERR_INVALID_DATA
	if not _staged_autosave.is_empty() and str(_staged_autosave.get("kind", "")) == "manual":
		logger.warn("save", "a staged manual save is already in flight; wait for it before starting another.")
		return ERR_BUSY
	# A manual staged save supersedes a staged autosave/level save.
	_cancel_staged_autosave("a staged manual save superseded it")
	var token := _next_staged_token
	_next_staged_token += 1
	if performance != null:
		performance.begin("save")
	if not _start_staged(slot, "manual", {"token": token,
			"extra": extra.duplicate(true), "respawn_position": respawn_position,
			"preserve_respawn": preserve_respawn, "respawn_data": respawn_data.duplicate(true)}):
		if performance != null:
			performance.end("save", 0, {"slot": slot, "mode": "staged", "success": false})
		return ERR_BUSY
	while true:
		var done: Array = await _staged_save_finished
		if int(done[0]) == token:
			return int(done[1])
	return ERR_BUG


## Staged twin of save_current_state().
func save_current_state_staged() -> Error:
	return await save_game_staged(-1, {}, true, null, true)


## Staged twin of save_at_point().
func save_at_point_staged(position: Variant = null, data: Dictionary = {}) -> Error:
	return await save_game_staged(-1, {}, true, position, false, data)


## retire every large working container of the staged state
## before it is dropped, so completion/cancel/fail never frees
## 5-10 x N entries in one frame. Published live sections
## (states / spawned_records, assigned in _staged_build) are NEVER
## retired. Encoded/detached sections are included only when no
## worker job owns them (cancel/fail before dispatch); the worker
## path retires them via _staged_graveyard_job().
func _staged_retire_state(include_encoded := true) -> void:
	if _staged_autosave.is_empty():
		return
	var op := str(_staged_autosave.get("op", "autosave"))
	_queue_graveyard(_staged_autosave.get("nodes"), op)
	_queue_graveyard(_staged_autosave.get("spawned_nodes"), op)
	_queue_graveyard(_staged_autosave.get("entity_keys"), op)
	_queue_graveyard(_staged_autosave.get("seen_uuid"), op)
	_queue_graveyard(_staged_autosave.get("dup_nodes"), op)
	# the encode queues were missing here — a cancel/fail with
	# many large entities pending freed every queued item at once.
	_queue_graveyard(_staged_autosave.get("pending_encodes"), op)
	_queue_graveyard(_staged_autosave.get("encode_queue"), op)
	var dup_state: Variant = _staged_autosave.get("dup_state")
	if typeof(dup_state) == TYPE_DICTIONARY:
		_queue_graveyard((dup_state as Dictionary).get("candidates"), op)
		_queue_graveyard((dup_state as Dictionary).get("candidate_uuids"), op)
		_queue_graveyard((dup_state as Dictionary).get("seen"), op)
		_queue_graveyard((dup_state as Dictionary).get("taken"), op)
	var barrier: Variant = _staged_autosave.get("barrier")
	if typeof(barrier) == TYPE_DICTIONARY:
		_queue_graveyard((barrier as Dictionary).get("by_uuid"), op)
		_queue_graveyard((barrier as Dictionary).get("targets"), op)
		_queue_graveyard((barrier as Dictionary).get("required"), op)
		_queue_graveyard((barrier as Dictionary).get("required_keys"), op)
		_queue_graveyard((barrier as Dictionary).get("dirty_keys"), op)
		_queue_graveyard((barrier as Dictionary).get("nodes"), op)
	var validation_data: Variant = _staged_autosave.get("validation_data")
	if typeof(validation_data) == TYPE_DICTIONARY:
		_queue_graveyard((validation_data as Dictionary).get("states"), op)
		_queue_graveyard((validation_data as Dictionary).get("spawned"), op)
		if typeof((validation_data as Dictionary).get("world_state")) == TYPE_DICTIONARY:
			_queue_graveyard(((validation_data as Dictionary)["world_state"] as Dictionary).get("entities"), op)
	if include_encoded:
		_queue_graveyard(_staged_autosave.get("detached_entities"), op)
		_queue_graveyard(_staged_autosave.get("encoded_entities"), op)
		_queue_graveyard(_staged_autosave.get("encoded_states"), op)
		_queue_graveyard(_staged_autosave.get("encoded_spawned"), op)


## the frame target the adaptive budgets steer toward
## follows the DISPLAY's frame period: on a slower screen a fixed
## target shrank budgets for frames that were exactly on time. But
## the target is floored, so a high-refresh display does not shrink
## it below what a slice plus frame overhead can meet — otherwise
## every frame lands over target and the budget collapses to its
## floor (see PerformanceMonitor.adaptive_target_ms). Refresh rate
## when the display reports one, Engine.max_fps when capped lower,
## else the default target; the result is clamped.
func _adaptive_target_ms() -> float:
	return PerformanceMonitor.adaptive_target_ms(
			DisplayServer.screen_get_refresh_rate(), Engine.max_fps)


## cancel the staged save when it targets `slot` — a delete /
## copy / import / restore of that slot must not be overwritten
## (or resurrected) by an older staged capture finishing after it.
func _cancel_staged_if_slot(slot: int, reason: String) -> void:
	if not _staged_autosave.is_empty() and int(_staged_autosave.get("slot", -1)) == slot:
		_cancel_staged_autosave(reason)


## Drop pending scheduled/staged saves for `slot` because a file
## operation just replaced that slot's save. Call ONLY after the
## operation succeeded: these operations are synchronous (no frame
## runs inside them), and cancelling up front meant a FAILED
## restore silently destroyed the pending scheduled save too.
func _supersede_pending_saves(slot: int, reason: String) -> void:
	_cancel_staged_if_slot(slot, reason)
	if scheduler != null:
		scheduler.cancel(slot)


## A failed delete of the current slot bumped the session epoch
## before it knew it would fail; the staged capture for that slot
## was parked in place (the delete is synchronous, no slice ran),
## so re-stamp its epoch or the worker completion drops it as
## superseded by a session that never ended.
func _restamp_staged_after_failed_delete(slot: int) -> void:
	if _staged_autosave.is_empty() or int(_staged_autosave.get("slot", -1)) != slot:
		return
	_staged_autosave["epoch"] = _session_epoch
	var staged_job: Variant = _staged_autosave.get("job")
	if typeof(staged_job) == TYPE_DICTIONARY:
		(staged_job as Dictionary)["epoch"] = _session_epoch
	var staged_rollback: Variant = _staged_autosave.get("rollback")
	if typeof(staged_rollback) == TYPE_DICTIONARY:
		(staged_rollback as Dictionary)["epoch"] = _session_epoch


## a staged capture belongs to the folder/profile it started
## in. If either changed underneath it, writing would land the old
## profile's capture in the new folder (or resurrect a deleted
## slot there) — drop it instead.
func _staged_identity_current() -> bool:
	if _staged_autosave.is_empty():
		return false
	if str(_staged_autosave.get("save_dir", _save_dir)) != _save_dir:
		return false
	var started_profile := str(_staged_autosave.get("profile_id", ""))
	var active_profile: String = profiles.get_active_id() if profiles != null else ""
	return started_profile == "" or started_profile == active_profile


func _cancel_staged_autosave(reason: String, rollback_attempt := true) -> void:
	if _staged_autosave.is_empty():
		return
	var job: Variant = _staged_autosave.get("job")
	if typeof(job) == TYPE_DICTIONARY:
		(job as Dictionary)["cancelled"] = true
	var token := int(_staged_autosave.get("token", 0))
	var slot := int(_staged_autosave.get("slot", -1))
	if rollback_attempt:
		_rollback_save_attempt(_staged_autosave.get("rollback", {}))
	logger.debug("save", "staged %s save for slot %d dropped: %s." % [
		str(_staged_autosave.get("kind", "autosave")), slot, reason])
	_staged_retire_state()
	_staged_autosave = {}
	_save_generation += 1
	if token > 0 and performance != null:
		performance.end("save", 0, {"slot": slot, "mode": "staged", "success": false})
	if token > 0:
		_staged_save_finished.emit(token, ERR_SKIP)


## Start a staged timer autosave to `slot`. `rotating` marks a dedicated
## rotating autosave slot (completion must not steal the session).
func _start_staged_autosave(slot: int, rotating := false) -> void:
	_start_staged(slot, "autosave", {"rotating": rotating})


## Start one staged save. Returns false when it could not start
## (another staged save in flight, keys blocked, loading, no session
## for autosave kinds, invalid slot).
func _start_staged(slot: int, kind: String, opts: Dictionary) -> bool:
	if not _staged_autosave.is_empty():
		logger.debug("save", "staged %s save for slot %d skipped: the previous staged save is still capturing." % [kind, slot])
		return false
	if _keys_block("Save" if kind == "manual" else "Autosave"):
		return false
	if _loading or slot < 1 or not _valid_slot(slot):
		return false
	if kind != "manual" and not session_active:
		return false
	_perf_begin_op("staged_save" if kind == "manual" else "autosave")  # after validation
	_flush_pending_spawned_exits()
	var scene := get_tree().current_scene
	var scene_path := scene.scene_file_path if scene else ""
	var target_scene := str(respawn.get("scene", scene_path))
	var prior_respawn: Dictionary = respawn.duplicate(true)
	if kind == "manual":
		var respawn_position: Variant = opts.get("respawn_position")
		var respawn_data: Dictionary = opts.get("respawn_data", {})
		if respawn_position != null or not respawn_data.is_empty():
			respawn = _make_respawn(scene_path, respawn_position, respawn_data)
		elif get_save_mode() == 1 and not bool(opts.get("preserve_respawn", false)):
			respawn = _make_respawn(scene_path, null, {})
		target_scene = scene_path if bool(opts.get("preserve_respawn", false)) else str(respawn.get("scene", scene_path))
	elif kind == "level":
		target_scene = scene_path
	_emit_event("about_to_save")
	_compact_registrations()  # staged capture snapshots the live lists only
	var nodes := _registered.duplicate()
	var barrier_nodes := nodes.duplicate()
	barrier_nodes.append_array(_spawned_live)
	var budget := STAGED_AUTOSAVE_BUDGET_USEC
	if kind == "manual":
		budget = STAGED_MANUAL_BUDGET_USEC
	elif kind == "level":
		budget = STAGED_LEVEL_BUDGET_USEC
	_staged_autosave = {
		"slot": slot, "kind": kind, "rotating": bool(opts.get("rotating", false)),
		"token": int(opts.get("token", 0)), "extra": opts.get("extra", {}),
		"epoch": _session_epoch, "generation": _save_generation,
		"save_dir": _save_dir,
		"profile_id": profiles.get_active_id() if profiles != null else "",
		"phase": "dup_scan" if kind == "manual" else "capture", "index": 0,
		"budget_usec": budget, "op": "staged_save" if kind == "manual" else "autosave",
		"nodes": nodes,
		"spawned_nodes": _spawned_live.duplicate(),
		"scene_path": scene_path, "target_scene": target_scene,
		"rollback": {"slot": slot, "epoch": _session_epoch, "prior_respawn": prior_respawn, "applied_respawn": respawn.duplicate(true), "had_clock": _sync_clocks.has(slot), "prior_clock": (_sync_clocks.get(slot, {}) as Dictionary).duplicate(true), "applied_clock": (_sync_clocks.get(slot, {}) as Dictionary).duplicate(true)},
		"scene_node": scene if kind == "level" else null,
		"detached_entities": {}, "encoded_entities": {},
		"states": {}, "encoded_states": {}, "spawned_records": {}, "encoded_spawned": {},
		"seen_uuid": {}, "job": {}, "max_slice_ms": 0.0, "build_ms": 0.0,
		"dup_state": {}, "encode_queue": [], "started_usec": Time.get_ticks_usec(),
		"pending_encodes": [], "pending_encodes_index": 0, "encode_next_phase": "",
		"budget_min_usec": int((STAGED_BUDGET_RANGES[kind] as Array)[0]),
		"budget_max_usec": int((STAGED_BUDGET_RANGES[kind] as Array)[1]),
		"last_slice_ms": 0.0, "slice_total_ms": 0.0, "slice_count": 0,
		"frame_max_ms": 0.0, "defer_count": 0, "consecutive_defers": 0,
	}
	# First slice runs next frame (in _process), so the frame that fired
	# the scheduler / called save_game_staged() stays clean.
	return true


func _staged_autosave_fail(err: int, message: String) -> void:
	var slot := int(_staged_autosave.get("slot", -1))
	var token := int(_staged_autosave.get("token", 0))
	_rollback_save_attempt(_staged_autosave.get("rollback", {}))
	logger.error("save", message)
	_staged_retire_state()
	_staged_autosave = {}
	if token > 0 and performance != null:
		performance.end("save", 0, {"slot": slot, "mode": "staged", "success": false})
	_emit_event("save_failed", [slot, err])
	if token > 0:
		_staged_save_finished.emit(token, err)


func _staged_progress(phase: String, done: int, total: int) -> void:
	save_progress.emit(phase, float(done) / float(maxi(1, total)), done, total)


func _staged_autosave_step(frame_ms := 0.0) -> void:
	if str(_staged_autosave.get("phase", "")) == "worker":
		# thumbnail capture (viewport readback) gets its own
		# frame instead of stacking on dispatch/completion.
		if bool(_staged_autosave.get("thumbnail_pending", false)):
			_staged_autosave["thumbnail_pending"] = false
			_staged_autosave["thumbnail_frame"] = Engine.get_process_frames()
			var thumb_t0 := Time.get_ticks_usec()
			_begin_thumbnail(int(_staged_autosave.get("slot", 0)),
				str(_staged_autosave.get("kind", "")) != "manual")
			if performance != null:
				performance.record_slice(str(_staged_autosave.get("op", "autosave")),
					float(Time.get_ticks_usec() - thumb_t0) / 1000.0,
					int(_staged_autosave.get("budget_usec", 0)))
		return  # completion arrives via _staged_worker_done; no slice to steer
	var op := str(_staged_autosave.get("op", "autosave"))
	# Adaptive budget: steer this frame's slice into the headroom the
	# last frame left under the frame target. The first slice has
	# no slice history yet and keeps the starting budget.
	if int(_staged_autosave.get("slice_count", 0)) > 0 and frame_ms > 0.0:
		_staged_autosave["budget_usec"] = PerformanceMonitor.adapt_budget_usec(
			int(_staged_autosave.get("budget_usec", STAGED_AUTOSAVE_BUDGET_USEC)),
			int(_staged_autosave.get("budget_min_usec", 500)),
			int(_staged_autosave.get("budget_max_usec", STAGED_AUTOSAVE_BUDGET_USEC)),
			frame_ms, float(_staged_autosave.get("last_slice_ms", 0.0)), _adaptive_target_ms())
	# Backpressure: a deferrable autosave skips frames that already
	# blew twice the target (bounded — then a floor slice runs, so
	# the autosave itself is never starved). Manual never defers.
	if str(_staged_autosave.get("kind", "")) != "manual" \
			and PerformanceMonitor.should_defer(frame_ms,
				int(_staged_autosave.get("consecutive_defers", 0)), 6, _adaptive_target_ms()):
		_staged_autosave["consecutive_defers"] = int(_staged_autosave.get("consecutive_defers", 0)) + 1
		_staged_autosave["defer_count"] = int(_staged_autosave.get("defer_count", 0)) + 1
		_staged_autosave["frame_max_ms"] = maxf(float(_staged_autosave.get("frame_max_ms", 0.0)), frame_ms)
		if performance != null:
			performance.record_frame(op, 0.0, -1.0,
				int(_staged_autosave.get("budget_usec", 0)), true)
		return
	_staged_autosave["consecutive_defers"] = 0
	var step_t0 := Time.get_ticks_usec()
	var deadline := step_t0 + int(_staged_autosave.get("budget_usec", STAGED_AUTOSAVE_BUDGET_USEC))
	while not _staged_autosave.is_empty():
		var phase := str(_staged_autosave.get("phase", ""))
		var phase_done := false
		match phase:
			"dup_scan":
				phase_done = _staged_dup_scan(deadline)
			"capture":
				phase_done = _staged_capture(deadline)
			"spawned":
				phase_done = _staged_project_spawned(deadline)
			"encode_drain":
				phase_done = _staged_encode_drain(deadline)
			"build":
				_staged_build()
				phase_done = true
			"build_encode":
				phase_done = _staged_build_encode(deadline)
			"validate":
				# dispatch (validation-data copies + worker start)
				# and thumbnail capture used to run AFTER this slice
				# was recorded, in the same frame — invisible to
				# slice_max yet stacked on the frame. Dispatch now gets
				# its own frame/slice, thumbnail the frame after.
				# the validation-data section copies themselves
				# (states/spawned/entities duplicate(false), 3 x N)
				# spread under the deadline in dispatch_prep first.
				_staged_autosave["phase"] = "dispatch_prep"
				phase_done = false
			"dispatch_prep":
				phase_done = _staged_dispatch_prep(deadline)
			"custom_rules":
				# user validation Callables spread under
				# the slice deadline instead of stacking in
				# the dispatch slice.
				phase_done = _staged_custom_rules(deadline)
			"dispatch":
				_staged_validate_and_dispatch()
				var dispatch_ms := float(Time.get_ticks_usec() - step_t0) / 1000.0
				_staged_autosave["max_slice_ms"] = maxf(float(_staged_autosave.get("max_slice_ms", 0.0)), dispatch_ms)
				_staged_autosave["last_slice_ms"] = dispatch_ms
				_staged_autosave["slice_total_ms"] = float(_staged_autosave.get("slice_total_ms", 0.0)) + dispatch_ms
				_staged_autosave["slice_count"] = int(_staged_autosave.get("slice_count", 0)) + 1
				if performance != null:
					performance.record_slice(op, dispatch_ms,
						int(_staged_autosave.get("budget_usec", 0)))
				return
			"worker":
				return  # completion arrives via _staged_worker_done
			_:
				_staged_autosave = {}
				return
		if _staged_autosave.is_empty():
			return
		var slice_ms := float(Time.get_ticks_usec() - step_t0) / 1000.0
		if slice_ms > float(_staged_autosave.get("max_slice_ms", 0.0)):
			_staged_autosave["max_slice_ms"] = slice_ms
		# only chain into the next phase when a real share of
		# the budget remains — chaining on a nearly-spent slice let
		# the next phase's first unit (build, dispatch prep, a
		# keys() over every entity) stack past the deadline.
		if not phase_done or Time.get_ticks_usec() >= deadline \
				or deadline - Time.get_ticks_usec() < int(_staged_autosave.get("budget_usec", 0)) / 4 \
				or (phase_done and str(_staged_autosave.get("phase", "")) in ["build", "dispatch"]
					and Time.get_ticks_usec() - step_t0 > int(_staged_autosave.get("budget_usec", 0)) / 8):
			_staged_autosave["last_slice_ms"] = slice_ms
			_staged_autosave["slice_total_ms"] = float(_staged_autosave.get("slice_total_ms", 0.0)) + slice_ms
			_staged_autosave["slice_count"] = int(_staged_autosave.get("slice_count", 0)) + 1
			_staged_autosave["frame_max_ms"] = maxf(float(_staged_autosave.get("frame_max_ms", 0.0)), frame_ms)
			if performance != null:
				performance.record_slice(op, slice_ms,
					int(_staged_autosave.get("budget_usec", 0)))
			return


## Duplicate-UUID scan over the registered + spawned nodes,
## spread (manual kind only — parity with save_game()'s scan;
## autosave kinds keep their barrier check, as before).
func _staged_dup_scan(deadline: int) -> bool:
	# Registered + spawned scope (see _dup_scan_nodes): the staged
	# manual save no longer walks the whole tree across slices either.
	# The resolve itself stays sliced for very large registered counts.
	if (_staged_autosave["dup_state"] as Dictionary).is_empty():
		var all_nodes := _dup_scan_nodes()
		_staged_autosave["dup_nodes"] = all_nodes
		_staged_autosave["dup_state"] = SaveIds.begin_resolve_duplicates(all_nodes)
		_staged_progress("capture", 0, all_nodes.size())
		if Time.get_ticks_usec() >= deadline:
			return false
	var remaining := maxi(1, deadline - Time.get_ticks_usec())
	if not SaveIds.resolve_duplicates_step(_staged_autosave["dup_state"], remaining):
		return false
	_report_uuid_fixes((_staged_autosave["dup_state"] as Dictionary)["fixes"])
	# retire the scan containers (candidates/uuids/seen/taken +
	# the node list, 5 x N) instead of freeing them in
	# this slice.
	var dup_state: Dictionary = _staged_autosave["dup_state"]
	var dup_op := str(_staged_autosave.get("op", "autosave"))
	_queue_graveyard(dup_state.get("candidates"), dup_op)
	_queue_graveyard(dup_state.get("candidate_uuids"), dup_op)
	_queue_graveyard(dup_state.get("seen"), dup_op)
	_queue_graveyard(dup_state.get("taken"), dup_op)
	_queue_graveyard(_staged_autosave.get("dup_nodes"), dup_op)
	_staged_autosave["dup_state"] = {}
	_staged_autosave.erase("dup_nodes")
	_staged_autosave["index"] = 0
	_staged_autosave["phase"] = "capture"
	return true


## Capture phase: world barrier stepper, or legacy per-node capture
## straight into the detached states (world persistence off / Lite).
func _staged_capture(deadline: int) -> bool:
	# Lite capture: one _save_data() per registered node, spread
	# across frames; duplicates re-keyed as encountered.
	var nodes: Array = _staged_autosave["nodes"]
	var i := int(_staged_autosave["index"])
	while i < nodes.size():
		var n: Variant = nodes[i]
		i += 1
		if is_instance_valid(n) and n.is_inside_tree() and n.has_method("_save_data"):
			var uuid := SaveIds.ensure_uuid(n)
			var seen: Dictionary = _staged_autosave["seen_uuid"]
			if uuid != "" and seen.has(uuid) and seen[uuid] != n:
				_report_uuid_fixes(SaveIds.resolve_duplicates([seen[uuid], n]))
				uuid = SaveIds.ensure_uuid(n)
			if uuid != "":
				seen[uuid] = n
			var captured: Variant = n._save_data()
			var key := key_for(n)
			if key != "" and typeof(captured) == TYPE_DICTIONARY:
				if SaveSerializer.is_large_value(captured):
					(_staged_autosave["states"] as Dictionary)[key] = captured
					if not _staged_encode_into(_staged_autosave["encoded_states"], key, captured, 2,
							_staged_autosave["states"]):
						return true
				else:
					var detached: Dictionary = (captured as Dictionary).duplicate(true)
					(_staged_autosave["states"] as Dictionary)[key] = detached
					if not _staged_encode_into(_staged_autosave["encoded_states"], key, detached, 2):
						return true
		if (i & 3) == 0 and Time.get_ticks_usec() >= deadline:
			_staged_autosave["index"] = i
			_staged_progress("capture", i, nodes.size())
			return false
	_staged_autosave["index"] = 0
	_staged_enter_encode_drain("spawned")
	_staged_progress("capture", nodes.size(), nodes.size())
	return true


## Encode one detached value (share-plain) into `target[key]` at the
## depth it occupies in the whole envelope. Returns false when encoding
## failed and the staged save was aborted.
func _staged_encode_into(target: Dictionary, key: String, value: Variant, depth: int, copy_target: Variant = null) -> bool:
	# Large/complex single value: slice its encode across frames via
	# the pending queue (drained between projection phases, before
	# anything reads the encoded form). The placeholder keeps the
	# key's insertion order identical to the synchronous encode, so
	# fingerprints/bytes do not depend on which values were sliced.
	# Small values encode immediately — no queue allocation per entity.
	if SaveSerializer.is_large_value(value):
		target[key] = null
		(_staged_autosave["pending_encodes"] as Array).append(
			{"target": target, "key": key, "value": value, "depth": depth, "stepper": {},
			"copy_target": copy_target, "copy_stepper": {}})
		return true
	# reusable encode context — encode_checked() allocated a
	# context + result Dictionary per entity (20k throwaways at 10k).
	var context: Dictionary = _staged_autosave.get("encode_context", {})
	if context.is_empty():
		context = {"error": "", "share_plain": true}
		_staged_autosave["encode_context"] = context
	context["error"] = ""
	var encoded: Variant = SaveSerializer.encode_with_context(value, depth, context)
	if str(context["error"]) != "":
		_staged_autosave_fail(ERR_INVALID_DATA, "staged save aborted: serialization failed: " + str(context["error"]))
		return false
	target[key] = encoded
	return true


## Enter the encode-drain phase (or skip it when nothing queued).
func _staged_enter_encode_drain(next_phase: String) -> void:
	if int(_staged_autosave.get("pending_encodes_index", 0)) >= (_staged_autosave["pending_encodes"] as Array).size():
		_staged_autosave["phase"] = next_phase
	else:
		_staged_autosave["encode_next_phase"] = next_phase
		_staged_autosave["phase"] = "encode_drain"


## Drain queued large-value encodes under the slice deadline. Each
## stepper resumes where it stopped, so one huge entity value is
## spread across frames instead of blowing one slice.
func _staged_encode_drain(deadline: int) -> bool:
	# cursor, not pop_front() — one queued item per LARGE entity,
	# so pop_front() was O(N^2) memmove at N large entities, inside
	# deadline slices.
	var queue: Array = _staged_autosave["pending_encodes"]
	var cursor := int(_staged_autosave.get("pending_encodes_index", 0))
	while cursor < queue.size():
		var item: Dictionary = queue[cursor]
		if item.get("copy_target") != null:
			# Detach a large captured value across frames first; the
			# encoded form is then built from the detached copy, and
			# the unencoded section gets that same copy (never the
			# live/retained original).
			if (item["copy_stepper"] as Dictionary).is_empty():
				item["copy_stepper"] = SaveSerializer.duplicate_begin(item["value"])
			if not SaveSerializer.duplicate_step(item["copy_stepper"], deadline):
				_staged_autosave["pending_encodes_index"] = cursor
				return false
			item["value"] = (item["copy_stepper"] as Dictionary)["value"]
			(item["copy_target"] as Dictionary)[str(item["key"])] = item["value"]
			item["copy_target"] = null
			if Time.get_ticks_usec() >= deadline:
				_staged_autosave["pending_encodes_index"] = cursor
				return false
		if (item["stepper"] as Dictionary).is_empty():
			item["stepper"] = SaveSerializer.encode_begin(item["value"], int(item["depth"]), true)
		if not SaveSerializer.encode_step(item["stepper"], deadline):
			_staged_autosave["pending_encodes_index"] = cursor
			return false
		var stepper: Dictionary = item["stepper"]
		if not bool(stepper.get("ok", false)):
			_staged_autosave_fail(ERR_INVALID_DATA, "staged save aborted: serialization failed: " + str(stepper.get("error", "unknown error")))
			return true
		(item["target"] as Dictionary)[str(item["key"])] = stepper["value"]
		cursor += 1
		if Time.get_ticks_usec() >= deadline and cursor < queue.size():
			_staged_autosave["pending_encodes_index"] = cursor
			return false
	# Drained: retire the queue shell instead of freeing every item
	# Dictionary in this slice; later phases append to a fresh queue.
	_queue_graveyard(queue, str(_staged_autosave.get("op", "autosave")))
	_staged_autosave["pending_encodes"] = []
	_staged_autosave["pending_encodes_index"] = 0
	_staged_autosave["phase"] = str(_staged_autosave.get("encode_next_phase", "build"))
	return true






func _staged_project_spawned(deadline: int) -> bool:
	var nodes: Array = _staged_autosave["spawned_nodes"]
	var i := int(_staged_autosave["index"])
	while i < nodes.size():
		var n: Variant = nodes[i]
		i += 1
		if is_instance_valid(n) and n.is_inside_tree():
			var rec := _spawn_record(n)
			if not rec.is_empty():
				var uid := SaveIds.ensure_uid(n)
				(_staged_autosave["spawned_records"] as Dictionary)[uid] = rec
				if not _staged_encode_into(_staged_autosave["encoded_spawned"], uid, rec, 2):
					return true
		if (i & 3) == 0 and Time.get_ticks_usec() >= deadline:
			_staged_autosave["index"] = i
			return false
	_staged_enter_encode_drain("build")
	return true


## Build the detached save (mirrors _build_save_data) and queue the
## remainder sections for spread encoding. The big sections arrive
## pre-encoded from the projection phases.
func _staged_build() -> void:
	var build_t0 := Time.get_ticks_usec()
	var slot := int(_staged_autosave["slot"])
	var d = SaveData.create(slot, str(_staged_autosave["target_scene"]))
	d.data["utc_bias_minutes"] = int(Time.get_time_zone_from_system().get("bias", 0))
	d.data["playtime"] = playtime
	d.data["completion"] = _completion()
	# Remainder sections are referenced here and detached (deep copy)
	# inside the spread build_encode phase — a huge custom/flags
	# section no longer deep-copies inside this one build slice. The
	# unencoded dict is pointed at the detached copy before validate,
	# so the worker never reads live session data.
	d.data["respawn"] = respawn
	d.data["flags"] = flags
	d.data["states"] = _staged_autosave["states"]
	d.data["custom"] = custom
	d.data["spawned"] = _staged_autosave["spawned_records"]
	d.data["world_state"] = world_state  # Lite: always the empty envelope section
	d.data["extra"] = _staged_autosave["extra"]
	d.data["summary"] = _render_summary(str(_staged_autosave["scene_path"]))
	d.set_profile(profiles.get_active_id())
	d.set_slot_index(slot)
	# Publish the captured sections as the session's, like _snapshot_all.
	states = _staged_autosave["states"]
	spawned = _staged_autosave["spawned_records"]
	var unencoded: Dictionary = d.to_dictionary()
	var encoded: Dictionary = unencoded.duplicate(false)
	encoded["states"] = _staged_autosave["encoded_states"]
	encoded["spawned"] = _staged_autosave["encoded_spawned"]
	var queue: Array = []
	queue.append(_staged_encode_item(encoded, unencoded, "world_state", 1))
	for key in ["flags", "custom", "respawn", "extra"]:
		queue.append(_staged_encode_item(encoded, unencoded, key, 1))
	_staged_autosave["unencoded"] = unencoded
	_staged_autosave["encoded"] = encoded
	_staged_autosave["encode_queue"] = queue
	_staged_autosave["build_ms"] = float(Time.get_ticks_usec() - build_t0) / 1000.0
	_staged_autosave["phase"] = "build_encode"
	_staged_progress("build", 0, 1)


## One remainder-section job: detach (deep copy, sliced when large),
## then encode — chunked by top-level entries when the section is a
## plain Dictionary, whole-section otherwise (typed / marker
## dictionaries must wrap as one value), with a single huge entry
## sliced by the encode stepper.
func _staged_encode_item(target: Dictionary, unencoded_target: Dictionary, key: String, depth: int) -> Dictionary:
	return {"target": target, "unencoded_target": unencoded_target, "key": key,
		"depth": depth, "chunked": false, "keys": [], "index": 0, "out": {},
		"copied": false, "copy_stepper": {}, "stepper": {}, "stepper_key": null}


## Spread detach+encode of the remainder sections
## (flags/custom/respawn/extra/regions/relationships/tombstones, and
## world_state itself without world persistence). Large sections copy
## and encode across frames; small ones keep the C++ duplicate(true)
## + recursive encode fast path. The unencoded section is replaced
## by the detached copy before validation dispatch.
func _staged_build_encode(deadline: int) -> bool:
	var queue: Array = _staged_autosave["encode_queue"]
	while not queue.is_empty():
		var item: Dictionary = queue[0]
		var target: Dictionary = item["target"]
		var key := str(item["key"])
		if not bool(item["copied"]):
			var live_value: Variant = target[key]
			if SaveSerializer.is_large_value(live_value):
				if (item["copy_stepper"] as Dictionary).is_empty():
					item["copy_stepper"] = SaveSerializer.duplicate_begin(live_value)
				if not SaveSerializer.duplicate_step(item["copy_stepper"], deadline):
					return false
				live_value = (item["copy_stepper"] as Dictionary)["value"]
			elif typeof(live_value) == TYPE_DICTIONARY:
				live_value = (live_value as Dictionary).duplicate(true)
			elif typeof(live_value) == TYPE_ARRAY:
				live_value = (live_value as Array).duplicate(true)
			target[key] = live_value
			(item["unencoded_target"] as Dictionary)[key] = live_value
			item["copied"] = true
			var chunked := typeof(live_value) == TYPE_DICTIONARY \
				and not (live_value as Dictionary).is_typed() \
				and not SaveSerializer._has_marker_key(live_value)
			item["chunked"] = chunked
			item["keys"] = (live_value as Dictionary).keys() if chunked else []
			if Time.get_ticks_usec() >= deadline:
				return false
			continue
		if not bool(item["chunked"]):
			if SaveSerializer.is_large_value(target[key]):
				if (item["stepper"] as Dictionary).is_empty():
					item["stepper"] = SaveSerializer.encode_begin(target[key], int(item["depth"]), true)
				if not SaveSerializer.encode_step(item["stepper"], deadline):
					return false
				var stepper: Dictionary = item["stepper"]
				if not bool(stepper.get("ok", false)):
					_staged_autosave_fail(ERR_INVALID_DATA, "staged save aborted: serialization failed: " + str(stepper.get("error", "unknown error")))
					return true
				target[key] = stepper["value"]
			else:
				var result := SaveSerializer.encode_checked(target[key], int(item["depth"]), true)
				if not bool(result.get("ok", false)):
					_staged_autosave_fail(ERR_INVALID_DATA, "staged save aborted: serialization failed: " + str(result.get("error", "unknown error")))
					return true
				target[key] = result["value"]
			queue.pop_front()
		else:
			var source: Dictionary = target[key]
			var keys: Array = item["keys"]
			var out: Dictionary = item["out"]
			var i := int(item["index"])
			while i < keys.size():
				var entry_key: Variant = keys[i]
				if SaveSerializer.is_large_value(source[entry_key]):
					if (item["stepper"] as Dictionary).is_empty():
						item["stepper"] = SaveSerializer.encode_begin(source[entry_key], int(item["depth"]) + 1, true)
						item["stepper_key"] = entry_key
					if not SaveSerializer.encode_step(item["stepper"], deadline):
						item["index"] = i
						return false
					var entry_stepper: Dictionary = item["stepper"]
					if not bool(entry_stepper.get("ok", false)):
						_staged_autosave_fail(ERR_INVALID_DATA, "staged save aborted: serialization failed: " + str(entry_stepper.get("error", "unknown error")))
						return true
					out[entry_key] = entry_stepper["value"]
					item["stepper"] = {}
					i += 1
					item["index"] = i
					if Time.get_ticks_usec() >= deadline and i < keys.size():
						return false
					continue
				i += 1
				var result := SaveSerializer.encode_checked(source[entry_key], int(item["depth"]) + 1, true)
				if not bool(result.get("ok", false)):
					_staged_autosave_fail(ERR_INVALID_DATA, "staged save aborted: serialization failed: " + str(result.get("error", "unknown error")))
					return true
				out[entry_key] = result["value"]
				if (i & 15) == 0 and Time.get_ticks_usec() >= deadline:
					item["index"] = i
					return false
			target[key] = out
			queue.pop_front()
		if Time.get_ticks_usec() >= deadline and not queue.is_empty():
			return false
	_staged_autosave["phase"] = "validate"
	_staged_progress("build", 1, 1)
	return true


## build the worker's validation input spread under the slice
## deadline: shallow section copies, so the worker never reads a
## Dictionary the main thread may mutate (nested records are
## replace-not-mutate, exactly as the encoded form already shares).
## Each section copy is one unit; fast copies all land in one
## slice, huge sections spread instead of stacking in dispatch.
func _staged_dispatch_prep(deadline: int) -> bool:
	if not _staged_autosave.has("validation_data"):
		_staged_autosave["validation_data"] = \
				(_staged_autosave["unencoded"] as Dictionary).duplicate(false)
		_staged_autosave["dispatch_prep_index"] = 0
	var validation_data: Dictionary = _staged_autosave["validation_data"]
	var sections := ["states", "spawned", "flags", "custom", "world_state", "entities"]
	var i := int(_staged_autosave.get("dispatch_prep_index", 0))
	while i < sections.size():
		var section: String = sections[i]
		i += 1
		if section == "entities":
			if typeof(validation_data.get("world_state")) == TYPE_DICTIONARY:
				var ws: Dictionary = validation_data["world_state"]
				if typeof(ws.get("entities")) == TYPE_DICTIONARY:
					ws["entities"] = (ws["entities"] as Dictionary).duplicate(false)
		elif typeof(validation_data.get(section)) == TYPE_DICTIONARY:
			validation_data[section] = (validation_data[section] as Dictionary).duplicate(false)
		if i < sections.size() and Time.get_ticks_usec() >= deadline:
			_staged_autosave["dispatch_prep_index"] = i
			return false
	_staged_autosave["dispatch_prep_index"] = i
	_staged_autosave["phase"] = "custom_rules"
	return true


## custom validation rules stepped under the slice deadline
## (one or more user Callables per slice; a single Callable is
## one unit by nature). Results land in the staged state for
## _staged_validate_and_dispatch, in validate() order.
func _staged_custom_rules(deadline: int) -> bool:
	if not _validator.has_custom_rules():
		_staged_autosave["custom_errors"] = []
		_staged_autosave["custom_warnings"] = []
		_staged_autosave["phase"] = "dispatch"
		return true
	if not _staged_autosave.has("custom_rules_state"):
		var result = SaveValidator.ValidationResult.new()
		_staged_autosave["custom_rules_result"] = result
		_staged_autosave["custom_rules_state"] = \
				_validator.validate_custom_begin(_staged_autosave["unencoded"], result)
	if not _validator.validate_custom_step(
			_staged_autosave["custom_rules_state"], deadline):
		return false
	var result = _staged_autosave["custom_rules_result"]
	_staged_autosave["custom_errors"] = result.errors
	_staged_autosave["custom_warnings"] = result.warnings
	_staged_autosave.erase("custom_rules_state")
	_staged_autosave.erase("custom_rules_result")
	_staged_autosave["phase"] = "dispatch"
	return true


## Custom validation rules on the main thread (user Callables never run
## on a worker), then hand built-in validation + fingerprint + delta +
## serialise to the worker.
func _staged_validate_and_dispatch() -> void:
	if not _staged_identity_current():
		_cancel_staged_autosave("the save folder or profile changed before it finished")
		return
	var build_t0 := Time.get_ticks_usec()
	var slot := int(_staged_autosave["slot"])
	var kind := str(_staged_autosave["kind"])
	var validate_on := true  # validation is always on (not a setting)
	var custom_errors: Array = []
	var custom_warnings: Array = []
	if validate_on and _staged_autosave.has("custom_errors"):
		# rules already ran stepped in the custom_rules phase.
		custom_errors = _staged_autosave["custom_errors"]
		custom_warnings = _staged_autosave["custom_warnings"]
		_staged_autosave.erase("custom_errors")
		_staged_autosave.erase("custom_warnings")
	elif validate_on and _validator.has_custom_rules():
		var result = SaveValidator.ValidationResult.new()
		_validator.validate_custom(_staged_autosave["unencoded"], result)
		custom_errors = result.errors
		custom_warnings = result.warnings
	var encoded: Dictionary = _staged_autosave["encoded"]
	# Validation input prepared spread across frames (the
	# dispatch_prep phase); the fallback keeps any direct caller correct.
	var validation_data: Dictionary
	if _staged_autosave.has("validation_data"):
		validation_data = _staged_autosave["validation_data"]
		_staged_autosave.erase("validation_data")
	else:
		validation_data = (_staged_autosave["unencoded"] as Dictionary).duplicate(false)
		for section in ["states", "spawned", "flags", "custom"]:
			if typeof(validation_data.get(section)) == TYPE_DICTIONARY:
				validation_data[section] = (validation_data[section] as Dictionary).duplicate(false)
		if typeof(validation_data.get("world_state")) == TYPE_DICTIONARY:
			var ws: Dictionary = (validation_data["world_state"] as Dictionary).duplicate(false)
			if typeof(ws.get("entities")) == TYPE_DICTIONARY:
				ws["entities"] = (ws["entities"] as Dictionary).duplicate(false)
			validation_data["world_state"] = ws
	var scene_path := str(validation_data.get("scene", ""))
	var path := _slot_path(slot)
	# Delta decision (main thread): strategy + base existence + no
	# queued write for the path. The base read/validate/fingerprint
	# itself runs on the worker (detached read) unless the storage is a
	# cloud backend, whose local mirror is read here as before.
	var provider = serialization.get_active()
	var job := {
		"encoded": encoded, "validation_data": validation_data,
		"validate_on": validate_on, "custom_errors": custom_errors,
		"custom_warnings": custom_warnings,
		"validate_opts": {"skip_entity_uuid_loop": false,
			"prefixes": _validator.allowed_scene_prefixes,
			"max_world_entities": _validator.max_world_entities,
			"scene_exists": 1 if ResourceLoader.exists(scene_path) else 0},
		"expected_fp": str(_last_save_fingerprint.get(slot, "")) if kind == "autosave" and storage.file_exists(path) else "",
		"expected_stamp": str(_last_save_stamp.get(slot, "")) if kind == "autosave" else "",
		"slot": slot, "kind": kind, "rotating": bool(_staged_autosave["rotating"]),
		"token": int(_staged_autosave["token"]),
		"epoch": int(_staged_autosave["epoch"]), "generation": int(_staged_autosave["generation"]),
		"path": path,
		"storage": storage, "storage_password": str(storage.get("password")),
		"storage_ikey": str(storage.get("integrity_key")),
		"storage_checksum": bool(storage.get("checksum_enabled")),
		"storage_max_bytes": int(storage.get("max_read_bytes")),
		"provider": provider, "provider_id": serialization.get_active_id(),
		"ikey": _mac_key,
		"cancelled": false, "result": {},
		"done": Callable(self, "_staged_worker_done"),
	}
	job["max_slice_ms"] = float(_staged_autosave.get("max_slice_ms", 0.0))
	job["slice_total_ms"] = float(_staged_autosave.get("slice_total_ms", 0.0))
	job["slice_count"] = int(_staged_autosave.get("slice_count", 0))
	job["frame_max_ms"] = float(_staged_autosave.get("frame_max_ms", 0.0))
	job["defer_count"] = int(_staged_autosave.get("defer_count", 0))
	job["budget_last_usec"] = int(_staged_autosave.get("budget_usec", 0))
	job["total_ms"] = float(Time.get_ticks_usec() - int(_staged_autosave.get("started_usec", Time.get_ticks_usec()))) / 1000.0
	job["build_ms"] = float(_staged_autosave.get("build_ms", 0.0)) + float(Time.get_ticks_usec() - build_t0) / 1000.0
	_staged_autosave["job"] = job
	_staged_autosave["phase"] = "worker"
	_staged_autosave["thumbnail_pending"] = true
	_staged_progress("validate", 0, 1)
	if str(job["provider_id"]) in ["binary", "var_text", "json"]:
		# A dedicated Thread, joined in _staged_worker_done: a
		# WorkerThreadPool task here crashes Godot 4.4.1 at process
		# exit (reproduced in testing); a joined Thread
		# does not.
		_staged_thread = Thread.new()
		_staged_thread.start(_staged_worker.bind(job))
	else:
		# Custom provider: never call user code on a worker thread.
		_staged_worker(job)
	if performance != null:
		performance.record_stage("staged_save" if kind == "manual" else "autosave",
			"validate_dispatch", float(Time.get_ticks_usec() - build_t0) / 1000.0)
	_perf_grace_op("staged_save" if kind == "manual" else "autosave", 2)


## Worker half of the staged save: built-in + world validation,
## fingerprint (autosave skip check), delta (incl. the detached base
## read), provider serialisation and compression over detached plain
## data. Also runs on the main thread for custom providers.
static func _staged_worker(job: Dictionary) -> void:
	var stages := {}
	var result := {"error": OK, "skipped": false, "bytes": PackedByteArray(),
		"path": str(job["path"]), "delta": false, "fp": "",
		"validation_errors": [], "validation_warnings": [],
		"stage_ms": stages}
	var encoded: Dictionary = job["encoded"]
	var t0 := Time.get_ticks_usec()
	if bool(job["validate_on"]):
		var builtin := SaveValidator.validate_builtin(job["validation_data"], job["validate_opts"])
		var errors: Array = builtin["errors"]
		var warnings: Array = builtin["warnings"]
		for e in job["custom_errors"]:
			errors.append(e)
		for w in job["custom_warnings"]:
			warnings.append(w)
		result["validation_errors"] = errors
		result["validation_warnings"] = warnings
		stages["validate"] = float(Time.get_ticks_usec() - t0) / 1000.0
		if not errors.is_empty():
			result["error"] = ERR_INVALID_DATA
			job["result"] = result
			(job["done"] as Callable).call_deferred(job)
			return
	t0 = Time.get_ticks_usec()
	var fp := _save_fingerprint(encoded)
	result["fp"] = fp
	stages["fingerprint"] = float(Time.get_ticks_usec() - t0) / 1000.0
	if str(job["expected_fp"]) != "" and str(job["expected_fp"]) == fp \
			and str(job.get("expected_stamp", "")) != "" \
			and str(job["expected_stamp"]) == FileAccess.get_md5(str(job["path"])) + "|" + FileAccess.get_md5(str(job["delta_path"])):
		result["skipped"] = true
		job["result"] = result
		(job["done"] as Callable).call_deferred(job)
		return
	# Lite always writes the full save, uncompressed.
	t0 = Time.get_ticks_usec()
	var context := {"path": str(result["path"]), "ikey": str(job["ikey"])}
	var bytes: PackedByteArray = job["provider"].serialize(encoded, context)
	stages["serialize"] = float(Time.get_ticks_usec() - t0) / 1000.0
	result["bytes"] = bytes
	job["result"] = result
	(job["done"] as Callable).call_deferred(job)


## Main-thread completion of the staged worker: generation/epoch guards,
## then the same queue + completion handler as every other save.

## hand the staged job's large detached sections to the graveyard
## so their nested values free across frames instead of in the
## worker-completion frame. Live sections (states/spawned records
## published in _staged_build) are never queued.
func _staged_graveyard_job(job: Dictionary) -> void:
	var op := "staged_save" if str(job.get("kind", "")) == "manual" else "autosave"
	var encoded: Dictionary = job.get("encoded", {})
	_queue_graveyard(encoded.get("states"), op)
	_queue_graveyard(encoded.get("spawned"), op)
	if typeof(encoded.get("world_state")) == TYPE_DICTIONARY:
		_queue_graveyard((encoded["world_state"] as Dictionary).get("entities"), op)
	var validation: Dictionary = job.get("validation_data", {})
	_queue_graveyard(validation.get("states"), op)
	_queue_graveyard(validation.get("spawned"), op)
	if typeof(validation.get("world_state")) == TYPE_DICTIONARY:
		_queue_graveyard((validation["world_state"] as Dictionary).get("entities"), op)
	_queue_graveyard(_staged_autosave.get("detached_entities"), op)
	_queue_graveyard(_staged_autosave.get("encoded_entities"), op)
	_queue_graveyard(_staged_autosave.get("encoded_states"), op)
	_queue_graveyard(_staged_autosave.get("encoded_spawned"), op)
	job["encoded"] = {}
	job["validation_data"] = {}


func _staged_worker_done(job: Dictionary) -> void:
	# Paused with the capture (see _process): dispatching the write
	# mid-load could land the pre-load state over the slot being
	# loaded. Defer until the transaction settles — the commit
	# cancels the job (this then drops it), a failure/rollback lets
	# it write the restored session's save.
	if _loading:
		call_deferred("_staged_worker_done", job)
		return
	if _staged_thread != null:
		_staged_thread.wait_to_finish()
		_staged_thread = null
	var token := int(job.get("token", 0))
	if not _staged_autosave.is_empty() and _staged_autosave.get("job") == job \
			and not bool(job.get("cancelled", false)) and not _staged_identity_current():
		_staged_graveyard_job(job)
		_cancel_staged_autosave("the save folder or profile changed before it finished")
		return
	if bool(job.get("cancelled", false)) or _staged_autosave.is_empty() \
			or int(job.get("generation", -1)) != _save_generation \
			or int(job.get("epoch", -1)) != _session_epoch:
		logger.debug("save", "staged %s save for slot %d dropped: a newer save or session superseded it." % [
			str(job.get("kind", "autosave")), int(job.get("slot", -1))])
		_staged_graveyard_job(job)
		if not _staged_autosave.is_empty() and _staged_autosave.get("job") == job:
			_rollback_save_attempt(_staged_autosave.get("rollback", {}))
			_staged_retire_state(false)
			_staged_autosave = {}
			if token > 0 and not bool(job.get("cancelled", false)):
				_staged_save_finished.emit(token, ERR_SKIP)
		return
	var slot := int(job["slot"])
	var kind := str(job["kind"])
	var result: Dictionary = job["result"]
	var staged_rollback: Dictionary = _staged_autosave.get("rollback", {})
	if bool(_staged_autosave.get("thumbnail_pending", false)):
		_staged_autosave["thumbnail_pending"] = false
		_begin_thumbnail(slot, kind != "manual")
	_staged_graveyard_job(job)
	_staged_retire_state(false)
	_staged_autosave = {}
	_perf_grace_op("staged_save" if kind == "manual" else "autosave", 2)
	if performance != null:
		var op := "staged_save" if kind == "manual" else "autosave"
		performance.record_stage(op, "capture_slice_max", float(job.get("max_slice_ms", 0.0)))
		performance.record_stage(op, "slice_avg", float(job.get("slice_total_ms", 0.0)) / maxi(1, int(job.get("slice_count", 0))))
		performance.record_stage(op, "longest_frame", float(job.get("frame_max_ms", 0.0)))
		performance.record_stage(op, "total", float(job.get("total_ms", 0.0)))
		performance.record_stage(op, "build", float(job.get("build_ms", 0.0)))
		for stage in result.get("stage_ms", {}):
			performance.record_stage(op, "worker_" + str(stage), float(result["stage_ms"][stage]))
	for warning in result.get("validation_warnings", []):
		logger.warn("validation", "slot %d: %s" % [slot, warning])
	if bool(result.get("skipped", false)):
		_rollback_save_attempt(staged_rollback)
		_drop_pending_thumbnail(slot)
		logger.debug("save", "autosave skipped for slot %d: nothing changed since the last write." % slot)
		_emit_event("save_skipped", [slot])
		return
	if int(result.get("error", ERR_BUG)) != OK:
		_rollback_save_attempt(staged_rollback)
		_drop_pending_thumbnail(slot)
		var errors: Array = result.get("validation_errors", [])
		if not errors.is_empty():
			for error in errors:
				logger.error("validation", "slot %d: %s" % [slot, error])
			_emit_event("validation_failed", [slot, errors])
		if token > 0 and performance != null:
			performance.end("save", 0, {"slot": slot, "mode": "staged", "success": false})
		_emit_event("save_failed", [slot, int(result["error"])])
		if token > 0:
			_staged_save_finished.emit(token, int(result["error"]))
		return
	if performance != null and kind != "manual":
		performance.begin("save")
	var write_path := str(result["path"])
	var operation := {"slot": slot, "bytes": (result["bytes"] as PackedByteArray).size(),
		"from_autosave": kind != "manual", "id": _next_async_op_id,
		"verify": kind == "manual", "epoch": int(job["epoch"]),
		"staged_token": token, "rollback": staged_rollback, "op": "staged_save" if kind == "manual" else "autosave"}
	_next_async_op_id += 1
	if not _pending_async_slots.has(write_path):
		_pending_async_slots[write_path] = []
	(_pending_async_slots[write_path] as Array).append(operation)
	_pending_save_fingerprint[slot] = str(result["fp"])
	if bool(job["rotating"]):
		_rotating_autosave_slots[slot] = true
	_save_generation += 1
	_staged_progress("write", 0, 1)
	storage.write_async_bytes(write_path, result["bytes"],
		kind == "manual")
	logger.debug("save", "slot %d staged %s save queued for background write (capture max slice %.1f ms, build %.1f ms, worker prepare)" % [slot, kind, float(job.get("max_slice_ms", 0.0)), float(job.get("build_ms", 0.0))])



## Saves the current state without changing the saved respawn location.
## This is useful for save points that are not checkpoints.
func save_current_state() -> Error:
	return save_game(-1, {}, true, null, true)


## Checkpoint API: stores a checkpoint (a position, some data of your own, or both) and saves.
## `position` can be a Vector2, a Vector3 or null. `data` is any Dictionary your game understands (room number, chapter...).
## After a load, `checkpoint_restored(position, data)` tells your game where to continue.
func save_at_point(position: Variant = null, data: Dictionary = {}) -> Error:
	return save_game(-1, {}, true, position, false, data)


## Loads a slot. By default it also changes to the scene the slot was saved in.
## Pass `change_scene = false` to do that yourself (loading screen, fade, a container node...): switch to
## `get_slot_info(slot)["scene"]` first, then call this and the data is restored into the scene that is running.
## If the running scene is not the one the slot was saved in, nothing is touched and it returns `ERR_UNAVAILABLE`.
## This is a coroutine — `await` it, exactly like save_game_async().
## Loads stay SYNCHRONOUS on the main thread, deliberately.
## Only the read+decode+migrate+validate prefix is pure data; the rest of
## the load transaction (prepare callbacks that may touch live manager and
## scene state, the scene change, the restore, finalize, and the rollback
## snapshot that guards all of it) must run on the main thread, in order.
## Moving the prefix onto a worker thread would split the transaction in
## two, and storage.read() itself is not thread-safe (it runs recovery,
## backup rotation and wait_writes()). That split is a large refactor of
## the addon's most safety-critical path for a hitch that only shows on
## very large saves — so it was NOT done. If you load a huge save,
## show your loading screen BEFORE calling this (the caller can yield a
## frame first); the load itself still blocks while it runs.
## Loads a slot. This is ALREADY an awaitable coroutine: `await
## load_game(slot)` yields at its process_frame awaits, so the game keeps
## running around the load — there is no fire-and-forget load to make
## awaitable, unlike save_game() vs save_game_async().
## a true
## background-thread load_game_async() is NOT safe, and no alias was added:
## * The scene tree is main-thread-only: change_scene_to_file(), node
## _load_data(), world.restore(), _scan_persistent_tree() and _apply()
## all touch live nodes; a worker thread cannot do any of it.
## * The expensive synchronous chunks (decode, migrate, validate,
## world.restore) operate on Dictionaries that are MOVED into live
## manager state (data["states"] becomes the live `states`); there is
## no thread-safe copy discipline to hand them across threads.
## * Rollback atomicity: the lazy snapshot is taken before prepare and
## assumes the world is quiescent during the transaction. Chunking the
## load across frames while gameplay keeps running would let the game
## mutate the very state the snapshot must restore.
## * A load_game_async() alias would be API noise contradicting the
##     documented decision (tests assert it does not exist).
## A chunked, progress-reporting load is possible in principle, but it
## needs a redesign of the transaction/rollback contract first — it is not
## a method that can be bolted on. Loads stay synchronous by design.
## that redesign is load_game_async() below.
## It is NOT a worker thread — everything still runs on the main thread,
## in the same 5-phase order, under the same rollback snapshot. What
## changed vs that note: (a) the async transaction sets _loading=true
## at its start (not after prepare), so _process/autosave paths stay
## quiescent across the frame yields, which is what the snapshot contract
## needs; (b) the three bulk loops (_apply over registered nodes,
## world.restore's per-node _load_data, _restore_spawned) are chunked
## across frames with progress, and load-phase steps yield between steps;
## (c) the read+decode+migrate+validate prefix stays one synchronous
## block (decode internals are not chunked), and the
## parent_uuid reparent pass still runs only after ALL _load_data, so
## entity dependency ordering is unchanged.
func load_game(slot: int, change_scene := true) -> Error:
	if _keys_block("Load"):
		return ERR_UNCONFIGURED
	if _loading:
		logger.warn("load", "Slot %d was not loaded because another load is still in progress. Wait for that operation to finish, then retry." % slot)
		if performance != null:
			performance.record("load", 0.0, 0, {
				"slot": slot, "success": false, "result": int(ERR_BUSY),
				"reason": "another load is still in progress",
			})
		return ERR_BUSY
	var measurement := {"slot": slot, "bytes": 0, "reason": ""}
	if not _valid_slot(slot):
		logger.error("load", "Cannot load slot %d: numbered Slot IDs must be positive; slot 0 is reserved for shared/global data." % slot)
		measurement["reason"] = "invalid slot ID"
		if performance != null:
			# Explicit rejection sample (like the busy path), without
			# beginning a phantom perf op for a load that never ran.
			performance.record("load", 0.0, 0, {
				"slot": slot, "success": false, "result": int(ERR_INVALID_PARAMETER),
				"reason": "invalid slot ID",
			})
		return ERR_INVALID_PARAMETER
	_perf_begin_op("load")  # only after validation — no phantom op for refused loads
	if performance != null:
		performance.begin("load")
	var result: Error = await _load_game_transaction(slot, measurement, change_scene)
	_finish_load_measurement(slot, result, measurement)
	return result


## the batched load. Same transaction as
## load_game() — same 5 phases in the same order, same validation, same
## lazy rollback snapshot (_capture_load_state, reused, not duplicated),
## same commit point — but the bulk work is chunked across frames and
## reports progress on `load_progress` (phase + within-phase fraction +
## current step/entity + done/total), so a loading screen can repaint
## while a large save loads instead of hitching one long frame.
##
## What is spread: with local storage and a built-in provider, the
## read (backups, provider fallbacks, delta merge) and built-in +
## world validation run on a worker over detached data; decode, the
## migration isolation copy, the rollback-snapshot capture, the
## persistent-tree scan, load-phase steps, the _apply loop,
## world.restore's per-node _load_data loop, _restore_spawned and the
## parent_uuid reparent pass (still after ALL _load_data) are chunked
## across frames under a time budget. Custom validation rules, the
## save_validator Callable, custom providers and cloud backends keep
## main-thread steps; the scene change is engine cost. Node
## _load_data() and scene changes always stay on the main thread.
##
## `batch_size` is the chunk size (default ASYNC_LOAD_BATCH_SIZE = 256);
## values < 1 clamp to the default. Returns the same Error contract as
## load_game(): OK, or the failure — and a failed async load rolls back
## to the pre-load state exactly like a failed sync load. While an async
## load runs, a second load (sync or async) returns ERR_BUSY, and
## is_async_load_active() is true. load_game() never emits load_progress.
func load_game_async(slot: int, change_scene := true, batch_size := 256) -> Error:
	if _keys_block("Load"):
		return ERR_UNCONFIGURED
	if _loading:
		logger.warn("load", "Slot %d was not loaded because another load is still in progress. Wait for that operation to finish, then retry." % slot)
		if performance != null:
			performance.record("load", 0.0, 0, {
				"slot": slot, "success": false, "result": int(ERR_BUSY),
				"reason": "another load is still in progress",
			})
		return ERR_BUSY
	var measurement := {"slot": slot, "bytes": 0, "reason": ""}
	if not _valid_slot(slot):
		logger.error("load", "Cannot load slot %d: numbered Slot IDs must be positive; slot 0 is reserved for shared/global data." % slot)
		measurement["reason"] = "invalid slot ID"
		if performance != null:
			# Explicit rejection sample (like the busy path), without
			# beginning a phantom perf op for a load that never ran.
			performance.record("load", 0.0, 0, {
				"slot": slot, "success": false, "result": int(ERR_INVALID_PARAMETER),
				"reason": "invalid slot ID",
			})
		return ERR_INVALID_PARAMETER
	_perf_begin_op("async_load")  # only after validation — no phantom op for refused loads
	if performance != null:
		performance.begin("load")
	var per := batch_size if batch_size >= 1 else ASYNC_LOAD_BATCH_SIZE
	_async_load = true
	_async_current_phase = ""
	_async_last_frac = {}
	_async_budget_usec = ASYNC_LOAD_BUDGET_USEC
	_async_resume_usec = Time.get_ticks_usec()
	var result: Error = await _load_game_transaction(slot, measurement, change_scene, true, per)
	_perf_grace_op("async_load", 2)
	_async_load = false
	_async_current_phase = ""
	_async_last_frac = {}
	if result != OK:
		# Early failures (before prepare) return through _load_failed()
		# without touching _loading; the async transaction sets _loading
		# at its start, so clear it here. Commit/rollback already clear
		# it on their paths — clearing again is a no-op there.
		_loading = false
	_finish_load_measurement(slot, result, measurement)
	return result


## True while a load_game_async() transaction is in flight.
func is_async_load_active() -> bool:
	return _async_load


## Current adaptive async-load budget (Callable for the world /
## registry restore loops, which re-read it after every yield).
func _async_budget_now() -> int:
	return _async_budget_usec


## One frame yield, as a Callable the RefCounted pipeline/world helpers
## can await without knowing about the scene tree. Each yield also
## re-steers the adaptive load budget from the observed frame
## interval (slice cost = time since the previous resume) and records
## the frame for get_stage_report()'s load summary. Loads shrink to
## the floor budget on long frames but never defer outright.
func _async_yield_frame() -> void:
	var slice_ms := float(Time.get_ticks_usec() - _async_resume_usec) / 1000.0 \
		if _async_resume_usec > 0 else 0.0
	await get_tree().process_frame
	var now := Time.get_ticks_usec()
	var frame_ms := float(now - _async_resume_usec) / 1000.0 if _async_resume_usec > 0 else 0.0
	_async_resume_usec = now
	if _async_load and frame_ms > 0.0:
		_async_budget_usec = PerformanceMonitor.adapt_budget_usec(
			_async_budget_usec, ASYNC_LOAD_BUDGET_MIN_USEC,
			ASYNC_LOAD_BUDGET_MAX_USEC, frame_ms, slice_ms, _adaptive_target_ms())
		if performance != null:
			performance.record_slice("async_load", slice_ms, _async_budget_usec)


## Emit one load_progress event, async loads only. No-op on the sync path.
func _emit_async_progress(phase: String, fraction: float, current: String, done: int, total: int) -> void:
	if not _async_load:
		return
	# A loading bar never goes backwards: clamp to the last fraction
	# emitted for this phase (only bites in degenerate cases, e.g. a
	# phase whose sub-loop had zero units — the range mapping above
	# keeps real loads monotonic on its own).
	var f := clampf(fraction, 0.0, 1.0)
	f = maxf(f, float(_async_last_frac.get(phase, 0.0)))
	_async_last_frac[phase] = f
	load_progress.emit(phase, f, current, done, total)


## Progress adapter for LoadDependencyManager.run_phase_async_batched():
## (step id, 1-based done, total steps) for the current phase.
func _on_async_phase_step(step_id: String, done: int, total: int) -> void:
	var f := _async_step_lo + (float(done) / float(maxi(1, total))) * (_async_step_hi - _async_step_lo)
	_emit_async_progress(_async_current_phase, f, step_id, done, total)


## Progress adapter for WorldStateManager.restore_batched():
## (done nodes, total nodes, last node's uuid).
func _on_world_restore_batch(done: int, total: int, current: String) -> void:
	return


## Run one load phase the async way: same ordering as _run_load_phase
## (LoadDependencyManager._order over depends_on), but chunked across
## frames with progress between steps. Returns false on a step failure,
## with the errors logged, exactly like _run_load_phase.
func _run_load_phase_batched(phase: String, context: Dictionary) -> bool:
	_async_current_phase = phase
	# Step ranges (see the load_progress doc): build_world's steps cover
	# 0–0.7 (spawned restore covers 0.7–1 after the phase); restore_data's
	# steps cover 0.8–1 (the _apply loop covers 0–0.4 and world restore
	# 0.4–0.8 before the phase runs); every other phase's steps cover 0–1.
	match phase:
		"build_world":
			_async_step_lo = 0.0
			_async_step_hi = 0.7
		"restore_data":
			_async_step_lo = 0.8
			_async_step_hi = 1.0
		_:
			_async_step_lo = 0.0
			_async_step_hi = 1.0
	load_phase_changed.emit(phase)
	_emit_async_progress(phase, _async_step_lo, "", 0, 0)
	if load_pipeline == null:
		_emit_async_progress(phase, _async_step_hi, "", 0, 0)
		return true
	var ok: bool = await load_pipeline.run_phase_async_batched(phase, context,
		Callable(self, "_on_async_phase_step"), Callable(self, "_async_yield_frame"))
	if not ok:
		for error in load_pipeline.last_errors:
			logger.error("load_pipeline", "%s: %s" % [phase, error])
		return false
	_emit_async_progress(phase, _async_step_hi, "", 0, 0)
	return true


## Dispatch one load phase: the batched runner for async loads, the
## existing synchronous runner for load_game(). Order and failure
## semantics are identical on both paths.
func _run_load_phase_for_mode(phase: String, context: Dictionary, async_mode: bool) -> bool:
	if async_mode:
		return await _run_load_phase_batched(phase, context)
	return await _run_load_phase(phase, context)


## The _apply loop from _load_game_transaction, chunked for async loads:
## non-world registered nodes get their saved state re-applied in
## _registered order, in batches, with progress and one frame yield
## between batches. The sync path (async_mode=false) is the plain loop
## load_game() always ran — no emits, no yields.
func _apply_registered_batched(async_mode: bool, batch_size: int) -> void:
	_compact_registrations()  # never apply state to an exited node
	var total := _registered.size()
	var done := 0
	# Hoisted: _is_world_restore_node() re-read both section Dictionaries
	# from world_state for every node.
	var entities: Dictionary = world_state.get("entities", {}) if typeof(world_state.get("entities")) == TYPE_DICTIONARY else {}
	var tombstones: Dictionary = world_state.get("tombstones", {}) if typeof(world_state.get("tombstones")) == TYPE_DICTIONARY else {}
	var deadline := Time.get_ticks_usec() + _async_budget_usec
	for n in _registered:
		if is_instance_valid(n):
			# meta first (the mirror ensure_uuid maintains), the
			# property only as fallback — `prop in n` per node was a
			# property-list probe for every registered entity, and
			# world entities (the bulk) only need the membership test.
			var uuid := str(n.get_meta(SaveIds.META_KEY, ""))
			if uuid == "" and SaveIds.UUID_PROPERTY in n:
				uuid = str(n.get(SaveIds.UUID_PROPERTY))
			if not entities.has(uuid) and not tombstones.has(uuid):
				_apply(n)
		done += 1
		if async_mode and done < total and ((batch_size > 0 and done % batch_size == 0)
				or ((done & 1) == 0 and Time.get_ticks_usec() >= deadline)):
			_emit_async_progress("restore_data", 0.4 * (float(done) / float(maxi(1, total))), "", done, total)
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
	if async_mode and total > 0:
		_emit_async_progress("restore_data", 0.4, "", total, total)


## world.restore()'s reparent pass calls Node.reparent(), which fires
## tree_exiting — and register() connected _on_node_exiting ONE_SHOT,
## which unregisters the node. A load that reparented an entity
## therefore silently dropped it from _registered, so the NEXT load
## never restored it (its world record survived, its value did not).
## There is no deliberate-unregister API (_registration_remove is only
## called from _on_node_exiting), so re-registering anything that is
## still valid, in the tree, and has a UUID cannot resurrect a node
## somebody meant to drop. register() also re-arms the one-shot exit
## handler the reparent consumed.
func _repair_reparented_registrations(before: Array) -> void:
	for n in before:
		# Already-registered first: key_for() runs ensure_uuid() (meta
		# reads + validation) and most nodes here are still registered.
		if is_instance_valid(n) and not _is_registered(n) and n.is_inside_tree() and n.has_method("_save_data") and key_for(n) != "":
			register(n)


## Batched twin for load_game_async() (same order, same registrations).
func _repair_reparented_registrations_batched(before: Array) -> void:
	var deadline := Time.get_ticks_usec() + _async_budget_usec
	for i in before.size():
		var n: Variant = before[i]
		if is_instance_valid(n) and not _is_registered(n) and n.is_inside_tree() and n.has_method("_save_data") and key_for(n) != "":
			register(n)
		if (i & 31) == 0 and i > 0 and Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec


func _finish_load_measurement(slot: int, result: Error, measurement: Dictionary) -> void:
	if performance == null:
		return
	var reason := "success" if result == OK else str(measurement.get("reason", ""))
	if reason == "":
		reason = error_string(result)
	performance.end("load", int(measurement.get("bytes", 0)), {
		"slot": slot, "success": result == OK, "result": int(result), "reason": reason,
	})


## True when the async load may read/validate on a worker: plain local
## storage (a cloud backend syncs and mirrors on the main thread) and a
## built-in active provider (custom providers are user code).
func _can_worker_read() -> bool:
	return serialization.get_active_id() in ["binary", "var_text", "json"]


## Async-load read on a worker thread: detached candidate walk
## (primary, backups, verifiable tmp), built-in provider fallbacks,
## delta sidecar merge + merged-save built-in/world validation — all
## over explicit config, no live state touched. The main thread keeps
## wait_writes()/transaction recovery before, and the backup
## write-back, warning logs, tamper bookkeeping and custom-rule check
## of a merged delta after, exactly as _read_save_file() does them.
## A custom fallback provider (user code) is never called on the
## worker: if the worker read comes back empty and one exists, the
## main thread re-runs _read_save_file() (the corrupt-file path only).
func _read_save_file_worker(path: String) -> Dictionary:
	if bool(storage.get("recovery_enabled")):
		storage.recover_transaction(path)
	var providers: Array = [{"id": serialization.get_active_id(), "provider": serialization.get_active()}]
	var has_custom_fallback := false
	for entry in serialization.list_providers():
		var pid := str(entry.get("id", ""))
		if pid == "" or pid == serialization.get_active_id():
			continue
		if pid in ["binary", "var_text", "json"]:
			var fallback = serialization.get_provider(pid)
			if fallback != null:
				providers.append({"id": pid, "provider": fallback})
		else:
			has_custom_fallback = true
	var job := {
		"storage": storage, "path": path,
		"providers": providers,
		"password": str(storage.get("password")), "ikey": str(storage.get("integrity_key")),
		"checksum": bool(storage.get("checksum_enabled")),
		"max_bytes": int(storage.get("max_read_bytes")),
		"validate_opts": {"skip_entity_uuid_loop": false,
			"prefixes": _validator.allowed_scene_prefixes,
			"max_world_entities": _validator.max_world_entities, "scene_exists": 1},
		"result": {}, "done": Callable(self, "_load_worker_done"),
	}
	_load_worker_thread = Thread.new()
	_load_worker_thread.start(_load_read_worker.bind(job))
	var finished_job: Dictionary = await _load_worker_finished
	while finished_job != job:
		finished_job = await _load_worker_finished
	var result: Dictionary = job["result"]
	for line in result.get("logs", []):
		logger.info("serialization", str(line))
	for warning in result.get("warnings", []):
		logger.warn("storage", str(warning))
	storage.last_read_tampered = bool(result.get("tampered", false))
	storage.last_read_error = int(result.get("error", OK))
	var raw: Dictionary = result.get("raw", {})
	var source := str(result.get("source", ""))
	var stored_bytes: PackedByteArray = result.get("stored_bytes", PackedByteArray())
	if not raw.is_empty() and source != "" and source != path and not stored_bytes.is_empty():
		# Reading from a backup: replace the corrupt primary, exactly
		# like storage.read() does.
		if storage._write_bytes(path, stored_bytes) == OK:
			storage.recovery_report.append({"path": path, "source": source, "reason": "primary_corrupt"})
		else:
			logger.warn("storage", "automatic recovery could not replace " + path)
	if raw.is_empty() and has_custom_fallback and storage.file_exists(path):
		return _read_save_file(path)
	return raw


static func _load_read_worker(job: Dictionary) -> void:
	var result := {"raw": {}, "tampered": false, "error": OK, "source": "",
		"stored_bytes": PackedByteArray(), "warnings": [], "logs": []}
	var path := str(job["path"])
	var providers: Array = job["providers"]
	var primary: Dictionary = job["storage"].read_detached(path, providers[0]["provider"],
		str(job["password"]), str(job["ikey"]), bool(job["checksum"]), int(job["max_bytes"]))
	result["warnings"] = primary["warnings"]
	result["tampered"] = bool(primary["tampered"])
	result["error"] = int(primary["error"])
	result["source"] = str(primary["source"])
	result["stored_bytes"] = primary["stored_bytes"]
	var raw: Dictionary = primary["data"]
	if raw.is_empty() and FileAccess.file_exists(path):
		for i in range(1, providers.size()):
			var pid := str(providers[i]["id"])
			(result["logs"] as Array).append("active provider failed on " + path.get_file() + "; trying '%s' fallback." % pid)
			var candidate_result: Dictionary = job["storage"].read_detached(path, providers[i]["provider"],
				str(job["password"]), str(job["ikey"]), bool(job["checksum"]), int(job["max_bytes"]))
			for warning in candidate_result["warnings"]:
				(result["warnings"] as Array).append(warning)
			var candidate: Dictionary = candidate_result["data"]
			if candidate.is_empty():
				continue
			# Same garbage rejection as _read_save_file(): a wrong
			# provider can parse a file into a meaningless Dictionary.
			# The encoded envelope carries version + scene (or data)
			# at the top level, so the check needs no decode walk.
			if candidate.has("version") and (candidate.has("scene") or candidate.has("data")):
				raw = candidate
				result["tampered"] = bool(candidate_result["tampered"])
				result["error"] = int(candidate_result["error"])
				result["source"] = str(candidate_result["source"])
				result["stored_bytes"] = candidate_result["stored_bytes"]
				(result["logs"] as Array).append(path.get_file() + " was read with the '%s' provider (it was written in another format)." % pid)
				break
			(result["logs"] as Array).append("provider '%s' returned data that is not a valid save for %s; trying the next provider." % [pid, path.get_file()])
	result["raw"] = raw
	job["result"] = result
	(job["done"] as Callable).call_deferred(job)


func _load_worker_done(job: Dictionary) -> void:
	if _load_worker_thread != null:
		_load_worker_thread.wait_to_finish()
		_load_worker_thread = null
	_load_worker_finished.emit(job)


## Built-in + world validation on a worker (async load). Custom rules
## and the save_validator Callable stay on the main thread. Returns
## {errors, warnings, world_errors}; the caller appends custom-rule
## errors to `errors` before judging, preserving validate() order.
func _validate_save_worker(data: Dictionary) -> Dictionary:
	var scene_path := str(data.get("scene", ""))
	var job := {
		"data": data,
		"validate_opts": {"skip_entity_uuid_loop": false,
			"prefixes": _validator.allowed_scene_prefixes,
			"max_world_entities": _validator.max_world_entities,
			"scene_exists": 1 if ResourceLoader.exists(scene_path) else 0},
		"result": {}, "done": Callable(self, "_load_worker_done"),
	}
	_load_worker_thread = Thread.new()
	_load_worker_thread.start(_load_validate_worker.bind(job))
	var finished_job: Dictionary = await _load_worker_finished
	while finished_job != job:
		finished_job = await _load_worker_finished
	return job["result"]


static func _load_validate_worker(job: Dictionary) -> void:
	var builtin := SaveValidator.validate_builtin(job["data"], job["validate_opts"])
	job["result"] = {"errors": builtin["errors"], "warnings": builtin["warnings"],
		"world_errors": []}
	(job["done"] as Callable).call_deferred(job)


## Chunked decode for load_game_async(): the big sections decode entry
## by entry across frames under the same item-cap/depth accounting as
## decode() (decode_begin/decode_entry), reusing the fresh raw
## Dictionaries in place like the sync decode(raw, 0, true). Marker /
## typed containers fall back to whole-value decode at their depth.
## Main thread only: decode may load Resources (__res markers).
## Decode one entry, slicing a single huge nested value across
## frames (decode stepper, same item-cap accounting). Small entries
## keep the recursive decode_entry() fast path.
func _decode_entry_batched(value: Variant, depth: int) -> Variant:
	if not SaveSerializer.is_large_value(value):
		return SaveSerializer.decode_entry(value, depth, true)
	var stepper := SaveSerializer.decode_begin_value(value, depth, true)
	while not SaveSerializer.decode_step(stepper, Time.get_ticks_usec() + _async_budget_usec):
		await _async_yield_frame()
	return stepper["value"]


## Deep-copy one value, slicing a single huge nested value across
## frames. Small values keep the C++ duplicate(true) fast path.
## duplicate_resources (rollback snapshot only) detaches
## Resources at every size — the small fast path cannot use
## duplicate(true) then, it shares them.
func _duplicate_batched(value: Variant, duplicate_resources := false) -> Variant:
	if not SaveSerializer.is_large_value(value):
		if duplicate_resources:
			return SaveSerializer.duplicate_with_resources(value)
		if typeof(value) == TYPE_DICTIONARY:
			return (value as Dictionary).duplicate(true)
		if typeof(value) == TYPE_ARRAY:
			return (value as Array).duplicate(true)
		return value
	var stepper := SaveSerializer.duplicate_begin(value, duplicate_resources)
	while not SaveSerializer.duplicate_step(stepper, Time.get_ticks_usec() + _async_budget_usec):
		await _async_yield_frame()
	return stepper["value"]


## Decode one entry without a coroutine call for the common small
## case (awaiting _decode_entry_batched per entry allocated a
## coroutine state per entity; only large values need the stepper).
func _decode_entry_maybe_batched(value: Variant, depth: int) -> Variant:
	if SaveSerializer.is_large_value(value):
		return await _decode_entry_batched(value, depth)
	return SaveSerializer.decode_entry(value, depth, true)


func _decode_save_batched(raw: Dictionary) -> Dictionary:
	if raw.is_typed() or SaveSerializer._has_marker_key(raw):
		return SaveSerializer.decode(raw, 0, true)
	SaveSerializer.decode_begin()
	SaveSerializer.decode_add_items(1)  # the envelope itself
	var out := {}
	var deadline := Time.get_ticks_usec() + _async_budget_usec
	var chunkable := ["states", "spawned", "flags", "custom", "extra"]
	for key in raw:
		var value: Variant = raw[key]
		if str(key) == "world_state" and typeof(value) == TYPE_DICTIONARY \
				and not (value as Dictionary).is_typed() and not SaveSerializer._has_marker_key(value):
			SaveSerializer.decode_add_items(1)
			var ws := {}
			for sub_key in value:
				var sub_value: Variant = value[sub_key]
				if str(sub_key) in ["entities", "regions", "relationships", "tombstones"] \
						and typeof(sub_value) == TYPE_DICTIONARY \
						and not (sub_value as Dictionary).is_typed() \
						and not SaveSerializer._has_marker_key(sub_value):
					SaveSerializer.decode_add_items(1)
					var section := {}
					var done := 0
					for entry_key in sub_value:
						section[entry_key] = await _decode_entry_maybe_batched(sub_value[entry_key], 3)
						done += 1
						if (done & 3) == 0 and Time.get_ticks_usec() >= deadline:
							_emit_async_progress("prepare", 0.05, "decode", done, (sub_value as Dictionary).size())
							await _async_yield_frame()
							deadline = Time.get_ticks_usec() + _async_budget_usec
					ws[sub_key] = section
					# source section top-level is dead (entries
					# were reused into `section`); retire it instead
					# of freeing 50k entries with `raw` at the end.
					_queue_graveyard(sub_value, "async_load")
				else:
					ws[sub_key] = await _decode_entry_maybe_batched(sub_value, 2)
			out[key] = ws
		elif str(key) in chunkable and typeof(value) == TYPE_DICTIONARY \
				and not (value as Dictionary).is_typed() and not SaveSerializer._has_marker_key(value):
			SaveSerializer.decode_add_items(1)
			var section := {}
			var done := 0
			for entry_key in value:
				section[entry_key] = await _decode_entry_maybe_batched(value[entry_key], 2)
				done += 1
				if (done & 3) == 0 and Time.get_ticks_usec() >= deadline:
					_emit_async_progress("prepare", 0.05, "decode", done, (value as Dictionary).size())
					await _async_yield_frame()
					deadline = Time.get_ticks_usec() + _async_budget_usec
			out[key] = section
			_queue_graveyard(value, "async_load")
		else:
			out[key] = await _decode_entry_maybe_batched(value, 1)
		if Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
	return out


## Deep copy spread across frames (migration isolation copy for async
## loads of old-format saves): big sections copy entry by entry and
## one huge nested value under a single key is sliced by the
## duplicate stepper.
func _deep_copy_batched(data: Dictionary) -> Dictionary:
	var out := {}
	var deadline := Time.get_ticks_usec() + _async_budget_usec
	for key in data:
		var value: Variant = data[key]
		if str(key) == "world_state" and typeof(value) == TYPE_DICTIONARY and not (value as Dictionary).is_typed():
			var ws := {}
			for sub_key in value:
				var sub_value: Variant = value[sub_key]
				if typeof(sub_value) == TYPE_DICTIONARY and not (sub_value as Dictionary).is_typed() and (sub_value as Dictionary).size() > 256:
					var section := {}
					var done := 0
					for entry_key in sub_value:
						var entry: Variant = sub_value[entry_key]
						section[entry_key] = await _duplicate_batched(entry)
						done += 1
						if (done & 7) == 0 and Time.get_ticks_usec() >= deadline:
							await _async_yield_frame()
							deadline = Time.get_ticks_usec() + _async_budget_usec
					ws[sub_key] = section
				elif typeof(sub_value) == TYPE_DICTIONARY or typeof(sub_value) == TYPE_ARRAY:
					ws[sub_key] = await _duplicate_batched(sub_value)
				else:
					ws[sub_key] = sub_value
			out[key] = ws
		elif typeof(value) == TYPE_DICTIONARY and not (value as Dictionary).is_typed() and (value as Dictionary).size() > 256:
			var section := {}
			var done := 0
			for entry_key in value:
				var entry: Variant = value[entry_key]
				section[entry_key] = await _duplicate_batched(entry)
				done += 1
				if (done & 7) == 0 and Time.get_ticks_usec() >= deadline:
					await _async_yield_frame()
					deadline = Time.get_ticks_usec() + _async_budget_usec
			out[key] = section
		elif typeof(value) == TYPE_DICTIONARY or typeof(value) == TYPE_ARRAY:
			out[key] = await _duplicate_batched(value)
		else:
			out[key] = value
	return out


func _load_game_transaction(slot: int, measurement: Dictionary, change_scene := true, async_mode := false, batch_size := 256) -> Error:
	# `previous_session` is NOT taken
	# here. Everything before the prepare phase — read, decode, migrate,
	# validate, world-validate, the change_scene check — touches only
	# transaction-local data (or reads live state), and every one of those
	# early failures returns _load_failed() WITHOUT rolling back, so no
	# snapshot is needed for them. The first rollback call site is the
	# prepare phase itself (a prepare callback may touch manager state),
	# and every later one is after it — so the snapshot is taken just
	# before prepare, below. That keeps every rollback guarantee exactly,
	# captures the freshest pre-mutation state, and keeps the ~2-3 deep
	# copies of the live world out of the long decode window (at 100k
	# entities the snapshot is the largest transient the load path still
	# holds).
	# the snapshot is now a var_to_bytes blob instead of a live deep
	# copy, so it is no longer the largest transient — the decode
	# buffers are. The repeated-load memory growth is reduced but not
	# eliminated: the remainder is the decode transient (str_to_var
	# fresh String buffers), which this change does not touch.
	# (Lite: same design — Lite stubs world persistence, but the load /
	# rollback transaction and its call sites are identical here.)
	var previous_session := {}
	# fresh warnings channel for this load (the
	# world's list is cleared by restore()/restore_batched()).
	last_restore_warnings.clear()
	# _loading from the transaction start, sync and async alike.
	# The read/decode/migrate/validate/prepare prefix runs user
	# callbacks (migrations, custom rules, prepare steps) and yields;
	# with _loading still false, _process/autosave/re-entrant save or
	# load calls could mutate the state this transaction must roll
	# back to. Every failure path clears it via _load_failed() (or
	# rollback/commit); success clears it in _commit_load_state().
	_loading = true
	# Park the scheduled saves and pause any staged capture instead
	# of destroying them: a FAILED load rolls the old session back,
	# and its pending saves belong to that restored session (the
	# commit discards/cancels them — see _commit_load_state). Popping
	# is already gated on _loading; parking also keeps a job queued
	# by a load callback from coalescing with a pre-load job.
	if scheduler != null:
		_load_scheduler_snapshot = scheduler.snapshot_pending()
		scheduler.clear()
	storage.wait_writes()
	# The load is a session boundary (see _session_epoch): every save
	# queued before it has completed by now, and only _commit_load_state()
	# may publish a session from here on. A completion arriving after this
	# point belongs to no live session and must not resurrect one.
	_bump_session_epoch()
	# _loading is already true (set above, both modes), so the
	# transaction stays quiescent across every yield below.
	if async_mode:
		# The read+decode+migrate+validate prefix below is one synchronous
		# block on a large save,
		# and the old first yield sat AFTER it — so a loading screen shown
		# before the call got no frame to paint until decode finished.
		# Emit + yield here first (async only; _loading is already true,
		# so the transaction stays quiescent across the frame).
		_emit_async_progress("prepare", 0.0, "read", 0, 1)
		await _async_yield_frame()
	var stage_t0 := Time.get_ticks_usec()
	var raw: Dictionary
	if async_mode and _can_worker_read():
		raw = await _read_save_file_worker(_slot_path(slot))
		_async_resume_usec = Time.get_ticks_usec()  # worker wait is not a slice
	else:
		raw = _read_save_file(_slot_path(slot))
	stage_t0 = _stage("async_load" if async_mode else "load", "read", stage_t0)
	# The actual on-disk size of the slot file. Dictionary.size()
	# only counts keys (~20), which made get_save_performance_report() report a
	# nonsense total_bytes for loads.
	measurement["bytes"] = _size_of_file(_slot_path(slot))
	var tampered: bool = storage.last_read_tampered
	if raw.is_empty():
		if FileAccess.file_exists(_slot_path(slot)):
			logger.error("load", "Slot %d could not be read or failed its integrity check. The file may be damaged or protected with different keys; inspect Save Inspector and restore a backup if available." % slot)
			_emit_event("tamper_detected", [slot])
			return _load_failed(slot, ERR_FILE_CORRUPT, measurement, "save read or integrity check failed")
		logger.error("load", "Slot %d was not found at %s. Create a save first or choose an occupied slot in Save Inspector." % [slot, _slot_path(slot)])
		return _load_failed(slot, ERR_FILE_NOT_FOUND, measurement, "save file not found")
	if tampered:
		_emit_event("tamper_detected", [slot])  # the newest file is corrupt and we are reading from a backup
	# Decode in place (`reuse_input=true`). `raw` is fresh from
	# storage.read / delta merge and nobody else holds it, so decoding back
	# into the same Dictionaries removes one full deep copy of the save from
	# the load path. After this line `raw` and `data` are the same
	# object; `raw` is not used again below.
	var data: Dictionary
	if async_mode:
		data = await _decode_save_batched(raw)
	else:
		data = SaveSerializer.decode(raw, 0, true)
	stage_t0 = _stage("async_load" if async_mode else "load", "decode", stage_t0)
	# Upgrade old saves (format + your own migrations). Sync history is not
	# published to the live cache until the load transaction commits.
	var mig: Dictionary
	if async_mode and _migrator.needs_isolation(data):
		# Spread the migrator's isolating deep copy across frames.
		mig = _migrator.run(await _deep_copy_batched(data), true)
	else:
		mig = _migrator.run(data)
	stage_t0 = _stage("async_load" if async_mode else "load", "migrate", stage_t0)
	if mig.is_empty():
		logger.error("load", "Migration failed for slot %d; the save was not loaded. Check the registered migration steps and the save's format/version, then update the migration or restore a compatible backup." % slot)
		return _load_failed(slot, ERR_INVALID_DATA, measurement, "save migration failed")
	data = mig["data"]
	if not (mig["applied"] as Array).is_empty():
		logger.info("migration", "slot %d migrated: %s" % [slot, ", ".join(PackedStringArray(mig["applied"]))])
	# A level that moved/renamed since the save was made resolves to
	# its current path (register_scene_alias) before validation, the
	# scene check and any scene change see it.
	var raw_saved_scene := str(data.get("scene", ""))
	var resolved_saved_scene := _resolve_saved_scene(raw_saved_scene)
	if resolved_saved_scene != raw_saved_scene:
		logger.info("load", "slot %d was saved in '%s', which moved to '%s' (scene alias)" % [slot, raw_saved_scene, resolved_saved_scene])
		data["scene"] = resolved_saved_scene
	var raw_respawn: Variant = data.get("respawn", {})
	if typeof(raw_respawn) == TYPE_DICTIONARY and (raw_respawn as Dictionary).has("scene"):
		(raw_respawn as Dictionary)["scene"] = _resolve_saved_scene(str((raw_respawn as Dictionary)["scene"]))
	# Validate before loading. Async loads run built-in + world
	# validation on a worker (custom rules stay on the main thread,
	# appended in validate() order); the sync path is unchanged.
	var check_errors: Array
	var check_warnings: Array
	var world_errors: Array = []
	if async_mode and _can_worker_read():
		var verdict := await _validate_save_worker(data)
		_async_resume_usec = Time.get_ticks_usec()  # worker wait is not a slice
		check_errors = verdict["errors"]
		check_warnings = verdict["warnings"]
		world_errors = verdict["world_errors"]
		if _validator.has_custom_rules():
			var custom_result = SaveValidator.ValidationResult.new()
			# user rules spread across frames under the
			# async budget instead of one stacked unit.
			var rules_state: Dictionary = _validator.validate_custom_begin(data, custom_result)
			while not _validator.validate_custom_step(rules_state,
					Time.get_ticks_usec() + _async_budget_usec):
				await _async_yield_frame()
			for e in custom_result.errors:
				check_errors.append(e)
			for w in custom_result.warnings:
				check_warnings.append(w)
	else:
		var check = _validator.validate(data)
		check_errors = check.errors
		check_warnings = check.warnings
	stage_t0 = _stage("async_load" if async_mode else "load", "validate", stage_t0)
	for w in check_warnings:
		logger.warn("validation", "slot %d: %s" % [slot, w])
	if not check_errors.is_empty():
		for e in check_errors:
			logger.error("validation", "slot %d: %s" % [slot, e])
		_emit_event("validation_failed", [slot, check_errors])
		return _load_failed(slot, ERR_INVALID_DATA, measurement, "save validation failed: %s" % "; ".join(PackedStringArray(check_errors)))
	if async_mode:
		# The read+decode+migrate+validate prefix is one synchronous
		# block (see load_game_async()). Yield once here so a loading
		# screen shown before the call gets a frame to paint before the
		# first (potentially heavy) prepare callback runs.
		_emit_async_progress("prepare", 0.0, "decode", 0, 1)
		await _async_yield_frame()
	if not change_scene:
		# You asked to change the scene yourself. Restoring a save into a different level would put its data
		# on the wrong world, so refuse before anything is touched.
		var running_scene := get_tree().current_scene
		var saved_scene := str(data.get("scene", ""))
		if running_scene == null or (running_scene.scene_file_path != saved_scene \
				and not _scene_instance_in_tree(running_scene, saved_scene)):
			logger.error("load", "Slot %d was not loaded: it was saved in '%s' but the scene running now is '%s'. With change_scene = false, switch to the saved scene first (get_slot_info(slot)[\"scene\"]), then call load_game()." % [slot, saved_scene, "none" if running_scene == null else running_scene.scene_file_path])
			return _load_failed(slot, ERR_UNAVAILABLE, measurement, "the running scene is not the scene the slot was saved in")
	# (Lazy rollback snapshot — see the note at the top of this function:
	# taken here, immediately before the first phase that may mutate live
	# state or call back into the manager.)
	if async_mode:
		# The capture below is the load's biggest remaining synchronous
		# block (~1.3-1.9 s at 20k after the dedups); yield once before it
		# so the bar repaints between decode and capture instead of
		# freezing across both.
		_emit_async_progress("prepare", 0.1, "snapshot", 0, 1)
		await _async_yield_frame()
	stage_t0 = Time.get_ticks_usec()  # stage = capture only, not the yield before it
	if async_mode:
		previous_session = await _capture_load_state_batched()
	else:
		previous_session = _capture_load_state()
	stage_t0 = _stage("async_load" if async_mode else "load", "capture_snapshot", stage_t0)
	if not await _run_load_phase_for_mode("prepare", {"slot": slot, "data": data}, async_mode):
		# Prepare runs before the tentative load changes scenes, but callbacks can
		# still touch manager-owned or save-registered state. Restore that snapshot
		# on failure just as for later phases.
		var prepare_restored: bool = await _rollback_load_state(previous_session, async_mode)
		if not prepare_restored:
			logger.error("rollback", "prepare failed for slot %d and the previous state could not be restored." % slot)
		return _load_failed(slot, ERR_INVALID_DATA, measurement, "prepare load phase failed" + ("; rollback failed" if not prepare_restored else ""))
	if save_validator.is_valid() and not bool(save_validator.call(data)):
		logger.error("load", "The custom save validator rejected slot %d before loading. Review save_validator and compare its requirements with this save's data or migration output." % slot)
		# A rejected custom rule is a validation failure, not file
		# tampering: report it on validation_failed, never tamper_detected.
		_emit_event("validation_failed", [slot, ["custom save validator rejected the save"]])
		var validator_restored: bool = await _rollback_load_state(previous_session, async_mode)
		if not validator_restored:
			logger.error("rollback", "custom validator rejected slot %d and the previous state could not be restored." % slot)
		return _load_failed(slot, ERR_UNAUTHORIZED, measurement, "custom save validator rejected the save" + ("; rollback failed" if not validator_restored else ""))
	stage_t0 = _stage("async_load" if async_mode else "load", "prepare", stage_t0)
	_cancel_staged_autosave("a load started")
	_loading = true
	slot_summary = ""
	get_tree().paused = false
	# `states` and `world_state` are the two 100k-sized sections.
	# They are MOVED out of `data` (shared, not deep-copied): `data` is a
	# transaction-local that is discarded when the load returns, and the
	# rollback snapshot taken before the load still holds the pre-load state,
	# so a failed load restores exactly as before. The small sections
	# (flags / respawn / custom / spawned) keep their deep copies: they are
	# cheap, and `_clean_respawn` / load callbacks treat them as independent
	# values. Consequence, documented: while the transaction runs, a load
	# phase that mutates `data["states"]` / `data["world_state"]` also mutates
	# the manager's live sections (they are the same Dictionaries).
	# spread freeing of the replaced live sections (the rollback
	# snapshot is byte-compacted and independent of these dictionaries).
	_queue_graveyard(states, "async_load" if async_mode else "load")
	if typeof(world_state.get("entities")) == TYPE_DICTIONARY:
		_queue_graveyard(world_state["entities"], "async_load" if async_mode else "load")
	states = _dict(data, "states", false)
	if async_mode:
		# a huge flags/custom/spawned section deep-copied in
		# this one unit; spread it like every other async section.
		flags = await _duplicate_batched(_dict(data, "flags", false))
		respawn = _clean_respawn(_dict(data, "respawn"))
		custom = await _duplicate_batched(_dict(data, "custom", false))
		spawned = await _duplicate_batched(_dict(data, "spawned", false))
	else:
		flags = _dict(data, "flags")
		respawn = _clean_respawn(_dict(data, "respawn"))
		custom = _dict(data, "custom")
		spawned = _dict(data, "spawned")
	# Lite has no world persistence: a Full save's world_state
	# section is ignored (plain states/spawned above still load),
	# and the live section stays the empty envelope form.
	world_state = {"version": 2, "current_region": "", "entities": {}, "regions": {}, "relationships": {}, "tombstones": {}}
	playtime = float(data.get("playtime", 0.0))
	if not is_finite(playtime) or playtime < 0.0:
		playtime = 0.0
	var err: Error = OK
	if change_scene:
		err = get_tree().change_scene_to_file(str(data.get("scene", "")))
	if err != OK:
		logger.error("load", "Could not open saved scene '%s' for slot %d (error %d: %s). Check that the scene exists, is included in the project, and can be instantiated." % [str(data.get("scene", "")), slot, err, error_string(err)])
		var scene_restored: bool = await _rollback_load_state(previous_session, async_mode)
		if not scene_restored:
			logger.error("rollback", "scene transition failed for slot %d and the previous scene could not be restored." % slot)
		return _load_failed(slot, err, measurement, "saved scene transition failed" + ("; rollback failed" if not scene_restored else ""))
	await get_tree().process_frame
	await get_tree().process_frame
	if change_scene:
		# the new scene's persistent nodes must be
		# registered BEFORE build_world / world.restore() reads _registered.
		# The _process scene-change scan cannot be relied on here: the load
		# coroutine resumes on process_frame emission, before _process runs
		# the scan in the same frame, so on a slow frame both awaits are
		# consumed before any scan ran — _registered stays empty, the
		# restored nodes never get their data (fresh defaults), and the load
		# still reports OK. Scanning here is idempotent (register() ignores
		# nodes it already has), so a scan that already ran costs nothing.
		if async_mode:
			await _scan_persistent_tree_batched(get_tree().current_scene, _async_budget_usec)
		else:
			_scan_persistent_tree(get_tree().current_scene)
	stage_t0 = _stage("async_load" if async_mode else "load", "scene_scan", stage_t0)
	# snapshot the registered list now —
	# after the new scene was scanned — so the repair after world.restore
	# can re-register anything the restore (or a phase callback) dropped
	# by reparenting. Unioned with the rollback snapshot's pre-load list
	# at the repair call, so prepare-phase reparents are covered too.
	_compact_registrations()  # the repair list holds live nodes only
	var _registered_before_restore: Array = _registered.duplicate()
	if not await _run_load_phase_for_mode("build_world", {"slot": slot, "data": data, "scene": get_tree().current_scene}, async_mode):
		var build_restored: bool = await _rollback_load_state(previous_session, async_mode)
		if not build_restored:
			logger.error("rollback", "build_world failed for slot %d and the previous scene could not be restored." % slot)
		return _load_failed(slot, ERR_INVALID_DATA, measurement, "build_world load phase failed" + ("; rollback failed" if not build_restored else ""))
	stage_t0 = _stage("async_load" if async_mode else "load", "build_world", stage_t0)
	# Nodes that survive scene changes (e.g. under an autoload) need the loaded data re-applied.
	# chunked for async loads (same order, same _apply per node).
	await _apply_registered_batched(async_mode, batch_size)
	stage_t0 = _stage("async_load" if async_mode else "load", "apply", stage_t0)
	_compact_registrations()
	if async_mode:
		await _repair_reparented_registrations_batched(previous_session.get("registered", []))
		await _repair_reparented_registrations_batched(_registered_before_restore)
	else:
		_repair_reparented_registrations(previous_session.get("registered", []))
		_repair_reparented_registrations(_registered_before_restore)
	stage_t0 = _stage("async_load" if async_mode else "load", "repair_registrations", stage_t0)
	# Restore spawned objects only now, after world.restore() replaced
	# the pre-load tombstones with the saved ones: an entity that was alive in
	# the file must come back even if the player killed it after saving. This
	# call also covers load_game(slot, false), where no scene change ever
	# triggers scene_ready() / _restore_spawned().
	if async_mode:
		await _restore_spawned_batched(get_tree().current_scene, true, batch_size)
	else:
		_restore_spawned(get_tree().current_scene)
	stage_t0 = _stage("async_load" if async_mode else "load", "spawned_restore", stage_t0)
	if not await _run_load_phase_for_mode("restore_data", {"slot": slot, "data": data}, async_mode):
		var restore_restored: bool = await _rollback_load_state(previous_session, async_mode)
		if not restore_restored:
			logger.error("rollback", "restore_data failed for slot %d and the previous scene could not be restored." % slot)
		return _load_failed(slot, ERR_INVALID_DATA, measurement, "restore_data load phase failed" + ("; rollback failed" if not restore_restored else ""))
	if not await _run_load_phase_for_mode("resolve_references", {"slot": slot, "data": data, "world": null}, async_mode):
		var refs_restored: bool = await _rollback_load_state(previous_session, async_mode)
		if not refs_restored:
			logger.error("rollback", "resolve_references failed for slot %d and the previous scene could not be restored." % slot)
		return _load_failed(slot, ERR_INVALID_DATA, measurement, "resolve_references load phase failed" + ("; rollback failed" if not refs_restored else ""))
	if not await _run_load_phase_for_mode("finalize", {"slot": slot, "data": data}, async_mode):
		var final_restored: bool = await _rollback_load_state(previous_session, async_mode)
		if not final_restored:
			logger.error("rollback", "finalize failed for slot %d and the previous scene could not be restored." % slot)
		return _load_failed(slot, ERR_INVALID_DATA, measurement, "finalize load phase failed" + ("; rollback failed" if not final_restored else ""))
	_commit_load_state(slot)
	# Publish only the loaded slot's history after commit. Discard tentative
	# cache mutations made by load callbacks and retain other slots' snapshot.
	if not (mig["applied"] as Array).is_empty():
		_emit_event("migration_applied", [mig["applied"]])
	_announce_checkpoint()
	if change_scene:
		# the new scene's nodes connect to `loaded` in _ready(); the
		# deferred scene change can still be settling when the phases
		# finish, so give it one more frame before announcing the load —
		# otherwise the new scene can miss the signal entirely.
		await get_tree().process_frame
	# stamp the loaded files BEFORE the loaded signal. A handler
	# may save again into the same slot; consume-on-load must delete
	# only the file that was loaded, never that newer save (the old
	# code drained the handler's queued write in _delete_slot_internal
	# and then deleted the fresh file). Primary + delta sidecar: a
	# delta-strategy save rewrites only the sidecar.
	var consume_stamp := ""
	if bool(_setting("consume_on_load", false)):
		consume_stamp = _file_stamp(_slot_path(slot))
	_emit_event("loaded", [slot])
	# Roguelike "save and quit": a save can be loaded only once.
	if consume_stamp != "":
		storage.wait_writes()  # let a handler's queued save land, then compare
		var now_stamp := _file_stamp(_slot_path(slot))
		if now_stamp == consume_stamp and consume_stamp != "":
			var consume_err := _delete_slot_internal(slot, false)
			if consume_err != OK:
				logger.error("load", "consume_on_load: slot %d was loaded but could not be deleted (error %d); it can be loaded again" % [slot, consume_err])
				var consume_op := "async_load" if async_mode else "load"
				_retire_snapshot_sections(previous_session, consume_op)
				_queue_graveyard(_registered_before_restore, consume_op)
				for dead_key in ["flags", "respawn", "custom", "spawned", "extra"]:
					_queue_graveyard(data.get(dead_key), consume_op)
				return consume_err
		else:
			logger.info("load", "consume_on_load: slot %d changed after the loaded signal; the newer save was kept." % slot)
	# retire the rollback snapshot and the transaction's dead
	# sections instead of freeing them in the return frame (the
	# snapshot alone is several 50k chunk lists + node lists).
	# states/world_state were MOVED into the live session and are
	# never retired; the small sections were deep-copied out of
	# `data`, so their originals are dead.
	var load_op := "async_load" if async_mode else "load"
	_retire_snapshot_sections(previous_session, load_op)
	_queue_graveyard(_registered_before_restore, load_op)
	for dead_key in ["flags", "respawn", "custom", "spawned", "extra"]:
		_queue_graveyard(data.get(dead_key), load_op)
	return OK


func _load_failed(slot: int, result: Error, measurement: Dictionary, reason: String) -> Error:
	# The old session stands (rolled back or never touched): its
	# parked scheduled saves come back with it, re-stamped to the
	# live epoch. A failed load must not destroy a pending save.
	if scheduler != null and not _load_scheduler_snapshot.is_empty():
		scheduler.restore_pending(_load_scheduler_snapshot, _session_epoch)
	_load_scheduler_snapshot = {}
	# The paused staged capture belongs to the same restored
	# session: re-stamp its epoch (the load bumped it) or the worker
	# completion drops it as superseded by a session that never was.
	if not _staged_autosave.is_empty():
		_staged_autosave["epoch"] = _session_epoch
		var staged_job: Variant = _staged_autosave.get("job")
		if typeof(staged_job) == TYPE_DICTIONARY:
			(staged_job as Dictionary)["epoch"] = _session_epoch
		var staged_rollback: Variant = _staged_autosave.get("rollback")
		if typeof(staged_rollback) == TYPE_DICTIONARY:
			(staged_rollback as Dictionary)["epoch"] = _session_epoch
	_loading = false  # every failure path clears the transaction guard
	measurement["reason"] = reason
	# A failed load is an observable outcome, not a silent return: the
	# README-CSHARP contract says loads "report through the Loaded /
	# SaveFailed signals", and C# LoadGame/ContinueGame are fire-and-forget
	# void, so without this a C# caller has no way at all to see a failed
	# load. Same two deliveries as _emit_event("save_failed", ...), with a
	# load-specific log line (that one's text says "Saving ... failed").
	if logger != null:
		logger.error("load", "Loading slot %d failed (error %d: %s): %s." % [slot, result, error_string(result), reason])
	events.emit("save_failed", [slot, result])
	save_failed.emit(slot, result)
	return result


func _is_world_restore_node(node: Node, saved_world: Dictionary) -> bool:
	return false


## Snapshot of everything a failed load is allowed to touch. A load is TENTATIVE
## until `_commit_load_state()` runs; the only operations permitted before that
## point are: the scene change itself, staged data assignment to manager
## variables, `world.restore()`, `_apply()` / `_load_data()` on live nodes and
## the load-pipeline phases. Nothing user-visible (signals, events, session or
## slot state) may change before the finalize phase passes.
## taken LAZILY just before the prepare phase (see
## `_load_game_transaction()`), not at load start — every rollback call site
## is at/after prepare, so no guarantee changes.
## slimming this
## snapshot to hold replaced containers shallowly is UNSAFE, and the audit
## below is why. The snapshot is taken BEFORE the prepare phase, while the
## live containers below are still the PRE-load ones — and load-phase
## callbacks are arbitrary game code that runs before the wholesale
## replacement and mutates those live containers IN PLACE:
## * set_flag() writes flags[flag] in place (save_manager.gd:801);
## set_custom() writes custom[key] in place (:1602); a prepare step
## calling either corrupts a shallow snapshot of flags/custom.
## * Callbacks can also write the public vars directly — the rollback
## suite's own _inject_failed_load_mutations() (tests/run_tests.gd:1311)
## does exactly this in EVERY phase including prepare:
## flags["loaded_marker"], states["leaked_state"], custom["baseline"],
## spawned["leaked_spawn_record"], and NESTED world mutations
## (world.entities[uuid]["region"], world.regions[...],
## world.relationships[...], entity_registry.tombstones[...]) plus live
## node values. A shallow top-level copy shares every nested record,
## so there is no "deep-copy only the mutated parts" without knowing in
## advance what a callback will touch — which is unknowable.
## * world.restore() itself clears eight world-internal dictionaries IN
## PLACE (live_instances, fingerprints, pending_data, needs_capture,
## explicit_dirty, _explicit_dirty_serial, dirty_entities,
## dirty_regions): a shallow world snapshot would be emptied by the
## restore it is supposed to roll back.
## * _capture_load_state() itself refreshes `states` from live nodes in
## place just before snapshotting, and prepare steps await frames
## (_loading is true throughout, so _process/autosave paths stay
## quiescent mid-prepare, but prepare callbacks themselves can still
## mutate live containers in place).
## The rollback tests prove the deep copies are load-bearing: with shallow
## snapshots they fail. Do NOT slim this function without first changing
## the load-phase contract (e.g. freezing manager state during prepare, or
## running prepare callbacks against copies). The retained memory is RSS
## high-water, not a live leak.
## the snapshot still
## holds the same deep values, but the big pure-data sections are stored
## as `var_to_bytes` blobs instead of live deep copies
## (`_snapshot_compact`), decoded only on the rollback path
## (`_snapshot_dict`). A 100k-entity section is ~33 MB of bytes where the
## deep copy held ~1 GiB of live Variants, so the load's transient peak
## drops by roughly the snapshot's size — while rollback semantics are
## unchanged: the bytes decode to exactly the deep-copied values. The one
## thing bytes cannot hold exactly is an Object / Callable / Signal / RID
## (probes: `var_to_bytes` round-trips objects as DIFFERENT instances),
## so `_snapshot_compact` pre-scans for those and falls back to the deep
## copy for any section that holds one. Rollback behaviour is therefore
## byte-identical to before for every section, compact or not.
func _snapshot_has_unsafe_value(root: Variant) -> bool:
	# Iterative scan (probe5: ~0.33 s per 20k bench-shaped entries):
	# any key or value that is an Object, Callable, Signal or RID makes
	# the section unsafe for byte storage. Everything else `var_to_bytes`
	# round-trips exactly (incl. StringName, NodePath, Vector3, Color,
	# Packed*Array). Container keys are pushed and scanned too.
	var stack: Array = [root]
	while not stack.is_empty():
		var v: Variant = stack.pop_back()
		var t := typeof(v)
		if t == TYPE_DICTIONARY:
			var d := v as Dictionary
			for k in d:
				var kt := typeof(k)
				if kt == TYPE_DICTIONARY or kt == TYPE_ARRAY:
					stack.append(k)
				elif kt == TYPE_OBJECT or kt == TYPE_CALLABLE or kt == TYPE_SIGNAL or kt == TYPE_RID:
					return true
				var val: Variant = d[k]
				var vt := typeof(val)
				if vt == TYPE_DICTIONARY or vt == TYPE_ARRAY:
					stack.append(val)
				elif vt == TYPE_OBJECT or vt == TYPE_CALLABLE or vt == TYPE_SIGNAL or vt == TYPE_RID:
					return true
		elif t == TYPE_ARRAY:
			for e in (v as Array):
				var et := typeof(e)
				if et == TYPE_DICTIONARY or et == TYPE_ARRAY:
					stack.append(e)
				elif et == TYPE_OBJECT or et == TYPE_CALLABLE or et == TYPE_SIGNAL or et == TYPE_RID:
					return true
		elif t == TYPE_OBJECT or t == TYPE_CALLABLE or t == TYPE_SIGNAL or t == TYPE_RID:
			return true
	return false


## Store one snapshot section COMPACTLY when it is safe to do so: the
## `var_to_bytes` form of a 100k-entity section is ~33 MB where the deep
## copy it replaces holds ~1 GiB of live Variants (probe:
## the var-to-bytes probe). Scan + encode cost ~0.5 s per
## 20k entries against ~0.4 s for the deep copy (probe4/probe5), so a
## 100k load pays roughly +2 s for ~1 GiB less transient peak. Measured
## at 20k in the full bench: the compact
## snapshot is 54.9 MB of bytes (states 7.3 MB, world_state 12.7 MB,
## node_data 7.3 MB, world 27.6 MB) where the deep copy held the same
## data as live Variants; load high-water rep2 1151 -> 948 MiB (-18%),
## settled RSS after rep2 1151 -> 796 MiB (-31%), and the rep1->rep2
## jump shrinks (+266 MiB -> +113 MiB) but is NOT eliminated — the rest
## is the decode transient, not the snapshot. The bench's capture_ms
## (14.9 s before, 38.1 s after at 20k) is contention-inflated ~10x by
## 8+ concurrent Godot processes and is NOT a clean algorithm cost;
## use the probe numbers above for the cost estimate. A section
## holding an Object / Callable / Signal / RID falls back to the deep
## copy, so its rollback behaviour is unchanged.
func _snapshot_compact(value: Dictionary) -> Variant:
	if _snapshot_has_unsafe_value(value):
		# Resources detach too — duplicate(true) shares them,
		# so a live Resource mutated after capture corrupted the
		# rollback snapshot. Other Objects still share.
		return SaveSerializer.duplicate_with_resources(value)
	return var_to_bytes(value)


## _snapshot_has_unsafe_value spread across frames under the
## shared capture deadline. One huge entry inside a section used
## to run the whole GDScript scan in one unit (the chunked
## compactor chunks by entry count, and a 1-entry section took
## the small-section shortcut whole). Same stack, same verdict;
## the stored form is unchanged — var_to_bytes / duplicate(true)
## remain the one C++ unit per chunk, like keys()/duplicate(false)
## elsewhere.
func _snapshot_has_unsafe_value_batched(root: Variant) -> bool:
	if _capture_deadline_usec <= 0:
		_capture_deadline_usec = Time.get_ticks_usec() + _async_budget_usec
	# Frame stack [value, next_index, keys]: small containers are
	# scanned inline (bounded pushes), a large container emits one
	# entry per work unit — entering it must not push all its
	# entries in one unit, which is exactly what the first version
	# of this scan did. Same verdict as _snapshot_has_unsafe_value.
	var stack: Array = [[root, -1, null]]
	var work := 0
	while not stack.is_empty():
		var frame: Array = stack[stack.size() - 1]
		var v: Variant = frame[0]
		var t := typeof(v)
		if int(frame[1]) == -1:
			if t == TYPE_OBJECT or t == TYPE_CALLABLE or t == TYPE_SIGNAL or t == TYPE_RID:
				return true
			if t == TYPE_DICTIONARY:
				var d := v as Dictionary
				if d.size() > 64:
					frame[2] = d.keys()
					frame[1] = 0
				else:
					stack.pop_back()
					for k in d:
						var kt := typeof(k)
						if kt == TYPE_DICTIONARY or kt == TYPE_ARRAY:
							stack.append([k, -1, null])
						elif kt == TYPE_OBJECT or kt == TYPE_CALLABLE or kt == TYPE_SIGNAL or kt == TYPE_RID:
							return true
						var val: Variant = d[k]
						var vt := typeof(val)
						if vt == TYPE_DICTIONARY or vt == TYPE_ARRAY:
							stack.append([val, -1, null])
						elif vt == TYPE_OBJECT or vt == TYPE_CALLABLE or vt == TYPE_SIGNAL or vt == TYPE_RID:
							return true
			elif t == TYPE_ARRAY:
				var arr := v as Array
				if arr.size() > 64:
					frame[1] = 0
				else:
					stack.pop_back()
					for e in arr:
						var et := typeof(e)
						if et == TYPE_DICTIONARY or et == TYPE_ARRAY:
							stack.append([e, -1, null])
						elif et == TYPE_OBJECT or et == TYPE_CALLABLE or et == TYPE_SIGNAL or et == TYPE_RID:
							return true
			else:
				stack.pop_back()
		else:
			var idx := int(frame[1])
			if t == TYPE_DICTIONARY:
				var keys: Array = frame[2]
				if idx < keys.size():
					frame[1] = idx + 1
					var k: Variant = keys[idx]
					var kt := typeof(k)
					if kt == TYPE_DICTIONARY or kt == TYPE_ARRAY:
						stack.append([k, -1, null])
					elif kt == TYPE_OBJECT or kt == TYPE_CALLABLE or kt == TYPE_SIGNAL or kt == TYPE_RID:
						return true
					var d := v as Dictionary
					if d.has(k):
						var val: Variant = d[k]
						var vt := typeof(val)
						if vt == TYPE_DICTIONARY or vt == TYPE_ARRAY:
							stack.append([val, -1, null])
						elif vt == TYPE_OBJECT or vt == TYPE_CALLABLE or vt == TYPE_SIGNAL or vt == TYPE_RID:
							return true
				else:
					stack.pop_back()
			else:
				var arr := v as Array
				if idx < arr.size():
					frame[1] = idx + 1
					var e: Variant = arr[idx]
					var et := typeof(e)
					if et == TYPE_DICTIONARY or et == TYPE_ARRAY:
						stack.append([e, -1, null])
					elif et == TYPE_OBJECT or et == TYPE_CALLABLE or et == TYPE_SIGNAL or et == TYPE_RID:
						return true
				else:
					stack.pop_back()
		work += 1
		if work >= 64:
			work = 0
			if Time.get_ticks_usec() >= _capture_deadline_usec and not stack.is_empty():
				await _async_yield_frame()
				_capture_deadline_usec = Time.get_ticks_usec() + _async_budget_usec
	return false


## Async twin of _snapshot_compact(): stepped unsafe scan, same
## stored form (bytes, or the deep-copy fallback when unsafe).
func _snapshot_compact_batched(value: Dictionary) -> Variant:
	if await _snapshot_has_unsafe_value_batched(value):
		# sliced Resource-detaching copy (see _snapshot_compact);
		# one duplicate(true) here also spiked on huge unsafe sections.
		return await _duplicate_batched(value, true)
	return var_to_bytes(value)


## Decode one compact snapshot field back into a Dictionary: a byte blob
## decodes to a fresh Dictionary (no aliasing with the stored bytes); a
## plain Dictionary (the unsafe-value fallback) is deep-copied with
## Resources detached .
## A value of any other shape means
## the snapshot itself is corrupt, which `_snapshot_compact` cannot
## produce — log it and return an empty Dictionary rather than crashing
## the rollback.
func _snapshot_dict(value: Variant) -> Dictionary:
	if value is Array:
		# Chunked compact form (async capture): reassemble the entry
		# chunks. A plain Array can only be this form — snapshot
		# sections themselves are always Dictionaries.
		var merged := {}
		for chunk in value:
			var part := _snapshot_dict(chunk)
			for k in part:
				merged[k] = part[k]
		return merged
	if value is PackedByteArray:
		var decoded: Variant = bytes_to_var(value)
		if decoded is Dictionary:
			return decoded
		logger.error("snapshot", "compact rollback snapshot did not decode to a Dictionary; treating the section as empty")
		return {}
	if value is Dictionary:
		return SaveSerializer.duplicate_with_resources(value)
	logger.error("snapshot", "rollback snapshot section has unexpected type %s; treating the section as empty" % str(typeof(value)))
	return {}


## _snapshot_dict spread across frames for the async
## rollback. The chunk merge was one GDScript unit per section
## (50k inserts), and the manager/world applies stacked several
## sections in one frame, so a failed async load spiked on
## rollback. Same reassembly, same fresh-copy semantics (a
## Dictionary chunk deep-copies, sliced when large; a byte chunk
## decodes fresh); only the merge yields under the async budget.
func _snapshot_dict_batched(value: Variant) -> Dictionary:
	if value is Array:
		var merged := {}
		var deadline := Time.get_ticks_usec() + _async_budget_usec
		var done := 0
		for chunk in value:
			var part := await _snapshot_dict_batched(chunk)
			for k in part:
				merged[k] = part[k]
				done += 1
				if (done & 255) == 0 and Time.get_ticks_usec() >= deadline:
					await _async_yield_frame()
					deadline = Time.get_ticks_usec() + _async_budget_usec
		return merged
	if value is PackedByteArray:
		var decoded: Variant = bytes_to_var(value)
		if decoded is Dictionary:
			return decoded
		logger.error("snapshot", "compact rollback snapshot did not decode to a Dictionary; treating the section as empty")
		return {}
	if value is Dictionary:
		return await _duplicate_batched(value, true)
	logger.error("snapshot", "rollback snapshot section has unexpected type %s; treating the section as empty" % str(typeof(value)))
	return {}


## queue every large container inside a rollback snapshot for
## spread freeing (chunk lists, __ss_sections, node lists).
func _retire_snapshot_sections(snapshot: Dictionary, op: String) -> void:
	for key in snapshot:
		var value: Variant = snapshot[key]
		if typeof(value) == TYPE_DICTIONARY and (value as Dictionary).has("__ss_sections"):
			var sections: Dictionary = value["__ss_sections"]
			for section_key in sections:
				_queue_graveyard(sections[section_key], op)
			_queue_graveyard(sections, op)
		elif typeof(value) == TYPE_DICTIONARY:
			for section_key in value:
				_queue_graveyard((value as Dictionary)[section_key], op)
			_queue_graveyard(value, op)
		else:
			_queue_graveyard(value, op)


func _capture_load_state() -> Dictionary:
	# Refresh `states` with the live node data so a rollback can re-apply it to
	# scene nodes recreated by `change_scene_to_file()` through `_apply()`.
	# ONE pass, not two: calling `_save_data()` once here and once again
	# inside `_capture_registered_data()` (which built the snapshot's
	# `node_data`), and `key_for()` twice per node in each pass (check +
	# use), would do the work twice. One `_save_data()` call feeds BOTH
	# `states` and `node_data`, and `key_for()` runs once per node. The two
	# sections hold the same per-node values for every REGISTERED node, but
	# they are compacted separately: `states` may carry keys no registered
	# node owns (synthetic / stale keys), while `node_data` is exactly the
	# registered capture — sharing one blob changed node_data's meaning and
	# broke the rollback comparison against `_capture_registered_data()`
	# (Dec 2026 fix; the rollback itself had been correct). Either way the
	# snapshot holds no live alias into `states`: this function is
	# synchronous (no awaits, no game code runs between the loop and the
	# compactions below), and `_snapshot_compact()` either freezes the
	# section into bytes immediately (safe path) or deep-copies it
	# (unsafe-value fallback). One shared pass feeds both sections
	# instead of two.
	_compact_registrations()  # the rollback snapshot holds live nodes only
	var node_data := {}
	for n in _registered:
		if is_instance_valid(n) and n.is_inside_tree() and n.has_method("_save_data"):
			var cap_key := key_for(n)
			if cap_key != "":
				var cap_data: Dictionary = n._save_data()
				states[cap_key] = cap_data
				node_data[cap_key] = cap_data
	# `node_data` is compacted SEPARATELY from `states` on purpose, even
	# though both hold the same per-node values for every registered node:
	# `states` also carries keys that belong to NO currently registered
	# node (synthetic keys a game writes directly, stale keys from nodes
	# that left the tree), and `node_data` is defined as exactly the live
	# registered capture — the rollback check compares it against
	# `_capture_registered_data()`, and the v1-perf suite pins the same
	# equality. Sharing the states blob made node_data carry those extra
	# keys, so the comparison failed even though the rollback itself had
	# restored every live node correctly (_apply_captured_node_data only
	# reads registered keys). The one-pass saving is kept: one
	# `_save_data()` call still feeds both sections. What is given back is
	# only the second `_snapshot_compact` scan + encode (one duplicate
	# blob) — the snapshot's meaning beats that saving.
	var states_compact: Variant = _snapshot_compact(states)
	return {
		"slot": current_slot,
		"active": session_active,
		"playtime": playtime,
		"flags": _snapshot_compact(flags),
		"states": states_compact,
		"respawn": _snapshot_compact(respawn),
		"custom": _snapshot_compact(custom),
		"spawned": _snapshot_compact(spawned),
		"world_state": _snapshot_compact(world_state),
		"summary": slot_summary,
		"scene": get_tree().current_scene.scene_file_path if get_tree().current_scene != null else "",
		"paused": get_tree().paused,
		"registered": _registered.duplicate(),
		"spawned_live": _spawned_live.duplicate(),
		"node_data": _snapshot_compact(node_data),
		"spawned_data": _snapshot_compact(_capture_spawned_data()),
		"world": {},
	}


## _snapshot_compact() spread across frames: entry chunks of 256, each
## unsafe-scanned + var_to_bytes-encoded (or deep-copied when unsafe)
## in its own slice. Returns the Array chunk form _snapshot_dict()
## reassembles. Small sections keep the single-blob form.
func _snapshot_compact_chunked(value: Dictionary) -> Variant:
	# the deadline is SHARED across every section of one capture
	# (_capture_deadline_usec, armed by _capture_load_state_batched).
	# armed a fresh deadline inside each section, so its
	# yield-if-spent check could never fire and sections stacked
	# chunk-on-chunk in one frame — capture_snapshot stayed the
	# async-load spike. The adaptive chunk size also persists
	# across sections instead of re-probing from 16 each time.
	if _capture_deadline_usec <= 0:
		_capture_deadline_usec = Time.get_ticks_usec() + _async_budget_usec
		_capture_chunk_size = 8
	if value.size() <= 64:
		if Time.get_ticks_usec() >= _capture_deadline_usec:
			await _async_yield_frame()
			_capture_deadline_usec = Time.get_ticks_usec() + _async_budget_usec
		return await _snapshot_compact_batched(value)
	if Time.get_ticks_usec() >= _capture_deadline_usec:
		await _async_yield_frame()
		_capture_deadline_usec = Time.get_ticks_usec() + _async_budget_usec
	var chunks: Array = []
	var keys: Array = value.keys()
	var i := 0
	while i < keys.size():
		if i > 0 and Time.get_ticks_usec() >= _capture_deadline_usec:
			await _async_yield_frame()
			_capture_deadline_usec = Time.get_ticks_usec() + _async_budget_usec
		var chunk := {}
		var end := mini(i + _capture_chunk_size, keys.size())
		while i < end:
			chunk[keys[i]] = value[keys[i]]
			i += 1
		var chunk_t0 := Time.get_ticks_usec()
		chunks.append(await _snapshot_compact_batched(chunk))
		var chunk_usec := maxi(1, Time.get_ticks_usec() - chunk_t0)
		var target_usec := maxi(400, _async_budget_usec / 4)
		# Steer toward ~budget/4 per chunk, growth capped at x2 so a
		# fast first chunk cannot jump straight to an oversized one.
		var steered := int(_capture_chunk_size * float(target_usec) / float(chunk_usec))
		_capture_chunk_size = clampi(steered, 4, mini(256, _capture_chunk_size * 2))
	_queue_graveyard(keys, "async_load")
	return chunks


## Async twin of _capture_load_state(): same snapshot, spread across
## frames. _loading is already true and save/autosave paths are
## blocked, but arbitrary gameplay mutation during the capture window
## can produce a mixed-time snapshot — keep gameplay quiescent behind
## the loading screen, as with the chunked restore itself.
func _capture_load_state_batched() -> Dictionary:
	_compact_registrations()  # the rollback snapshot holds live nodes only
	var node_data := {}
	_capture_deadline_usec = Time.get_ticks_usec() + _async_budget_usec
	_capture_chunk_size = 8
	var deadline := _capture_deadline_usec
	var done := 0
	for n in _registered:
		done += 1
		if is_instance_valid(n) and n.is_inside_tree() and n.has_method("_save_data"):
			var cap_key := key_for(n)
			if cap_key != "":
				var cap_data: Dictionary = n._save_data()
				states[cap_key] = cap_data
				node_data[cap_key] = cap_data
		if (done & 3) == 0 and Time.get_ticks_usec() >= deadline:
			_emit_async_progress("prepare", 0.1, "snapshot", done, _registered.size())
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
			_capture_deadline_usec = deadline
	var spawned_data := {}
	done = 0
	for n in _spawned_live:
		done += 1
		if is_instance_valid(n) and n.has_method("_save_data"):
			spawned_data[str(SaveIds.ensure_uid(n))] = n._save_data()
		if (done & 3) == 0 and Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
			_capture_deadline_usec = deadline
	# world_state has ~6 top-level keys, so the chunked compactor's
	# small-section shortcut compacted the WHOLE section (unsafe scan +
	# var_to_bytes over every entity) in one unit. Compact sub-sections
	# individually in the __ss_sections form _apply_manager_snapshot
	# already reassembles.
	var world_state_snapshot: Variant
	if typeof(world_state) == TYPE_DICTIONARY and not world_state.is_empty():
		var ws_sections := {}
		for key in world_state:
			var section: Variant = world_state[key]
			ws_sections[key] = await _snapshot_compact_chunked(section) \
				if typeof(section) == TYPE_DICTIONARY else section
		world_state_snapshot = {"__ss_sections": ws_sections}
	else:
		world_state_snapshot = await _snapshot_compact_chunked(world_state)
	var snapshot := {
		"slot": current_slot,
		"active": session_active,
		"playtime": playtime,
		"flags": await _snapshot_compact_chunked(flags),
		"states": await _snapshot_compact_chunked(states),
		"respawn": await _snapshot_compact_chunked(respawn),
		"custom": await _snapshot_compact_chunked(custom),
		"spawned": await _snapshot_compact_chunked(spawned),
		"world_state": world_state_snapshot,
		"summary": slot_summary,
		"scene": get_tree().current_scene.scene_file_path if get_tree().current_scene != null else "",
		"paused": get_tree().paused,
		"registered": _registered.duplicate(),
		"spawned_live": _spawned_live.duplicate(),
		"node_data": await _snapshot_compact_chunked(node_data),
		"spawned_data": await _snapshot_compact_chunked(spawned_data),
		"world": {},
	}
	# the capture locals (50k-entry node_data above all) retire
	# instead of freeing in the frame this returns to. Their values
	# are shared with `states`/the compact chunks, so erasing keys
	# here only drops this Dictionary's own references.
	_queue_graveyard(node_data, "async_load")
	_queue_graveyard(spawned_data, "async_load")
	_capture_deadline_usec = 0
	return snapshot


func _capture_registered_data() -> Dictionary:
	_compact_registrations()  # live nodes only (no inside-tree guard below)
	var captured := {}
	for n in _registered:
		if is_instance_valid(n) and n.has_method("_save_data"):
			# key_for() once per node, not twice (check + use).
			var reg_key := key_for(n)
			if reg_key != "":
				captured[reg_key] = n._save_data()
	return captured


func _capture_spawned_data() -> Dictionary:
	_compact_registrations()  # live nodes only (no inside-tree guard below)
	var captured := {}
	for n in _spawned_live:
		if is_instance_valid(n) and n.has_method("_save_data"):
			captured[str(SaveIds.ensure_uid(n))] = n._save_data()
	return captured


## NO deep copies here anymore. The returned
## Dictionary is passed straight to `_snapshot_compact()`, which either
## `var_to_bytes` it — a frozen serialization, so later mutations of the
## live dicts cannot affect the blob — or, when the deep unsafe-scan
## finds an Object / Callable / Signal / RID, deep-copies it (exactly the
## old behaviour). The `.duplicate(true)` calls rebuilt every
## world dict once per capture for nothing on the safe path: at 20k they
## are the capture peak's largest transient (load-only phase sampling:
## capture static_max 567 vs decode 483; the capture, not the decode,
## sets the load high-water). `var_to_bytes` and `duplicate(true)` never
## mutate their input, and the capture runs synchronously with no awaits,
## so nothing can mutate the live dicts mid-encode. The returned
## Dictionary itself is a transient view for `_snapshot_compact()` — it
## is freed right after, and only the blob (or the fallback copy) is
## kept as the snapshot. This is the one place the deep copy
## survives; every other section already
## passes its live dict straight to `_snapshot_compact()`.
func _capture_world_snapshot() -> Dictionary:
	return {}


func _restore_world_snapshot(snapshot: Variant) -> void:
	return


## async twin of _restore_world_snapshot() — same end state,
## each section reassembled spread across frames (see
## _snapshot_dict_batched). The sync path above is unchanged.
func _restore_world_snapshot_batched(snapshot: Variant) -> void:
	return


## Undo a failed load completely: manager variables, world manager internals,
## domain registries, live node data, node lists, the previous scene (awaited
## and verified) and the pause state. Returns true only when EVERY step,
## including scene verification, completed - a rollback is never reported as
## successful before it actually is. `_loading` stays true for the whole
## duration so exiting nodes are not snapshotted mid-restore.
func _rollback_load_state(previous: Dictionary, async_mode := false) -> bool:
	# The staged capture stays paused (_loading) and resumes against
	# the restored session; cancelling it here destroyed a pending
	# save of the very session the rollback brings back.
	_loading = true
	_compact_registrations()  # dead-marked nodes are not "added during the load"
	# 1) Manager variables - the single source of truth for the next save.
	# the async rollback reassembles sections and runs the
	# step-3 loops spread across frames; the sync rollback is the
	# same code with no yields (async_mode false never awaits here).
	if async_mode:
		await _apply_manager_snapshot_batched(previous)
	else:
		_apply_manager_snapshot(previous)
	# 2) World manager internal state - restored wholesale, never merged.
	if async_mode:
		await _restore_world_snapshot_batched(previous.get("world", {}))
	else:
		_restore_world_snapshot(previous.get("world", {}))
	# 3) Drop nodes that were added while the failed load ran (scene-change
	# scans, spawned restoration) and rebuild the previous node lists.
	# The "was it registered before?" probes below use temporary
	# Dictionary sets (O(1)) instead of `n in previous_registered` — a
	# linear scan per live node, i.e. O(N^2) at 100k.
	var rb_deadline := Time.get_ticks_usec() + _async_budget_usec
	var rb_done := 0
	var previous_registered: Array = previous.get("registered", [])
	var previous_registered_set := {}
	for prev in previous_registered:
		previous_registered_set[prev] = true
		rb_done += 1
		if async_mode and (rb_done & 255) == 0 and Time.get_ticks_usec() >= rb_deadline:
			await _async_yield_frame()
			rb_deadline = Time.get_ticks_usec() + _async_budget_usec
	var active_scene: Node = get_tree().current_scene
	for n in _registered:
		rb_done += 1
		if async_mode and (rb_done & 63) == 0 and Time.get_ticks_usec() >= rb_deadline:
			await _async_yield_frame()
			rb_deadline = Time.get_ticks_usec() + _async_budget_usec
		if previous_registered_set.has(n) or not is_instance_valid(n) or n.is_queued_for_deletion():
			continue
		# Scene-owned nodes are removed by the awaited scene restoration below.
		# Nodes registered outside that scene would otherwise survive as orphans.
		if active_scene == null or not active_scene.is_ancestor_of(n):
			n.queue_free()
	var kept_registered: Array = []
	for n in previous_registered:
		rb_done += 1
		if async_mode and (rb_done & 255) == 0 and Time.get_ticks_usec() >= rb_deadline:
			await _async_yield_frame()
			rb_deadline = Time.get_ticks_usec() + _async_budget_usec
		if is_instance_valid(n):
			kept_registered.append(n)
	_registered = kept_registered
	var previous_spawned: Array = previous.get("spawned_live", [])
	var previous_spawned_set := {}
	for prev in previous_spawned:
		previous_spawned_set[prev] = true
		rb_done += 1
		if async_mode and (rb_done & 255) == 0 and Time.get_ticks_usec() >= rb_deadline:
			await _async_yield_frame()
			rb_deadline = Time.get_ticks_usec() + _async_budget_usec
	for n in _spawned_live:
		rb_done += 1
		if async_mode and (rb_done & 63) == 0 and Time.get_ticks_usec() >= rb_deadline:
			await _async_yield_frame()
			rb_deadline = Time.get_ticks_usec() + _async_budget_usec
		if not previous_spawned_set.has(n) and is_instance_valid(n) and not n.is_queued_for_deletion():
			n.queue_free()
	var kept_spawned: Array = []
	for n in previous_spawned:
		rb_done += 1
		if async_mode and (rb_done & 255) == 0 and Time.get_ticks_usec() >= rb_deadline:
			await _async_yield_frame()
			rb_deadline = Time.get_ticks_usec() + _async_budget_usec
		if is_instance_valid(n) and not n.is_queued_for_deletion():
			kept_spawned.append(n)
	_spawned_live = kept_spawned
	if async_mode:
		await _rebuild_registration_sets_batched()
	else:
		_rebuild_registration_sets()
	# the rollback restores the _registered
	# LIST above, but a reparent during the failed load already consumed
	# the node's one-shot tree_exiting handler, so a later real exit
	# would never capture its final state. Re-arm it for every node
	# that survived the rollback in the tree.
	for _n in _registered:
		rb_done += 1
		if async_mode and (rb_done & 63) == 0 and Time.get_ticks_usec() >= rb_deadline:
			await _async_yield_frame()
			rb_deadline = Time.get_ticks_usec() + _async_budget_usec
		if is_instance_valid(_n) and _n.is_inside_tree():
			var _exit_call := Callable(self, "_on_node_exiting").bind(_n)
			if not _n.tree_exiting.is_connected(_exit_call):
				_n.tree_exiting.connect(_exit_call, CONNECT_ONE_SHOT)
	# 4) Undo mutations on live nodes that survive the rollback.
	if async_mode:
		await _apply_captured_node_data_batched(previous.get("node_data", {}), previous.get("spawned_data", {}))
	else:
		_apply_captured_node_data(previous.get("node_data", {}), previous.get("spawned_data", {}))
	# 5) Previous scene: restore, wait for it, then verify the result.
	var scene_ok := true
	var old_scene := str(previous.get("scene", ""))
	if old_scene != "" and (get_tree().current_scene == null or get_tree().current_scene.scene_file_path != old_scene):
		var err: Error = get_tree().change_scene_to_file(old_scene)
		if err != OK:
			logger.error("rollback", "could not restore the previous scene: " + old_scene)
			scene_ok = false
		else:
			await get_tree().process_frame
			await get_tree().process_frame
			var cur: Node = get_tree().current_scene
			if cur == null or cur.scene_file_path != old_scene:
				logger.error("rollback", "scene restoration was not confirmed: " + old_scene)
				scene_ok = false
			else:
				# Scene nodes were recreated: re-apply their captured data here
				# (autoload survivors) - recreated scene children get theirs via
				# the restored `states` + `_apply()` when they register.
				# scan explicitly first, for the same
				# reason as in _load_game_transaction — the _process scan can
				# lose the race with these awaits, and _apply below iterates
				# _registered, which holds only the freed old scene's nodes
				# until the new scene is scanned.
				if async_mode:
					await _scan_persistent_tree_batched(cur, ASYNC_LOAD_BUDGET_USEC)
					await _apply_captured_node_data_batched(previous.get("node_data", {}), previous.get("spawned_data", {}))
				else:
					_scan_persistent_tree(cur)
					_apply_captured_node_data(previous.get("node_data", {}), previous.get("spawned_data", {}))
	_loaded_scene = get_tree().current_scene
	# The previous scene was just rebuilt from its
	# .tscn, so its runtime-spawned nodes are gone; restore them from the
	# rolled-back `spawned` data. scene_ready() skips its deferred restore while
	# a load is in progress, so the rollback must do this explicitly. Registry
	# tombstones were already restored to the pre-load snapshot in step 2, so
	# entities alive before the failed load register cleanly; live survivors
	# are skipped by _restore_spawned itself.
	if scene_ok and _loaded_scene != null:
		if async_mode:
			await _restore_spawned_batched(_loaded_scene, true, ASYNC_LOAD_BATCH_SIZE)
		else:
			_restore_spawned(_loaded_scene)
	# 6) Pause state is restored last: nothing below depends on the tree.
	get_tree().paused = bool(previous.get("paused", false))
	_loading = false
	return scene_ok


func _apply_captured_node_data(node_data: Variant, spawned_data: Variant) -> void:
	_compact_registrations()  # never apply state to an exited node
	# node/spawned data may be compact byte blobs now. _snapshot_dict
	# decodes fresh on every call (the rollback calls this twice), so
	# each node's Dictionary is exclusively owned here — the old
	# per-node duplicate(true) rebuilt it a second time for nothing.
	node_data = _snapshot_dict(node_data)
	spawned_data = _snapshot_dict(spawned_data)
	for n in _registered:
		if is_instance_valid(n) and n.has_method("_load_data"):
			var key := key_for(n)
			if key != "" and node_data.has(key) and typeof(node_data[key]) == TYPE_DICTIONARY:
				n._load_data(node_data[key])
	for n in _spawned_live:
		if is_instance_valid(n) and n.has_method("_load_data"):
			var id := str(SaveIds.ensure_uid(n))
			if spawned_data.has(id) and typeof(spawned_data[id]) == TYPE_DICTIONARY:
				n._load_data(spawned_data[id])


## Batched twin for async-load rollback.
func _apply_captured_node_data_batched(node_data: Variant, spawned_data: Variant) -> void:
	_compact_registrations()  # never apply state to an exited node
	# reassembly spreads too (it was one merge unit per section
	# before the batched apply loop even started).
	node_data = await _snapshot_dict_batched(node_data)
	spawned_data = await _snapshot_dict_batched(spawned_data)
	var deadline := Time.get_ticks_usec() + _async_budget_usec
	var done := 0
	for n in _registered:
		done += 1
		if is_instance_valid(n) and n.has_method("_load_data"):
			var key := key_for(n)
			if key != "" and node_data.has(key) and typeof(node_data[key]) == TYPE_DICTIONARY:
				n._load_data(node_data[key])
		if (done & 7) == 0 and Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec
	done = 0
	for n in _spawned_live:
		done += 1
		if is_instance_valid(n) and n.has_method("_load_data"):
			var id := str(SaveIds.ensure_uid(n))
			if spawned_data.has(id) and typeof(spawned_data[id]) == TYPE_DICTIONARY:
				n._load_data(spawned_data[id])
		if (done & 7) == 0 and Time.get_ticks_usec() >= deadline:
			await _async_yield_frame()
			deadline = Time.get_ticks_usec() + _async_budget_usec


## Commit point of load_game. Until this runs the load is tentative (see
## `_capture_load_state()`); from here on the load is official: `_loading` is
## cleared, the staged domain state is swapped in and the slot/session is
## published. This is the ONLY place a load may mutate session state.
func _commit_load_state(slot: int) -> void:
	# The load is the session boundary, settled here rather than at
	# the start: the parked pre-load scheduled saves are discarded
	# and the paused staged capture is cancelled, both before
	# _loading clears so neither can fire into the loaded session.
	_load_scheduler_snapshot = {}
	_cancel_staged_autosave("a load superseded it")
	_loading = false
	current_slot = slot
	session_active = true
	_loaded_scene = get_tree().current_scene


func continue_game() -> Error:
	var slot := get_last_slot()
	if slot < 0:
		return ERR_FILE_NOT_FOUND
	return await load_game(slot)


## Game over / run finished (roguelike): removes the save of the slot being played.
## the optional `reason` is only logged ("died", "victory", ...).
func end_run(reason := "") -> Error:
	# No live slot = nothing was deleted; reporting OK fired
	# SaveAction's `succeeded` in the void (on_player_death already
	# returns ERR_UNAVAILABLE for the same state).
	if current_slot < 1:
		# Nothing to delete and no run to end: ending the session
		# here also cleared every pending scheduled save while
		# reporting ERR_UNAVAILABLE — a failed call destroying
		# pending work. Leave session and queue exactly as they are.
		return ERR_UNAVAILABLE
	var slot := current_slot
	var err := delete_slot(slot)
	if err != OK:
		# The save is still there, so the run is not over: keep the
		# live slot/session (delete_slot restored them) so the game
		# can retry end_run() once the delete can succeed. Ending the
		# session here orphaned the save with no way back to it.
		logger.error("run", "run could not end: slot %d could not be deleted (error %d); the save and session are kept so end_run() can be retried" % [slot, err])
		return err
	current_slot = -1
	if reason != "":
		logger.info("run", "run ended: " + reason)
	end_session()
	return err


## "Try again" after dying: loads the last save of the slot being played.
func reload_last_save() -> Error:
	if current_slot < 1:
		return ERR_UNCONFIGURED
	return await load_game(current_slot)


## Ends the current session (nothing is saved or deleted) and emits `session_ended`.
## Take the player back to your own menu in a handler for that signal.
func end_session() -> void:
	if scheduler != null:
		scheduler.clear()  # a pending scheduled save must not resurrect this session
	# ending the session invalidates
	# every save queued under it — a background write finishing afterwards
	# must not re-activate the session (see _session_epoch).
	_bump_session_epoch()
	session_active = false
	# the loaded-scene marker belongs to
	# the session that just ended (see _reset_session()).
	_loaded_scene = null
	get_tree().paused = false
	_emit_event("session_ended")


# ====================== Ready-made game modes ======================
#
# Ironman: the save is deleted when the player dies (call on_player_death()
# from your death handler). New Game+: a new run that keeps selected flags
# from a finished save (or from the live session). Roguelike: start a run
# with start_roguelike_run() and finish it with end_run(), which already
# deleted the run's save. None of these modes is on by default.

## True when Ironman is on (Project Settings > Savestead > ironman_mode).
func is_ironman() -> bool:
	return false


func set_ironman_mode(enabled: bool) -> void:
	push_error("Savestead Lite: Ironman mode is a Full-edition feature.")
	return


## Start a run in Ironman mode: new_game() plus ironman_mode on.
func start_ironman_run(slot: int) -> Error:
	# LITE EDITION: difficulty run modes are a Full-edition feature.
	# (Ironman deletes the save on death — a one-slot Lite game would have
	# nothing left to play with. Plain new_game() still works in Lite.)
	push_error("Savestead Lite: Ironman runs are a Full-edition feature.")
	return ERR_UNAUTHORIZED


## The player died. In Ironman mode the current slot is deleted and the
## session ends (delete_slot ends the session for the live slot). Outside
## Ironman mode this only ends the session — call reload_last_save() for a
## "try again" instead. Returns OK when a slot was deleted, ERR_UNAVAILABLE
## when there was no live slot to delete (Ironman) or Ironman was off.
func on_player_death() -> Error:
	logger.info("run", "on_player_death() called: the save is kept; use reload_last_save() for 'try again'.")
	end_session()
	return ERR_UNAVAILABLE


## Start a New Game+ run in `slot`, keeping the listed flags. The kept
## values come from `from_slot` (a finished save) when given, otherwise
## from the live session's flags (call it right after finishing the game).
## When `keep_flags` is empty, the ngp_keep_flags setting is used. Kept
## flags are written into the new session AND into global.sav (so they
## survive across profiles/runs); everything else starts fresh.
## Example: SaveManager.start_new_game_plus(2, ["double_jump", "true_ending"], 1)
func start_new_game_plus(slot: int, keep_flags: PackedStringArray = [], from_slot: int = -1) -> Error:
	# LITE EDITION: New Game+ is a Full-edition feature.
	push_error("Savestead Lite: New Game+ is a Full-edition feature.")
	return ERR_UNAUTHORIZED


## Start a roguelike run: a plain new_game() in `slot`. The run ends with
## end_run() (already), which deletes the run's save — death (or
## victory) is permanent. No extra state is kept between runs except
## global.sav (unlocks etc.).
func start_roguelike_run(slot: int) -> Error:
	# LITE EDITION: roguelike runs are a Full-edition feature.
	push_error("Savestead Lite: roguelike runs are a Full-edition feature.")
	return ERR_UNAUTHORIZED


# ====================== Migration preview ======================

## Preview what loading `slot` would migrate, WITHOUT touching the file:
## {"ok", "before", "after", "applied", "changed", "changes"}. The editor
## panel UI for this is a separate worker's job; this is the API it calls.
func preview_migration(slot: int) -> Dictionary:
	if _keys_block("Migration preview"):
		return {"ok": false, "before": {}, "after": {}, "applied": [], "changed": false, "changes": ["save protection is ON but its keys are missing"]}
	if not _valid_slot(slot):
		return {"ok": false, "before": {}, "after": {}, "applied": [], "changed": false, "changes": ["invalid slot %d" % slot]}
	var data := _read_save_file(_slot_path(slot))
	if data.is_empty():
		return {"ok": false, "before": {}, "after": {}, "applied": [], "changed": false, "changes": ["slot %d could not be read" % slot]}
	return dry_run_migration(SaveSerializer.decode(data))


## Dry-run the registered migrations on a COPY of `data` and report
## before/after. The input is never modified and no file is touched.
func dry_run_migration(data: Dictionary) -> Dictionary:
	return _migrator.dry_run(data)


## Alias of dry_run_migration() under the name the editor panel calls
##. The result also carries the migrated copy under the "data" key —
## the shape SaveMigrator.run() returns and the panel reads
## (result["data"] + result["applied"]) — alongside dry_run()'s own
## "after" key, so both callers get what they expect.
func run_migration_dry_run(data: Dictionary) -> Dictionary:
	var result: Dictionary = _migrator.dry_run(data)
	result["data"] = result.get("after", {})
	return result


func _make_respawn(scene_path: String, position: Variant, data: Dictionary = {}) -> Dictionary:
	var r := {"scene": scene_path}
	if position != null:
		r["position"] = position
	if not data.is_empty():
		r["data"] = data.duplicate(true)
	return r


## Plain data only (numbers, text, bools, vectors, colors, arrays, dictionaries); never objects.
func _respawn_data_ok(data: Dictionary) -> bool:
	# bounded cap check (see SaveValidator.respawn_data_within_cap)
	# — never stringify a huge respawn Dictionary just to refuse it.
	return SaveValidator.respawn_data_within_cap(data) and bool(SaveSerializer.encode_checked(data).get("ok", false))


func _announce_checkpoint() -> void:
	if respawn.is_empty() or not (respawn.has("position") or respawn.has("data")):
		return
	var data: Dictionary = respawn.get("data", {}) if typeof(respawn.get("data", {})) == TYPE_DICTIONARY else {}
	_emit_event("checkpoint_restored", [respawn.get("position", null), data])


# ====================== Reading/writing save files (via storage) ======================

func _build_save_data(p_slot: int, scene_path: String, extra: Dictionary) -> RefCounted:
	var d = SaveData.create(p_slot, scene_path)
	# Record the UTC bias in force at save time (minutes from
	# UTC, as Time.get_time_zone_from_system() reports it), next to the
	# timestamp. Local display can then use the bias that applied when the
	# save was made instead of the system's CURRENT bias, which is an hour
	# off for any save made across a DST change. Old saves have no field —
	# see format_date() / _build_info() for the legacy fallback.
	d.data["utc_bias_minutes"] = int(Time.get_time_zone_from_system().get("bias", 0))
	d.data["playtime"] = playtime
	d.data["completion"] = _completion()
	d.data["respawn"] = respawn
	d.data["flags"] = flags
	d.data["states"] = states
	d.data["custom"] = custom
	d.data["spawned"] = spawned
	d.data["world_state"] = world_state
	d.data["extra"] = extra
	d.data["summary"] = _render_summary(scene_path)
	d.set_profile(profiles.get_active_id())
	d.set_slot_index(p_slot)
	return d




## How the slot on disk relates to another copy of it (a file you got from cloud sync, a backup...).
## Returns "same", "a_newer" (this device is ahead), "b_newer" (the other copy is ahead),
## "diverged" (both changed: a real conflict) or "unknown" (an older save without history).
## Emits `sync_conflict` when diverged.
## the bridge found a remote copy that conflicts with
## the local one. "diverged"/"unknown" are forwarded to the sync-conflict
## UI: the remote copy is staged to a file and the existing sync_conflict
## signal fires, so the game's UI can call resolve_sync_conflict(slot, path,
## "theirs") exactly as for a folder-sync conflict. "a_newer" is
## informational — the bridge already healed it by re-uploading the local
## copy, so the UI hears nothing about it.
func _on_steam_sync_conflict(path: String, verdict: String) -> void:
	push_error("Savestead Lite: Steam Cloud sync is a Full-edition feature.")
	return


## The slot number a save path belongs to, or -1 when the path is not a
## numbered slot file (a thumbnail, global.sav, or a file the storage does
## not list). Matches by path against the discovered slots.
func _slot_for_path(path: String) -> int:
	for id in storage.get_slot_ids():
		if storage.slot_path(id) == path:
			return id
	return -1


func compare_slot_with_file(slot: int, other_path: String) -> String:
	push_error("Savestead Lite: cloud-sync comparison is a Full-edition feature.")
	return "unknown"


## Settle a conflict. keep = "mine" (keep this device's save), "theirs" (replace it with the other copy).
## Either way the result remembers both histories, so the conflict does not come back.
## The replaced save is backed up first. Returns an Error code.
## Manual cloud sync on demand. LITE EDITION: refused, like
## resolve_sync_conflict() below — cloud sync is a Full-edition feature.
## The automatic load-path sync still runs (a load must not ignore a
## newer cloud copy); only the manual API is Lite-refused.
func sync_slot(slot: int) -> Error:
	if _keys_block("Sync"):
		return ERR_UNCONFIGURED
	# LITE EDITION: cloud sync is a Full-edition feature. Refusing
	# changes no file, so no scheduled save is cancelled here.
	push_error("Savestead Lite: cloud sync is a Full-edition feature.")
	return ERR_UNAUTHORIZED


func resolve_sync_conflict(slot: int, other_path: String, keep: String) -> Error:
	# LITE EDITION: cloud-sync conflict resolution is a Full-edition feature.
	# Refuse before touching any file: no save is ever overwritten by Lite
	# conflict handling.
	push_error("Savestead Lite: cloud-sync conflict resolution is a Full-edition feature.")
	return ERR_UNAUTHORIZED


func _write_slot_sync(slot: int, d) -> Error:
	# a copied save kept the SOURCE slot_index/profile in its
	# envelope; restamp to the destination it now lives in.
	if d.has_method("set_slot_index"):
		d.set_slot_index(slot)
	if d.has_method("set_profile") and profiles != null:
		d.set_profile(profiles.get_active_id())
	var encode_result := SaveSerializer.encode_checked(d.to_dictionary())
	if not bool(encode_result.get("ok", false)) or typeof(encode_result.get("value")) != TYPE_DICTIONARY:
		return ERR_INVALID_DATA
	var encoded: Dictionary = encode_result["value"]
	var validation_err := _validate_before_save(encoded, slot)
	if validation_err != OK:
		return validation_err
	var err: Error = storage.write(_slot_path(slot), encoded)
	if err == OK:
		# Destination replaced: caches describing the old save
		# (above all the autosave fingerprint) must not survive
		# a verify failure.
		_invalidate_slot_caches(slot)
		if not storage.verify(_slot_path(slot)):
			return ERR_FILE_CORRUPT
	return err

func _validate_before_save(data: Dictionary, slot: int) -> Error:
	# Validation is always on (not a setting): writing unvalidated
	# data only ever deferred the failure to load time.
	# Built-in checks with the entity-UUID loop skipped when the world
	# validation below will run it (it checks every key); custom rules
	# appended after, same order and messages as validate().
	var builtin := SaveValidator.validate_builtin(data,
		{"skip_entity_uuid_loop": false,
			"prefixes": _validator.allowed_scene_prefixes,
			"max_world_entities": _validator.max_world_entities})
	var result = SaveValidator.ValidationResult.new()
	result.errors = builtin["errors"]
	result.warnings = builtin["warnings"]
	_validator.validate_custom(data, result)
	for warning in result.warnings:
		logger.warn("validation", "slot %d: %s" % [slot, warning])
	if not result.is_ok():
		for error in result.errors:
			logger.error("validation", "slot %d: %s" % [slot, error])
		_emit_event("validation_failed", [slot, result.errors])
		return ERR_INVALID_DATA
	return OK

## Result of a background write (storage.write_finished).
## This map is persistent (never cleared): two saves in a row to the same slot each send a completion for the same path.
func _on_storage_write_finished(path: String, err: int) -> void:
	var completion_t0 := Time.get_ticks_usec()
	if not _pending_async_slots.has(path):
		return
	var pending: Array = _pending_async_slots[path]
	if pending.is_empty():
		_pending_async_slots.erase(path)
		return
	var operation: Dictionary = pending.pop_front()
	if pending.is_empty():
		_pending_async_slots.erase(path)
	var slot := int(operation.get("slot", -1))
	var op_id := int(operation.get("id", -1))
	if int(operation.get("bytes", 0)) <= 0 and storage != null:
		operation["bytes"] = int(storage.last_payload_size)
	_summary_cache.erase(slot)
	# An awaited save was verified on the storage worker before this
	# completion was reported (verification); a failed verify
	# already arrived here as ERR_FILE_CORRUPT, so the session is NOT
	# marked saved. The verify parse used to run in this handler, on
	# the main thread, inside the completion frame.
	if performance != null and storage != null and storage.get("last_stage_ms") is Dictionary:
		for stage in storage.last_stage_ms:
			performance.record_stage(str(operation.get("op", "save")),
				"worker_" + str(stage), float(storage.last_stage_ms[stage]))
	if err == OK:
		if bool(operation.get("fp_from_worker", false)):
			# The worker computed this save's fingerprint; commit it
			# through the same pending slot _after_successful_save reads.
			_pending_save_fingerprint[slot] = str(storage.last_fingerprint)
		# Only now has the write actually completed: publish the slot
		# as current / the session as active here, never at queue time.
		# the save carries the session
		# generation live when it was queued (see _session_epoch).
		_from_autosave = bool(operation.get("from_autosave", false))
		_after_successful_save(slot, true, int(operation.get("epoch", -1)))
		_from_autosave = false
		# manager-side size warning (was sync-path only; every
		# save is a background write now, so it lives here). The storage
		# layer, the binary provider and the key helpers all enforce the
		# same max_save_bytes number, so this warning and the refusal
		# below it can no longer disagree.
		if int(operation.get("bytes", 0)) > _max_save_bytes():
			logger.warn("save", "slot %d wrote %d bytes, over the internal save-size limit (%d bytes). Consider delta saves or splitting world data." % [slot, int(operation.get("bytes", 0)), _max_save_bytes()])
		_emit_event("saved", [slot])
		_emit_event("files_changed")
	else:
		_pending_save_fingerprint.erase(slot)
		_rollback_save_attempt(operation.get("rollback", {}))
		_drop_pending_thumbnail(slot)
		_emit_event("save_failed", [slot, err])
	if performance != null:
		performance.end("save", int(operation.get("bytes", 0)), {"slot": slot, "mode": "async", "success": err == OK})
	# wake save_game_async() awaiters AFTER all bookkeeping above, so
	# an awaiter that reads the slot file or the session state sees the
	# finished save, not a half-published one.
	if performance != null:
		var completion_ms := float(Time.get_ticks_usec() - completion_t0) / 1000.0
		performance.record_stage(str(operation.get("op", "save")), "write_completion",
			completion_ms)
		# completion work counts toward slice_max too — it is a
		# main-thread unit an external frame timer sees.
		performance.record_slice(str(operation.get("op", "save")), completion_ms, 0)
	_perf_grace_op(str(operation.get("op", "save")), 2)
	async_save_write_finished.emit(op_id, err)
	if int(operation.get("staged_token", 0)) > 0:
		_staged_save_finished.emit(int(operation["staged_token"]), err)


func _after_successful_save(slot: int, async: bool, epoch: int = -1) -> void:
	# record the settings these saves were written under.
	_write_setting_guard()
	# only now is the on-disk content known to match the fingerprint.
	if _pending_save_fingerprint.has(slot):
		_last_save_fingerprint[slot] = _pending_save_fingerprint[slot]
		_last_save_stamp[slot] = _slot_files_fingerprint(slot)
		_pending_save_fingerprint.erase(slot)
	_maybe_thumbnail(slot)
	_summary_cache.erase(slot)
	# a rotating autosave must NOT steal the session: the player
	# keeps playing their own slot; only the autosave slot's files change.
	if _rotating_autosave_slots.has(slot):
		_rotating_autosave_slots.erase(slot)
		if async:
			logger.debug("save", "rotating autosave slot %d saved (background write finished)" % slot)
		else:
			logger.debug("save", "rotating autosave slot %d saved" % slot)
		return
	# publish the session only when the
	# completing save was queued under the session still live now. epoch -1
	# means "no generation was captured" (defensive only: every queued save
	# carries one) — activate as before. A stale save keeps the file
	# bookkeeping above: its bytes really did land on disk; only the
	# session stays ended (or stays the newer session that replaced it).
	if epoch >= 0 and epoch != _session_epoch:
		logger.debug("save", "slot %d saved, but the session ended or changed while the write was in flight (epoch %d != %d); the session stays as it is." % [slot, epoch, _session_epoch])
		return
	current_slot = slot
	session_active = true
	if async:
		logger.debug("save", "slot %d saved (background write finished)" % slot)
	else:
		logger.debug("save", "slot %d saved" % slot)


## numeric limits — hard-coded consts, then Project Settings —
## are internal constants (see
## MAX_*_INTERNAL above). max_save_bytes is the one effective STORED
## save-size cap (storage reads/writes, the binary provider and the editor
## key helpers all follow it); max_entities is the one effective entity cap
## (world registration, snapshots, restores and the save validator all
## follow it). "stored" is deliberate — max_save_bytes
## measures bytes on disk, never the uncompressed text (that has its own
## derived guard, Keys.max_unpacked_bytes()). A save whose text expands
## past max_save_bytes is legitimate as long as its stored size fits.
## The _max_*_setting() names are kept so existing callers and tests keep
## working; they return the constants now, not a setting.
func _max_save_bytes() -> int:
	return MAX_SAVE_BYTES_INTERNAL


func _thumb_gap_ms() -> int:
	return THUMB_GAP_MS


func _max_entities_setting() -> int:
	return MAX_ENTITIES_INTERNAL


## Read a save file: the active provider first, then EVERY other registered
## provider in registration order . Switching the format
## (binary -> json, ...) no longer orphans old saves: the file is read with
## whichever provider understands it. Each failed attempt is logged, so a
## genuinely corrupt file still leaves a clear trail.
func _read_save_file(path: String) -> Dictionary:
	var raw: Dictionary = storage.read(path)
	if raw.is_empty() and storage.file_exists(path):
		for entry in serialization.list_providers():
			var pid := str(entry.get("id", ""))
			if pid == "" or pid == serialization.get_active_id():
				continue
			var fallback = serialization.get_provider(pid)
			if fallback == null:
				continue
			logger.info("serialization", "active provider failed on " + path.get_file() + "; trying '%s' fallback." % pid)
			var candidate: Dictionary = storage.read_with(path, fallback)
			if candidate.is_empty():
				continue
			# A wrong provider can "succeed" with garbage: var_text's
			# str_to_var parses a JSON file into a meaningless {"args",
			# "type"} Dictionary. Accept a candidate only when it decodes
			# to a real save (slot saves have a scene; global.sav has data).
			# envelope presence only (see decode_envelope) — a
			# wrong-provider candidate must not cost a whole-save decode.
			var decoded := SaveSerializer.decode_envelope(candidate, ["version"])
			var present: Dictionary = decoded.get("present", {})
			if decoded.has("version") and (present.has("scene") or present.has("data")):
				raw = candidate
				logger.info("serialization", path.get_file() + " was read with the '%s' provider (it was written in another format)." % pid)
				break
			logger.info("serialization", "provider '%s' returned data that is not a valid save for %s; trying the next provider." % [pid, path.get_file()])
	return raw




## Skip-if-unchanged fingerprint of an ENCODED save, with the fields
## that change on every save (timestamp, playtime, UTC bias, sync clock)
## excluded. Pure function of plain data: safe on a worker thread.
static func _fingerprint_data(encoded: Dictionary) -> Dictionary:
	var fp_data: Dictionary = encoded.duplicate(false)
	fp_data["timestamp"] = 0
	fp_data["utc_bias_minutes"] = 0
	fp_data["playtime"] = 0.0
	fp_data.erase("sync")
	return fp_data


static func _save_fingerprint(encoded: Dictionary) -> String:
	var bytes := var_to_bytes(_fingerprint_data(encoded))
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish().hex_encode()










## Content fingerprint of the base file (SHA-256 of its bytes on disk). A stamp
## of "modified second + size" could collide: a base repaired from a backup in
## the same second with the same size reused a stale cached base and silently
## loaded old data. A content hash can never collide that way; the cache still
## skips the expensive decode + validate + fingerprint of the base itself.
## (Backup restores and recovery also drop the cache — see _drop_delta_cache.)
func _file_stamp(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var length := f.get_length()
	if length <= 0 or length > _max_save_bytes():
		f.close()
		return ""
	var bytes := f.get_buffer(length)
	f.close()
	if bytes.size() != length:
		return ""
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	return h.finish().hex_encode()




# ====================== World persistence ======================

## Set persistent state for a loaded region/chunk. The key is a stable region id.
func set_world_region(region_id: String, state: Dictionary) -> bool:
	# LITE EDITION: world persistence (regions / entities / relationships /
	# tombstones) is a Full-edition feature. Refuse — do not store the region.
	# Note: plain node state still saves fine in Lite (SaveProperties,
	# flags, spawned objects use the legacy capture path, not the world
	# graph), so this only removes the open-world layer, not saving itself.
	push_error("Savestead Lite: world persistence is a Full-edition feature.")
	return false


func get_world_region(region_id: String) -> Dictionary:
	return {}


func set_current_world_region(region_id: String) -> void:
	# LITE EDITION: no world graph, so there is no current region to track.
	push_error("Savestead Lite: world persistence is a Full-edition feature.")
	return


func register_world_entity(node: Node) -> String:
	# LITE EDITION: world-entity registration is a Full-edition feature.
	# (Use SaveProperties / register() for plain node state, which Lite keeps.)
	push_error("Savestead Lite: world persistence is a Full-edition feature.")
	return ""


## Tells Savestead that a persistent entity changed. Call it after changing anything the entity's
## _save_data() returns: SaveManager.mark_dirty(self) (a node, or its UUID string).
## The next save re-captures the entity from its live node before the file is written.
## Returns false (and records nothing) for a freed/unknown/removed entity, so it is always
## safe to call. A node that is not registered yet is registered, which also captures it.
## Required when world_save_consistency is "optimized"; optional in "validated" mode.
func mark_dirty(target: Variant) -> bool:
	# LITE EDITION: dirty-tracking belongs to the world-persistence layer,
	# which is disabled. Returns false (records nothing). Saves stay correct
	# in Lite because the legacy capture path re-reads every node's
	# _save_data() fresh on every save instead of trusting dirty flags.
	return false


## "validated" (default): every save re-validates all live entities, so projects that never
## call mark_dirty() still save correct data (cost: one pass over all entities per save).
## "optimized": saves trust mark_dirty() notifications (plus new registrations and the
## budgeted background poll); unannounced changes may be missed. Unknown values fall back
## to "validated".
func get_world_save_consistency() -> String:
	# LITE EDITION: no world graph, so there is no consistency mode.
	return "disabled"


## Report of the most recent save barrier (mode, captured, unannounced_changes, errors, ...).
func get_last_world_barrier() -> Dictionary:
	return _last_world_barrier.duplicate(true)


func set_entity_region(uuid: String, region_id: String) -> bool:
	push_error("Savestead Lite: world persistence is a Full-edition feature.")
	return false


func set_entity_relationship(uuid: String, relation: String, target_uuid: String) -> bool:
	push_error("Savestead Lite: world persistence is a Full-edition feature.")
	return false


func get_world_state_health() -> Dictionary:
	return {"valid": false, "errors": ["Savestead Lite: world persistence is disabled in the free Lite edition."],
		"entities": 0, "regions": 0, "uuid_collisions": {}}


func move_world_entity(uuid: String, region_id: String, parent_uuid := "") -> bool:
	push_error("Savestead Lite: world persistence is a Full-edition feature.")
	return false


## Register a game-specific step in one of: prepare, build_world, restore_data, resolve_references, finalize.
## `prepare` callbacks must be side-effect-free; they should validate the supplied
## context and prepare callback-local data only. If one fails, the manager still
## restores its snapshot-managed state, but arbitrary external side effects cannot
## be undone. Later phases are tentative and likewise must avoid irreversible I/O.
func add_load_step(phase: String, id: String, callback: Callable, depends_on: Array = []) -> bool:
	return load_pipeline != null and load_pipeline.add_step(phase, id, callback, depends_on)


func schedule_save(slot: int = -1, delay: float = 0.0, priority: int = 0, reason := "manual") -> int:
	var target := current_slot if slot < 1 else slot
	# A slot this edition refuses (Lite past its one slot) used to
	# return a live job id whose save then silently never landed —
	# the job fired, save_game() refused it, and the queue entry
	# was gone. Refuse at schedule time with -1 instead.
	if scheduler == null or not _valid_slot(target):
		return -1
	if _keys_block("Scheduled save"):
		return -1
	return scheduler.request(target, delay, priority, reason, _session_epoch)


## Opt-in cloud game namespace (backend feature, forwarded here
## in so game code and the C# wrapper can reach it): prefixes
## every cloud remote name with "game-<token>__" so two games sharing
## one cloud folder do not collide. "" (default) = plain names.
## Returns false when no cloud backend is active (local storage) or
## the token is invalid; the previous namespace is kept then.
func set_game_namespace(ns: String) -> bool:
	push_error("Savestead Lite: cloud game namespace is a Full-edition feature.")
	return false


func get_game_namespace() -> String:
	return ""


func get_save_performance_report() -> Dictionary:
	return performance.report() if performance != null else {"samples": [], "count": 0, "total_ms": 0.0, "total_bytes": 0}


## Per-stage save/load timings: {op: {stage: {count, total_ms, max_ms,
## last_ms, avg_ms}, "_summary": {total_stage_ms, longest_frame_ms,
## frame_avg_ms, slice_max_ms, slice_avg_ms, budget_min/max/last_usec,
## defers, target_frame_ms}}} for op in "save" / "staged_save" /
## "autosave" / "load" / "async_load" / "poll" and stages like "dup_scan",
## "snapshot", "encode", "validate", "worker_serialize", "disk_write",
## "read", "decode", "restore", "longest_frame", "total". Always
## recorded (stage boundaries and slice frames only, never per
## entity); use it to see which stage of a save or load took the time
## on YOUR hardware. Frame/slice figures cover the spread
## (staged/async) paths; synchronous saves report stage totals only.
func get_stage_report() -> Dictionary:
	return performance.stage_report() if performance != null else {}


## Clear every performance sample, stage timing and frame/slice
## observation. Stage/frame figures are cumulative since the last
## reset (worst frame and slice_max only ever grow), so call this
## before looking at one operation in isolation — otherwise
## a later, smaller run still reports an earlier run's worst frame.
func reset_performance_report() -> void:
	if performance != null:
		performance.clear()
	_perf_grace.clear()
	_perf_prev_ops = []


## Record the stage that started at `t0` (usec) and return the new
## stage start. One call per stage boundary in the save/load pipelines.
func _stage(op: String, stage: String, t0: int) -> int:
	var now := Time.get_ticks_usec()
	if performance != null:
		performance.record_stage(op, stage, float(now - t0) / 1000.0)
	return now

# ====================== Profiles ======================

## Create a new profile (a new player) and return it. Its saves live in its own folder.
func create_profile(display_name: String):
	push_error("Savestead Lite: multiple profiles are a Full-edition feature.")
	return null


func list_profiles() -> Array:
	return profiles.list_profiles()


func get_active_profile():
	return profiles.get_active_profile()


func get_active_profile_id() -> String:
	return profiles.get_active_id()


## Activate a profile: all slots, saves and thumbnails move to its folder.
func set_active_profile(id: String) -> bool:
	if id == profiles.get_active_id():
		return true
	push_error("Savestead Lite: multiple profiles are a Full-edition feature.")
	return false


func rename_profile(id: String, new_name: String) -> bool:
	push_error("Savestead Lite: profile renaming is a Full-edition feature.")
	return false


## Remove the profile from the list. Its files are kept - to delete them too, call purge_profile_files BEFORE this one: purge returns false for unknown ids, so after deletion the files can no longer be purged by id.
func delete_profile(id: String) -> bool:
	push_error("Savestead Lite: profile deletion is a Full-edition feature.")
	return false


## Delete the profile folder and all its saves permanently.
func purge_profile_files(id: String) -> bool:
	push_error("Savestead Lite: profile deletion is a Full-edition feature.")
	return false




# ====================== Slots ======================

func has_save(slot: int) -> bool:
	return _valid_slot(slot) and _slot_files_exist(slot)


## Cheap to call often: results are cached until the file changes.
func get_slot_info(slot: int) -> Dictionary:
	if not _valid_slot(slot):
		return {"exists": false}
	var path := _slot_path(slot)
	# one backups scan, not two — _slot_files_exist() scanned
	# all backup indexes and the stamp loop scanned them again, so
	# every "cheap to call often" slot-menu row paid 2x10 file
	# stats (plus a slot_name format each) before the cache check.
	var backups: Array = storage.get_backups(slot)
	if not FileAccess.file_exists(path) and backups.is_empty():
		_summary_cache.erase(slot)
		return {"exists": false}
	var stamp_parts := PackedStringArray([str(FileAccess.get_modified_time(path)), str(_size_of_file(path)), str(FileAccess.get_modified_time(_thumb_path(slot)))])
	for backup in backups:
		var backup_path := path + (".bak" if int(backup.get("index", 1)) == 1 else ".bak%d" % int(backup.get("index", 1)))
		stamp_parts.append("%d:%d" % [FileAccess.get_modified_time(backup_path), _size_of_file(backup_path)])
	var stamp := ":".join(stamp_parts)
	if _summary_cache.has(slot) and str(_summary_cache[slot]["stamp"]) == stamp:
		return _with_name(slot, (_summary_cache[slot]["info"] as Dictionary).duplicate())
	var info := _build_info(slot)
	_summary_cache[slot] = {"stamp": stamp, "info": info}
	return _with_name(slot, info.duplicate())


func _slot_files_exist(slot: int) -> bool:
	return FileAccess.file_exists(_slot_path(slot)) or not storage.get_backups(slot).is_empty()


func _size_of_file(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return 0
	var length := int(file.get_length())
	file.close()
	return length


func _build_info(slot: int) -> Dictionary:
	var info := {"exists": false}
	var data := _read_save_file(_slot_path(slot))
	if data.is_empty():
		if _slot_files_exist(slot):
			info["corrupted"] = true
		return info
	# envelope fields only — decoding the whole save here loaded
	# every entity and Resource just to fill a slot-menu row.
	data = SaveSerializer.decode_envelope(data,
		["timestamp", "utc_bias_minutes", "playtime", "scene", "completion", "extra", "summary", "profile"])
	info["exists"] = true
	# envelope fields are forged-file data; int()/float()/str()
	# on container values errored or stringified them whole on every
	# slot-menu rebuild. Only correctly-typed values are shown.
	info["timestamp"] = SaveVersioning.safe_nonnegative_int(data.get("timestamp", 0), 0)
	# Dates display in the player's local time, using the bias
	# stored in the save at write time, so local display is exact. Saves with
	# no stored bias field fall back to the system's current bias (null here),
	# which can still be an hour off across a DST change — the old caveat, now
	# confined to legacy saves. The stored bias is also exposed so UI code can
	# pass it to format_date() itself.
	var stored_bias: Variant = data.get("utc_bias_minutes", null)
	info["utc_bias_minutes"] = stored_bias
	info["date"] = format_date(int(info["timestamp"]), "{year}-{month}-{day} {hour}:{minute}:{second}",
		true, stored_bias)
	var raw_playtime: Variant = data.get("playtime", 0.0)
	info["playtime"] = float(raw_playtime) if (typeof(raw_playtime) == TYPE_INT or typeof(raw_playtime) == TYPE_FLOAT) and is_finite(float(raw_playtime)) and float(raw_playtime) >= 0.0 else 0.0
	var raw_scene: Variant = data.get("scene", "")
	info["scene"] = _resolve_saved_scene(raw_scene) if typeof(raw_scene) == TYPE_STRING else ""
	info["location"] = _location_name(info["scene"])
	var raw_completion: Variant = data.get("completion", -1.0)
	info["completion"] = float(raw_completion) if (typeof(raw_completion) == TYPE_INT or typeof(raw_completion) == TYPE_FLOAT) and is_finite(float(raw_completion)) else -1.0
	var raw_extra: Variant = data.get("extra", {})
	info["extra"] = raw_extra if typeof(raw_extra) == TYPE_DICTIONARY else {}
	var raw_summary: Variant = data.get("summary", "")
	info["summary"] = (raw_summary as String).left(512) if typeof(raw_summary) == TYPE_STRING else ""
	var raw_profile: Variant = data.get("profile", profiles.get_active_id())
	info["profile"] = raw_profile if typeof(raw_profile) == TYPE_STRING else profiles.get_active_id()
	info["thumbnail"] = null
	var tp := _thumb_path(slot)
	if FileAccess.file_exists(tp):
		info["thumbnail"] = _load_thumb_image(tp)
	return info


## Load a slot thumbnail. The file is normally PNG, but the
## thumbnail_format setting may write JPEG bytes into the same .png name
## (io/save_storage.gd owns the name) — so sniff the
## bytes when the extension-based load fails.
func _load_thumb_image(path: String) -> Texture2D:
	# the thumbnail file was loaded unbounded, and the decoder
	# allocates by the HEADER dimensions — a tiny forged PNG/JPEG
	# claiming 100000x100000 was a multi-GB allocation on opening
	# the slot menu. Read capped, judge the header dimensions
	# first (thumbnails are written at <=1920 wide), decode after.
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var length := f.get_length()
	if length <= 0 or length > 16 * 1024 * 1024:
		f.close()
		return null
	var bytes := f.get_buffer(length)
	f.close()
	if bytes.size() != length or not _thumb_header_sane(bytes):
		return null
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	if bytes.size() >= 8 and bytes.slice(0, 8) == PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10]):
		err = img.load_png_from_buffer(bytes)
	elif bytes.size() >= 3 and bytes[0] == 0xFF and bytes[1] == 0xD8:
		err = img.load_jpg_from_buffer(bytes)
	elif bytes.size() >= 12 and bytes.slice(0, 4).get_string_from_ascii() == "RIFF" \
			and bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
		err = img.load_webp_from_buffer(bytes)
	if err != OK or img.is_empty() or img.get_width() > 4096 or img.get_height() > 4096:
		return null
	return ImageTexture.create_from_image(img)


## Header dimensions of a PNG/JPEG/WebP within thumbnail bounds?
static func _thumb_header_sane(bytes: PackedByteArray) -> bool:
	var w := 0
	var h := 0
	if bytes.size() >= 24 and bytes.slice(0, 8) == PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10]):
		w = int(bytes.decode_u32(16))  # IHDR width/height are big-endian;
		h = int(bytes.decode_u32(20))  # decode_u32 is little-endian, so swap:
		w = _bswap32(w)
		h = _bswap32(h)
	elif bytes.size() >= 4 and bytes[0] == 0xFF and bytes[1] == 0xD8:
		var i := 2
		while i + 9 < bytes.size():
			if bytes[i] != 0xFF:
				return false
			var marker := bytes[i + 1]
			var seg_len := (int(bytes[i + 2]) << 8) | int(bytes[i + 3])
			if seg_len < 2 or i + 2 + seg_len > bytes.size():
				return false
			if marker >= 0xC0 and marker <= 0xCF and marker != 0xC4 and marker != 0xC8 and marker != 0xCC:
				h = (int(bytes[i + 5]) << 8) | int(bytes[i + 6])
				w = (int(bytes[i + 7]) << 8) | int(bytes[i + 8])
				break
			i += 2 + seg_len
	elif bytes.size() >= 30 and bytes.slice(0, 4).get_string_from_ascii() == "RIFF" \
			and bytes.slice(8, 12).get_string_from_ascii() == "WEBP":
		var chunk := bytes.slice(12, 16).get_string_from_ascii()
		if chunk == "VP8X":
			w = 1 + (int(bytes[24]) | (int(bytes[25]) << 8) | (int(bytes[26]) << 16))
			h = 1 + (int(bytes[27]) | (int(bytes[28]) << 8) | (int(bytes[29]) << 16))
		elif chunk == "VP8L" and bytes.size() >= 25:
			var bits := int(bytes.decode_u32(21))
			w = 1 + (bits & 0x3FFF)
			h = 1 + ((bits >> 14) & 0x3FFF)
		elif chunk == "VP8 " and bytes.size() >= 30:
			w = int(bytes.decode_u16(26)) & 0x3FFF
			h = int(bytes.decode_u16(28)) & 0x3FFF
		else:
			return false
	else:
		return false
	return w >= 1 and h >= 1 and w <= 4096 and h <= 4096 and w * h <= 16777216


static func _bswap32(v: int) -> int:
	return ((v & 0xFF) << 24) | ((v & 0xFF00) << 8) | ((v >> 8) & 0xFF00) | ((v >> 24) & 0xFF)


func get_discovered_slot_ids() -> Array[int]:
	var out: Array[int] = []
	for id in storage.get_slot_ids():
		if int(id) == 1:
			out.append(1)
	return out


## Discovered save IDs plus any designer-specified empty slots. Slot 0 is excluded.
func get_slot_ids(fixed_slot_ids: Array = []) -> Array[int]:
	var found: Dictionary = {}
	for slot_id in get_discovered_slot_ids():
		found[int(slot_id)] = true
	for value in fixed_slot_ids:
		if typeof(value) == TYPE_INT and _valid_slot(int(value)):
			found[int(value)] = true
	var result: Array[int] = []
	for slot_id in found.keys():
		result.append(int(slot_id))
	result.sort()
	return result


func list_slots(fixed_slot_ids: Array = []) -> Array:
	var result := []
	for i in get_slot_ids(fixed_slot_ids):
		var info := get_slot_info(i)
		info["slot"] = i
		result.append(info)
	return result


## Slot with the newest save, or -1.
func get_last_slot() -> int:
	var best := -1
	var best_t := -1
	for i in get_discovered_slot_ids():
		var info := get_slot_info(i)
		if not bool(info.get("exists", false)) or bool(info.get("corrupted", false)):
			continue
		var t := int(info.get("timestamp", 0))
		if t > best_t:
			best_t = t
			best = i
	return best


## Deletes a slot. the save is NOT destroyed — it is moved to
## the trash folder inside the saves directory, and can be restored from
## the editor panel (Save Inspector > Trash) or with restore_from_trash().
## Use delete_slot_permanently() for a real, unrecoverable delete.
## returns Error — OK only when the slot's files really left the live
## folder, ERR_FILE_NOT_FOUND when the slot is invalid (0, negative),
## missing, or empty, and the underlying ERR_* when the move/removal
## failed. On failure nothing is announced: no slot_deleted signal, the
## slot name is kept, and has_save() still tells the truth, so the game
## can surface the error and retry. Deleting the live slot still ends
## its session first, so a failed delete cannot be undone by autosave.
func delete_slot(slot: int) -> Error:
	return _delete_slot_internal(slot, true)


## Permanently deletes a slot's files (no trash, no restore). Prefer
## delete_slot() unless the game really means "gone forever".
## same return contract as delete_slot().
func delete_slot_permanently(slot: int) -> Error:
	return _delete_slot_internal(slot, true, true)


func _delete_slot_internal(slot: int, end_active_session: bool, permanent := false) -> Error:
	if _loading:  #
		return ERR_BUSY
	# deleting nothing must not be silent (void, no log). An
	# invalid, missing or empty slot is an error, so a menu (or a
	# buyer's own code) can no longer report success for a no-op.
	# The session handling runs FIRST, before that guard: deleting the LIVE
	# slot must end its session and cancel its queued autosave even when
	# the slot has no file on disk yet (a fresh profile, a slot whose save
	# never landed) — otherwise the autosave recreates it right after the
	# delete, and the early return must not skip the cancel.
	# Explicit deletion of the live slot ends its session so autosave cannot
	# recreate it. consume_on_load deletes the file but keeps the loaded run live.
	var was_live_session := current_slot == slot and session_active
	var prior_current_slot := current_slot
	var prior_session_active := session_active
	# Deleting the LIVE slot ends its session first (below). Its
	# pending saves are PARKED, not cancelled: this operation is
	# synchronous, so no scheduled job or staged slice can fire
	# mid-delete, and cancelling up front meant a FAILED live
	# delete (trash blocked, I/O error) restored the session but
	# had already destroyed its pending scheduled/staged save.
	# On success the supersede below cancels them for real; on
	# failure the queue comes back re-stamped to the live epoch
	# and the staged capture (left in place, epoch re-stamped)
	# resumes with the restored session.
	var parked_pending: Dictionary = {}
	if current_slot == slot and end_active_session and scheduler != null:
		parked_pending = scheduler.snapshot_pending()
		scheduler.cancel(slot)
	if current_slot == slot:
		if end_active_session:
			# the live slot is gone, so
			# a write queued under it must not re-activate its session
			# when it finishes (see _session_epoch).
			_bump_session_epoch()
			current_slot = -1
			session_active = false
			_last_autosaved_transition_id = _scene_transition_id
	# drain in-flight background writes BEFORE the has_save
	# guard. A fire-and-forget save still in flight means has_save sees
	# no file yet, the delete returns ERR_FILE_NOT_FOUND, and the write
	# then lands and resurrects the file. Draining first makes the guard
	# see the true on-disk state; the delete then removes the landed file.
	storage.wait_writes()
	# A partial permanent delete can leave remnants (a stuck backup or
	# thumbnail) after has_save() already reads false; deleting again must
	# be able to clean those up instead of refusing forever.
	if not _valid_slot(slot) or (not has_save(slot) and not storage.has_slot_files(slot)):
		if was_live_session and end_active_session and _valid_slot(slot):
			# The live slot had no file yet (fresh new_game): the
			# delete's goal is already met — no save on disk and
			# the session is ended above so no autosave recreates
			# it. Reporting ERR_FILE_NOT_FOUND here destroyed the
			# session and its pending saves while telling the
			# caller the delete failed (end_run() then kept a
			# session that no longer existed). Report the success
			# that actually happened, pending saves superseded.
			_supersede_pending_saves(slot, "the slot was deleted")
			_erase_slot_name(slot)
			var missing_name_err := _flush_global()
			if missing_name_err != OK:
				logger.error("delete", "slot %d was deleted but its name could not be erased from shared data (error %d); the erase is kept in memory so save_global() can retry it" % [slot, missing_name_err])
				_emit_event("files_changed")
				return missing_name_err
			_emit_event("slot_deleted", [slot])
			_emit_event("files_changed")
			return OK
		if current_slot != prior_current_slot or session_active != prior_session_active:
			# The current (not live) slot was missing: the epoch
			# bump / current-slot clear above must not strand the
			# pending saves stamped with the old epoch.
			current_slot = prior_current_slot
			session_active = prior_session_active
		if scheduler != null and not parked_pending.is_empty():
			scheduler.restore_pending(parked_pending, _session_epoch)
		_restamp_staged_after_failed_delete(slot)
		return ERR_FILE_NOT_FOUND
	_summary_cache.erase(slot)
	_last_save_fingerprint.erase(slot)
	_last_save_stamp.erase(slot)
	_pending_save_fingerprint.erase(slot)
	_drop_pending_thumbnail(slot)
	var delete_error := OK
	if permanent:
		delete_error = storage.delete_slot_files(slot)
	else:
		# Recoverable delete. A trash failure means the files are still
		# live (the storage rolls a partial move back), so it is a real
		# failed delete — never announce success over a surviving save.
		var trashed: Dictionary = storage.trash_slot_files(slot)
		delete_error = int(trashed.get("error", ERR_FILE_CANT_WRITE))
	if delete_error == OK and storage.has_slot_files(slot):
		delete_error = ERR_FILE_CANT_WRITE
	if delete_error != OK:
		logger.error("delete", "slot %d could not be deleted: %s; the save is still there" % [slot, error_string(delete_error)])
		if end_active_session and prior_current_slot == slot:
			# The save survived, so its session must too: restoring
			# current_slot/session_active lets end_run() /
			# on_player_death() / delete_slot() be retried instead of
			# orphaning the live save. Its parked scheduled saves
			# come back re-stamped to the live epoch and the staged
			# capture resumes — a failed delete destroys no pending
			# save, live slot included.
			current_slot = prior_current_slot
			session_active = prior_session_active
		if scheduler != null and not parked_pending.is_empty():
			scheduler.restore_pending(parked_pending, _session_epoch)
		_restamp_staged_after_failed_delete(slot)
		_emit_event("files_changed")
		return delete_error
	# The slot is gone: a pending scheduled/staged save for it must
	# not resurrect it. Only now, on success (the live slot already
	# cancelled up front; this is a no-op there).
	_supersede_pending_saves(slot, "the slot was deleted")
	_erase_slot_name(slot)
	# The name erase lives in global.sav: if that flush fails, the old
	# name resurrects on the next launch and a new save in this slot
	# inherits it. Report the partial failure instead of announcing a
	# clean delete; the erase stays dirty in memory for a retry flush.
	var name_err := _flush_global()
	if name_err != OK:
		logger.error("delete", "slot %d was deleted but its name could not be erased from shared data (error %d); the erase is kept in memory so save_global() can retry it" % [slot, name_err])
		_emit_event("files_changed")
		return name_err
	_emit_event("slot_deleted", [slot])
	_emit_event("files_changed")
	return OK


## Date and time of a save, in UTC by default. Tokens: {year} {month} {day}
## {hour} {minute} {second} (24 h), {hour12} and {ampm} (12 h), {weekday}
## (0 = Sunday), {weekday_name}, {month_name}. Example: "{day}/{month}/{year} {hour12}:{minute} {ampm}".
## UTC, not local: Godot 4.7 has no per-date local
## conversion — get_datetime_dict_from_unix_time() is UTC-only and
## get_time_zone_from_system() returns only the CURRENT bias. The
## save itself records the bias in force at save time
## (`utc_bias_minutes`, see _build_save_data): pass local_time=true AND that
## stored bias and the local display is exact, even across a DST change.
## Pass local_time=true with utc_bias_minutes=null (the default) and the
## CURRENT bias is used instead — correct for "now", but a date from the
## other side of a DST change can still be an hour off. That fallback exists
## only for saves with no stored bias.
func format_date(unix_time: int, wording: String = "{year}-{month}-{day} {hour}:{minute}:{second}", local_time := false, utc_bias_minutes: Variant = null) -> String:
	# a forged timestamp past year 9999 (or a bias that pushes
	# it there) fed the datetime conversion an absurd stamp.
	if unix_time <= 0 or unix_time > 253402300799:
		return ""
	# get_datetime_dict_from_unix_time() is UTC-only in Godot 4.7 (verified:
	# it returns the same hour under TZ=America/New_York as under UTC).
	var stamp := unix_time
	if local_time:
		var raw_bias: Variant = Time.get_time_zone_from_system().get("bias", 0) if utc_bias_minutes == null else utc_bias_minutes
		var bias := int(raw_bias) if typeof(raw_bias) == TYPE_INT or (typeof(raw_bias) == TYPE_FLOAT and is_finite(float(raw_bias)) and absf(float(raw_bias)) < 100000.0) else 0
		stamp = clampi(unix_time + bias * 60, 0, 253402300799)
	var d := Time.get_datetime_dict_from_unix_time(stamp)
	var h := int(d["hour"])
	var weekday_names := ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
	var month_names := ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
	var weekday := clampi(int(d.get("weekday", 0)), 0, 6)
	var month := clampi(int(d["month"]), 1, 12)
	return wording.replace("{year}", "%04d" % int(d["year"])).replace("{month}", "%02d" % month) \
		.replace("{day}", "%02d" % int(d["day"])).replace("{hour12}", str(((h + 11) % 12) + 1)) \
		.replace("{hour}", "%02d" % h).replace("{minute}", "%02d" % int(d["minute"])) \
		.replace("{second}", "%02d" % int(d["second"])).replace("{ampm}", "AM" if h < 12 else "PM") \
		.replace("{weekday}", str(weekday)).replace("{weekday_name}", weekday_names[weekday]) \
		.replace("{month_name}", month_names[month - 1])


## Playtime as H:MM:SS — with a day component past 24 h a
## A 100-hour game shows "4d 04:00:00" (not "100:00:00").
## The seconds are kept past 24 h too (the review's "%dd %02d:%02d"
## shorthand drops them); under 24 h the format is unchanged.
func format_playtime(seconds: float = -1.0) -> String:
	if seconds < 0.0:
		seconds = playtime
	# int(NaN)/int(INF)/int(1e30) wrap to INT64_MIN and the
	# card showed a negative playtime. Non-finite reads as 0, and
	# the value is clamped to what int() can represent.
	if not is_finite(seconds) or seconds <= 0.0:
		return "0:00:00"
	var s := int(minf(seconds, 9.0e15))
	var days := s / 86400
	if days > 0:
		return "%dd %02d:%02d:%02d" % [days, (s / 3600) % 24, (s / 60) % 60, s % 60]
	return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]


func set_autosave(seconds: float) -> void:
	# The legacy _autosave_timer / _on_autosave were dead code: the
	# timer was created here and then stopped on every path, and the scheduler
	# owns autosaves now, so the timer is gone entirely.
	# 1-9 s is accepted as-is (rewriting it to 10 in project.godot would
	# silently change the developer's setting). The scheduler honours the exact
	# interval; 0 still means off.
	if scheduler != null:
		scheduler.configure(seconds)
		# only the timer's own entries go — clear() also cancelled
		# explicit schedule_save() jobs the game had queued.
		scheduler.clear_reason("autosave")


## rotating autosave slots. 0 (the default) = autosave writes
## the slot being played, as before. N > 0 = the timer autosave cycles
## through N dedicated slots starting at slot 90 (
## 90, 91, 92, ...), so an autosave never overwrites a manual save.
## The rotating save never steals current_slot (see _after_successful_save).
func _autosave_slot_count() -> int:
	return 0


const AUTOSAVE_SLOT_BASE := 90  # rotating autosaves start here (set_autosave_slots() overrides)


func _autosave_slot_base() -> int:
	return AUTOSAVE_SLOT_BASE


## The autosave slots the timer actually rotates over, newest-first UI
## (Timeline) reads this too. An explicit list set with
## set_autosave_slots() wins; otherwise the list comes from the
## autosave_slot_count setting. Empty = rotation is
## off and autosaves write the slot being played.
func get_autosave_slots() -> Array:
	if not _autosave_slots_override.is_empty():
		return _autosave_slots_override.duplicate()
	return []


## choose the dedicated slots the timer autosave
## rotates over, instead of the slot being played. Pass an empty array to
## go back to the autosave_slot_count setting (or to
## the current slot when those are off). Non-positive entries are dropped,
## duplicates are removed, and the list is sorted; the rotation restarts
## at the first slot. Runtime-only: it does not write Project Settings —
## a game calls it once at startup (for example with [101, 102, 103] for
## the Timeline's default autosave slots). The Timeline reads the
## effective list through get_autosave_slots(), so it only ever shows
## slots the autosave really writes to.
func set_autosave_slots(slots: Array) -> void:
	# LITE EDITION: only slot 1 exists, so a rotation anywhere else
	# would make autosaves fail silently (invalid slot). Keep slot 1 and
	# drop the rest with an explicit error instead of pretending.
	var clean: Array = []
	for s in slots:
		var n := int(s)
		if n == 1 and not clean.has(n):
			clean.append(n)
		elif n >= 1:
			push_error("Savestead Lite: autosave slot %d is not available (only slot 1 exists in Lite)." % n)
	clean.sort()
	_autosave_slots_override = clean
	_autosave_rotation = 0


func _next_autosave_slot() -> int:
	var slots := get_autosave_slots()
	if slots.is_empty():
		return current_slot
	var target := int(slots[_autosave_rotation % slots.size()])
	_autosave_rotation += 1
	return target


## autosave when the browser tab is hidden or the window loses
## focus — on the WEB ONLY. Wired in _ready() through Engine.get_singleton
## ("JavaScriptBridge") (never a static reference, so the script still
## parses on desktop/mobile/headless). Desktop/mobile already save on quit
## via _notification() when save_on_quit is on.
## The callback MUST be registered with the Godot 4 form
## create_callback(Callable(self, "...")). The old two-argument form
## create_callback(self, "...") is Godot 3 syntax: in Godot 4 it silently
## stores an invalid Callable, so the first real browser event fails with
## "ERROR: JavaScript callback failed." and the autosave never runs.
## Verified in a real Chromium tab-hide + window-blur run
## (hide/blur saves, reload reads it).
func _setup_web_autosave() -> void:
	if not OS.has_feature("web"):
		return
	var jsb = Engine.get_singleton("JavaScriptBridge")
	if jsb == null:
		return
	_web_visibility_callback = jsb.create_callback(Callable(self, "_on_web_visibility_changed"))
	var window_obj = jsb.get_interface("window")
	if window_obj == null:
		return
	window_obj.savestead_visibility_callback = _web_visibility_callback
	jsb.eval("document.addEventListener('visibilitychange', function(){ if (document.hidden && window.savestead_visibility_callback) { window.savestead_visibility_callback(); } }); window.addEventListener('blur', function(){ if (window.savestead_visibility_callback) { window.savestead_visibility_callback(); } });")


func _on_web_visibility_changed(_args: Array = []) -> void:
	if not session_active or current_slot < 1 or _loading:
		return
	_from_autosave = true
	if not get_autosave_slots().is_empty():
		var target := _next_autosave_slot()
		_rotating_autosave_slots[target] = true
		save_game(target, {}, true, null, true)  # autosave preserves the checkpoint respawn
	else:
		save_game(current_slot, {}, true, null, true)  # autosave preserves the checkpoint respawn
	_from_autosave = false


## Setting "Save when a new level loads". The token makes each observed transition
## eligible for at most one save; waiting a frame lets the destination finish _ready()
## and any deferred scene restoration before its state is captured.
func _autosave_after_level(scene: Node, transition_id: int) -> void:
	await get_tree().process_frame
	if _loading or transition_id != _scene_transition_id or not session_active or current_slot < 1:
		return
	if scene != get_tree().current_scene or not scene.is_inside_tree() or not scene.is_node_ready() or (is_instance_valid(_loaded_scene) and scene == _loaded_scene):
		return  # the level was just loaded from a save: nothing new to store
	# a scene with no live persistent node
	# under it is an interstitial screen — a loading screen, a splash, a
	# cutscene shell — not a level the player resumes in. Autosaving it
	# records its scene into the live slot, and loading that slot drops
	# the player into the loading screen instead of the game (the demo's
	# loading screen stays current 1.2 s+, so the one-frame wait above
	# cannot tell it apart from a real level by timing alone). A real
	# level always has persistent nodes (the player's SaveProperties at
	# least); the check is structural, not a timer, so no real level's
	# autosave is delayed or skipped. Manual saves and the timer autosave
	# are unaffected — this guard is only the level-entry autosave.
	if not _scene_has_persistent_nodes(scene):
		logger.debug("save", "level autosave skipped for %s: the scene has no persistent nodes to record (loading screen or interstitial scene)." % scene.scene_file_path)
		return
	if _last_autosaved_transition_id == transition_id:
		return
	_last_autosaved_transition_id = transition_id
	# Level-entry autosave is staged like the timer autosave (capture
	# spread across frames, worker prepare): it used to prepare
	# synchronously inside the scene-transition frame, the single
	# biggest hitch in the game. It records the new level's scene and
	# preserves the checkpoint respawn, exactly as the old call did,
	# and never skips as unchanged. A staged manual save in flight is
	# never cancelled by it — the level autosave defers until the
	# manual save finishes (see _process).
	if not _staged_autosave.is_empty():
		if str(_staged_autosave.get("kind", "")) == "manual":
			_pending_level_transition = transition_id
			_last_autosaved_transition_id = -1
			return
		_cancel_staged_autosave("a level-entry autosave superseded it")
	_start_staged(current_slot, "level", {})


## True when the scene has at least one live persistent node under it: a
## registered node, a live spawned entity, or a group-"persistent" node
## with _save_data. Registration is cleaned on tree_exiting, so at
## level-entry time this reflects the NEW scene only — a loading screen
## has none, a real level has the player's at least. The group check is
## needed as well as _registered: nodes that register via the
## persistent-tree scan are only in _registered when
## auto_register_persistent is on (the run_tests autosave case turns it
## off and still expects the level autosave), while the group itself is
## setting-independent — it is the same predicate the scan uses.
func _scene_has_persistent_nodes(scene: Node) -> bool:
	_compact_registrations()  # an exited node does not make a scene persistent
	for n in _registered:
		if is_instance_valid(n) and n.is_inside_tree() and (n == scene or scene.is_ancestor_of(n)):
			return true
	for n in _spawned_live:
		if is_instance_valid(n) and n.is_inside_tree() and (n == scene or scene.is_ancestor_of(n)):
			return true
	for n in get_tree().get_nodes_in_group("persistent"):
		if is_instance_valid(n) and n.is_inside_tree() and n.has_method("_save_data") and (n == scene or scene.is_ancestor_of(n)):
			return true
	return false


# ====================== Files / paths ======================

func _slot_name(slot: int) -> String:
	return storage.slot_name(slot)


func _thumb_name(slot: int) -> String:
	return storage.thumb_name(slot)


func _slot_path(slot: int) -> String:
	return storage.slot_path(slot)


func _thumb_path(slot: int) -> String:
	return storage.thumb_path(slot)


## the settings-guard. Two settings are dangerous to flip
## after saves exist — global_per_profile (other profiles' shared data is
## stranded) and encryption_passphrase (old saves can no longer be opened).
## The guard is a tiny JSON file next to the saves recording the values in
## force when saves were last written (the passphrase as a SHA-256 hash —
## never the passphrase itself). get_setting_flip_warnings() compares the
## live settings against it; Project Check (editor/save_check.gd) and
## _ready() surface the result. The guard is written only on a successful
## save, so flipping a setting in the editor warns on the next run / check
## instead of being silently adopted as the new baseline.
const SETTING_GUARD_FILENAME := ".savestead_setting_guard.json"


## Path of the settings-guard file (static so Project Check can read it
## without a manager instance).
static func setting_guard_path() -> String:
	return LOCAL_DIR + SETTING_GUARD_FILENAME


func _read_setting_guard() -> Dictionary:
	var path := setting_guard_path()
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _write_setting_guard() -> void:
	var guard := {
		"global_per_profile": bool(_setting("global_per_profile", false)),
		"encryption_passphrase_hash": str(_setting("encryption_passphrase", "")).strip_edges().sha256_text(),
	}
	if _read_setting_guard() == guard:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LOCAL_DIR))
	if Util.existing_nonfile_entry(setting_guard_path()):
		return
	_unlink_share_link(setting_guard_path())
	var f := FileAccess.open(setting_guard_path(), FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(guard))
	f.close()


func _any_save_exists() -> bool:
	if not get_discovered_slot_ids().is_empty():
		return true
	# Shared data counts too: flipping global_per_profile strands it even
	# when no numbered slot exists yet.
	if FileAccess.file_exists(_global_path()):
		return true
	# The shared file is the default profile's global.sav; a legacy
	# copy still sitting in the root (migration conflict) counts too.
	if profiles != null and FileAccess.file_exists(profiles.global_file_for("default")):
		return true
	return FileAccess.file_exists(LOCAL_DIR + "global.sav")


## Warnings for the two dangerous flips, each a plain String.
## Empty when there is no baseline yet (no save has ever been written) or
## when no save exists any more — in both cases there is nothing to strand
## or break. Called by _ready() (runtime log) and by Project Check.
func get_setting_flip_warnings() -> Array:
	var warnings: Array = []
	var guard := _read_setting_guard()
	if guard.is_empty() or not _any_save_exists():
		return warnings
	if bool(guard.get("global_per_profile", false)) != bool(_setting("global_per_profile", false)):
		warnings.append("Savestead: 'global_per_profile' changed since these saves were written. Shared data (achievements, unlocks) lives in a different file now, so every profile except the default starts with empty shared data — the old shared file is NOT moved. Flip it back, or delete the old saves first if losing that shared data is intended.")
	if str(guard.get("encryption_passphrase_hash", "")) != str(_setting("encryption_passphrase", "")).strip_edges().sha256_text():
		warnings.append("Savestead: 'encryption_passphrase' changed since these saves were written. The passphrase derives the encryption and signing keys, so saves written under the old passphrase can no longer be opened. Change it back, or accept that every existing player's saves are invalidated.")
	return warnings


## with the `global_per_profile` setting ON, each profile
## keeps its own shared-data file (profiles/<id>/global.sav) instead of one
## global.sav shared by every profile. Default OFF = one shared file,
## which is the DEFAULT profile's file (profiles/default/global.sav) —
## nothing save-shaped lives in the saves root itself.
## Toggling the setting does NOT move existing data: the shared file
## stays where it was — and it IS the default profile's file, so the
## default profile keeps its data either way; every other profile simply
## starts with an empty shared file.
## Project Check warns when this flips after saves exist —
## see get_setting_flip_warnings() below.
func _global_per_profile() -> bool:
	return bool(_setting("global_per_profile", false))


## Shared data (achievements, unlocks) lives here. OFF (default): the
## default profile's folder (profiles/default/), common to all
## profiles. ON: the active profile's own folder.
func _global_dir() -> String:
	if profiles == null:
		return LOCAL_DIR + "profiles/default/"
	if _global_per_profile():
		return profiles.folder_for(profiles.get_active_id())
	return profiles.folder_for("default")


func _global_path() -> String:
	if _global_per_profile() and profiles != null:
		return profiles.global_file_for(profiles.get_active_id())
	return _global_dir() + "global.sav"


func _candidate_global_files() -> Array:
	# Derived from the storage layer's single companion enumeration
	# (backups 1..10, delta, cloud/rotation/old leftovers) so the
	# global delete can never drift from delete_file()/slot delete.
	var list: Array = []
	for candidate in SaveStorage.companion_paths(_global_path().get_file()):
		list.append(str(candidate))
	return list


func _location_name(scene_path: String) -> String:
	var names = _setting("location_names", {})
	if typeof(names) == TYPE_DICTIONARY and (names as Dictionary).has(scene_path):
		var value: Variant = names[scene_path]
		if typeof(value) == TYPE_STRING and str(value) != "":
			return str(value).left(256)
	return scene_path.get_file().get_basename().capitalize()


## Percentage (0-100) of the "Completion Flags" from Project Settings that are set. -1 = not used.
func _completion() -> float:
	var list: Variant = _setting("completion_flags", PackedStringArray())
	var total := 0
	var done := 0
	var seen := {}
	for f in list:
		if total >= 4096:
			break
		var name := str(f)
		if seen.has(name):
			continue
		seen[name] = true
		total += 1
		# bool(container) aborted on a forged flag value.
		var value: Variant = flags.get(name, false)
		if (typeof(value) == TYPE_BOOL and bool(value)) \
				or (typeof(value) == TYPE_INT and int(value) != 0) \
				or (typeof(value) == TYPE_FLOAT and is_finite(float(value)) and float(value) != 0.0):
			done += 1
	if total == 0:
		return -1.0
	return 100.0 * done / total


func _unhandled_input(event: InputEvent) -> void:
	# quick-save / quick-load are an EXPLICIT player action, so
	# they are allowed even in "Save Points Only" mode — documented here and
	# report, not silently dead the way they were before. (The
	# ordinary save_game() path still refuses mode 0 without force=true.)
	if not session_active:
		return
	if get_save_mode() == 0 and not _warned_quicksave_mode0:
		_warned_quicksave_mode0 = true
		logger.info("save", "quick-save/quick-load are allowed in 'Save Points Only' mode: they are an explicit player action, unlike automatic saves.")
	if _quick_pressed(event, "quick_save_action"):
		save_game(current_slot, {}, true)
		get_viewport().set_input_as_handled()
	elif _quick_pressed(event, "quick_load_action"):
		load_game(current_slot)
		get_viewport().set_input_as_handled()


## True when the Input Map action chosen in Project Settings (Quick Save / Quick Load Action) was pressed.
func _quick_pressed(event: InputEvent, action_setting: String) -> bool:
	# the fallback is the action name itself, matching
	# the registered default (an untouched default never reaches project.godot).
	var fallback := "savestead_quick_save" if action_setting == "quick_save_action" else "savestead_quick_load"
	var act := str(_setting(action_setting, fallback))
	if act != "" and InputMap.has_action(act):
		return event.is_action_pressed(act)
	return false


func _notification(what: int) -> void:
	if what == NOTIFICATION_EXIT_TREE:
		# A staged-autosave worker must not outlive the manager.
		# Joining here is bounded by one autosave prepare.
		if _staged_thread != null:
			_staged_thread.wait_to_finish()
			_staged_thread = null
		for thumb_slot in _thumb_pending.keys():
			_drop_pending_thumbnail(int(thumb_slot))
		# leave the live-manager group, so a later key
		# rotation never refreshes a freed manager.
		remove_from_group("savestead_live_manager")
		return
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_APPLICATION_PAUSED:
		# save-on-quit is an explicit, developer-enabled setting,
		# so it runs in "Save Points Only" mode too — same documented
		# exception as quick-save.
		# Save_game() only QUEUES the write now, so the
		# wait_writes() below is the synchronous escape hatch that makes
		# the quit save land before the process exits — do not remove it.
		# fallback true, matching the registered default
		# (see _ready() above — an untouched default never reaches project.godot).
		if session_active and bool(_setting("save_on_quit", true)):
			# the quit save is automatic, not a "save here"
			# decision, so it preserves the checkpoint respawn like every
			# other autosave instead of wiping it to the quit-time spot.
			save_game(current_slot, {}, true, null, true)
		_flush_global()
		storage.wait_writes()


# ====================== Where the files are (cloud) ======================

func _storage_mode() -> int:
	return 0


func _resolve_save_dir() -> void:
	_save_dir = profiles.folder_for(profiles.get_active_id())
	var chosen := str(get_user_setting("_save_folder", "")).strip_edges()
	if chosen != "" and not OS.has_feature("web") and not OS.has_feature("mobile"):
		if not _valid_save_folder_path(chosen):
			logger.warn("storage", "the stored save folder is not a valid folder path; the default folder is used.")
		else:
			var root := chosen if chosen.ends_with("/") else chosen + "/"
			# A chosen folder written by an older build holds the
			# default profile's saves in its root; adopt them into
			# profiles/default/ before the folder is used.
			profiles.migrate_legacy_root(root)
			var d := _profile_cloud_dir(root, profiles.get_active_id())
			if DirAccess.dir_exists_absolute(d) or DirAccess.make_dir_recursive_absolute(d) == OK:
				_save_dir = d
			else:
				logger.warn("storage", "the folder chosen by the player can't be used; the default folder is used.")
	DirAccess.make_dir_recursive_absolute(_save_dir)
	storage.set_dir(_save_dir)


## Full path of the folder the saves are in (for a "Saves are stored here" label).
func get_save_folder() -> String:
	return ProjectSettings.globalize_path(_save_dir)


## Absolute paths of every save file: hand them to a cloud SDK.
func get_save_files() -> PackedStringArray:
	var out: PackedStringArray = storage.get_save_files()
	var gp := ProjectSettings.globalize_path(_global_path())
	if FileAccess.file_exists(_global_path()) and not out.has(gp):
		out.append(gp)  # the shared-data file: profiles/default/global.sav, or the active profile's own when global_per_profile is on
	# Player options live outside the saves folder (user://settings.save) but
	# are part of the player's data: a cloud sync that omits them loses them.
	var sp := ProjectSettings.globalize_path(USER_SETTINGS_PATH)
	if FileAccess.file_exists(USER_SETTINGS_PATH) and not out.has(sp):
		out.append(sp)
	return out


## Platform SDK clouds: call after your SDK downloaded newer files.
## Re-detect Steam after your game initializes GodotSteam itself.
## Call this if Steam init happens after Savestead loads; the bridge
## re-checks availability so later saves can mirror to Steam Cloud.
## Safe no-op when Storage Mode is not Platform cloud (Steam).
## Returns true when the Steam bridge is active and Steam is available.
func refresh_steam_status() -> bool:
	push_error("Savestead Lite: Steam Cloud is a Full-edition feature.")
	return false


func refresh_from_cloud() -> Error:
	push_error("Savestead Lite: cloud sync is a Full-edition feature.")
	return ERR_UNAUTHORIZED




func _reload_global() -> void:
	# Global data is profile/folder-scoped. Clear the previous in-memory data
	# even when the destination has no global.sav, or it leaks across profiles.
	global_data = {}
	_global_dirty = false
	if FileAccess.file_exists(_global_path()):
		_load_global()


## the one save-folder path rule, shared by set_save_folder(),
## _load_user_settings() and _resolve_save_dir(): an empty path would
## become root "/" and copy saves there; control characters / relative
## paths are not a chosen folder.
static func _valid_save_folder_path(path: String) -> bool:
	var clean := path.strip_edges()
	if clean == "" or clean.length() > 1024 or clean.begins_with("res://") \
			or not (clean.begins_with("user://") or clean.is_absolute_path()) or Util.has_bad_scheme(path):
		return false
	for i in clean.length():
		if clean.unicode_at(i) < 32:
			return false
	# The absolute spelling of the project folder (or a symlink
	# into it) slipped past the res:// prefix check: saves,
	# profiles and the trash then lived inside the project.
	if Util.path_is_inside(clean, ["res://"]):
		return false
	# The user:// root itself holds Savestead's own files (settings,
	# device id, sync records, key backup): saves living there put
	# slot/global/trash names in the same namespace, and a template
	# or global name could render over that state.
	if Util.canonical_path(clean).to_lower() == Util.canonical_path("user://").to_lower():
		return false
	# An ancestor of the user root (the filesystem root through
	# a symlink included) puts saves in the namespace around
	# Savestead's own files; a socket/file/FIFO folder (or one
	# under such an entry) can never hold saves, and mkdir
	# replaced the socket while the switch reported success.
	var clean_canon := Util.fold_case(Util.canonical_path(clean))
	var user_canon := Util.fold_case(Util.canonical_path("user://"))
	var clean_prefix := clean_canon if clean_canon.ends_with("/") else clean_canon + "/"
	if user_canon.begins_with(clean_prefix) \
			or Util.existing_path_is_not_dir(clean):
		return false
	# Savestead's own user:// folders (share scratch, exports,
	# game settings, UUID registry): saves living there are
	# overwritten/deleted by share, export and settings writes
	# while the folder switch reported success.
	if Util.path_is_inside(clean, ["user://savestead_share_tmp",
			"user://savestead_exports", "user://settings",
			"user://save_slots"]):
		return false
	# Inside the panel readable-export folder too (a custom one
	# is not in the list above): saves there sit in the export
	# namespace, beside plaintext readable copies.
	if Util.path_is_inside(clean, [Util.panel_export_dir()]):
		return false
	return true


## True when switching the save folder to `dest_dir` during the live
## session would let the next autosave silently overwrite a DIFFERENT
## save already sitting in the destination under the live slot (or a
## rotating autosave slot). The session was loaded from the current
## folder, so its state is not the destination save's descendant —
## the same silent-overwrite class as refresh_from_cloud() during a
## session. An empty destination, or one holding byte-identical
## files (the same saves, e.g. copied earlier), is safe to adopt.
func _folder_switch_would_clobber(dest_dir: String) -> bool:
	if not session_active or current_slot < 1 or storage == null:
		return false
	var slots: Array = [current_slot]
	for s in get_autosave_slots():
		if not slots.has(int(s)):
			slots.append(int(s))
	for slot in slots:
		for suffix in ["", ".delta"]:
			var dest_path: String = dest_dir.path_join(storage.slot_name(int(slot)) + suffix)
			if not FileAccess.file_exists(dest_path):
				continue
			var cur_path: String = _slot_path(int(slot)) + suffix
			if not FileAccess.file_exists(cur_path):
				return true
			if FileAccess.get_file_as_bytes(dest_path) != FileAccess.get_file_as_bytes(cur_path):
				return true
	return false

## The player's own folder (storage_mode 1, "Player's own cloud folder").
## choosing a folder is NO LONGER gated on storage_mode:
## any game can let the player pick a folder (a local drive, a synced
## folder, an external disk). storage_mode 1 only decides whether the
## folder is *suggested* as a cloud folder at startup (_resolve_save_dir).
## True when two save-folder paths name the same directory, however
## they are spelled (user://saves/ vs its absolute form, trailing
## slash or not). A same-folder "switch" is a no-op: treating it as
## a real switch cancelled every pending scheduled/staged save and
## reloaded global data over a folder that never changed.
static func _same_save_dir(a: String, b: String) -> bool:
	# Canonical: the same folder spelled through a symlink (or
	# a case variant) was treated as a real switch — pending
	# scheduled/staged saves were cancelled and global reloaded
	# over a folder that never changed.
	var na := Util.canonical_path(a).to_lower()
	var nb := Util.canonical_path(b).to_lower()
	return na != "" and na == nb


## The root of the current save tree: the chosen folder when the
## active save dir lives under it, else the default saves root.
func _save_tree_root() -> String:
	var chosen := str(get_user_setting("_save_folder", "")).strip_edges()
	if chosen != "" and _valid_save_folder_path(chosen):
		var root := chosen if chosen.ends_with("/") else chosen + "/"
		if Util.path_is_inside(_save_dir, [root]):
			return root
	return LOCAL_DIR


## Collect the save files of a whole save tree (profiles/<id> for
## every profile, the default included, + every profile's .trash
## entries) as paths relative to `root`. Copying only
## the ACTIVE profile's folder left every other profile's saves and
## the trash behind in the old folder while set_save_folder()
## reported a completed copy — they appeared deleted. Returns
## false on a symlinked directory (never followed: it could aim
## the copy outside the tree) or an unreadable folder.
func _collect_save_tree(root: String, rel: String, out: Array, depth: int) -> bool:
	if depth > 8 or out.size() > 100000:
		return false
	var dir_path := root.path_join(rel) if rel != "" else root
	var d := DirAccess.open(dir_path)
	if d == null:
		return rel == ""  # a missing subfolder holds nothing
	d.include_hidden = true
	var in_trash := rel == ".trash" or rel.begins_with(".trash/") or "/.trash/" in rel or rel.ends_with("/.trash")
	for f in d.get_files():
		# Trash entries are archived user data: every file in
		# one copies, staging companions included — skipping
		# "transient" names there split the entry on a folder
		# switch while the copy reported success.
		if not in_trash and storage._is_transient(f):
			continue
		if in_trash or storage._is_save_file(f):
			out.append(rel.path_join(f) if rel != "" else f)
	for child in d.get_directories():
		if d.is_link(child):
			logger.error("storage", "save folder copy refused: '%s' is a link; nothing was copied" % child)
			return false
		if rel == "" and child != "profiles" and child != ".trash":
			continue
		if rel == "profiles" or rel.begins_with("profiles/") or in_trash or child == ".trash" or child == "profiles":
			if not _collect_save_tree(root, rel.path_join(child) if rel != "" else child, out, depth + 1):
				return false
	return true


## A destination already holding DIFFERENT tree metadata — a
## profiles.json naming another active profile, an extra profile
## subtree or trash entry, an extra save file, an install secret
## — mixed two trees while the folder switch reported success:
## the copied saves sat under the destination's old metadata and
## the next launch opened that other tree. Identical files are
## fine; unrelated files at the root are the player's own.
## True when `f` is a companion of a reserved root name
## (".key_migration.json.old", "settings.save.sha256"): the
## destination holding only that companion is a different tree.
static func _reserved_companion(f: String, reserved: Array) -> bool:
	var folded := Util.fold_case(f)
	for name in reserved:
		if folded.begins_with(str(name) + "."):
			return true
	return false


func _destination_tree_conflict(dest_root: String, src_root: String, rels: Array) -> String:
	var rel_set := {}
	for rel in rels:
		rel_set[Util.fold_case(str(rel))] = true
	# Every Savestead-owned root name (and its companions, and
	# the preserved-corrupt profile list), not only the first
	# few: a destination holding only uuid_registry.json, a
	# profiles.json.corrupt-<stamp> list, or another owned file
	# is a different tree, and copying into it merged the two.
	# "profiles.json" is in the list for its companions
	# ("profiles.json.tmp" / ".old" / ".sha256"): the file
	# itself is judged identical-or-conflict above, but a lone
	# companion is another tree's metadata and merged silently.
	var reserved := [".install", ".savestead_setting_guard.json",
			".key_migration.json", "settings.save", "profiles.json",
			"settings.save.bak", "settings.save.tmp",
			"uuid_registry.json", "savestead_device.id",
			"savestead_cloud_sync.json", "savestead_folder_sync.json",
			"savestead_steam_sync.json", "savestead_panel_settings.cfg",
			"savestead_first_run.cfg", "savestead_key_backup.json",
			"savestead_keys_export.txt", "game_settings.json"]
	var stack: Array = [""]
	while not stack.is_empty():
		var rel_dir := str(stack.pop_back())
		var d := DirAccess.open(dest_root.path_join(rel_dir) if rel_dir != "" else dest_root)
		if d == null:
			continue
		d.include_hidden = true
		for f in d.get_files():
			var rel := rel_dir.path_join(f) if rel_dir != "" else f
			if rel_set.has(Util.fold_case(rel)):
				continue
			if rel_dir == "" and f == "profiles.json":
				if FileAccess.get_file_as_bytes(dest_root.path_join(f)) \
						!= FileAccess.get_file_as_bytes(src_root.path_join(f)):
					return rel
				continue
			# A tree-folder name held by a plain file
			# (".trash" / "profiles" / ".cloud_tmp" /
			# "_unverified_<stamp>" as a file) blocks that
			# part of the tree while the switch reported
			# success; it is tree metadata, not a foreign file.
			# A trailing-dot/space or ADS spelling of a reserved
			# name ("settings.save ", "settings.save:stream") IS
			# that reserved file on Windows.
			var folded_f := Util.fold_case(f.split(":")[0].rstrip(". \t"))
			if rel_dir == "" and not (storage._is_save_file(f) \
					or storage._is_save_file(folded_f) \
					or folded_f in reserved \
					or folded_f in [".trash", "profiles",
						".cloud_tmp", ".cloud_conflict"] \
					or folded_f.begins_with("_unverified_") \
					or folded_f.begins_with("profiles.json.corrupt-") \
					or Util.is_8_3_alias_of(f, reserved \
							+ [".trash", "profiles", ".cloud_tmp", ".cloud_conflict"] \
							+ Array(rel_set.keys())) \
					or _reserved_companion(folded_f, reserved)):
				continue
			return rel
		for child in d.get_directories():
			# A reserved root name held by a DIRECTORY
			# (".install/" / "settings.save/" /
			# "profiles.json/") blocks that owned file in the
			# new tree while the switch reported success.
			var folded_child := Util.fold_case(child.split(":")[0].rstrip(". \t"))
			if rel_dir == "" and (folded_child in reserved \
					or _reserved_companion(child.split(":")[0].rstrip(". \t"), reserved) \
					or storage._is_save_file(child) \
					or Util.is_8_3_alias_of(child, reserved \
							+ [".trash", "profiles", ".cloud_tmp", ".cloud_conflict"] \
							+ Array(rel_set.keys())) \
					or storage._is_save_file(folded_child)):
				return child
			# A tree-folder name under a trailing/ADS/case spelling
			# ("profiles " / ".trash." / "PROFILES") IS that tree
			# folder on Windows/macOS: its contents merged two
			# trees while the switch reported success, and the
			# exact-name walk below never entered it.
			if rel_dir == "" and folded_child in ["profiles", ".trash",
					".cloud_tmp", ".cloud_conflict"] and child != folded_child:
				return child
			# The cloud staging/conflict folders and the key
			# quarantine folders are tree content too: a
			# destination holding saves only inside one of
			# them is a different tree, not an empty folder.
			if rel_dir == "" and child != "profiles" and child != ".trash" \
					and child != ".cloud_tmp" and child != ".cloud_conflict" \
					and not folded_child.begins_with("_unverified_"):
				continue
			var child_rel := rel_dir.path_join(child) if rel_dir != "" else child
			if d.is_link(child):
				return child_rel
			if child_rel.count("/") < 8:
				stack.append(child_rel)
	return ""


## Copy the whole current save tree into `dest_root` with the same
## discipline as storage.copy_saves_to(): a different file already
## in the destination refuses the whole copy before anything is
## copied, identical bytes are fine, and a failed copy removes
## what it created.
func _copy_save_tree_to(dest_root: String) -> Error:
	storage.wait_writes()
	var src_root := _save_tree_root()
	if Util.canonical_path(src_root).to_lower() == Util.canonical_path(dest_root).to_lower():
		return OK
	# Adopt a legacy flat tree in place first, so the copy carries the
	# profiles/<id>/ layout — never root-level saves into the new root.
	if profiles != null:
		profiles.migrate_legacy_root(src_root)
	var rels: Array = []
	if not _collect_save_tree(src_root, "", rels, 0):
		return ERR_FILE_CANT_WRITE
	for rel in rels:
		# A root-level save (or root .trash entry) still here means the
		# legacy migration hit a conflict and left it behind; copying
		# it would recreate the flat layout in the destination while
		# reporting a whole-tree copy. Refuse, copying nothing.
		if not str(rel).contains("/") or str(rel).begins_with(".trash/"):
			logger.error("storage", "save folder copy refused: '%s' is a legacy save still in the saves root (see the migration conflict above); resolve it first, nothing was copied" % str(rel))
			return ERR_ALREADY_EXISTS
	# Two source paths that fold to one ("slot_1.sav" +
	# "SLOT_1.SAV") cannot both live in a case-insensitive
	# destination: the second copy overwrote the first while
	# the folder switch reported success.
	var folded_rels := {}
	for rel in rels:
		if folded_rels.has(Util.fold_case(str(rel))):
			logger.error("storage", "save folder copy refused: '%s' collides with another save file name when case is folded; nothing was copied" % str(rel))
			return ERR_ALREADY_EXISTS
		folded_rels[Util.fold_case(str(rel))] = true
	var tree_conflict := _destination_tree_conflict(dest_root, src_root, rels)
	if tree_conflict != "":
		logger.error("storage", "save folder copy refused: the destination already holds '%s' from a different save tree; nothing was copied" % tree_conflict)
		return ERR_ALREADY_EXISTS
	# A stale companion of a copied save already sitting in the
	# destination (".bak11.stage" of its previous occupant) would
	# mix two occupants while the switch reported success.
	if storage != null and storage.has_method("destination_stale_conflict"):
		var by_dir := {}
		for rel in rels:
			var dir_rel := str(rel).get_base_dir()
			if not by_dir.has(dir_rel):
				by_dir[dir_rel] = []
			(by_dir[dir_rel] as Array).append(str(rel).get_file())
		for dir_rel in by_dir:
			var dest_dir: String = dest_root.path_join(str(dir_rel)) if str(dir_rel) != "" else dest_root
			var conflict: String = storage.destination_stale_conflict(by_dir[dir_rel], dest_dir)
			if conflict != "":
				logger.error("storage", "save folder copy refused: the destination already holds '%s', a stale file of a save being copied; nothing was copied" % conflict)
				return ERR_ALREADY_EXISTS
	var to_copy: Array = []
	var pre_existing := {}
	for rel in rels:
		var target := dest_root.path_join(str(rel))
		# A symlinked component INSIDE the destination (a
		# planted dest/profiles link, or a dangling link squatting
		# on dest/slot_2.sav) aimed the copy outside the chosen
		# folder while reporting a completed copy — the saves
		# were not in the destination at all. The destination
		# root itself may be a link (the player's chosen folder);
		# nothing below it may be.
		var probe := DirAccess.open("user://")
		var prefix := ""
		var linked := false
		for part in str(rel).split("/"):
			prefix = part if prefix == "" else prefix + "/" + part
			if probe != null and probe.is_link(dest_root.path_join(prefix)):
				linked = true
				break
		if linked:
			logger.error("storage", "save folder copy refused: '%s' is a link inside the destination; nothing was copied" % rel)
			return ERR_ALREADY_EXISTS
		if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(target)):
			logger.error("storage", "save folder copy refused: '%s' is blocked by a folder in the destination; nothing was copied" % rel)
			return ERR_ALREADY_EXISTS
		if FileAccess.file_exists(target):
			if FileAccess.get_md5(src_root.path_join(str(rel))) != FileAccess.get_md5(target):
				logger.error("storage", "save folder copy refused: the destination already holds a different '%s'; nothing was copied" % rel)
				return ERR_ALREADY_EXISTS
			# Identical bytes may be a hard link aliasing another
			# file (links below the root are refused above, hard
			# links are invisible): install a real copy instead
			# of reporting one that does not live here.
			pre_existing[rel] = true
		to_copy.append(rel)
	var created: Array = []
	for rel in to_copy:
		var target := dest_root.path_join(str(rel))
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(target.get_base_dir()))
		if DirAccess.copy_absolute(ProjectSettings.globalize_path(src_root.path_join(str(rel))), ProjectSettings.globalize_path(target)) != OK \
				or FileAccess.get_md5(src_root.path_join(str(rel))) != FileAccess.get_md5(target):
			for made in created:
				DirAccess.remove_absolute(ProjectSettings.globalize_path(str(made)))
			if pre_existing.has(rel):
				# Identical bytes were there before the copy; a
				# rollback must not delete the destination's own
				# copy. One restore attempt for the failed file.
				DirAccess.copy_absolute(ProjectSettings.globalize_path(src_root.path_join(str(rel))), ProjectSettings.globalize_path(target))
			elif FileAccess.file_exists(target):
				DirAccess.remove_absolute(ProjectSettings.globalize_path(target))
			return ERR_FILE_CANT_WRITE
		if not pre_existing.has(rel):
			created.append(target)
	return OK

func set_save_folder(path: String, copy_existing := true) -> Error:
	if _loading:
		return ERR_BUSY
	var clean_path := path.strip_edges()
	if not _valid_save_folder_path(clean_path):
		return ERR_FILE_BAD_PATH
	var flush_err := _flush_global()
	if flush_err != OK:
		logger.error("storage", "save-folder switch refused: shared data could not be written first (%d); it is kept in memory so the switch can be retried" % flush_err)
		return flush_err
	var root := clean_path if clean_path.ends_with("/") else clean_path + "/"
	for tree_root in [LOCAL_DIR, _save_tree_root()]:
		var canon_root := Util.canonical_path(root).to_lower()
		var canon_tree := Util.canonical_path(str(tree_root)).to_lower()
		# Lexical spelling too: a link inside the trash pointing
		# OUT canonicalises outside, but the stored pointer
		# lives in the trash — emptying it orphans the folder.
		var lex_root := ProjectSettings.globalize_path(root).simplify_path().trim_suffix("/").to_lower()
		var lex_tree := ProjectSettings.globalize_path(str(tree_root)).simplify_path().trim_suffix("/").to_lower()
		# The mirror image: a destination that CONTAINS the
		# current tree (its parent folder) left the old tree
		# inside the new save folder as a second copy that
		# delete/trash never look at — the same refusal
		# copy_saves_to already makes for an ancestor.
		if (canon_root != canon_tree and canon_root.begins_with(canon_tree + "/")) \
				or (lex_root != lex_tree and lex_root.begins_with(lex_tree + "/")) \
				or (canon_root != canon_tree and canon_tree.begins_with(canon_root + "/")) \
				or (lex_root != lex_tree and lex_tree.begins_with(lex_root + "/")):
			logger.error("storage", "save-folder switch refused: '%s' is inside the current saves data; choose a folder outside it." % clean_path)
			return ERR_FILE_BAD_PATH
	# The panel readable-export folder itself, or a folder
	# containing it: readable exports would then sit inside the
	# saves data, and every readable export fails against its own
	# guard while the switch reported success.
	var panel_dir := Util.panel_export_dir()
	if Util.path_is_inside(panel_dir, [root]):
		logger.error("storage", "save-folder switch refused: '%s' is or contains the panel readable-export folder; choose a folder outside it." % clean_path)
		return ERR_FILE_BAD_PATH
	# Adopt a legacy flat destination in place first, so its saves
	# are judged (and kept) under profiles/default/ instead of
	# sitting in the new root where nothing would ever read them.
	profiles.migrate_legacy_root(root)
	var d := _profile_cloud_dir(root, profiles.get_active_id())
	if not DirAccess.dir_exists_absolute(root) or not (DirAccess.dir_exists_absolute(d) or DirAccess.make_dir_recursive_absolute(d) == OK):
		return ERR_FILE_BAD_PATH
	storage.wait_writes()
	if _same_save_dir(d, _save_dir):
		# Already there (however the path was spelled): a no-op
		# switch must not cancel pending saves or reload global.
		return OK
	if _folder_switch_would_clobber(d):
		logger.error("storage", "save-folder switch refused: that folder already holds a different save in slot %d, and the live session's next autosave would silently overwrite it. Call end_session() first, then switch folders and load that save." % current_slot)
		return ERR_ALREADY_EXISTS
	if copy_existing:
		var copy_err: Error = _copy_save_tree_to(root)
		if copy_err != OK:
			logger.error("storage", "could not copy saves to the new folder: %d" % copy_err)
			return copy_err
	var previous_folder_setting: Variant = user_settings.get("_save_folder", null)
	var had_folder_setting := user_settings.has("_save_folder")
	user_settings["_save_folder"] = {"v": clean_path, "kind": 0, "arg": ""}
	if not _save_user_settings():
		if had_folder_setting:
			user_settings["_save_folder"] = previous_folder_setting
		else:
			user_settings.erase("_save_folder")
		logger.error("storage", "could not persist the new save-folder setting; active folder was not changed")
		return ERR_FILE_CANT_WRITE
	# a staged capture / pending thumbnail from the old
	# folder must not land in the new one.
	_cancel_staged_autosave("the save folder changed")
	if scheduler != null:
		scheduler.clear()  # scheduled saves belong to the old folder
	for thumb_slot in _thumb_pending.keys():
		_drop_pending_thumbnail(int(thumb_slot))
	_save_dir = d
	storage.set_dir(d)
	_summary_cache.clear()
	_last_save_fingerprint.clear()
	_last_save_stamp.clear()
	_pending_save_fingerprint.clear()
	_sync_clocks.clear()
	_last_thumb.clear()
	if FileAccess.file_exists(_global_path()):
		_reload_global()
	else:
		_mark_global_dirty()
	_emit_event("save_folder_changed", [d])
	_emit_event("files_changed")
	return OK


## Back to the default save folder. Returns OK, ERR_BUSY during a
## load, or ERR_FILE_CANT_WRITE when the reset could not be persisted
## (the active folder is then unchanged) — callers can tell the
## player instead of the button silently doing nothing.
func reset_save_folder() -> Error:
	if _loading:
		return ERR_BUSY
	var flush_err := _flush_global()
	if flush_err != OK:
		logger.error("storage", "save-folder reset refused: shared data could not be written first (%d); it is kept in memory so the reset can be retried" % flush_err)
		return flush_err
	storage.wait_writes()
	var dest_dir: String = profiles.folder_for(profiles.get_active_id())
	if _same_save_dir(dest_dir, _save_dir):
		# Already on the default folder: only the pointer (if a
		# custom folder naming this same directory was set) is
		# cleared. The full reset path cancelled every pending
		# scheduled/staged save and reloaded global data for a
		# folder that never changed — a no-op destroying work.
		var prior_setting: Variant = user_settings.get("_save_folder", null)
		var had_setting := user_settings.has("_save_folder")
		user_settings.erase("_save_folder")
		if not _save_user_settings():
			if had_setting:
				user_settings["_save_folder"] = prior_setting
			logger.error("storage", "could not persist save-folder reset; active folder was not changed")
			return ERR_FILE_CANT_WRITE
		return OK
	if _folder_switch_would_clobber(dest_dir):
		logger.error("storage", "save-folder reset refused: the default folder already holds a different save in slot %d, and the live session's next autosave would silently overwrite it. Call end_session() first, then reset the folder and load that save." % current_slot)
		return ERR_ALREADY_EXISTS
	var previous_folder_setting: Variant = user_settings.get("_save_folder", null)
	var had_folder_setting := user_settings.has("_save_folder")
	user_settings.erase("_save_folder")
	if not _save_user_settings():
		if had_folder_setting:
			user_settings["_save_folder"] = previous_folder_setting
		logger.error("storage", "could not persist save-folder reset; active folder was not changed")
		return ERR_FILE_CANT_WRITE
	_cancel_staged_autosave("the save folder changed")
	if scheduler != null:
		scheduler.clear()  # scheduled saves belong to the old folder
	for thumb_slot in _thumb_pending.keys():
		_drop_pending_thumbnail(int(thumb_slot))
	_save_dir = dest_dir
	storage.set_dir(_save_dir)
	_summary_cache.clear()
	_last_save_fingerprint.clear()
	_last_save_stamp.clear()
	_pending_save_fingerprint.clear()
	_sync_clocks.clear()
	_last_thumb.clear()
	_reload_global()
	_emit_event("save_folder_changed", [_save_dir])
	return OK


func _profile_cloud_dir(root: String, profile_id: String) -> String:
	# One layout in every tree, default included: profiles/<id>/.
	return root.path_join("profiles").path_join(profile_id) + "/"


# ====================== Backups (via storage) ======================

## The older copies kept for a slot: [{index: 1 (newest) ..., time: unix}]
func get_backups(slot: int) -> Array:
	if not _valid_slot(slot):
		return []
	var out: Array = []
	for entry in storage.get_backups(slot):
		if int((entry as Dictionary).get("index", 0)) == 1:
			out.append(entry)
	return out


## Puts an older copy back as the slot's save ("restore the previous version"). 1 = the newest backup.
## Content fingerprint of a slot's main + delta files ("" when
## absent), for judging whether an operation actually replaced
## them — a partial restore that installed the backup and then
## reported failure must still supersede the pending save that
## would otherwise overwrite it. (Lite writes no deltas; a
## stale sidecar from a Full-written folder still counts.)
func _slot_files_fingerprint(slot: int) -> String:
	var path := _slot_path(slot)
	return FileAccess.get_md5(path) + "|" + FileAccess.get_md5(path + ".delta")


func restore_backup(slot: int, index: int = 1) -> Error:
	## LITE EDITION: exactly one backup exists (backup_count is forced to 1),
	## so only index 1 can ever be restored. Any other index is refused here
	## with ERR_INVALID_PARAMETER instead of failing deep in storage.
	if _loading:
		return ERR_BUSY
	if not _valid_slot(slot):
		return ERR_INVALID_PARAMETER
	if index != 1:
		push_error("Savestead Lite: only 1 backup is kept (index 1); restoring older backups is a Full-edition feature.")
		return ERR_INVALID_PARAMETER
	# Installing the backup under the live session reported success,
	# then the next autosave silently overwrote it with the live state.
	if session_active and current_slot == slot:
		logger.error("save", "Backup restore refused: slot %d is the live session's slot, so the next autosave would silently overwrite the restored save with the live state. Call end_session() first, then retry." % slot)
		return ERR_BUSY
	# A pending async write flushed by wait_writes() rotates
	# the backup chain first, so index 1 afterwards is a
	# different generation than the one the caller picked
	# (the pre-async main, not the backup they saw) while the
	# restore reported success. Pin the picked backup by
	# content before flushing and restore that generation
	# wherever rotation moved it; if it is gone entirely,
	# refuse rather than silently restore another one.
	var wanted_hash := ""
	for listed in storage.get_backups(slot):
		if int(listed.get("index", 0)) == index:
			var wanted_path: String = storage.dir + storage.backup_name(storage.slot_name(slot), index)
			wanted_hash = FileAccess.get_sha256(wanted_path)
	storage.wait_writes()
	if wanted_hash != "":
		var remapped := 0
		for backup in storage.get_backups(slot):
			var candidate: String = storage.dir + storage.backup_name(storage.slot_name(slot), int(backup.get("index", 0)))
			if FileAccess.get_sha256(candidate) == wanted_hash:
				remapped = int(backup.get("index", 0))
				break
		if remapped == 0:
			return ERR_FILE_NOT_FOUND
		index = remapped
	var before_restore := _slot_files_fingerprint(slot)
	var err: Error = storage.restore_backup(slot, index)
	if err != OK and _slot_files_fingerprint(slot) != before_restore:
		_supersede_pending_saves(slot, "a backup restore superseded it")
		_invalidate_slot_caches(slot)
	if err == OK:
		_supersede_pending_saves(slot, "a backup restore superseded it")
		# A stale delta sidecar (e.g. from a Full-written folder)
		# must not overlay the restored base; its deletion is checked.
		var delta_err: Error = storage.delete_file(_slot_path(slot) + ".delta")
		# The thumbnail pictures the newer save just replaced; keeping
		# it would show the wrong moment for the restored save.
		var thumb_err := _clear_slot_thumbnail(slot)
		if delta_err != OK:
			logger.error("storage", "backup restored, but its stale delta sidecar could not be removed: %d" % delta_err)
			return delta_err
		# Restored file replaced the live one: a stale fingerprint
		# would let the next autosave skip writing the live session.
		_invalidate_slot_caches(slot)
		_emit_event("files_changed")
		if thumb_err != OK:
			logger.error("storage", "backup restored, but its stale thumbnail could not be removed: %d" % thumb_err)
			return thumb_err
	return err


# ====================== Trash (via storage) ======================
## Deleted saves are not destroyed: delete_slot() moves them to a trash
## folder inside the saves directory, and these three calls are what the
## editor panel's Save Inspector tab (Trash section) uses to list / restore / empty it. The
## entries are {name, slot, size, deleted_at} (plus the storage keys id /
## time / files). A restore refuses to overwrite a live save.
func list_trash() -> Array:
	if storage == null:
		return []
	var out := []
	for entry in storage.list_trash():
		var d: Dictionary = (entry as Dictionary).duplicate()
		d["name"] = str(d.get("id", ""))
		d["deleted_at"] = int(d.get("time", 0))
		out.append(d)
	return out


## Drop every in-memory cache that describes slot `slot`'s file:
## summary, sync clock, fingerprints, pending thumbnail. (Lite has
## no delta cache to drop.)
## Used after an operation replaced the file underneath the manager
## (trash restore, cloud sync/refresh) so no stale cache can skip,
## merge against, or describe the replaced save.
func _invalidate_slot_caches(slot: int) -> void:
	_summary_cache.erase(slot)
	_sync_clocks.erase(slot)
	_last_save_fingerprint.erase(slot)
	_last_save_stamp.erase(slot)
	_pending_save_fingerprint.erase(slot)
	_drop_pending_thumbnail(slot)
	_last_thumb.erase(slot)


func restore_from_trash(trash_name: String) -> bool:
	if _loading:  #
		return false
	if storage == null:
		return false
	_restored_trash_slot = -1
	for entry in storage.list_trash():
		if typeof(entry) == TYPE_DICTIONARY and (str((entry as Dictionary).get("id", "")) == trash_name \
				or str((entry as Dictionary).get("name", "")) == trash_name):
			var restore_slot := int((entry as Dictionary).get("slot", -1))
			# Restoring onto the LIVE slot (possible when the live
			# session has not saved yet, so no file blocks the restore)
			# reported success, then the next autosave silently
			# overwrote the restored save with the live state.
			if session_active and current_slot == restore_slot:
				logger.error("save", "Trash restore refused: slot %d is the live session's slot, so the next autosave would silently overwrite the restored save with the live state. Call end_session() first, then retry." % restore_slot)
				return false
			_restored_trash_slot = restore_slot
			break
	storage.wait_writes()
	var before_trash := _slot_files_fingerprint(_restored_trash_slot) if _restored_trash_slot >= 1 else ""
	var err: Error = storage.restore_from_trash(trash_name)
	if err != OK and _restored_trash_slot >= 1 \
			and _slot_files_fingerprint(_restored_trash_slot) != before_trash:
		_supersede_pending_saves(_restored_trash_slot, "a trash restore superseded it")
		_invalidate_slot_caches(_restored_trash_slot)
	if err == OK:
		if _restored_trash_slot >= 1:
			_supersede_pending_saves(_restored_trash_slot, "a trash restore superseded it")
			_invalidate_slot_caches(_restored_trash_slot)
		_summary_cache.clear()
		_emit_event("files_changed")
		return true
	logger.warn("trash", "could not restore '%s' from the trash: %s" % [trash_name, error_string(err)])
	return false


## Empties the trash. Returns how many entries were removed, or -1 when
## the trash could not be emptied.
func empty_trash() -> int:
	if _loading:  #
		return -1
	if storage == null:
		return -1
	var count: int = storage.list_trash().size()
	if storage.clear_trash() != OK:
		return -1
	_emit_event("files_changed")
	return count


## Copies a slot (use it for a "backup before the boss" button).
## the copy now includes the source slot's backups and
## thumbnail, re-encoded for the destination slot (their signature is bound
## to the slot name, so a raw file copy would corrupt them).
func copy_slot(from_slot: int, to_slot: int) -> Error:
	push_error("Savestead Lite: slot copying (Lite has one slot) is a Full-edition feature.")
	return ERR_UNAUTHORIZED


# ====================== Share / transfer ======================
## One-line share codes and .ssave files for a slot, protected with the
## game's OWN keys. This is the protected replacement for SSSaveShare's
## unprotected SV1 codes: the envelope payload is encrypted and/or signed
## with the game's protection keys whenever protection is on, so a shared
## code cannot be read or forged by anyone who receives it. With
## protection off the envelope is plain (same as SSSaveShare) — there is
## nothing to protect it with. Import re-validates with the game's own
## validator, exactly like a normal load.
## Prefix "SV2:" marks the protected form. SV1 codes are deliberately NOT
## accepted by import_slot_from_string() — import those through
## SSSaveShare.import_code(), which keeps the old unprotected path.

## Prefix of a protected share code (see export_slot_to_string).
const SHARE_CODE_PREFIX := "SV2:"


## unlink a planted symlink at a predictable share/settings
## staging path instead of writing through it.
func _unlink_share_link(path: String) -> void:
	# Hard links alias like symlinks for a truncating WRITE
	# but is_link() cannot see them: unlink any plain file
	# sitting at this staging path, never write through it.
	var probe := DirAccess.open("user://")
	if probe != null and (probe.is_link(path) or (FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Export a slot as a one-line share code. Returns
## {"ok": bool, "code": String, "error": Error}.
func export_slot_to_string(slot: int) -> Dictionary:
	push_error("Savestead Lite: .ssave export is a Full-edition feature.")
	return {"ok": false, "error": ERR_UNAUTHORIZED, "code": ""}


## Import a protected (SV2:) share code into a slot, which must be empty.
## The code is verified (envelope SHA-256, then the game's own keys and
## validator) before anything is written; a bad code returns an Error and
## writes nothing. Returns an Error code.
func import_slot_from_string(code: String, target_slot: int, allow_overwrite := false) -> Error:
	push_error("Savestead Lite: .ssave import is a Full-edition feature.")
	return ERR_UNAUTHORIZED


## Export a slot as a protected .ssave file (same envelope as the share
## code, written to a file instead). Returns an Error code.
func export_slot_to_file(slot: int, target_path: String, overwrite := false) -> Error:
	push_error("Savestead Lite: .ssave export is a Full-edition feature.")
	return ERR_UNAUTHORIZED


## Import a .ssave file into a slot (same verification as
## import_slot_from_string). Returns an Error code.
func import_slot_from_file(source_path: String, target_slot: int, allow_overwrite := false) -> Error:
	push_error("Savestead Lite: .ssave import is a Full-edition feature.")
	return ERR_UNAUTHORIZED


# ====================== Slot names ======================
## Names are stored in the shared data - keyed "profile:slot" so each profile has its own names.

func get_slot_name(slot: int) -> String:
	var n: Variant = global_data.get("_slot_names", {})
	if typeof(n) != TYPE_DICTIONARY:
		return ""
	var key := "%s:%d" % [profiles.get_active_id(), slot]
	var names: Dictionary = n
	if names.has(key):
		return str(names[key])
	# legacy save: names were stored under the bare "slot" key in the default profile
	if profiles.get_active_id() == "default" and names.has(str(slot)):
		return str(names[str(slot)])
	return ""


## Empty text = back to the default title. Control characters are removed, up to slot_name_max_length characters (24 by default).
## Returns OK only when the name actually persisted (the shared file
## is flushed now, not deferred): a void return let menus announce a
## rename that reverted on the next launch when the flush failed, and
## an invalid slot looked exactly like a successful rename.
## slot_renamed fires only on success; on failure the new name stays
## in memory (dirty) so save_global() can retry the flush.
func set_slot_name(slot: int, text: String) -> Error:
	if not _valid_slot(slot):
		return ERR_INVALID_PARAMETER
	var clean := text.strip_edges().strip_escapes().left(maxi(1, slot_name_max_length))
	var n: Dictionary = (global_data.get("_slot_names", {}) as Dictionary).duplicate() if typeof(global_data.get("_slot_names", {})) == TYPE_DICTIONARY else {}
	var key := "%s:%d" % [profiles.get_active_id(), slot]
	# The bare legacy key belongs to the default profile: setting or
	# clearing a name there must retire it too, or the legacy name
	# resurrects the moment the profile key is cleared.
	if profiles.get_active_id() == "default":
		n.erase(str(slot))
	if clean == "":
		n.erase(key)
	else:
		n[key] = clean
	var err := _set_global("_slot_names", n, true)
	if err != OK:
		return err
	err = _flush_global()
	if err != OK:
		logger.error("storage", "slot %d name could not be persisted (error %d); it is kept in memory so save_global() can retry it" % [slot, err])
		return err
	_emit_event("slot_renamed", [slot])
	return OK


func _erase_slot_name(slot: int) -> void:
	var n: Variant = global_data.get("_slot_names", {})
	if typeof(n) != TYPE_DICTIONARY:
		return
	var key := "%s:%d" % [profiles.get_active_id(), slot]
	var erased: bool = (n as Dictionary).erase(key)
	if profiles.get_active_id() == "default":
		erased = (n as Dictionary).erase(str(slot)) or erased
	if erased:
		_mark_global_dirty()


func _with_name(slot: int, info: Dictionary) -> Dictionary:
	info["name"] = get_slot_name(slot)
	return info


# ====================== Validation helpers ======================

func _valid_slot(slot: int) -> bool:
	return slot == 1


## With `deep=false` the section Dictionary itself is returned
## (no copy) — only for callers that own the source Dictionary or only read
## the section (load transaction, validation). Default stays a deep copy.
func _dict(data: Dictionary, key: String, deep := true) -> Dictionary:
	var v: Variant = data.get(key, {})
	if typeof(v) != TYPE_DICTIONARY:
		return {}
	if not deep:
		return v
	return (v as Dictionary).duplicate(true)


func _finite_pos(p: Variant) -> bool:
	if typeof(p) == TYPE_VECTOR2:
		return is_finite(p.x) and is_finite(p.y)
	if typeof(p) == TYPE_VECTOR3:
		return is_finite(p.x) and is_finite(p.y) and is_finite(p.z)
	return false


## A tampered/garbled respawn can't send the player to NaN / a non-scene path.
func _clean_respawn(r: Dictionary) -> Dictionary:
	var sc := str(r.get("scene", ""))
	if not sc.begins_with("res://"):
		return {}
	var cleaned := {"scene": sc}
	if r.has("position"):
		if not _finite_pos(r["position"]):
			return {}
		cleaned["position"] = r["position"]
	if typeof(r.get("data", null)) == TYPE_DICTIONARY and not (r["data"] as Dictionary).is_empty():
		cleaned["data"] = (r["data"] as Dictionary).duplicate(true)
	return cleaned


# ====================== Thumbnails ======================

## Group name that marks a node as a covering menu for thumbnails.
## Add your save/pause menu root to it (the ready-made menus and the
## demo already do): while such a node is visible, saves use the
## cached gameplay frame and the cache stops refreshing, so the slot
## picture shows the game instead of the menu. A CanvasLayer in the
## group counts while it is visible; a Control/CanvasItem counts
## while it is visible in the tree.
const THUMBNAIL_MENU_GROUP := "savestead_thumbnail_menu"


## Capture the current frame as the gameplay picture the next
## menu-made save will use. Call it right before opening your
## save/pause menu for the freshest possible thumbnail; the periodic
## refresh (thumbnail_cache_interval_sec) is the safety net when you
## do not. Returns false when nothing was cached: a menu already
## covers the screen, thumbnails are off, a thumbnail_provider is set
## (it always wins at save time), or the run is headless.
func capture_thumbnail_frame() -> bool:
	if thumbnail_provider.is_valid() or not bool(_setting("save_thumbnails", true)):
		return false
	if is_thumbnail_menu_open():
		return false
	var img := _grab_viewport_thumbnail()
	if img == null:
		return false
	_store_thumbnail_cache(img)
	return true


## Tell Savestead a covering menu is open/closed, for menus the
## automatic detection and the group cannot see (a Window, a menu in
## another viewport, ...). While open, saves use the cached gameplay
## frame and the cache stops refreshing. Remember to close it again.
func set_thumbnail_menu_open(open: bool) -> void:
	_thumb_menu_open_override = open


## True while a menu covers the screen for thumbnail purposes: the
## set_thumbnail_menu_open() override, a visible node in the
## "savestead_thumbnail_menu" group, or (thumbnail_menu_detection) a
## visible full-screen mouse-blocking Control with a dim/background
## (or, while paused, several buttons). A normal HUD — full-screen
## but mouse-ignoring, or a top bar with a pause button — does not count.
func is_thumbnail_menu_open() -> bool:
	if _thumb_menu_open_override:
		return true
	if not is_inside_tree():
		return false
	for node in get_tree().get_nodes_in_group(THUMBNAIL_MENU_GROUP):
		if node is CanvasLayer:
			if (node as CanvasLayer).visible:
				return true
		elif node is CanvasItem:
			if (node as CanvasItem).is_visible_in_tree():
				return true
		elif node is Window:
			if (node as Window).visible:
				return true
	if not thumbnail_menu_detection:
		return false
	var view := get_viewport().get_visible_rect().size
	if view.x < 8.0 or view.y < 8.0:
		return false
	# Bounded walk: descend only through plain Nodes, CanvasLayers and
	# Controls (menus live there; a level's Node2D/Node3D subtree does
	# not get scanned), and never more than a few thousand nodes — this
	# runs on every cache refresh and every save, including in games
	# with very large scenes.
	var budget := [4000]
	return _scan_for_covering_menu(get_tree().root, view, budget)


func _scan_for_covering_menu(node: Node, view: Vector2, budget: Array) -> bool:
	for child in node.get_children():
		if budget[0] <= 0:
			return false
		budget[0] -= 1
		if child is Control and _is_covering_menu_control(child as Control, view):
			return true
		if child is Control or child is CanvasLayer or child.get_class() == "Node":
			if _scan_for_covering_menu(child, view, budget):
				return true
	return false


## One Control that by itself looks like a covering menu: visible,
## covering (almost) the whole viewport, blocking the mouse, and
## carrying either a visible dim/background of its own or — while
## the tree is paused — at least three visible buttons. The background/button requirement is what
## keeps a full-screen HUD root (default mouse_filter is STOP, and a
## mobile HUD can carry many touch buttons) from being mistaken for
## a menu and silently stopping every thumbnail.
func _is_covering_menu_control(c: Control, view: Vector2) -> bool:
	if not c.is_visible_in_tree() or c.mouse_filter != Control.MOUSE_FILTER_STOP:
		return false
	var rect := c.get_global_rect()
	if rect.size.x < view.x * 0.92 or rect.size.y < view.y * 0.92:
		return false
	if c is ColorRect and (c as ColorRect).color.a * c.modulate.a >= 0.2:
		return true
	var buttons := [0]
	var budget := [512]
	if _menu_subtree_has_background(c, view, budget):
		return true
	budget[0] = 512
	_count_visible_buttons(c, buttons, budget)
	return buttons[0] >= 3 and get_tree().paused


func _menu_subtree_has_background(node: Node, view: Vector2, budget: Array) -> bool:
	for child in node.get_children():
		if budget[0] <= 0:
			return false
		budget[0] -= 1
		if child is ColorRect:
			var cr := child as ColorRect
			if cr.is_visible_in_tree() and cr.color.a * cr.modulate.a >= 0.2 \
					and cr.get_global_rect().size.x >= view.x * 0.92 \
					and cr.get_global_rect().size.y >= view.y * 0.92:
				return true
		if child is Control or child.get_class() == "Node":
			if _menu_subtree_has_background(child, view, budget):
				return true
	return false


func _count_visible_buttons(node: Node, buttons: Array, budget: Array) -> void:
	for child in node.get_children():
		if budget[0] <= 0 or buttons[0] >= 3:
			return
		budget[0] -= 1
		if child is BaseButton and (child as BaseButton).is_visible_in_tree():
			buttons[0] += 1
		if child is Control or child.get_class() == "Node":
			_count_visible_buttons(child, buttons, budget)


## Drop the cached gameplay frame (the next menu-made save then keeps
## the slot's previous thumbnail instead of writing a new one).
func clear_thumbnail_cache() -> void:
	_thumb_cache = null
	_thumb_cache_epoch = -1
	_thumb_cache_scene = ""


func _store_thumbnail_cache(img: Image) -> void:
	_thumb_cache = img
	_thumb_cache_epoch = _session_epoch
	_thumb_cache_elapsed = 0.0
	var cur := get_tree().current_scene
	_thumb_cache_scene = cur.scene_file_path if cur != null else ""


func _cached_thumbnail() -> Image:
	if _thumb_cache == null or _thumb_cache.is_empty():
		return null
	if _thumb_cache_epoch != _session_epoch:
		return null
	return _thumb_cache.duplicate()


## Periodic gameplay-frame refresh, from _process(). Only while a
## session is live, no menu covers the screen, the tree is not paused
## (a pause usually means a menu the detector may have missed — never
## photograph it into the cache) and no staged save is mid-flight
## (never stack a readback on its slices).
func _tick_thumbnail_cache(delta: float) -> void:
	if thumbnail_cache_interval_sec <= 0.0 or not session_active or _loading:
		return
	if thumbnail_provider.is_valid() or not bool(_setting("save_thumbnails", true)):
		return
	_thumb_cache_elapsed += delta
	# A viewport readback every interval is pure overhead when the
	# player is still in the scene the cache already shows: refresh
	# promptly after a scene change (or with no cache), but at most
	# once a minute within the same scene. capture_thumbnail_frame()
	# before opening a menu remains the freshest path.
	var cur_scene := get_tree().current_scene
	var cur_path := cur_scene.scene_file_path if cur_scene != null else ""
	var effective_interval := thumbnail_cache_interval_sec
	if _thumb_cache != null and cur_path == _thumb_cache_scene:
		effective_interval = maxf(effective_interval, 60.0)
	if _thumb_cache_elapsed < effective_interval:
		return
	if get_tree().paused or not _staged_autosave.is_empty() or is_thumbnail_menu_open():
		# Blocked: retry shortly instead of rescanning the tree for a
		# covering menu on every frame while the menu stays open.
		_thumb_cache_elapsed = maxf(0.0, effective_interval - 0.25)
		return
	var img := _grab_viewport_thumbnail()
	if img != null:
		_store_thumbnail_cache(img)
	else:
		_thumb_cache_elapsed = 0.0


## One viewport readback, resized to thumbnail size. Null headless
## (dummy renderer: no rendered frame, and get_image() would error on
## every save) or when the viewport has no texture yet.
func _grab_viewport_thumbnail() -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var tex := get_viewport().get_texture()
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	return _resize_thumbnail(img)


func _resize_thumbnail(img: Image) -> Image:
	# format / quality / height are settings now, and the file
	# name follows the format (io/save_storage.gd thumb_name(): slot_N.png /
	# .jpg / .webp). The thumbnail is saved in the real format — never JPEG
	# bytes in a .png name.
	var w := clampi(int(_setting("thumbnail_width", 320)), 64, 1920)
	var h_setting := int(_setting("thumbnail_height", 0))
	# height was unclamped — a huge setting (or a tall/thin
	# viewport's aspect) resized into a multi-GB image.
	var h := clampi(h_setting, 16, 4096) if h_setting > 0 else clampi(int(float(img.get_height()) * w / maxi(img.get_width(), 1)), 16, 4096)
	img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	return img


func _maybe_thumbnail(slot: int) -> void:
	# the encode overlapped the write (see _begin_thumbnail);
	# completion only joins + writes the buffer.
	if _finish_thumbnail(slot):
		return
	if not bool(_setting("save_thumbnails", true)):
		return
	var now := Time.get_ticks_msec()
	var gap := _thumb_gap_ms()
	if _from_autosave and gap > 0 and FileAccess.file_exists(_thumb_path(slot)) and now - int(_last_thumb.get(slot, -gap)) < gap:
		return  # autosave every minute: keep the old picture, avoid the frame hitch
	_last_thumb[slot] = now
	_save_thumbnail(slot)


func _capture_thumbnail_image(slot: int) -> Image:
	var img: Image = null
	if thumbnail_provider.is_valid():
		# Your own picture (HUD hidden, a render of the scene, a fixed image).
		# Return an Image or a Texture2D , or null to skip.
		var custom: Variant = thumbnail_provider.call(slot)
		if custom is Image:
			img = (custom as Image).duplicate()
		elif custom is Texture2D:
			img = (custom as Texture2D).get_image()
			if img != null:
				img = img.duplicate()
		elif custom != null:
			logger.warn("thumbnail", "thumbnail_provider must return an Image, a Texture2D, or null")
	elif is_thumbnail_menu_open():
		# The player saved from inside a menu: photographing the
		# viewport now would store the menu itself, which tells the
		# player nothing about where they saved. Use the last cached
		# gameplay frame; with no cache (saved from a menu before any
		# gameplay frame was captured) write nothing, so the slot keeps
		# its previous thumbnail instead of gaining a picture of a menu.
		return _cached_thumbnail()
	else:
		img = _grab_viewport_thumbnail()
		if img != null:
			# A live gameplay capture is also the freshest cache.
			_store_thumbnail_cache(img.duplicate())
			return img
		return null
	if img == null or img.is_empty():
		return null
	return _resize_thumbnail(img)


## Remove every thumbnail extension for a slot (the picture belongs to
## the save being replaced). OK only when none remain.
func _clear_slot_thumbnail(slot: int) -> Error:
	# The storage owns the clear: local files verified gone, and in
	# cloud mode the cloud copies deleted + tombstoned so a pull
	# cannot resurrect the cleared picture.
	if storage != null and storage.has_method("clear_slot_thumbnail"):
		var clear_err: Error = storage.clear_slot_thumbnail(slot)
		_last_thumb.erase(slot)
		return clear_err
	var base := _thumb_path(slot).get_basename()
	var first_error := OK
	for ext in ["png", "jpg", "jpeg", "webp"]:
		var path: String = base + "." + ext
		if FileAccess.file_exists(path):
			var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
			if err != OK and first_error == OK:
				first_error = err
		if FileAccess.file_exists(path) \
				or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
			if first_error == OK:
				first_error = ERR_FILE_CANT_WRITE
	_last_thumb.erase(slot)
	return first_error


## Install encoded thumbnail bytes: staged, read back, then renamed
## over the old picture. Writing straight over it truncated the old
## thumbnail first, so a failed write left a corrupt picture and no
## error anywhere. False = the old thumbnail (if any) is untouched.
func _install_thumbnail_bytes(slot: int, bytes: PackedByteArray) -> bool:
	if bytes.is_empty():
		return false
	var target := _thumb_path(slot)
	# A FIFO/socket/directory squatting on the thumbnail name
	# was renamed over and destroyed while the save reported
	# success; refuse it and keep the occupant.
	if Util.existing_nonfile_entry(target):
		logger.warn("thumbnail", "thumbnail for slot %d refused: a non-file entry squats on the thumbnail name" % slot)
		return false
	var stage := target + ".savestead_tmp_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	_unlink_share_link(stage)
	var file := FileAccess.open(stage, FileAccess.WRITE)
	if file == null:
		logger.warn("thumbnail", "could not stage thumbnail for slot %d" % slot)
		return false
	file.store_buffer(bytes)
	file.flush()
	var write_error := file.get_error()
	file.close()
	var verified := write_error == OK and FileAccess.get_file_as_bytes(stage) == bytes
	if not verified or DirAccess.rename_absolute( \
			ProjectSettings.globalize_path(stage), \
			ProjectSettings.globalize_path(target)) != OK:
		if FileAccess.file_exists(stage):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(stage))
		logger.warn("thumbnail", "thumbnail for slot %d could not be installed; the previous picture was kept" % slot)
		return false
	# In cloud mode the new picture goes up now, which also records
	# the agreement a later pull judges freshness by — an unrecorded
	# local picture could otherwise be overwritten by the older
	# cloud one. A refused upload surfaces on sync_failed; the local
	# picture is already safe.
	if storage != null and storage.has_method("upload_file"):
		storage.upload_file(target)
	return true


func _save_thumbnail(slot: int) -> void:
	var img := _capture_thumbnail_image(slot)
	if img == null:
		return
	var fmt := str(_setting("thumbnail_format", "png")).to_lower()
	var quality := clampi(int(_setting("thumbnail_quality", 90)), 1, 100) / 100.0
	var result := {"bytes": PackedByteArray()}
	_encode_thumbnail_worker(img, fmt, quality, result)
	_install_thumbnail_bytes(slot, result["bytes"])


## thumbnail encode overlaps the background write. Capture
## (viewport readback) and resize stay on the main thread at queue /
## dispatch time; PNG/JPEG/WebP encoding runs on a worker while the
## save writes, and _maybe_thumbnail() at completion only joins the
## (usually finished) task and writes the small encoded buffer — so
## the thumbnail still exists when an awaited save returns, without
## encode+IO stacking onto the completion frame. A failed/skipped
## save drops its pending buffer unwritten.
var _thumb_pending: Dictionary = {}  # slot -> {task_id, result}


func _begin_thumbnail(slot: int, from_autosave: bool) -> void:
	if not bool(_setting("save_thumbnails", true)):
		return
	var now := Time.get_ticks_msec()
	var gap := _thumb_gap_ms()
	if from_autosave and gap > 0 and FileAccess.file_exists(_thumb_path(slot)) and now - int(_last_thumb.get(slot, -gap)) < gap:
		return
	_drop_pending_thumbnail(slot)
	var thumb_t0 := Time.get_ticks_usec()
	var img := _capture_thumbnail_image(slot)
	if performance != null:
		performance.record_stage("save", "thumbnail_capture", float(Time.get_ticks_usec() - thumb_t0) / 1000.0)
	if img == null:
		return
	_last_thumb[slot] = now
	var fmt := str(_setting("thumbnail_format", "png")).to_lower()
	var quality := clampi(int(_setting("thumbnail_quality", 90)), 1, 100) / 100.0
	var result := {"bytes": PackedByteArray()}
	var task_id := WorkerThreadPool.add_task(
		Callable(self, "_encode_thumbnail_worker").bind(img, fmt, quality, result))
	_thumb_pending[slot] = {"task_id": task_id, "result": result}


static func _encode_thumbnail_worker(img: Image, fmt: String, quality: float, result: Dictionary) -> void:
	if fmt == "jpg" or fmt == "jpeg":
		result["bytes"] = img.save_jpg_to_buffer(quality)
	elif fmt == "webp":
		result["bytes"] = img.save_webp_to_buffer(quality)
	else:
		result["bytes"] = img.save_png_to_buffer()


func _drop_pending_thumbnail(slot: int) -> void:
	if _thumb_pending.has(slot):
		WorkerThreadPool.wait_for_task_completion(int(_thumb_pending[slot]["task_id"]))
		_thumb_pending.erase(slot)


func _finish_thumbnail(slot: int) -> bool:
	if not _thumb_pending.has(slot):
		return false
	var pending: Dictionary = _thumb_pending[slot]
	_thumb_pending.erase(slot)
	WorkerThreadPool.wait_for_task_completion(int(pending["task_id"]))
	var bytes: PackedByteArray = pending["result"]["bytes"]
	if bytes.is_empty():
		return true
	_install_thumbnail_bytes(slot, bytes)
	return true


# ====================== Background saving ======================
# Saves ALWAYS write in the background (storage.write_async +
# write_finished); there is no mode that changes what save_game() returns
# mid-game. The one place a save must be on disk before continuing is
# quitting, and _notification() already calls storage.wait_writes() there.
