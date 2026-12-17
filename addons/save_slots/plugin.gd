@tool
extends EditorPlugin
## Savestead unified developer panel, diagnostics, and project autoload.

const Util = preload("res://addons/save_slots/save_util.gd")
## the autoload name lives in save_util.gd (AUTOLOAD_NAME /
## AUTOLOAD_PATH) — this is the registration site, every lookup site reads
## it from there, so a rename touches exactly two lines.
const AUTOLOAD_NAME := Util.AUTOLOAD_NAME
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
const AUTOLOAD_PATH := "res://addons/save_slots/save_manager.gd"
const S := "savestead/"
const Keys = preload("res://addons/save_slots/editor/save_keys.gd")
const SaveTools = preload("res://addons/save_slots/editor/save_tools.gd")
const SaveWizard = preload("res://addons/save_slots/editor/save_wizard.gd")
const SavePanel = preload("res://addons/save_slots/editor/save_panel.gd")
const SaveLiveEditor = preload("res://addons/save_slots/editor/save_live_editor.gd")
const PreExportCheck = preload("res://addons/save_slots/editor/save_pre_export_check.gd")
const UuidTool = preload("res://addons/save_slots/editor/save_uuid_tool.gd")
## Godot 4.4 compat: PROPERTY_HINT_INPUT_NAME exists only since 4.5, so the
## hint is written as its numeric value (43, measured on 4.7.2; PropertyHint
## values are append-only, so 43 is the 4.5 value too). On 4.4 the editor
## ignores the unknown hint and shows a plain text field; on 4.5+ it shows
## the input-action picker. Runtime behaviour is identical on all versions.
const INPUT_NAME_HINT := 43

var _panel: Control
var _panel_button: Button
var _live_editor: Control
var _pre_export_check: EditorExportPlugin
var _tools_menu: PopupMenu
var _group_hint_cache := ""
var _scene_groups := PackedStringArray()
var _scan_cache := {}  # scene path -> {"mtime", "groups", "flags"}; only changed scenes are read again
var _scan_pending := false


func _enter_tree() -> void:
	_register_settings()
	# EditorInspectorPlugin that rendered one-line explanations under
	# every Project Settings row was removed — no other addon does that.
	var fs := EditorInterface.get_resource_filesystem()
	if fs != null and not fs.filesystem_changed.is_connected(_queue_scan):
		fs.filesystem_changed.connect(_queue_scan)
	_queue_scan.call_deferred()
	_report_missing_uuids_on_startup.call_deferred()
	if not ProjectSettings.settings_changed.is_connected(_on_settings_changed):
		ProjectSettings.settings_changed.connect(_on_settings_changed)
	Keys.ensure_keys(true, true, true)  # protection keys are created once, in the editor, the first time they are needed
	_ensure_quicksave_actions()  # Same first-enable moment — F5/F9 exist even if the wizard never runs
	_maybe_auto_open_wizard.call_deferred()  # First run only — see _maybe_auto_open_wizard()
	_ensure_autoload_registered()

	_panel = SavePanel.new()
	_panel.custom_minimum_size = Vector2.ZERO
	_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_panel_button = add_control_to_bottom_panel(_panel, "Savestead")
	_tools_menu = PopupMenu.new()
	SaveTools.fill(_tools_menu)
	_tools_menu.id_pressed.connect(SaveTools.run)
	add_tool_submenu_item("Savestead", _tools_menu)
	_pre_export_check = PreExportCheck.new()
	add_export_plugin(_pre_export_check)
	# Lite: no debugger plugin is installed (live bridge is Full-only).
	# the Live Editor lives in the bottom panel as its own tab —
	# Save Inspector | Live | Project Check | Logs — not in the left
	# dock (too narrow for its toolbar) and not merged into the Save
	# Inspector (one tab per source keeps edits unambiguous: the
	# Inspector edits files on disk, Live edits the running game).
	_live_editor = SaveLiveEditor.new()
	# the editor MUST be in the scene tree — its
	# _ready() starts the poll Timer, which only ticks while the control
	# is in the tree. Adding it as a child of the plugin keeps it in the
	# tree with nothing visible: the shell is zero-size and its page is
	# adopted into the panel's tab row by add_live_tab(). _ready() is
	# DEFERRED for a control added during its parent's _enter_tree(), so
	# adoption here still runs before _ready() — the page is therefore
	# built on demand in _ensure_page(), and this add_child only
	# guarantees the Timer. Teardown is unchanged: the page is freed
	# with the panel, and the shell (Timer only by then) is freed below.
	add_child(_live_editor)
	_panel.call("add_live_tab", _live_editor)

## The autoload is registered when the plugin is ENABLED and removed
## when it is DISABLED — the standard EditorPlugin pattern. Registering
## in _enter_tree() and removing in _exit_tree() meant the entry was
## never saved into project.godot, so a standalone run / CLI export of
## the same project had no SaveManager and every script referencing it
## failed to parse.
func _enable_plugin() -> void:
	_ensure_autoload_registered()


func _disable_plugin() -> void:
	# Only remove OUR entry: a SaveManager autoload the developer
	# pointed somewhere else is theirs, not ours to delete.
	var key := "autoload/" + AUTOLOAD_NAME
	if ProjectSettings.has_setting(key):
		var value := str(ProjectSettings.get_setting(key))
		if value == "*" + AUTOLOAD_PATH or value == AUTOLOAD_PATH:
			remove_autoload_singleton(AUTOLOAD_NAME)


## Register + persist the autoload if it is missing. Called from
## _enable_plugin() (fresh enable) and from _enter_tree() as a
## migration for projects where an older build had the plugin enabled
## but the autoload was never written to project.godot (those projects
## never see _enable_plugin() again, so without this they would stay
## broken standalone forever). An existing entry — ours or a
## developer's own SaveManager — is left exactly as it is.
func _ensure_autoload_registered() -> void:
	var key := "autoload/" + AUTOLOAD_NAME
	if ProjectSettings.has_setting(key):
		var value := str(ProjectSettings.get_setting(key))
		if value != "*" + AUTOLOAD_PATH and value != AUTOLOAD_PATH:
			push_warning("Savestead: an autoload named SaveManager already exists and points to %s, so Savestead did not replace it. Point it at %s (or remove it and re-enable the plugin) for Savestead to work." % [value, AUTOLOAD_PATH])
		return
	add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)
	ProjectSettings.save()


## create the quick-save / quick-load Input Map actions
## on first enable (F5 / F9), the same place and moment the protection keys
## are created above. Idempotent: SaveWizard.ensure_input_action() never
## overwrites an existing action or its events, so a developer who rebound
## F5/F9 — or a project where the wizard already created them — is untouched.
## The settings are only pointed at the actions when this call created them:
## an action that already existed with an empty setting means the developer
## turned the shortcut off on purpose, and that choice is respected.
func _ensure_quicksave_actions() -> void:
	var created_save := SaveWizard.ensure_input_action(SaveWizard.QUICK_SAVE_ACTION, SaveWizard.DEFAULT_QUICK_SAVE_KEY)
	var created_load := SaveWizard.ensure_input_action(SaveWizard.QUICK_LOAD_ACTION, SaveWizard.DEFAULT_QUICK_LOAD_KEY)
	if created_save and str(Cfg.get_value("quick_save_action", "")) == "":
		ProjectSettings.set_setting(Cfg.path("quick_save_action"), String(SaveWizard.QUICK_SAVE_ACTION))
	if created_load and str(Cfg.get_value("quick_load_action", "")) == "":
		ProjectSettings.set_setting(Cfg.path("quick_load_action"), String(SaveWizard.QUICK_LOAD_ACTION))
	if created_save or created_load:
		ProjectSettings.save()


## open the Setup Wizard automatically, ONCE, on a fresh
## project — the wizard is the only thing that explains the addon, and
## nothing surfaced it unprompted (it lived only under Project > Tools >
## Savestead > Setup Wizard...). The decision lives in SaveWizard
var _wizard_open_retries := 0

## (should_auto_open_wizard / mark_wizard_shown) so it is headless-
## testable; this function only performs it. The flag is written the
## moment the wizard opens, so dismissing it — or closing the editor
## with it open — never nags again. A project that already has saves
## never gets the wizard (it is not fresh), and neither does a project
## where the flag was already written. Deferred: _enter_tree runs while
## the editor is still starting, and the wizard needs a settled base
## control to attach its window to.
func _maybe_auto_open_wizard() -> void:
	if not is_inside_tree():
		return
	# never auto-open headless. Opening any editor Window in
	# a headless editor logs "Plugin is not attached to debugger." and the
	# wizard's controls leak one dummy-renderer texture at exit — both are
	# headless-editor artefacts (a bare Window in a bare plugin reproduces
	# the debugger line), and a headless import has no user to show the
	# wizard to. Guarded BEFORE the flag write, so a headless import does
	# not consume the first-run wizard either.
	if DisplayServer.get_name() == "headless":
		return
	# an --import/--quit run with a DISPLAY
	# set reports "x11", so the headless guard above does not fire — but
	# there is still no user to show the wizard to. Skip before the flag
	# write, same as headless.
	if SaveWizard.is_non_interactive_editor_run():
		return
	if not SaveWizard.should_auto_open_wizard():
		return
	# The plugin is usually enabled from inside Project Settings, which is
	# still open (modal) when this deferred call runs. Opening the
	# exclusive wizard on top of it logs "Attempting to make child window
	# exclusive..." and must not consume the one-time flag for a window the
	# buyer never saw. Wait until no modal window is open, then open.
	if _editor_has_modal_window():
		_wizard_open_retries += 1
		# 600 tries = ~5 min. A buyer can easily spend a minute in Project
		# Settings after enabling; 20 s was not enough (verified live: the
		# cap expired while the dialog was still open, so the wizard never
		# appeared that session — the flag stays unconsumed and it opens on
		# the next editor start, but the session should not be lost).
		if _wizard_open_retries <= 600:
			get_tree().create_timer(0.5).timeout.connect(_maybe_auto_open_wizard)
		return
	SaveWizard.mark_wizard_shown()
	SaveWizard.open_wizard()


## True while any editor popup window is open (Project Settings, file
## dialogs...). The wizard is exclusive, so opening it on top of one
## errors in the log; see _maybe_auto_open_wizard().
func _editor_has_modal_window() -> bool:
	var base := EditorInterface.get_base_control()
	if base != null:
		for child in base.get_children():
			if child is Window and (child as Window).visible:
				return true
	var root := get_tree().root
	if root != null:
		for child in root.get_children():
			if child is Window and (child as Window).visible:
				return true
	return false


## On editor startup, scan for missing UUIDs and REPORT them — never write.
## Writing UUIDs into closed .tscn files on every startup dirtied version control
## for work the developer never asked for. Missing UUIDs are fixed only when the
## developer runs Project > Tools > Savestead > Generate missing UUIDs (or the
## panel's UUID tool), which is the explicit, reviewable action. Open scenes are
## not written by that tool either, because the editor owns their in-memory state.
func _report_missing_uuids_on_startup() -> void:
	# same await-to-signal change as _queue_scan (see the
	# comment there): the 1.5 s delay was `await create_timer().timeout`,
	# which left a coroutine pending on a freed plugin instance and crashed
	# the editor on quit after early enable/disable cycles. The timer now
	# calls _report_missing_uuids_now() through a signal connection, which
	# dies with the instance; the scan itself is unchanged.
	var tree := get_tree()
	if tree == null:
		return
	var timer := tree.create_timer(1.5)
	timer.timeout.connect(_report_missing_uuids_now)


var _uuid_tool = null


func _report_missing_uuids_now() -> void:
	if not is_inside_tree():
		return
	# Sliced: loading every scene in one frame hitched editor
	# startup on large projects. One short slice per timer tick;
	# the report (and its warning) is unchanged.
	_uuid_tool = UuidTool.new()
	_uuid_tool.begin_scan()
	_uuid_scan_step()


func _uuid_scan_step() -> void:
	if not is_inside_tree() or _uuid_tool == null:
		_uuid_tool = null
		return
	if not _uuid_tool.scan_step(8):
		var tree := get_tree()
		if tree != null:
			tree.create_timer(0.05).timeout.connect(_uuid_scan_step)
		return
	var report: Dictionary = _uuid_tool.scan_report()
	_uuid_tool = null
	var missing := (report.get("missing", []) as Array).size()
	var invalid := (report.get("invalid", []) as Array).size()
	var instance_duplicates := 0
	var unsafe_duplicates := 0
	for duplicate in report.get("duplicates", []):
		if str((duplicate as Dictionary).get("kind", "")) == "instance":
			instance_duplicates += 1
		else:
			unsafe_duplicates += 1
	var problems: Array = []
	problems.append_array(report.get("warnings", []))
	if missing > 0 or instance_duplicates > 0:
		problems.append("%d node(s) need a UUID and %d instanced duplicate(s) need per-instance overrides. Run Project > Tools > Savestead > Generate missing UUIDs." % [missing, instance_duplicates])
	if invalid > 0 or unsafe_duplicates > 0:
		problems.append("%d invalid UUID(s) and %d copied/definition duplicate(s) were left unchanged because changing identity can disconnect existing saves." % [invalid, unsafe_duplicates])
	if not UuidTool.is_complete(report):
		problems.append("The startup UUID scan was incomplete: " + UuidTool.describe(report))
	if not problems.is_empty():
		push_warning("Savestead UUID startup scan needs attention: " + " | ".join(PackedStringArray(problems)))


func _exit_tree() -> void:
	_uuid_tool = null  # a sliced startup scan dies with the plugin
	var fs := EditorInterface.get_resource_filesystem()
	if fs != null and fs.filesystem_changed.is_connected(_queue_scan):
		fs.filesystem_changed.disconnect(_queue_scan)
	if ProjectSettings.settings_changed.is_connected(_on_settings_changed):
		ProjectSettings.settings_changed.disconnect(_on_settings_changed)
	if _panel != null:
		remove_control_from_bottom_panel(_panel)
		# The editor may be shutting down and never process another frame for
		# queue_free(); release the detached panel tree during plugin teardown.
		_panel.free()
		_panel = null
	_panel_button = null
	if _live_editor != null:
		# no dock registration to remove — the live editor's page
		# lives in the panel's tab row (freed with it), so only the
		# shell control itself is freed here.
		_live_editor.free()
		_live_editor = null
	if _pre_export_check != null:
		remove_export_plugin(_pre_export_check)
		_pre_export_check = null
	remove_tool_menu_item("Savestead")
	if _tools_menu != null:
		_tools_menu.free()
		_tools_menu = null
	# The autoload is NOT removed here: _exit_tree() also runs on
	# every editor shutdown, and the entry must stay in project.godot
	# for standalone runs and exports. _disable_plugin() removes it.


func _register_settings() -> void:
	# Removed settings. Old layout limits, plus the scene and player settings of earlier builds: Savestead no longer changes
	# scenes or moves players, your game does. Stale values are cleared from upgraded projects.
	for obsolete_key in ["display_local_time", "autosave_slot_base", "checksum_saves", "crash_recovery", "validate_on_save", "verify_after_save", "max_slot_count", "slot_count", "party_group", "start_scene", "menu_scene", "player_group", "primary_player_group", "restore_to_save_point", "performance_monitoring", "quick_keys", "protect_saves", "async_mode", "async_threshold_ms", "incremental_nodes_per_snapshot"]:
		for stale_path in [S + obsolete_key, Cfg.path(obsolete_key)]:
			if ProjectSettings.has_setting(stale_path):
				ProjectSettings.clear(stale_path)
	# the caps and the thumbnail throttle below are
	# internal constants now, not settings. A stale value in an old
	# project.godot must not change behaviour anywhere: save_keys and the
	# panel read the size cap through Cfg.get_value() with the same 64 MB
	# default, so a leftover sectioned value would otherwise still bind
	# them. Cleared here (both the sectioned path and the old flat path),
	# like the obsolete keys above.
	for stale_path in ["savestead/general/display_local_time", "savestead/save_management/autosave_slot_base",
			"savestead/protection_and_recovery/checksum_saves", "savestead/protection_and_recovery/crash_recovery",
			"savestead/advanced/validate_on_save", "savestead/advanced/verify_after_save",
			"savestead/advanced/max_entities", "savestead/advanced/max_decode_items",
			"savestead/advanced/max_save_bytes", "savestead/advanced/max_depth",
			"savestead/advanced/thumbnail_gap_ms",
			S + "max_entities", S + "max_decode_items", S + "max_save_bytes",
			S + "max_depth", S + "thumbnail_gap_ms"]:
		if ProjectSettings.has_setting(stale_path):
			ProjectSettings.clear(stale_path)
	# Settings from builds that kept every option directly under "savestead/" move into the five sections
	# (the protection keys included, so existing saves keep opening).
	if Cfg.migrate_legacy() > 0:
		ProjectSettings.save()
	_group_hint_cache = _group_suggestions() + "|" + Util.array_hint(Util.known_flags())
	# save_mode default is 1 = Anywhere. This is the SINGLE source
	# of truth for the default; save_manager.get_save_mode() and the README
	# agree with it. (examples/ui/save_menu.gd still carries the old
	# "Save Points Only (the default)" comment.)
	_add_setting("save_mode", 1, TYPE_INT, PROPERTY_HINT_ENUM, "Save Points Only,Anywhere", PROPERTY_USAGE_STORAGE)
	_add_setting("save_thumbnails", true, TYPE_BOOL, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("thumbnail_width", 320, TYPE_INT, PROPERTY_HINT_RANGE, "64,1920,1,suffix:px", PROPERTY_USAGE_STORAGE)
	_add_setting("thumbnail_format", "png", TYPE_STRING, PROPERTY_HINT_ENUM, "png,jpg,webp", PROPERTY_USAGE_STORAGE)
	_add_setting("thumbnail_quality", 90, TYPE_INT, PROPERTY_HINT_RANGE, "1,100,1", PROPERTY_USAGE_STORAGE)
	_add_setting("thumbnail_height", 0, TYPE_INT, PROPERTY_HINT_RANGE, "0,1080,1,suffix:px", PROPERTY_USAGE_STORAGE)
	# Show save dates in the player's local time in the
	# ready-made menus instead of UTC. Default true: the save records
	# the UTC bias at write time, so local display is exact — a bias
	# taken at display time would be an hour off across a DST change.
	_add_setting("autosave_seconds", 60.0, TYPE_FLOAT, PROPERTY_HINT_RANGE, "0,3600,1,suffix:s", PROPERTY_USAGE_STORAGE)  # Default 60.0: default-off would leave a first-time buyer's game with no autosave at all
	_add_setting("save_on_quit", true, TYPE_BOOL, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)  # Default true — pure data-loss prevention
	_add_setting("autosave_on_level", false, TYPE_BOOL, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("consume_on_load", false, TYPE_BOOL, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("backup_count", 1, TYPE_INT, PROPERTY_HINT_RANGE, "0,1,1", PROPERTY_USAGE_STORAGE)
	_add_setting("auto_register_persistent", true, TYPE_BOOL, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("save_version", 1, TYPE_INT, PROPERTY_HINT_RANGE, "1,1000,1", PROPERTY_USAGE_STORAGE)
	# `protect_saves` is DELETED as a
	# setting. It was the legacy master switch that still gated
	# is_encrypted() / is_signed() while the editor showed only
	# encrypt_saves / sign_saves — an upgraded project with
	# protect_saves=false stored in project.godot showed protection ON
	# while it was actually OFF. The two honest toggles below are the
	# only protection settings now. A stored protect_saves value in an
	# old project.godot is simply never read as a setting again (the
	# manager's is_encrypted()/is_signed() no longer honour it —
	# Removed from core/save_settings.gd SECTION_OF /
	# ORDER; _apply_order() still skips unregistered settings as a
	# safety net — see the note there).
	_add_setting("bind_to_device", false, TYPE_BOOL, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("encrypt_saves", true, TYPE_BOOL, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("sign_saves", true, TYPE_BOOL, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("encryption_passphrase", "", TYPE_STRING, PROPERTY_HINT_PLACEHOLDER_TEXT, "optional passphrase", PROPERTY_USAGE_STORAGE)
	_add_setting("summary_template", "", TYPE_STRING, PROPERTY_HINT_PLACEHOLDER_TEXT, "e.g. {location} - {playtime} - {completion}", PROPERTY_USAGE_STORAGE)
	# the protection keys stay registered but are
	# STORAGE, not choices — generated once, never shown in the editor
	# (Cfg.INTERNAL + set_as_internal in _apply_order()), so a user cannot
	# break their saves by editing them. encryption_passphrase above is the
	# user-facing one.
	_add_setting("encryption_password", "", TYPE_STRING)
	_add_setting("integrity_key", "", TYPE_STRING)
	# `Async_mode`, `async_threshold_ms` and
	# `incremental_nodes_per_snapshot` are REMOVED as settings. Saves always
	# write in the background (see save_game_async() in save_manager.gd) and
	# the poll/snapshot budget is the internal INCREMENTAL_NODES_PER_SNAPSHOT
	# constant. A project that still has any of the three stored in
	# project.godot is silently ignored — nothing reads them anymore, so no
	# error or warning is printed for the stale values.
	# modes 1 (Platform cloud / Steam Auto-Cloud) and 3 (Platform
	# SDK) were listed but never implemented — only the folder for mode 2 was
	# ever used. merge the Steam Cloud bridge (core/
	# save_steam_cloud.gd) gave "Platform cloud" a real implementation, so
	# it returns as mode 2 — "Platform cloud (Steam)" — while the SDK mode
	# stays removed. 0 = This computer only, 1 = Player's own cloud folder,
	# 2 = Platform cloud (Steam, experimental, via the GodotSteam bridge; local mirror
	# when Steam is absent). Values 0/1/2 are stable in 1.0 and are
	# never remapped: an earlier pre-release migration ran on every
	# editor start and downgraded a chosen 1 -> 0 and 2 -> 1 .
	# one shared-data file per profile instead of a
	# single global.sav shared by every profile. Default false = the old
	# shared file, as before.
	# max_entities / max_decode_items /
	# max_save_bytes / max_depth are REMOVED as settings. They were internal
	# safety guards, not choices — a buyer must never have to guess how many
	# entities their game will have, and a too-low cap silently dropped data
	# (the 100k-entity save lost 69% of its entities at the old 2M decode
	# cap). They are internal constants now in save_manager.gd
	# (MAX_ENTITIES_INTERNAL 1,000,000, MAX_DECODE_ITEMS_INTERNAL 64,000,000
	# = entities x 64, MAX_SAVE_BYTES_INTERNAL 64 MB, MAX_DEPTH_INTERNAL 32),
	# pushed to the registries, the validator and the serializer on every
	# _refresh_storage_setup(). A cap that is ever hit logs a clear warning
	# instead of silently dropping data. A stale value in an old
	# project.godot is cleared above and never read again.
	# thumbnail_gap_ms is REMOVED as a setting for the same reason — the
	# thumbnail-refresh throttle (at most once a minute) is the internal
	# THUMB_GAP_MS constant in save_manager.gd now. Nobody needs to tune it.
	# NOTE _apply_order() must run only AFTER every setting
	# is registered (see the call at the end of this function). An earlier call
	# here ordered settings that did not exist yet (quick_save_action,
	# quick_load_action, declared_flags, location_names,
	# serialization_provider, compression, log_level) and Godot printed one
	# "Request for nonexistent project setting" ERROR per missing key on every
	# editor start.
	# Dropdown of the project's Input Map actions (always up to date, no typing).
	# Leave empty to turn the shortcut off.
	_add_setting("quick_save_action", "savestead_quick_save", TYPE_STRING, INPUT_NAME_HINT, "loose_mode", PROPERTY_USAGE_STORAGE)
	_add_setting("quick_load_action", "savestead_quick_load", TYPE_STRING, INPUT_NAME_HINT, "loose_mode", PROPERTY_USAGE_STORAGE)
	# Each entry is picked from the declared flags (a dropdown that still accepts typing).
	_add_setting("completion_flags", PackedStringArray(), TYPE_PACKED_STRING_ARRAY, PROPERTY_HINT_TYPE_STRING, Util.array_hint(Util.known_flags()), PROPERTY_USAGE_STORAGE)
	_add_setting("declared_flags", PackedStringArray(), TYPE_PACKED_STRING_ARRAY, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("location_names", {}, TYPE_DICTIONARY, PROPERTY_HINT_NONE, "", PROPERTY_USAGE_STORAGE)
	_add_setting("serialization_provider", "binary", TYPE_STRING, PROPERTY_HINT_ENUM, "var_text,binary,json", PROPERTY_USAGE_STORAGE)
	# NOTE (Lite): no "compression" setting is registered here — it is a
	# Full-edition setting (see the dev tree's plugin.gd). Lite always stores
	# "none" (io/save_compression.gd: compression_for_edition(true) returns
	# "none"); compressed saves still load (per-file auto-detect).
	_add_setting("log_level", 0, TYPE_INT, PROPERTY_HINT_ENUM, "Auto (debug in editor),Debug,Info,Warning,Error", PROPERTY_USAGE_STORAGE)
	_apply_order()


## Every group the developer actually uses: groups set on nodes in their scenes,
## global groups, and the two defaults. The group settings become a dropdown of
## these (nothing to type), and still accept any name.
func _group_suggestions() -> String:
	var names := PackedStringArray(["player"])
	for g in _scene_groups:
		if not names.has(g):
			names.append(g)
	for p in ProjectSettings.get_property_list():
		var n := str(p.get("name", ""))
		if n.begins_with("global_group/"):
			var g := n.substr("global_group/".length())
			if g != "" and not names.has(g):
				names.append(g)
	return ",".join(names)


## Scenes change in bursts (saving, importing); one scan runs a moment after the last change.
func _queue_scan() -> void:
	if _scan_pending:
		return
	_scan_pending = true
	# the 1 s delay is NOT `await create_timer().timeout`: an awaited
	# SceneTreeTimer keeps the plugin instance's coroutine alive after
	# the plugin is disabled (and the instance freed); quitting the
	# editor while those coroutines are still pending crashes the editor
	# (SIGSEGV in teardown — reproduced 6/6 with early enable/disable
	# cycles + an immediate quit, and 0/6 once the awaits were gone: 3 on
	# the test copy, 3 on the final tree). A
	# one-shot timer connected to a method dies with the freed instance
	# instead: the connection is dropped, the timer fires with no listeners,
	# and nothing ever resumes on a dead object. Same delay, same scan.
	var tree := get_tree()
	if tree == null:
		_scan_pending = false
		return
	var timer := tree.create_timer(1.0)
	timer.timeout.connect(_on_scan_timer)


func _on_scan_timer() -> void:
	_scan_pending = false
	if is_inside_tree():
		_scan_scenes()


## One pass over the scenes outside addons/: the groups set on nodes (for the group settings)
## and the flag names used by Savestead nodes (for the flag suggestions). Only scenes
## that changed since the last pass are read again.
func _scan_scenes() -> void:
	var groups_re := RegEx.new()
	groups_re.compile("groups=\\[([^\\]]*)\\]")
	var flag_re := RegEx.new()
	flag_re.compile("(?m)^(?:flag|flag_id) = \"([^\"]+)\"")
	var list_re := RegEx.new()
	list_re.compile("(?m)^also_set_flags = PackedStringArray\\(([^)]*)\\)")
	var quoted := RegEx.new()
	quoted.compile("\"([^\"]+)\"")
	var fresh := {}
	var stack: Array[String] = ["res://"]
	while not stack.is_empty():
		var dir_path: String = stack.pop_back()
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		for sub in dir.get_directories():
			if not sub.begins_with(".") and not (dir_path == "res://" and (sub == "addons" or sub == "savestead_demo")):
				stack.append(dir_path.path_join(sub))
		for f in dir.get_files():
			if f.get_extension() != "tscn":
				continue
			var path := dir_path.path_join(f)
			var mtime := FileAccess.get_modified_time(path)
			var old: Dictionary = _scan_cache.get(path, {})
			if old.get("mtime", -1) == mtime:
				fresh[path] = old
				continue
			var text := FileAccess.get_file_as_string(path)
			var groups := PackedStringArray()
			for m in groups_re.search_all(text):
				for q in quoted.search_all(m.get_string(1)):
					groups.append(q.get_string(1))
			var flags := PackedStringArray()
			if text.contains("save_flag_setter.gd") or text.contains("save_flag_watcher.gd") or text.contains("save_one_shot.gd"):
				for m in flag_re.search_all(text):
					flags.append(m.get_string(1))
				for m in list_re.search_all(text):
					for q in quoted.search_all(m.get_string(1)):
						flags.append(q.get_string(1))
			fresh[path] = {"mtime": mtime, "groups": groups, "flags": flags}
	_scan_cache = fresh
	var found_groups := {}
	var found_flags := {}
	for entry in fresh.values():
		for g in entry["groups"]:
			if g != "" and not g.begins_with("_"):
				found_groups[g] = true
		for fl in entry["flags"]:
			found_flags[fl] = true
	_scene_groups = PackedStringArray(found_groups.keys())
	_scene_groups.sort()
	var flags_sorted := PackedStringArray(found_flags.keys())
	flags_sorted.sort()
	Util.scene_flags = flags_sorted
	_refresh_group_hints()


func _refresh_group_hints() -> void:
	var hints := _group_suggestions() + "|" + Util.array_hint(Util.known_flags())
	if hints == _group_hint_cache:
		return
	_group_hint_cache = hints
	ProjectSettings.add_property_info({"name": Cfg.path("completion_flags"), "type": TYPE_PACKED_STRING_ARRAY, "hint": PROPERTY_HINT_TYPE_STRING, "hint_string": Util.array_hint(Util.known_flags())})


## Godot lists custom settings alphabetically; this puts them in the order a developer sets a game up
## (see core/save_settings.gd for the five sections and the order).
func _apply_order() -> void:
	for i in Cfg.ORDER.size():
		# skip settings that are not
		# registered (anymore). ORDER lives in core/save_settings.gd and
		# — `protect_saves` was removed
		# from it, so ordering the deleted registration would
		# print one "Request for nonexistent project setting" ERROR per
		# editor start. Skipping an unregistered key is always safe: it
		# has no property info to order.
		if ProjectSettings.has_setting(Cfg.path(str(Cfg.ORDER[i]))):
			ProjectSettings.set_order(Cfg.path(str(Cfg.ORDER[i])), i)
	for key in Cfg.HIDDEN_UNTIL_ADVANCED:
		# Lite has no compression setting; skip unregistered keys.
		if ProjectSettings.has_setting(Cfg.path(str(key))):
			ProjectSettings.set_as_basic(Cfg.path(str(key)), false)
	# The protection keys are never shown in the editor (they live in project.godot).
	for key in Cfg.INTERNAL:
		ProjectSettings.set_as_internal(Cfg.path(str(key)), true)


func _on_settings_changed() -> void:
	_refresh_group_hints()


func _add_setting(key: String, default: Variant, type: int, hint := PROPERTY_HINT_NONE, hint_string := "", usage := PROPERTY_USAGE_STORAGE) -> void:
	var path := Cfg.path(key)
	if not ProjectSettings.has_setting(path):
		ProjectSettings.set_setting(path, default)
	ProjectSettings.set_initial_value(path, default)
	# These settings appear in Project Settings > General > Savestead, in five sections (see core/save_settings.gd).
	# Newer Godot versions ignore `usage` in add_property_info() and print a warning,
	# so it is accepted here for old callers but not passed on.
	# The placeholder hints (passphrase, summary) and the Project Check
	# warnings (global_per_profile, passphrase) are the parts that show in
	# the UI.
	var info := {"name": path, "type": type, "hint": hint, "hint_string": hint_string,
		"description": Cfg.description(key)}
	# Godot 4.4.1 and 4.8 (probed headlessly) drop the `description` key
	# in add_property_info(), so Project Settings shows no hover text for
	# custom settings today; it is passed anyway so a future Godot that
	# honours it shows the description with no addon change. Until then
	# the same descriptions are shown in the editor: Savestead panel >
	# More > Panel settings, and Project > Tools > Savestead > What each
	# setting does. The old inspector-plugin labels that rendered
	# descriptions under every Project Settings row stay removed.
	ProjectSettings.add_property_info(info)
	# Without this Godot shows custom settings only after the player ticks "Advanced Settings".
	ProjectSettings.set_as_basic(path, true)
