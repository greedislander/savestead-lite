@tool
extends PanelContainer
## The Savestead bottom panel: Save Inspector | Live | Logs | Project Check.
## (Settings live in Project Settings > General > Savestead; panel preferences
## — the readable-export folder, the log limit and which tabs are shown —
## live in More > Panel settings… on the Save Inspector tab. The status-colour palette
## is still read from the same panel settings file, but it has no editor
## here anymore: the Inspector bottom stays slots/files/search only —
## Trash lives in More > Trash… (a dialog). The Setup Wizard is reached from Project > Tools >
## Savestead, and it auto-opens once on a fresh project.)
## There is no Health tab: Trash is in More > Trash…, the migration
## dry run is in the explorer's right-click menu, and live timings are
## in the Debugger. There is no separate Runtime Flags tab either:
## flags are a section of the Live tab's live data, with the "Flags
## only" filter for the one-click flag view.)

const Keys = preload("res://addons/save_slots/editor/save_keys.gd")
const Util = preload("res://addons/save_slots/save_util.gd")
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
const Check = preload("res://addons/save_slots/editor/save_check.gd")
const UuidTool = preload("res://addons/save_slots/editor/save_uuid_tool.gd")
const SaveDebugger = preload("res://addons/save_slots/editor/save_debugger.gd")
const SaveStorage = preload("res://addons/save_slots/io/save_storage.gd")
const ProviderRegistry = preload("res://addons/save_slots/serialization/provider_registry.gd")
const SaveDiff = preload("res://addons/save_slots/editor/save_data_diff.gd")
const SaveProfileManager = preload("res://addons/save_slots/core/save_profile_manager.gd")
const SaveSerializer = preload("res://addons/save_slots/serialization/save_serializer.gd")
const SaveValidator = preload("res://addons/save_slots/core/save_validator.gd")
const SaveTransfer = preload("res://addons/save_slots/io/save_transfer.gd")
const SaveVersioning = preload("res://addons/save_slots/core/save_versioning.gd")
const SaveVersion = preload("res://addons/save_slots/core/save_version.gd")
const PanelFormat = preload("res://addons/save_slots/editor/save_panel_format.gd")
const PanelSettings = preload("res://addons/save_slots/editor/save_panel_settings.gd")
const SaveMigrator = preload("res://addons/save_slots/core/save_migrator.gd")
const SaveWizard = preload("res://addons/save_slots/editor/save_wizard.gd")
const SAVE_DIR := "user://saves/"
## The default profile's folder. Every profile keeps its saves in
## profiles/<id>/; the saves root itself holds only profiles.json
## and bookkeeping. The shared global.sav is the default profile's
## file, so slot 0 (shared data) reads from here.
const DEFAULT_PROFILE_DIR := SAVE_DIR + "profiles/default/"
const GLOBAL_FILE := "global.sav"

var _stack: TabContainer
var _status: Label
var _delete_all_dialog: ConfirmationDialog
var _info_dialog: AcceptDialog
var _new_profile_dialog: ConfirmationDialog
var _new_profile_name: LineEdit
var _new_profile_error: Label
var _rename_profile_dialog: ConfirmationDialog
var _rename_profile_name: LineEdit
var _rename_profile_error: Label
var _rename_profile_label: Label
var _rename_profile_target := ""
var _delete_profile_dialog: ConfirmationDialog
var _delete_profile_label: Label
var _delete_profile_files_check: CheckBox
var _delete_profile_target := ""
var _profiles_group: TreeItem
var _add_key_dialog: ConfirmationDialog
var _add_key_name: LineEdit
var _add_key_type: OptionButton
var _selected_slot := -1
var _selected_data := {}
## A data-table fill refused by the Tree is
## retried once, deferred — see _queue_data_fill_retry().
var _data_fill_retry_queued := false
## uuid -> readable node name ("Cherry1/SaveCherryCollected"), scanned from
## project scenes once, so Node states rows need not show raw UUIDs.
var _uuid_node_names := {}
var _uuid_node_names_loaded := false
var _pending_data := {}
var _pending_changes := false
## The last 10 committed edits, oldest first. Each entry is
## {slot, data (the save as it was BEFORE the commit), label}; Undo writes
## the stored data back. Capped at 10 so a long editing session cannot grow
## this without bound.
var _commit_history: Array = []
var _slot_read_status := {}
var _slot_read_error := {}
var _delete_dialog: ConfirmationDialog
var _restore_dialog: ConfirmationDialog
var _edit_warning_dialog: ConfirmationDialog
var _save_export_dialog: FileDialog
var _save_import_dialog: FileDialog
var _diagnostic_export_dialog: FileDialog
var _import_target_dialog: ConfirmationDialog
var _import_replace_dialog: ConfirmationDialog
var _overwrite_dialog: ConfirmationDialog
var _import_slot_spin: SpinBox
var _import_target_slot := -1
var _pending_transfer_path := ""
var _pending_export_path := ""
var _pending_diagnostic_path := ""
var _overwrite_kind := ""
var _check_log: RichTextLabel
var _check_findings: Array = []
var _check_summary: Label
var _debugger: Control
var _debugger_capture: Object
var _explorer_toggle: Button
var _explorer_panel: PanelContainer
var _save_split: HSplitContainer
var _check_error_count: Button
var _check_warning_count: Button
var _check_info_count: Button
var _dot_cache := {}
var _check_filter: LineEdit
var _inspector_view_popup: PopupMenu
var _explorer_col: VBoxContainer
var _explorer_menu: PopupMenu            # right-click menu of the Save Explorer (compare shortcuts)
var _explorer_menu_target := {}          # {slot, backup} of the row that was right-clicked
var _profile_menu: PopupMenu             # right-click menu of a profile row (switch / rename / delete)
var _profile_menu_target := ""           # profile id of the row that was right-clicked
var _keep_view_on_select := false        # true while the code (not the user) changes the explorer selection
var _editor_col: VBoxContainer
const VIEW_DATA := 0
const VIEW_COMPARE := 1
const MENU_COMPARE_PREVIOUS := 1
const MENU_COMPARE_OTHER := 2
const MENU_MIGRATION_DRY_RUN := 3
const MENU_RESTORE_BACKUP := 10
const MENU_REPAIR_SAVE := 11
const MENU_DELETE_SAVE := 12
const MENU_PROFILE_SWITCH := 20
const MENU_PROFILE_RENAME := 21
const MENU_PROFILE_DELETE := 22
const MENU_PROFILE_NEW := 23
const DATA_ADD_KEY := 1
const DATA_DELETE_KEY := 2
const DATA_COPY_VALUE := 3
var _project_check_timer: Timer
var _check_running := false
var _check_run_count := 0
var _project_check_errors := 0
var _project_check_warnings := 0
var _debugger_error_count := 0
var _debugger_warning_count := 0
# Panel settings (readable-export folder, log limit) live in More >
# Panel settings… on the Save Inspector tab; Trash lives in More > Trash…
# (a dialog); the migration dry run lives in the explorer's right-click menu.
# The Save Inspector tab is pinned (the settings live on it, so hiding it
# would trap the developer with no way back), and so is the Live tab (it
# is the only live-editing surface); the other two tabs ("Logs", "check")
# are show/hide-able from the Panel settings dialog and persisted in
# save_panel_settings.gd. Status colours live in a small palette setting
# there (_status_color() below). There is no "Runtime Flags" tab — flags
# are a section of the Live tab's live data, with the "Flags only" filter.
var _panel_settings: RefCounted = null
## The Panel settings dialog (More > Panel settings…): the export folder,
## log limit and tab toggles live there, not at the bottom of the Inspector.
## _export_edit / _log_spin / _tab_toggles are the dialog's controls (built
## lazily by _build_settings_dialog); _settings_dialog_status is its feedback line.
var _settings_dialog: AcceptDialog = null
var _settings_dialog_status: Label = null
var _export_edit: LineEdit = null
var _log_spin: SpinBox = null
var _tab_toggles := {}
## the Live Editor's shell (its page lives in the tab row as the
## "Live" tab — see add_live_tab()). The shell stays a child of the
## plugin so its poll Timer ticks; this reference is only used to
## refresh the Live tab's views when the tab is opened.
var _live_editor: Control = null
var _trash_dialog: AcceptDialog = null
var _trash_list: ItemList = null
var _trash_status: Label = null
# The Trash buttons are disabled while the trash is unavailable
# (the trash API does not exist in this build, so clicking them would
# do nothing visible) — see _refresh_trash().
var _trash_restore_btn: Button = null
var _trash_empty_btn: Button = null


func _ready() -> void:
	clip_contents = true
	# Godot's own bottom-panel frame adds a lighter inset above whatever page is shown.
	# Built-in pages (Debugger) cancel it; do the same here while Savestead is visible.
	visibility_changed.connect(_sync_dock_top)
	visibility_changed.connect(_update_save_polling)
	tree_exiting.connect(_restore_dock_top)
	_sync_dock_top.call_deferred()
	# Remove PanelContainer's outer content inset so the native tab row sits flush at the dock top.
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(root)
	_stack = TabContainer.new()
	_stack.clip_contents = true
	_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stack.tabs_visible = true
	_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stack.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_style_main_tabs(_stack)
	root.add_child(_stack)
	var foot := MarginContainer.new()
	foot.add_theme_constant_override("margin_left", int(_px(4)))
	foot.add_theme_constant_override("margin_top", int(_px(1)))
	foot.add_theme_constant_override("margin_bottom", int(_px(1)))
	foot.visible = false
	root.add_child(foot)
	_status = _dim("")
	_status.visible = false
	foot.add_child(_status)

	_add_bottom_page(_build_saves())
	_add_bottom_page(_build_check())
	_build_debugger()
	# Tab order: Save Inspector | Live | Logs | Project Check. The two tabs that
	# follow the running game (Live, Logs) sit together, and Project Check, which
	# is a setup and pre-export tool, is last. The Live tab is added later and
	# slots in at index 1 (see add_live_tab).
	var check_tab := _bottom_tab_index("check")
	if check_tab >= 0 and check_tab < _stack.get_child_count() - 1:
		_stack.move_child(_stack.get_child(check_tab), _stack.get_child_count() - 1)
	_apply_panel_settings()
	_stack.tab_changed.connect(_on_bottom_tab_changed)
	_align_tool_rows.call_deferred()
	_update_save_polling.call_deferred()

	_delete_dialog = ConfirmationDialog.new()
	_delete_dialog.dialog_text = "Delete the selected save? This cannot be undone."
	_delete_dialog.confirmed.connect(_on_delete_confirmed)
	add_child(_delete_dialog)
	_restore_dialog = ConfirmationDialog.new()
	_restore_dialog.title = "Restore backup"
	_restore_dialog.dialog_text = "Replace this slot with the selected backup? The current save is retained through the normal backup rotation."
	_restore_dialog.confirmed.connect(_confirm_restore_backup)
	add_child(_restore_dialog)
	_edit_warning_dialog = ConfirmationDialog.new()
	_edit_warning_dialog.title = "Edit save data manually"
	_edit_warning_dialog.dialog_text = "This writes directly to a test save. Incorrect values can make it unreadable. A backup is rotated before writing. Continue?"
	_edit_warning_dialog.confirmed.connect(_commit_slot_changes)
	add_child(_edit_warning_dialog)

	_info_dialog = AcceptDialog.new()
	_info_dialog.dialog_autowrap = true
	add_child(_info_dialog)

	_delete_all_dialog = ConfirmationDialog.new()
	_delete_all_dialog.dialog_text = "Delete the test saves of the ACTIVE profile (its slots and the shared data)? Other profiles are kept. This cannot be undone."
	_delete_all_dialog.confirmed.connect(_on_delete_all_confirmed)
	add_child(_delete_all_dialog)
	_save_export_dialog = FileDialog.new()
	_save_export_dialog.title = "Export Savestead Save"
	_save_export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_save_export_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_save_export_dialog.add_filter("*.ssave ; Savestead Save Transfer")
	_save_export_dialog.file_selected.connect(_on_save_export_path_selected)
	add_child(_save_export_dialog)
	_save_import_dialog = FileDialog.new()
	_save_import_dialog.title = "Import Savestead Save"
	_save_import_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_save_import_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_save_import_dialog.add_filter("*.ssave ; Savestead Save Transfer")
	_save_import_dialog.file_selected.connect(_on_save_import_path_selected)
	add_child(_save_import_dialog)
	_diagnostic_export_dialog = FileDialog.new()
	_diagnostic_export_dialog.title = "Export Save Diagnostic"
	_diagnostic_export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_diagnostic_export_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_diagnostic_export_dialog.add_filter("*.json ; JSON Diagnostic Report")
	_diagnostic_export_dialog.file_selected.connect(_on_diagnostic_path_selected)
	add_child(_diagnostic_export_dialog)
	_import_target_dialog = ConfirmationDialog.new()
	_import_target_dialog.title = "Choose Import Slot"
	_import_target_dialog.dialog_text = "Import into this numbered slot in the active profile:"
	_import_slot_spin = SpinBox.new()
	_import_slot_spin.min_value = 1
	_import_slot_spin.max_value = 2147483647
	_import_slot_spin.step = 1
	_import_slot_spin.value = 1
	_import_target_dialog.add_child(_import_slot_spin)
	_import_target_dialog.confirmed.connect(_on_import_target_chosen)
	add_child(_import_target_dialog)
	_import_replace_dialog = ConfirmationDialog.new()
	_import_replace_dialog.title = "Replace Existing Save"
	_import_replace_dialog.dialog_text = "This slot already contains a save or backup. Importing will replace it; the current save is retained through backup rotation. Continue?"
	_import_replace_dialog.confirmed.connect(_confirm_import_replace)
	add_child(_import_replace_dialog)
	_overwrite_dialog = ConfirmationDialog.new()
	_overwrite_dialog.title = "Overwrite Export File"
	_overwrite_dialog.dialog_text = "The selected file already exists. Replace it?"
	_overwrite_dialog.confirmed.connect(_confirm_external_overwrite)
	add_child(_overwrite_dialog)

	# Create / rename / delete a profile from the explorer (the name is typed
	# here, not in a popup menu). Each dialog holds ONE VBox child, like the
	# Add-key dialog below: direct children of a ConfirmationDialog each get
	# the full content rect and paint over each other.
	_new_profile_dialog = ConfirmationDialog.new()
	_new_profile_dialog.title = "New profile"
	_new_profile_dialog.ok_button_text = "Create"
	var new_profile_box := VBoxContainer.new()
	new_profile_box.custom_minimum_size = Vector2(_px(360), 0)
	new_profile_box.add_theme_constant_override("separation", int(_px(6)))
	var new_profile_label := Label.new()
	new_profile_label.text = "Profile name:"
	new_profile_box.add_child(new_profile_label)
	_new_profile_name = LineEdit.new()
	_new_profile_name.placeholder_text = "e.g. Second playthrough"
	_new_profile_name.max_length = 32
	_new_profile_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_new_profile_name.text_changed.connect(func(_t: String) -> void: _validate_profile_name_field(_new_profile_name, _new_profile_error, _new_profile_dialog, ""))
	_new_profile_name.text_submitted.connect(func(_t: String) -> void: _submit_profile_name_dialog(_new_profile_dialog))
	new_profile_box.add_child(_new_profile_name)
	_new_profile_error = _dim("")
	_new_profile_error.autowrap_mode = TextServer.AUTOWRAP_OFF
	new_profile_box.add_child(_new_profile_error)
	_new_profile_dialog.add_child(new_profile_box)
	_new_profile_dialog.confirmed.connect(_confirm_new_profile)
	add_child(_new_profile_dialog)

	_rename_profile_dialog = ConfirmationDialog.new()
	_rename_profile_dialog.title = "Rename profile"
	_rename_profile_dialog.ok_button_text = "Rename"
	var rename_profile_box := VBoxContainer.new()
	rename_profile_box.custom_minimum_size = Vector2(_px(360), 0)
	rename_profile_box.add_theme_constant_override("separation", int(_px(6)))
	_rename_profile_label = Label.new()
	_rename_profile_label.text = "Profile name:"
	rename_profile_box.add_child(_rename_profile_label)
	_rename_profile_name = LineEdit.new()
	_rename_profile_name.max_length = 32
	_rename_profile_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rename_profile_name.text_changed.connect(func(_t: String) -> void: _validate_profile_name_field(_rename_profile_name, _rename_profile_error, _rename_profile_dialog, _rename_profile_target))
	_rename_profile_name.text_submitted.connect(func(_t: String) -> void: _submit_profile_name_dialog(_rename_profile_dialog))
	rename_profile_box.add_child(_rename_profile_name)
	_rename_profile_error = _dim("")
	_rename_profile_error.autowrap_mode = TextServer.AUTOWRAP_OFF
	rename_profile_box.add_child(_rename_profile_error)
	_rename_profile_dialog.add_child(rename_profile_box)
	_rename_profile_dialog.confirmed.connect(_confirm_rename_profile)
	add_child(_rename_profile_dialog)

	_delete_profile_dialog = ConfirmationDialog.new()
	_delete_profile_dialog.title = "Delete profile"
	_delete_profile_dialog.ok_button_text = "Delete profile"
	var delete_profile_box := VBoxContainer.new()
	delete_profile_box.custom_minimum_size = Vector2(_px(460), 0)
	delete_profile_box.add_theme_constant_override("separation", int(_px(6)))
	_delete_profile_label = Label.new()
	_delete_profile_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	delete_profile_box.add_child(_delete_profile_label)
	_delete_profile_files_check = CheckBox.new()
	_delete_profile_files_check.text = "Also delete its save files permanently (cannot be undone)"
	delete_profile_box.add_child(_delete_profile_files_check)
	var delete_profile_note := _dim("Unchecked (the safe default): only the profile is removed.\nIts files stay on disk, but no profile will show them, and\ncreating the same name again will not reconnect them.")
	delete_profile_note.autowrap_mode = TextServer.AUTOWRAP_OFF
	delete_profile_box.add_child(delete_profile_note)
	_delete_profile_dialog.add_child(delete_profile_box)
	_delete_profile_dialog.confirmed.connect(_confirm_delete_profile)
	add_child(_delete_profile_dialog)

	# Add a key to the selected Dictionary/Array section of the save.
	_add_key_dialog = ConfirmationDialog.new()
	_add_key_dialog.title = "Add key"
	# Direct children of a ConfirmationDialog each get the dialog's full
	# content rect and paint over each other — the OptionButton covered the
	# LineEdit, so the name field never showed (verified live in the
	# editor and in a probe: both children at the same rect). One VBox
	# child holds the label, the name field and the type selector, like
	# the Trash dialog does. The label carries the instruction text now
	# that dialog_text is no longer used.
	var add_key_box := VBoxContainer.new()
	# Same shape as the Trash dialog's box: a fixed minimum width so
	# the label wraps at dialog width, and NO vertical expand — a
	# vertical expand flag let the dialog stretch to the full screen
	# height (OK/Cancel off-screen) instead of staying 190 px tall.
	add_key_box.custom_minimum_size = Vector2(_px(420), 0)
	add_key_box.add_theme_constant_override("separation", int(_px(6)))
	# Two short one-line labels, autowrap OFF. A wrapped label reports
	# a minimum height for its text wrapped at its minimum width
	# (~17 px) — hundreds of px for one sentence — which inflates
	# the dialog to full screen height (same trap the Trash dialog
	# documents for its status label). Short lines stay one line.
	var add_key_label := Label.new()
	add_key_label.text = "Key name:"
	add_key_box.add_child(add_key_label)
	var add_key_note := Label.new()
	add_key_note.text = "(Array sections ignore the name.)"
	add_key_box.add_child(add_key_note)
	_add_key_name = LineEdit.new()
	_add_key_name.placeholder_text = "e.g. new_flag"
	_add_key_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_key_box.add_child(_add_key_name)
	_add_key_type = OptionButton.new()
	for type_name in ["Text", "Whole number", "Decimal number", "True / false"]:
		_add_key_type.add_item(type_name)
	_add_key_type.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_key_box.add_child(_add_key_type)
	_add_key_dialog.add_child(add_key_box)
	_add_key_dialog.confirmed.connect(_confirm_add_key)
	add_child(_add_key_dialog)

	_go("saves")
	_save_files_signature = _save_files_fingerprint()
	_save_poll_timer = Timer.new()
	_save_poll_timer.wait_time = 2.0
	_save_poll_timer.one_shot = false
	_save_poll_timer.timeout.connect(_poll_save_files)
	add_child(_save_poll_timer)
	_update_save_polling()
	# The check runs after filesystem changes and after Project Settings
	# changes (debounced), NOT once on plugin load — see _activate_bottom_page,
	# which runs it lazily the first time the Project Check tab is opened.
	# Debounce editor file events so a batch save/import produces a single scan.
	_project_check_timer = Timer.new()
	_project_check_timer.wait_time = 0.65
	_project_check_timer.one_shot = true
	_project_check_timer.timeout.connect(_run_check)
	add_child(_project_check_timer)
	# Outside the editor (headless runs / tests) EditorInterface has no
	# resource filesystem; the Project Check debounce still works via
	# ProjectSettings.settings_changed below.
	var editor_fs: EditorFileSystem = null
	if Engine.is_editor_hint():
		editor_fs = EditorInterface.get_resource_filesystem()
	if editor_fs != null and editor_fs.has_signal("filesystem_changed"):
		if not editor_fs.filesystem_changed.is_connected(_schedule_project_check):
			editor_fs.filesystem_changed.connect(_schedule_project_check)
	# The check also reads Project Settings, so it must run again when one of them changes (same debounce as for files).
	if not ProjectSettings.settings_changed.is_connected(_schedule_project_check):
		ProjectSettings.settings_changed.connect(_schedule_project_check)
	# In-memory edits: an inspector change (or any other undoable edit)
	# must re-run the check without waiting for a save — the check
	# itself reads the edited scene live (see save_check.gd), so the
	# re-run sees the edit. history_changed fires once per undo step,
	# never per keystroke, and the same 0.65s debounce as file changes
	# coalesces bursts. Deferred: the undo manager only exists once the
	# editor loop has ticked.
	_connect_undo_redo.call_deferred()


const LIST_MIN_WIDTH := 48.0
const LIST_DEFAULT_WIDTH := 220.0

var _last_toggle_ms := 0
var _last_toggle_item: TreeItem = null


func _say(text: String) -> void:
	# Headless / not-yet-ready callers (tests, factored helpers) have no
	# status label yet; saying nothing is better than crashing on null.
	if _status == null:
		return
	_status.text = text
	_status.visible = not text.is_empty()
	_status.get_parent().visible = _status.visible


func _go(page: String) -> void:
	if _stack == null:
		return
	for i in _stack.get_child_count():
		if str(_stack.get_child(i).name) == page:
			if _stack.current_tab == i:
				_activate_bottom_page(page)
			else:
				_stack.current_tab = i
			return


func _add_bottom_page(page: Control) -> void:
	_stack.add_child(page)
	_stack.set_tab_title(_stack.get_tab_count() - 1, str(page.get_meta("tab_title", page.name)))


var _dock_patches: Array = []  # [{node, kind, name, had, prev}]


func _sync_dock_top() -> void:
	if not is_inside_tree():
		return
	if is_visible_in_tree():
		_reapply_dock_top()
		# Godot may restyle its bottom frame right after the first show of a page,
		# so check again a few frames later and fix it if the inset came back.
		_recheck_dock_top.call_deferred()
	else:
		_restore_dock_top()


func _reapply_dock_top() -> void:
	_restore_dock_top()
	_flatten_dock_top()


func _recheck_dock_top() -> void:
	for _i in 6:
		await get_tree().process_frame
		if not is_inside_tree() or not is_visible_in_tree():
			return
		if _dock_patches.is_empty() or _frame_inset_returned():
			_reapply_dock_top()


func _frame_inset_returned() -> bool:
	for patch in _dock_patches:
		var node = patch["node"]
		if not is_instance_valid(node):
			return true
		if patch["kind"] == "style":
			var sb: StyleBox = node.get_theme_stylebox("panel")
			if sb != null and sb.get_content_margin(SIDE_TOP) > 0.0:
				return true
		elif node.get_theme_constant(patch["name"]) > 0:
			return true
	return false


## Zeroes the top inset of the nearest ancestor frame that has one, so the tab row
## touches the viewport edge exactly like Godot's Debugger. Only the nearest frame is
## touched, only while Savestead is visible, and the previous look is restored afterwards.
## Godot's bottom dock is itself a TabContainer (not a PanelContainer), so both are handled.
func _flatten_dock_top() -> void:
	if not _dock_patches.is_empty():
		return
	var node := get_parent()
	var depth := 0
	while node is Control and depth < 8:
		if node is TabContainer or node is PanelContainer:
			var sb: StyleBox = node.get_theme_stylebox("panel")
			if sb != null:
				if _dock_patches.is_empty() and sb.get_content_margin(SIDE_TOP) > 0.0:
					var had: bool = node.has_theme_stylebox_override("panel")
					_dock_patches.append({"node": node, "kind": "style", "name": "panel",
						"had": had, "prev": sb if had else null})
					var flat := sb.duplicate() as StyleBox
					flat.set_content_margin(SIDE_TOP, 0.0)
					flat.set_content_margin(SIDE_LEFT, 0.0)
					flat.set_content_margin(SIDE_RIGHT, 0.0)
					node.add_theme_stylebox_override("panel", flat)
		elif node is MarginContainer:
			var m: int = node.get_theme_constant("margin_top")
			if _dock_patches.is_empty() and m > 0:
				for margin_name in ["margin_top", "margin_left", "margin_right"]:
					var had_c: bool = node.has_theme_constant_override(margin_name)
					_dock_patches.append({"node": node, "kind": "const", "name": margin_name,
						"had": had_c, "prev": node.get_theme_constant(margin_name) if had_c else 0})
					node.add_theme_constant_override(margin_name, 0)
		node = node.get_parent()
		depth += 1


func _restore_dock_top() -> void:
	for patch in _dock_patches:
		var node = patch["node"]
		if not is_instance_valid(node):
			continue
		if patch["kind"] == "style":
			if patch["had"]:
				node.add_theme_stylebox_override(patch["name"], patch["prev"])
			else:
				node.remove_theme_stylebox_override(patch["name"])
		else:
			if patch["had"]:
				node.add_theme_constant_override(patch["name"], patch["prev"])
			else:
				node.remove_theme_constant_override(patch["name"])
	_dock_patches.clear()


func _style_main_tabs(tabs: TabContainer) -> void:
	# Look exactly like Godot's own Debugger tabs: no custom colours or radii at all.
	# We read which theme variation the Debugger's TabContainer uses and apply the same
	# one, so selected colour, hover, radius and fonts all come from the editor theme.
	tabs.theme_type_variation = _native_tab_variation()


func _native_tab_variation() -> StringName:
	if not Engine.is_editor_hint():
		return &""
	var base := EditorInterface.get_base_control()
	if base != null:
		for node in base.find_children("*", "", true, false):
			if node.get_class() == "EditorDebuggerNode":
				for tab_container in node.find_children("*", "TabContainer", true, false):
					return (tab_container as TabContainer).theme_type_variation
				break
	var et := _editor_theme()
	if et != null and "TabContainerOdd" in et.get_type_list():
		return &"TabContainerOdd"
	return &""


func _on_bottom_tab_changed(tab: int) -> void:
	if tab < 0 or tab >= _stack.get_child_count():
		return
	if _debug_bar != null and is_instance_valid(_debug_bar):
		_debug_bar.visible = str(_stack.get_child(tab).name) in DEBUG_PAGES
	if _debugger != null and _debugger.has_method("show_page_controls"):
		_debugger.call("show_page_controls", str(_stack.get_child(tab).name))
	_activate_bottom_page(str(_stack.get_child(tab).name))
	_update_save_polling()
	_update_toolbar_state()


func _activate_bottom_page(page: String) -> void:
	_say("")
	if page == "saves":
		_refresh_slots()
		_refresh_save_summary()
	elif page == "check":
		# The first time this tab is opened, run the
		# check — _check_findings is empty only before the first run (a
		# finished run always leaves at least an "ok" finding). Later
		# openings reuse the debounced results; opening the tab never
		# triggers a full project scan by itself.
		if _check_findings.is_empty():
			_run_check()
	elif page == "live":
		# The Live tab: refresh its views on open so a push that arrived
		# while the tab was hidden (its poll only ticks while visible)
		# is shown immediately.
		if _live_editor != null and _live_editor.has_method("_refresh_views"):
			_live_editor.call("_refresh_views")
	elif page in DEBUG_PAGES and _debugger != null and _debugger.has_method("_request_snapshot"):
		_debugger.call("_request_snapshot")


func set_debugger_capture(capture: Object) -> void:
	_debugger_capture = capture
	if _debugger != null:
		_debugger.call("set_capture", capture)


# ============================ LOOK ============================


func _px(v: float) -> float:
	if not Engine.is_editor_hint():
		return v
	return v * EditorInterface.get_editor_scale()


func _theme_dim_color(alpha := 0.62) -> Color:
	var color := _ec("font_color", Color(0.75, 0.75, 0.75))
	color.a = alpha
	return color


## The editor theme, or null outside the editor (headless runs / tests).
## EditorInterface.get_editor_theme() does not exist outside the editor,
## and a direct call aborts the calling function — so every call site in
## this file goes through here instead of calling EditorInterface directly.
func _editor_theme() -> Theme:
	if not Engine.is_editor_hint():
		return null
	return EditorInterface.get_editor_theme()


## A colour of the editor's own theme, so the tab matches light and dark themes.
func _ec(color_name: String, fallback: Color) -> Color:
	var t := _editor_theme()
	if t != null and t.has_color(color_name, "Editor"):
		return t.get_color(color_name, "Editor")
	return fallback


func _icon(icon_name: String) -> Texture2D:
	var t := _editor_theme()
	if t != null and t.has_icon(icon_name, "EditorIcons"):
		return t.get_icon(icon_name, "EditorIcons")
	return null


func _dim(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", _theme_dim_color(0.68))
	return l


func _add_button(parent: Control, text: String, cb: Callable, icon_name := "") -> Button:
	var b := Button.new()
	b.text = text
	if icon_name != "":
		b.icon = _icon(icon_name)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


## One bottom-panel page; the native TabContainer tab supplies the page title.
func _page(page_name: String, title: String) -> MarginContainer:
	var m := MarginContainer.new()
	m.name = page_name
	m.set_meta("tab_title", title)
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, int(_px(4)))
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", int(_px(4)))
	m.add_child(body)
	m.set_meta("body", body)
	return m


# ============================ HOME ============================


func _open_folder() -> void:
	var path := _active_save_directory()
	DirAccess.make_dir_recursive_absolute(path)
	OS.shell_open(ProjectSettings.globalize_path(path))


# ============================ DEBUGGER PAGE ============================

## The debugger keeps no page of its own: its Logs view is moved into the
## main tab row next to Save Inspector, Live and Project Check, and its filter /
## status bar sits under the tabs while that view is open. The Runtime Flags
## view is gone — flags live in the Live tab's live data now, so there is no
## flags table to wire up here anymore.
func _build_debugger() -> void:
	_debugger = SaveDebugger.new()
	_debugger.visible = false
	_debugger.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_debugger.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if _debugger_capture != null:
		_debugger.call("set_capture", _debugger_capture)
	if _debugger.has_signal("issues_changed"):
		_debugger.connect("issues_changed", _on_debugger_issues_changed)
		_debugger.call("refresh_views") # emit the initial issue count after wiring the tab badge
	add_child(_debugger)  # hidden controller; its _ready builds the views
	var adopted: Variant = _debugger.call("adopt_into", _stack)
	_debug_bar = adopted as Control
	if _debug_bar != null:
		var host := _stack.get_parent()
		host.add_child(_debug_bar)
		host.move_child(_debug_bar, _stack.get_index() + 1)
		_debug_bar.visible = false


# ============================ PANEL SETTINGS + TRASH (moved from the removed Health tab) ============================
## The Health tab was removed (its value was weak: the show/hide-tabs
## feature trapped the Health tab itself, and the performance chart duplicated
## the Debugger's live snapshot). Where its pieces went:
## - Trash: More > Trash… (a dialog) — the bottom of the Save
##   Inspector tab is gone, so the explorer extends down.
## - Panel settings: the readable-export folder and the log limit,
##   in More > Panel settings… (a dialog). The show/hide-tabs checkboxes
##   live in the same dialog. The Save Inspector tab is pinned, so the
##   settings that control the tabs can never hide themselves.
## - Migration dry run: the explorer's right-click menu
## (_show_migration_dry_run) — the menu already knows the slot.
## - Performance chart + Slots summary: deleted. The same timings
## live in the Debugger, and the same per-slot sizes/backups are in the
## explorer's tooltips and the Inspector.


func _panel_settings_or_default() -> RefCounted:
	if _panel_settings == null:
		_panel_settings = PanelSettings.new()
		(_panel_settings as RefCounted).call("load_settings")
	return _panel_settings


## Hands the log limit to the debugger and applies the persisted tab
## visibility .
func _apply_panel_settings() -> void:
	if _stack == null:
		return
	var settings := _panel_settings_or_default()
	if _debugger != null and _debugger.has_method("set_log_limit"):
		_debugger.call("set_log_limit", int(settings.get("log_limit")))
	_apply_tab_visibility()


## show/hide the hideable tabs from the persisted
## panel settings. The Save Inspector tab ("saves") is pinned and never
## hidden. If the tab currently shown gets hidden, the panel falls back
## to the Save Inspector so the developer is never left staring at a
## hidden page. Unknown names in an old settings file are ignored.
func _apply_tab_visibility() -> void:
	if _stack == null:
		return
	var settings := _panel_settings_or_default()
	var current_page := ""
	if _stack.current_tab >= 0 and _stack.current_tab < _stack.get_child_count():
		current_page = str(_stack.get_child(_stack.current_tab).name)
	var current_hidden := false
	for i in _stack.get_tab_count():
		var page := str(_stack.get_child(i).name)
		var hidden := bool(settings.call("is_tab_hidden", page))
		_stack.set_tab_hidden(i, hidden)
		if page == current_page and hidden:
			current_hidden = true
	if current_hidden:
		_go("saves")


## Show or hide one tab, persisting the choice. The pinned Save
## Inspector tab and unknown names are ignored (the settings object
## refuses them). Returns true when the tab's visibility changed.
func set_tab_visible(page: String, visible: bool) -> bool:
	if _stack == null:
		return false
	if page == PanelSettings.PINNED_PAGE or not PanelSettings.HIDEABLE_PAGES.has(page):
		return false
	var settings := _panel_settings_or_default()
	var was_hidden := bool(settings.call("is_tab_hidden", page))
	settings.call("set_tab_hidden", page, not visible)
	if int(settings.call("save_settings")) != OK:
		# Not persisted: roll back instead of claiming the choice
		# stuck when it would revert on the next editor start.
		settings.call("set_tab_hidden", page, was_hidden)
		_apply_tab_visibility()
		return false
	_apply_tab_visibility()
	return true


## True when the tab is currently shown (a hidden tab is still a child
## of the TabContainer, only its tab button is gone).
func is_tab_visible(page: String) -> bool:
	if _stack == null:
		return false
	var index := _bottom_tab_index(page)
	if index < 0:
		return false
	return not _stack.is_tab_hidden(index)


## the one place status colours come from. Reads the
## small palette in the panel settings (persisted in
## user://savestead_panel_settings.cfg), not literals scattered through
## this file. "muted" is the dim grey for empty slots — callers that
## need the old 45% alpha apply it themselves (see _apply_status_color /
## _show_selected).
func _status_color(kind: String) -> Color:
	var settings := _panel_settings_or_default()
	var c: Variant = settings.call("palette_color", kind)
	if c is Color:
		return c
	return Color.WHITE


## The readable-export folder: the panel setting, or the old fixed folder.
func _export_dir() -> String:
	return str(_panel_settings_or_default().get("export_dir"))


func _section_heading(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", _main_font_size() + 2)
	return label


func _on_export_apply() -> void:
	var settings := _panel_settings_or_default()
	var saved := true
	if _export_edit != null:
		var previous := _export_dir()
		settings.call("set_export_dir", _export_edit.text)
		if int(settings.call("save_settings")) != OK:
			settings.call("set_export_dir", previous)
			saved = false
		_export_edit.text = _export_dir()
	if _settings_dialog_status != null:
		_settings_dialog_status.text = ("Readable exports now go to " + _export_dir()) if saved \
				else "Could not save panel settings — export folder unchanged (" + _export_dir() + ")."


func _on_log_changed(value: float) -> void:
	var settings := _panel_settings_or_default()
	var previous := int(settings.get("log_limit"))
	settings.call("set_log_limit", int(value))
	var saved := int(settings.call("save_settings")) == OK
	if not saved:
		settings.call("set_log_limit", previous)
		if _log_spin != null:
			_log_spin.set_value_no_signal(previous)
	_apply_panel_settings()
	if _settings_dialog_status != null:
		_settings_dialog_status.text = ("Log limit saved (%d entries)." % int(value)) if saved \
				else "Could not save panel settings — log limit unchanged (%d entries)." % previous


## Display name for a hideable tab ("check" is the internal page name;
## the tab itself reads "Project Check").
static func _tab_display_name(page: String) -> String:
	if page == "check":
		return "Project Check"
	if page == "live":
		return "Live"
	return page


## a tab toggle in Panel settings. The settings object
## refuses the pinned tab and unknown names, so a stale toggle can never
## hide the Save Inspector.
func _on_tab_toggle(pressed: bool, page: String) -> void:
	if not set_tab_visible(page, pressed):
		if _settings_dialog_status != null:
			_settings_dialog_status.text = "Could not save panel settings — the '%s' tab is unchanged." % _tab_display_name(page)
		var toggle: CheckButton = _tab_toggles.get(page, null)
		if toggle != null:
			toggle.set_block_signals(true)
			toggle.button_pressed = not bool(_panel_settings_or_default().call("is_tab_hidden", page))
			toggle.set_block_signals(false)
		return
	if _settings_dialog_status != null:
		_settings_dialog_status.text = "Tab '%s' %s." % [_tab_display_name(page), "shown" if pressed else "hidden"]

## same three controls — readable-export folder, log limit, tab toggles —
## in a dialog reached from More > Panel settings…. Nothing about the
## settings themselves changed: same values, same validation, same file
## (user://savestead_panel_settings.cfg). The status-colour palette has
## no picker here either (it never had one in the panel); it is edited
## in the settings file. Project Settings was not used: these are editor
## preferences that must never ship inside the game or touch project.godot.
func _show_panel_settings() -> void:
	if _settings_dialog == null:
		_build_settings_dialog()
	if _export_edit != null:
		_export_edit.text = _export_dir()
	if _log_spin != null:
		_log_spin.set_value_no_signal(int(_panel_settings_or_default().get("log_limit")))
	for page in _tab_toggles:
		var toggle: CheckButton = _tab_toggles[page]
		if toggle != null:
			toggle.set_block_signals(true)
			toggle.button_pressed = not bool(_panel_settings_or_default().call("is_tab_hidden", page))
			toggle.set_block_signals(false)
	if _settings_dialog_status != null:
		_settings_dialog_status.text = ""
	_settings_dialog.popup_centered()


func _build_settings_dialog() -> void:
	var dialog := AcceptDialog.new()
	dialog.title = "Panel settings"
	_settings_dialog = dialog
	var col := VBoxContainer.new()
	col.custom_minimum_size.x = _px(420)
	col.add_theme_constant_override("separation", int(_px(8)))
	var export_row := HBoxContainer.new()
	export_row.add_theme_constant_override("separation", int(_px(6)))
	var export_label := Label.new()
	export_label.text = "Readable export folder:"
	export_row.add_child(export_label)
	_export_edit = LineEdit.new()
	_export_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_export_edit.text = _export_dir()
	export_row.add_child(_export_edit)
	var export_apply := Button.new()
	export_apply.text = "Apply"
	export_apply.pressed.connect(_on_export_apply)
	export_row.add_child(export_apply)
	col.add_child(export_row)
	var log_row := HBoxContainer.new()
	log_row.add_theme_constant_override("separation", int(_px(6)))
	var log_label := Label.new()
	log_label.text = "Log entries kept (50–1000):"
	log_row.add_child(log_label)
	_log_spin = SpinBox.new()
	_log_spin.min_value = PanelSettings.MIN_LOG_LIMIT
	_log_spin.max_value = PanelSettings.MAX_LOG_LIMIT
	_log_spin.step = 10
	_log_spin.set_value_no_signal(int(_panel_settings_or_default().get("log_limit")))
	_log_spin.value_changed.connect(_on_log_changed)
	log_row.add_child(_log_spin)
	col.add_child(log_row)
	# Tab visibility. The Save Inspector tab is pinned — it is not
	# listed here, so the settings that control the tabs can never
	# hide themselves.
	var tabs_row := HBoxContainer.new()
	tabs_row.add_theme_constant_override("separation", int(_px(6)))
	var tabs_label := Label.new()
	tabs_label.text = "Show tabs:"
	tabs_row.add_child(tabs_label)
	for page in PanelSettings.HIDEABLE_PAGES:
		var toggle := CheckButton.new()
		toggle.text = _tab_display_name(page)
		toggle.button_pressed = not bool(_panel_settings_or_default().call("is_tab_hidden", page))
		toggle.toggled.connect(_on_tab_toggle.bind(page))
		tabs_row.add_child(toggle)
		_tab_toggles[page] = toggle
	col.add_child(tabs_row)
	col.add_child(HSeparator.new())
	var docs_row := HBoxContainer.new()
	docs_row.add_theme_constant_override("separation", int(_px(6)))
	var docs_label := Label.new()
	docs_label.text = "Documentation:"
	docs_row.add_child(docs_label)
	var docs_link := LinkButton.new()
	docs_link.text = Cfg.DOCS_URL
	docs_link.uri = Cfg.DOCS_URL
	docs_link.tooltip_text = "Open the Savestead documentation in your browser"
	docs_row.add_child(docs_link)
	col.add_child(docs_row)
	# Godot cannot show descriptions on hover for custom Project
	# Settings, so the same descriptions live here (and in the Tools
	# menu) where a developer configuring Savestead can read them.
	var guide_label := Label.new()
	guide_label.text = "What each setting does (Project Settings > General > Savestead):"
	col.add_child(guide_label)
	var guide_scroll := ScrollContainer.new()
	guide_scroll.custom_minimum_size = Vector2(_px(420), _px(220))
	guide_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var guide_text := Label.new()
	guide_text.text = Cfg.settings_guide_text()
	guide_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	guide_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	guide_scroll.add_child(guide_text)
	col.add_child(guide_scroll)
	_settings_dialog_status = _dim("")
	col.add_child(_settings_dialog_status)
	dialog.add_child(col)
	add_child(dialog)


## The status-colour palette has no editor in the panel
## (the Inspector bottom stays slots/files/search only; the panel
## settings live in More > Panel settings…). The palette itself lives
## in save_panel_settings.gd and _status_color() below reads it — there
## is no picker row. There is no Setup Wizard button either: the wizard
## auto-opens once on a fresh project and lives under Project > Tools >
## Savestead, so the panel needs no link to it.


## Pure before/after report for a migration dry run. `applied` is the list
## of migration labels the migrator ran (empty when nothing had to change).
static func migration_report(before: Dictionary, after: Dictionary, applied: Array) -> Dictionary:
	var diff: Dictionary = SaveDiff.compare(before, after)
	var rows: Array = diff.get("rows", [])
	var counts: Dictionary = diff.get("counts", {})
	return {"ok": true, "applied": applied.duplicate(),
		"added": int(counts.get("added", 0)), "removed": int(counts.get("removed", 0)),
		"changed": int(counts.get("changed", 0)), "rows": rows.slice(0, 50), "total_rows": rows.size()}


## Preview a migration for one slot without writing anything.
## The game's own migrations live in the running SaveManager, so when it
## exposes `run_migration_dry_run(data: Dictionary) -> Dictionary` (the
## core API) the panel calls it; otherwise
## it falls back to a fresh SaveMigrator, which only runs the built-in
## format steps — the report says so plainly in that case.
func run_migration_dry_run(slot: int) -> Dictionary:
	var read := _read_item(slot, 0, "readonly")
	if not bool(read.get("ok", false)):
		return {"ok": false, "slot": slot, "reason": "Could not read slot %d (empty or unreadable). Pick a slot with a save." % slot}
	var before: Dictionary = (read.get("data", {}) as Dictionary).duplicate(true)
	var used_manager_api := false
	var result := {}
	var sm := _running_manager()
	if sm != null and sm.has_method("run_migration_dry_run"):
		result = sm.call("run_migration_dry_run", before.duplicate(true))
		used_manager_api = true
	else:
		result = SaveMigrator.new().run(before.duplicate(true))
	if result.is_empty() or not (result.get("data", {}) is Dictionary):
		return {"ok": false, "slot": slot, "reason": "The migration failed — the save was left untouched.", "game_migrations_included": used_manager_api}
	var report := migration_report(before, result.get("data", {}), result.get("applied", []))
	report["slot"] = slot
	report["game_migrations_included"] = used_manager_api
	if not used_manager_api:
		report["note"] = "Game migrations are NOT included: SaveManager.run_migration_dry_run is not available in this build, so only the built-in format steps ran. Nothing was written either way."
	return report


## Migration dry run for one slot (from the explorer's right-click menu):
## runs the migrations on a COPY of the save and shows what would change
## in a dialog. Nothing is written. (No slot picker: the menu already
## knows the slot, so no picker is needed.)
func _show_migration_dry_run(slot: int) -> void:
	var report := run_migration_dry_run(slot)
	if not bool(report.get("ok", false)):
		_say("Dry run failed: " + str(report.get("reason", "unknown error")))
		return
	var lines: Array[String] = []
	lines.append("Slot %d — migrations that would run: %s" % [int(report.get("slot", 0)), ", ".join(report.get("applied", [])) if not (report.get("applied", []) as Array).is_empty() else "(none — the save is already at the current version)"])
	lines.append("Changed: %d added, %d removed, %d changed (showing %d of %d rows)." % [int(report.get("added", 0)), int(report.get("removed", 0)), int(report.get("changed", 0)), (report.get("rows", []) as Array).size(), int(report.get("total_rows", 0))])
	for row in (report.get("rows", []) as Array):
		var rd: Dictionary = row
		lines.append("  %s %s: %s -> %s" % [SaveDiff.kind_label(int(rd.get("kind", 0))), str(rd.get("path", "")), SaveDiff.format_value(rd.get("left"), 60), SaveDiff.format_value(rd.get("right"), 60)])
	if report.has("note"):
		lines.append(str(report.get("note", "")))
	if _info_dialog != null:
		_info_dialog.title = "Migration dry run — Slot %d" % slot
		_info_dialog.dialog_text = "\n".join(lines)
		_info_dialog.popup_centered()


## The running game's SaveManager, when this panel can see one. In the
## editor the game runs in another process, so this is usually null and
## the panel falls back to on-disk data and the debugger snapshot.
func _running_manager() -> Node:
	if not is_inside_tree():
		return null
	var tree := get_tree()
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null(Util.AUTOLOAD_PATH)


## The trash belongs to the storage layer, and the panel reads it from
## DISK through _editor_storage() — the same storage the panel already uses
## for slot reads/writes (same directory, keys, provider). It does NOT go
## through the running game's SaveManager: in the editor the game runs in
## another process, so _running_manager() is (almost) always null, and that
## route would make this section permanently report "not available" while
## wrongly claiming the API did not exist yet. The API lives at the storage
## layer (SaveStorage.list_trash / restore_from_trash / clear_trash) and on
## SaveManager (list_trash / restore_from_trash / empty_trash). Entries are
## {name, slot, size, deleted_at} (storage
## keys id/time mapped, as the manager does). Note the panel's own Delete
## button still removes slot files directly (see _on_delete_confirmed) —
## only deletes through the running game land in the trash.

## The Inspector edits save FILES on disk, but a game running from
## this editor holds its session in another process: deleting,
## restoring, importing or editing the live slot here reported
## success, then the game's next autosave silently overwrote the
## change (or resurrected the deleted save). Profile writes raced
## the game's own profiles.json the same way. Refuse those actions
## while a scene is playing; the Live tab edits the running game.
func _refuse_while_game_running(action: String) -> bool:
	if not Engine.is_editor_hint() or not Engine.has_singleton("EditorInterface"):
		return false
	if not EditorInterface.is_playing_scene():
		return false
	_say("Stop the game first: " + action + " while it runs would be overwritten or resurrected by the running game's next autosave. Use the Live tab to edit the running game.")
	return true


func _trash_available() -> bool:
	# Disk-backed: the trash folder is read straight from the save
	# directory, so it is reachable whenever the panel is — no running
	# game needed. list_trash() returns [] when the folder does not exist
	# yet, which _refresh_trash() shows as an empty list.
	return true


func _trash_entries() -> Array:
	var store = _editor_storage()
	var out := []
	for entry in store.list_trash():
		var d: Dictionary = (entry as Dictionary).duplicate()
		d["name"] = str(d.get("id", ""))
		d["deleted_at"] = int(d.get("time", 0))
		out.append(d)
	return out


func _trash_restore(entry_name: String) -> bool:
	if _refuse_while_game_running("restoring a trashed save"):
		return false
	if _pending_changes:
		for entry in _trash_entries():
			if str((entry as Dictionary).get("name", "")) == entry_name \
					and int((entry as Dictionary).get("slot", -1)) == _selected_slot:
				_say("Apply or cancel the pending edits before restoring this trashed save. Your edits were kept.")
				return false
	var store = _editor_storage()
	return store.restore_from_trash(entry_name) == OK


func _trash_empty() -> int:
	if _refuse_while_game_running("emptying the trash"):
		return -1
	var store = _editor_storage()
	var count: int = store.list_trash().size()
	if store.clear_trash() != OK:
		return -1
	return count


func _refresh_trash() -> void:
	# The Trash controls live in the Trash dialog (More > Trash…),
	# built lazily — refreshing before the dialog was ever opened builds it
	# (hidden) so the list/buttons exist, exactly as the bottom section did.
	if _trash_list == null or _trash_status == null:
		_build_trash_dialog()
	if _trash_list == null or _trash_status == null:
		return
	_trash_list.clear()
	# while the trash is unavailable, Restore and Empty are
	# disabled instead of sitting enabled and doing nothing visible when
	# clicked. Refresh stays enabled — it updates the status text below.
	# availability no longer depends on the running game (the trash
	# is read from disk — see _trash_available), so it is normally always
	# available; it is still re-evaluated on every refresh, not once at
	# build time.
	var available := _trash_available()
	if _trash_restore_btn != null:
		_trash_restore_btn.disabled = not available
	if _trash_empty_btn != null:
		_trash_empty_btn.disabled = not available
	if not available:
		_trash_status.text = "Trash is not available right now."
		return
	var entries := _trash_entries()
	if entries.is_empty():
		# An empty trash is an empty list — no "Trash is empty." line taking
		# up room (or being clipped) at the bottom.
		_trash_status.text = ""
		return
	for entry in entries:
		_trash_list.add_item("%s (slot %s, %s)" % [str((entry as Dictionary).get("name", "?")), str((entry as Dictionary).get("slot", "?")), String.humanize_size(int((entry as Dictionary).get("size", 0)))])
	_trash_status.text = "1 deleted save in the trash." if entries.size() == 1 else "%d deleted saves in the trash." % entries.size()


func _on_trash_restore_pressed() -> void:
	if _trash_list == null:
		return
	var selected := _trash_list.get_selected_items()
	if selected.is_empty():
		_say("Pick a deleted save in the trash first.")
		return
	var entries := _trash_entries()
	var idx := int(selected[0])
	if idx < 0 or idx >= entries.size():
		return
	var entry_name := str((entries[idx] as Dictionary).get("name", ""))
	if _trash_restore(entry_name):
		_say("Restored %s from the trash." % entry_name)
	else:
		_say("Could not restore %s." % entry_name)
	_refresh_trash()
	_refresh_slots()


func _on_trash_empty_pressed() -> void:
	var removed := _trash_empty()
	if removed < 0:
		_say("Could not empty the trash.")
		return
	_say("Emptied the trash (1 save removed)." if removed == 1 else "Emptied the trash (%d saves removed)." % removed)
	_refresh_trash()


# ============================ CHECK PROJECT PAGE ============================

## Godot's own main UI font size, so Project Check text matches the Output panel.
func _main_font_size() -> int:
	var t := _editor_theme()
	if t != null and t.has_font_size("main_size", "EditorFonts"):
		return t.get_font_size("main_size", "EditorFonts")
	return int(_px(14))


func _build_check() -> Control:
	var page := _page("check", "Project Check")
	var body: VBoxContainer = page.get_meta("body")
	# Match Godot Output: a flat message viewport and a compact, native-looking
	# filter strip. Do not use rounded cards here; Output is intentionally dense.
	var findings_panel := PanelContainer.new()
	findings_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	findings_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var findings_style := StyleBoxFlat.new()
	findings_style.bg_color = _ec("dark_color_2", Color(0.12, 0.13, 0.16))
	findings_style.set_corner_radius_all(int(_px(4)))
	findings_style.set_border_width_all(0)
	# Breathing room between the box edge and the text, like Godot's Output panel.
	findings_style.set_content_margin(SIDE_LEFT, int(_px(10)))
	findings_style.set_content_margin(SIDE_RIGHT, int(_px(10)))
	findings_style.set_content_margin(SIDE_TOP, int(_px(8)))
	findings_style.set_content_margin(SIDE_BOTTOM, int(_px(8)))
	findings_panel.add_theme_stylebox_override("panel", findings_style)
	body.add_child(findings_panel)
	var content := VBoxContainer.new()
	content.add_theme_constant_override("separation", 0)
	findings_panel.add_child(content)
	# Same widget and font as Godot's Output: one selectable, scrolling log in the editor's monospace font.
	_check_log = RichTextLabel.new()
	_check_log.selection_enabled = true
	_check_log.context_menu_enabled = true
	_check_log.scroll_following = false
	_check_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_check_log.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_check_log.add_theme_constant_override("line_separation", int(_px(3)))
	_check_log.add_theme_color_override("default_color", _ec("font_color", Color(0.82, 0.82, 0.84)))
	var et := _editor_theme()
	if et != null and et.has_font("output_source", "EditorFonts"):
		_check_log.add_theme_font_override("normal_font", et.get_font("output_source", "EditorFonts"))
	if et != null and et.has_font_size("output_source_size", "EditorFonts"):
		_check_log.add_theme_font_size_override("normal_font_size", et.get_font_size("output_source_size", "EditorFonts"))
	# No frame around the message box: the default "focus" style is what drew a border when it was clicked.
	_check_log.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_check_log.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_check_log.meta_clicked.connect(_on_check_link)
	_check_log.add_text("Project scan will run automatically.")
	content.add_child(_check_log)
	var footer := HBoxContainer.new()
	footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.custom_minimum_size.y = _px(34)
	footer.add_theme_constant_override("separation", int(_px(10)))
	var copy_button := Button.new()
	copy_button.icon = _icon_any(["ActionCopy", "Duplicate"])
	copy_button.flat = true
	copy_button.focus_mode = Control.FOCUS_NONE
	copy_button.custom_minimum_size = Vector2(_px(34), _px(34))
	copy_button.tooltip_text = "Copy all findings"
	copy_button.pressed.connect(_copy_check_findings)
	footer.add_child(copy_button)
	var rescan_button := Button.new()
	rescan_button.icon = _icon_any(["Reload", "RotateRight"])
	rescan_button.flat = true
	rescan_button.focus_mode = Control.FOCUS_NONE
	rescan_button.custom_minimum_size = Vector2(_px(34), _px(34))
	rescan_button.tooltip_text = "Scan the project again"
	rescan_button.pressed.connect(_run_check)
	footer.add_child(rescan_button)
	# One click from "the check found missing UUIDs" to fixing them.
	# Runs UuidTool.scan() + apply() on the SAME tool instance (never a
	# foreign report), then re-runs the check so the findings
	# update. Duplicates that change an identity and invalid UUIDs are
	# still left for an explicit decision in Project > Tools > Savestead.
	var uuid_button := Button.new()
	uuid_button.text = "Generate missing UUIDs"
	uuid_button.flat = true
	uuid_button.focus_mode = Control.FOCUS_NONE
	uuid_button.custom_minimum_size = Vector2(_px(34), _px(34))
	uuid_button.tooltip_text = "Write UUIDs for SaveProperties nodes that have none (same as Project > Tools > Savestead > Generate missing UUIDs)"
	uuid_button.pressed.connect(_on_generate_uuids_pressed)
	footer.add_child(uuid_button)
	_check_filter = LineEdit.new()
	_check_filter.placeholder_text = "Filter Messages"
	_check_filter.clear_button_enabled = true
	_check_filter.right_icon = _icon("Search")
	# Same size as the Output panel's filter: default editor font and a full-height field.
	_check_filter.custom_minimum_size.y = _px(34)
	_check_filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_check_filter.text_changed.connect(_apply_check_filter)
	footer.add_child(_check_filter)
	_check_error_count = _make_check_toggle(footer, ["StatusError", "Error"], "error", "Show / hide errors")
	_check_warning_count = _make_check_toggle(footer, ["StatusWarning", "Warning"], "warn", "Show / hide warnings")
	_check_info_count = _make_check_toggle(footer, ["NodeInfo", "Info"], "info", "Show / hide tips")
	# Like Godot's Output panel: the filter strip lives below the message box, not inside it.
	body.add_theme_constant_override("separation", int(_px(3)))
	body.add_child(footer)
	return page


func _icon_any(names: Array) -> Texture2D:
	for n in names:
		var t := _icon(str(n))
		if t != null:
			return t
	return null


## A round, smooth dot in `color`: it sits in front of every finding in the list.
func _dot_texture(color: Color) -> Texture2D:
	var key := color.to_html()
	if _dot_cache.has(key):
		return _dot_cache[key] as Texture2D
	var size := 48
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var center := (size - 1) / 2.0
	var radius := size / 2.0 - 2.0
	for y in size:
		for x in size:
			var dist := Vector2(x - center, y - center).length()
			img.set_pixel(x, y, Color(color.r, color.g, color.b, clampf(radius - dist + 0.5, 0.0, 1.0)))
	var tex := ImageTexture.create_from_image(img)
	_dot_cache[key] = tex
	return tex


## A toggle like the Message / Error / Warning buttons of Godot's Output panel: icon + count, pressed = shown.
func _make_check_toggle(parent: Control, icon_names: Array, level: String, tip: String) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = true
	b.focus_mode = Control.FOCUS_NONE
	b.text = "0"
	b.icon = _icon_any(icon_names)
	b.tooltip_text = tip
	var editor_theme := _editor_theme()
	if editor_theme != null and "EditorLogFilterButton" in editor_theme.get_type_list():
		b.theme_type_variation = &"EditorLogFilterButton"  # exactly the Output panel's filter buttons
	b.custom_minimum_size = Vector2(_px(76), _px(34))
	b.add_theme_constant_override("h_separation", int(_px(6)))
	b.add_theme_font_size_override("font_size", _main_font_size())
	# The built-in error / warning icons are already red / yellow; tinting them again made them dark.
	var tint := Color.WHITE
	if level == "info":
		tint = Color("b5e1ff")
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(state, tint)
	b.set_meta("check_level", level)
	b.toggled.connect(_on_check_level_toggled)
	parent.add_child(b)
	return b


func _on_check_level_toggled(_pressed: bool) -> void:
	_apply_check_filter(_check_filter.text if _check_filter != null else "")


func _level_shown(level: String) -> bool:
	var b: Button = null
	match level:
		"error": b = _check_error_count
		"warn": b = _check_warning_count
		"info": b = _check_info_count
	return b == null or b.button_pressed


func _apply_check_filter(_query: String = "") -> void:
	_render_check()


func _check_blob(d: Dictionary) -> String:
	return (str(d["text"]) + " " + str(d.get("fix", "")) + " " + str(d.get("scene", "")) + " " + str(d["level"])).to_lower()


## Draws the findings the way Godot's Output draws its lines: icon + coloured label + message,
## with the "what to do" and "where" lines dimmer and indented underneath.
func _render_check() -> void:
	if _check_log == null:
		return
	var needle := _check_filter.text.strip_edges().to_lower() if _check_filter != null else ""
	# status colours come from the panel palette
	# setting, not literals — a developer who wants a different red
	# edits the palette in user://savestead_panel_settings.cfg (there
	# is no palette picker in the Panel settings dialog) instead of
	# editing addon code.
	var colors := {
		"error": _status_color("error"),
		"warn": _status_color("warn"),
		"info": _status_color("info"),
		"ok": _status_color("ok"),
	}
	var names := {"error": "Error", "warn": "Warning", "info": "Tip", "ok": "OK"}
	var dots := colors.duplicate()
	var dim := _theme_dim_color()
	var link_color := Color("8ab4ff")
	_check_log.clear()
	var shown := 0
	for item in _check_findings:
		var d: Dictionary = item
		var level := str(d["level"])
		if not _level_shown(level):
			continue
		if needle != "" and not _check_blob(d).contains(needle):
			continue
		shown += 1
		var col: Color = colors[level]
		_check_log.push_color(col)
		_check_log.add_image(_dot_texture(dots[level]), int(_px(10)), int(_px(10)))
		_check_log.add_text(" %s: " % names[level])
		_check_log.pop()
		_check_log.add_text(str(d["text"]))
		_check_log.newline()
		var fix := str(d.get("fix", ""))
		var scene := str(d.get("scene", ""))
		if fix != "" or scene != "":
			_check_log.push_indent(1)
			_check_log.push_color(dim)
			if fix != "":
				_check_log.add_text("→ " + fix)
				_check_log.newline()
			if scene != "":
				_check_log.add_text(scene.get_file() + "  ")
				_check_log.push_meta(scene)
				_check_log.push_color(link_color)
				_check_log.add_text("open scene")
				_check_log.pop()
				_check_log.pop()
				_check_log.newline()
			_check_log.pop()
			_check_log.pop()
	if shown == 0:
		_check_log.push_color(dim)
		_check_log.add_text("No findings match the filter." if not _check_findings.is_empty() else "Project scan will run automatically.")
		_check_log.pop()


## Copies every finding (not only the visible ones) as plain text.
func _copy_check_findings() -> void:
	var lines := PackedStringArray()
	for item in _check_findings:
		var d: Dictionary = item
		lines.append("[%s] %s" % [str(d["level"]).to_upper(), str(d["text"])])
		if str(d.get("fix", "")) != "":
			lines.append("    -> " + str(d["fix"]))
		if str(d.get("scene", "")) != "":
			lines.append("    " + str(d["scene"]))
	DisplayServer.clipboard_set("\n".join(lines))
	_say("Copied %d finding(s) to the clipboard." % _check_findings.size())


func _schedule_project_check() -> void:
	if _project_check_timer != null:
		_project_check_timer.start()


## Hook the editor undo manager so in-memory edits re-run the check
## (debounced, via _schedule_project_check). Guarded for plain runs and
## headless tests, where there is no EditorInterface.
func _connect_undo_redo() -> void:
	if not Engine.is_editor_hint() or not Engine.has_singleton("EditorInterface"):
		return
	var undo = EditorInterface.get_editor_undo_redo()
	if undo == null or not undo.has_signal("history_changed"):
		return
	if not undo.history_changed.is_connected(_schedule_project_check):
		undo.history_changed.connect(_schedule_project_check)


func _run_check() -> void:
	if _check_log == null:
		return
	if _check_running:
		# A scan is already running (Rescan pressed mid-scan, or a burst
		# of triggers): re-schedule instead of overlapping it.
		_schedule_project_check()
		return
	_check_running = true
	_check_run_count += 1
	var checker := Check.new()
	var res: Array = checker.run()
	var order := {"error": 0, "warn": 1, "info": 2, "ok": 3}
	res.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(order[a["level"]]) < int(order[b["level"]]))
	_check_findings = res
	_render_check()
	var errors := checker.count("error")
	var warns := checker.count("warn")
	var tips := checker.count("info")
	_project_check_errors = errors
	_project_check_warnings = warns
	_update_bottom_tab_titles()
	if _check_error_count != null:
		_check_error_count.text = str(errors)
	if _check_warning_count != null:
		_check_warning_count.text = str(warns)
	if _check_info_count != null:
		_check_info_count.text = str(tips)
	_check_running = false


func _on_check_link(meta: Variant) -> void:
	var path := str(meta)
	if path.begins_with("res://") and ResourceLoader.exists(path):
		EditorInterface.open_scene_from_path(path)


## Generate the missing UUIDs from the Project Check tab and re-run
## the check. `scene_paths` exists for tests (a scratch folder of scenes);
## the panel always passes the whole project. Returns the summary text.
func _generate_missing_uuids(scene_paths := PackedStringArray()) -> String:
	var tool := UuidTool.new()
	if not scene_paths.is_empty():
		tool.scene_paths = scene_paths
	var report := tool.scan()
	var result := tool.apply(report, false)
	var text := "%d UUID(s) written in %d scene(s). Scenes were backed up first; existing UUIDs were not changed." % [int(result["uuids_created"]), (result["written"] as Array).size()]
	if not (result["skipped_open"] as Array).is_empty():
		text += "\nSkipped (open in the editor: save and close them first): " + ", ".join(PackedStringArray(result["skipped_open"]))
	for f in result["failed"]:
		text += "\nFailed: %s: %s" % [str((f as Dictionary)["scene"]), str((f as Dictionary)["reason"])]
	var remaining := 0
	for d in report["duplicates"]:
		if str((d as Dictionary)["kind"]) != "instance":
			remaining += 1
	if remaining > 0 or not (report["invalid"] as Array).is_empty():
		text += "\n%d duplicate(s) / %d invalid UUID(s) need your decision (changing them can break existing saves). Use Scan UUIDs to see where." % [remaining, (report["invalid"] as Array).size()]
	for warning in report.get("warnings", []):
		text += "\nScan warning: " + str(warning)
	return text


func _on_generate_uuids_pressed() -> void:
	_say(_generate_missing_uuids())
	_run_check()


# ============================ SAVE INSPECTOR WORKSPACE ============================
#
# Layout: toolbar / resizable split (Save Explorer tree | editor area) / thin status
# bar. The editor area carries two tabs - Data (decoded tree plus the supported
# Flags/Playtime editor) and Compare (read-only diff of two items).
#
# Reading always goes through SaveStorage with the project's own protection and
# serialization settings; nothing here parses a file by hand, and the comparison
# path verifies both files and refuses to read anything it cannot decode cleanly.

const DATA_NODE_LIMIT := 4000
const DATA_MAX_DEPTH := 24
const MIN_COLUMN_WIDTH := 40.0
const CMP_NODE_LIMIT := 4000

var _save_tree: Tree
var _editor_tabs: TabContainer
var _data_tree: Tree
var _data_menu: PopupMenu = null
var _pending_apply: Button
var _unsaved_label: Label
var _pending_cancel: Button
var _more_button: MenuButton
var _toolbar: Control
const DEBUG_PAGES := ["Logs"]
var _debug_bar: Control
var _right_tools: HBoxContainer
var _grid_overlay: Control
var _cmp_overlay: Control
var _right_margin: MarginContainer
var _status_cells: Array = []
var _status_scroll: ScrollContainer
var _status_fit_pending := false
var _search_sync_pending := false
var _search_margin_cache := Vector2i(-1, -1)
var _cmp_row: HBoxContainer
var _data_filter: LineEdit
var _slots_group: TreeItem
var _backups_group: TreeItem
var _cmp_a: OptionButton
var _cmp_b: OptionButton
var _save_poll_timer: Timer
var _save_files_signature := ""
var _cmp_tree: Tree
var _cmp_summary: Label
var _cmp_unchanged: Button
var _stat_labels := {}     # compact toolbar statistics key -> value Label
var _cmp_items: Array = []  # [{label, slot, backup}]
var _cmp_cache := {}        # last comparison result, for the hide-unchanged toggle
var _selected_backup := 0


# ============================ BUILD ============================


func _build_saves() -> Control:
	var page := _page("saves", "Save Inspector")
	var body: VBoxContainer = page.get_meta("body")
	body.add_theme_constant_override("separation", int(_px(2)))
	var split := HSplitContainer.new()
	_save_split = split
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Trash lives in More > Trash… (a dialog), not in the Inspector bottom,
	# so the split takes the whole body above the status bar
	# and the Save Explorer extends to the bottom of the panel. The split
	# keeps a 150 px floor so the trees never collapse at the default
	# panel size.
	split.custom_minimum_size.y = _px(150)
	split.add_theme_constant_override("separation", int(_px(5)))
	var splitter_style := StyleBoxFlat.new()
	splitter_style.bg_color = _theme_dim_color().darkened(0.28)
	splitter_style.set_content_margin(SIDE_LEFT, int(_px(2)))
	splitter_style.set_content_margin(SIDE_RIGHT, int(_px(2)))
	split.add_theme_stylebox_override("split_bar", splitter_style)
	_explorer_panel = PanelContainer.new()
	_explorer_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_explorer_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_explorer_panel.clip_contents = true
	var explorer_style := StyleBoxFlat.new()
	explorer_style.bg_color = _ec("dark_color_2", Color(0.12, 0.13, 0.16))
	explorer_style.set_corner_radius_all(int(_px(3)))
	explorer_style.set_content_margin_all(int(_px(2)))
	_explorer_panel.add_theme_stylebox_override("panel", explorer_style)
	_explorer_panel.add_child(_build_explorer())
	# Left column: the Profiles / Slots / Backups tree takes the whole height (More lives next to the search).
	var explorer_host := VBoxContainer.new()
	explorer_host.size_flags_horizontal = Control.SIZE_FILL
	explorer_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# 150 px truncated "Shared d…" — 180 px fits the profile/save names
	# the explorer actually shows. The explorer floor is 100 px: at a
	# higher floor the user could not drag the explorer narrower at all,
	# and the pane sat at its minimum already.
	explorer_host.custom_minimum_size.x = _px(100)
	explorer_host.add_theme_constant_override("separation", int(_px(2)))
	_explorer_col = explorer_host
	explorer_host.add_child(_explorer_panel)
	split.add_child(explorer_host)
	split.add_child(_build_editor())
	# The explorer opens at 210 px wide; the 100 px minimum below only
	# decides how far left the splitter can go.
	split.split_offset = _px(210)
	body.add_child(split)
	# LITE EDITION: one short note naming the Full-only
	# menus/themes/presets — the buyer otherwise discovers them by a
	# missing file and files a "where is this menu?" ticket. It is a single
	# dim line under the split.
	body.add_child(_dim("Savestead Lite: the Profile Picker and sync-conflict menus, the Fantasy and Sci-fi themes, and every Setup Wizard preset except Platformer are Full-edition only."))
	body.add_child(_build_status_bar())
	return page


## the Live tab. plugin.gd creates the Live Editor, puts its shell
## in the scene tree (so its poll Timer ticks) and hands it here after
## wiring its debugger capture; the page is adopted into the tab row as
## the second tab — Save Inspector | Live | Logs | Project Check. The
## editor's own safety rules — edits hit the live session only until Save
## to disk, a stopped game freezes and discards the change list, Lite
## shows the Full-only notice — are untouched, because the page itself is
## untouched, only reparented. If the tab row is not built yet, the
## adoption is retried deferred once the panel is in the tree.
func add_live_tab(editor: Control) -> void:
	_live_editor = editor
	if editor == null:
		return
	if _stack == null:
		add_live_tab.call_deferred(editor)
		return
	if editor.has_method("adopt_into"):
		editor.call("adopt_into", _stack)
	# adopt_into() appends; the Live tab is second, after the Save
	# Inspector and before Logs and Project Check.
	for i in _stack.get_child_count():
		var child := _stack.get_child(i)
		if str(child.name) == "live":
			_stack.move_child(child, 1)
			_stack.set_tab_title(1, "Live")
			break
	if _live_editor != null and _live_editor.has_method("_refresh_views"):
		_live_editor.call("_refresh_views")


## Trash lives in More > Trash… (a dialog), not at the bottom
## of the Inspector — the Save Explorer now extends to the bottom of the
## panel. Same controls, same behaviour, same storage calls; only the
## place changed. Double-click an entry restores it.
func _show_trash_dialog() -> void:
	if _trash_dialog == null:
		_build_trash_dialog()
	_refresh_trash()
	if _trash_dialog != null:
		# Size the dialog explicitly. popup_centered() with no
		# size let the dialog come up ~885 px tall in the editor (title
		# off-screen, huge empty middle) even though the contents only
		# need ~300 px; an explicit size keeps it compact and centred.
		_trash_dialog.popup_centered(Vector2(_px(460), _px(330)))


func _build_trash_dialog() -> void:
	var dialog := AcceptDialog.new()
	dialog.title = "Trash — deleted saves"
	_trash_dialog = dialog
	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(_px(420), 0)
	col.add_theme_constant_override("separation", int(_px(4)))
	_trash_status = _dim("")
	# _Dim() enables word-wrap, and a wrapped label reports
	# a minimum height for its text wrapped at its minimum width
	# (~17 px) — 605 px for this one line. In the old bottom section
	# a ScrollContainer absorbed that; in a dialog it inflates the
	# window to ~885 px tall. This status is one short line: no wrap.
	_trash_status.autowrap_mode = TextServer.AUTOWRAP_OFF
	col.add_child(_trash_status)
	_trash_list = ItemList.new()
	_trash_list.custom_minimum_size = Vector2(0, _px(180))
	_trash_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# No vertical expand: in a dialog an expanding ItemList balloons the
	# dialog's height (an unsized dialog runs ~875 px tall with a
	# huge empty middle and its title off-screen). 180 px instead.
	_trash_list.item_activated.connect(_on_trash_restore_pressed)
	col.add_child(_trash_list)
	var trash_row := HBoxContainer.new()
	trash_row.add_theme_constant_override("separation", int(_px(6)))
	var trash_refresh := Button.new()
	trash_refresh.text = "Refresh"
	trash_refresh.tooltip_text = "Re-read the trash folder from disk."
	trash_refresh.pressed.connect(_refresh_trash)
	trash_row.add_child(trash_refresh)
	var trash_restore := Button.new()
	trash_restore.text = "Restore selected"
	trash_restore.pressed.connect(_on_trash_restore_pressed)
	trash_row.add_child(trash_restore)
	_trash_restore_btn = trash_restore
	var trash_empty := Button.new()
	trash_empty.text = "Empty trash"
	trash_empty.pressed.connect(_on_trash_empty_pressed)
	trash_row.add_child(trash_empty)
	_trash_empty_btn = trash_empty
	col.add_child(trash_row)
	dialog.add_child(col)
	add_child(dialog)


## Small icon button (used by the Compare view): no box at rest, faint fill on hover, dark square while pressed.
func _style_view_button(b: Button) -> void:
	var fc := _ec("font_color", Color(0.85, 0.85, 0.85))
	var radius := int(_px(5))
	var dark := _ec("dark_color_2", Color(0.12, 0.13, 0.16))
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color(fc.r, fc.g, fc.b, 0.08)
	hover.set_corner_radius_all(radius)
	var active := StyleBoxFlat.new()
	active.bg_color = dark
	active.set_corner_radius_all(radius)
	var hover_active := StyleBoxFlat.new()
	hover_active.bg_color = dark.lightened(0.06)
	hover_active.set_corner_radius_all(radius)
	b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", active)
	b.add_theme_stylebox_override("hover_pressed", hover_active)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for state in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(state, Color.WHITE)  # white = draw the icon texture untinted
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(state, fc)


## Switches between the Data view (index 0) and the Compare view (index 1). There is no switch in
## the toolbar: Compare is reached from the explorer's right-click menu or More > Compare saves,
## and the Back button of the Compare row (or picking a save in the explorer) returns to Data.
func _set_inspector_view(index: int) -> void:
	if _editor_tabs != null and index >= 0 and index < _editor_tabs.get_tab_count():
		_editor_tabs.current_tab = index
	if _data_filter != null:
		_data_filter.editable = index == VIEW_DATA
		_data_filter.placeholder_text = "Search data..." if index == VIEW_DATA else "Search is for the Data view"
	if index == VIEW_COMPARE and _cmp_a != null:
		# Opening Compare shows the result right away; there is no Compare button.
		_refresh_compare_pickers()
		_run_comparison()


func _is_compare_view() -> bool:
	return _editor_tabs != null and _editor_tabs.current_tab == VIEW_COMPARE


func _build_status_bar() -> Control:
	var fc := _ec("font_color", Color(0.85, 0.85, 0.85))
	var strip := PanelContainer.new()
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var strip_style := StyleBoxFlat.new()
	strip_style.bg_color = _ec("dark_color_2", Color(0.12, 0.13, 0.16))
	strip_style.set_corner_radius_all(int(_px(3)))
	strip_style.set_content_margin(SIDE_LEFT, int(_px(10)))
	strip_style.set_content_margin(SIDE_RIGHT, int(_px(10)))
	strip_style.set_content_margin(SIDE_TOP, int(_px(4)))
	strip_style.set_content_margin(SIDE_BOTTOM, int(_px(4)))
	strip.add_theme_stylebox_override("panel", strip_style)
	# The row lives in a ScrollContainer with no visible scrollbar: it adds no minimum width, so the
	# panel can be made narrower. Instead of scrolling, the least important statistics are hidden
	# when there is not enough room (see _fit_status_strip).
	_status_scroll = ScrollContainer.new()
	_status_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_status_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var strip_row := HBoxContainer.new()
	strip_row.add_theme_constant_override("separation", int(_px(8)))
	strip.add_child(strip_row)
	strip_row.add_child(_build_explorer_toggle())
	strip_row.add_child(_status_scroll)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 0)
	_status_scroll.add_child(row)
	_status_cells.clear()
	# Left group: the whole folder. Right group: the selected save (and its backups).
	_add_stat_cells(row, "left", [["storage", "Storage"], ["last", "Last save"]], fc)
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(fill)
	_add_stat_cells(row, "right", [["selection", "Selected"], ["backups", "Backups"], ["size", "Size"]], fc)
	_apply_status_visibility({})
	_status_scroll.resized.connect(_queue_status_fit)
	return strip


## The small button at the left end of the status strip: hides the Save Explorer so the data table gets the whole width,
## and shows it again.
func _build_explorer_toggle() -> Button:
	_explorer_toggle = Button.new()
	_explorer_toggle.focus_mode = Control.FOCUS_NONE
	_explorer_toggle.custom_minimum_size = Vector2(_px(22), _px(18))
	_explorer_toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_style_view_button(_explorer_toggle)
	_explorer_toggle.pressed.connect(_toggle_explorer)
	_update_explorer_toggle()
	return _explorer_toggle


func _toggle_explorer() -> void:
	if _explorer_col == null:
		return
	_explorer_col.visible = not _explorer_col.visible
	_update_explorer_toggle()
	_queue_search_sync()  # the table just changed width


func _update_explorer_toggle() -> void:
	if _explorer_toggle == null:
		return
	var shown := _explorer_col == null or _explorer_col.visible
	var icon := _icon_any(["GuiTreeArrowLeft", "Back"] if shown else ["GuiTreeArrowRight", "Forward"])
	_explorer_toggle.icon = icon
	_explorer_toggle.text = "" if icon != null else ("<" if shown else ">")
	_explorer_toggle.tooltip_text = "Hide the Save Explorer" if shown else "Show the Save Explorer"


## "Title: value" cells; a thin divider sits before every cell except the first visible one of a group.
func _add_stat_cells(row: HBoxContainer, group: String, cells: Array, fc: Color) -> void:
	for cell in cells:
		var root := HBoxContainer.new()
		root.add_theme_constant_override("separation", 0)
		root.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var sep := HBoxContainer.new()
		sep.add_theme_constant_override("separation", 0)
		var left_gap := Control.new()
		left_gap.custom_minimum_size.x = _px(12)
		sep.add_child(left_gap)
		var divider := ColorRect.new()
		divider.color = Color(fc.r, fc.g, fc.b, 0.18)
		divider.custom_minimum_size = Vector2(1.0, _px(12))
		divider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sep.add_child(divider)
		var right_gap := Control.new()
		right_gap.custom_minimum_size.x = _px(12)
		sep.add_child(right_gap)
		root.add_child(sep)
		var holder := HBoxContainer.new()
		holder.add_theme_constant_override("separation", int(_px(5)))
		var title := Label.new()
		title.text = str(cell[1])
		title.add_theme_font_size_override("font_size", int(_px(11)))
		title.add_theme_color_override("font_color", _theme_dim_color())
		holder.add_child(title)
		var value := Label.new()
		value.text = "-"
		value.add_theme_font_size_override("font_size", int(_px(11)))
		holder.add_child(value)
		root.add_child(holder)
		row.add_child(root)
		_stat_labels[str(cell[0])] = value
		_status_cells.append({"key": str(cell[0]), "group": group, "root": root, "sep": sep, "holder": holder})


func _queue_status_fit() -> void:
	if _status_fit_pending:
		return
	_status_fit_pending = true
	_fit_status_strip.call_deferred()


## Hides statistics, least important first, until the rest fits the width: Storage, Last save,
## Backups, Size. "Selected" is always kept.
func _fit_status_strip() -> void:
	_status_fit_pending = false
	if _status_scroll == null or _status_cells.is_empty():
		return
	var available := _status_scroll.size.x
	var hide_order := ["storage", "last", "backups", "size"]
	var hidden := {}
	for step in hide_order.size():
		if _status_needed_width(hidden) <= available:
			break
		hidden[hide_order[step]] = true
	_apply_status_visibility(hidden)


func _status_needed_width(hidden: Dictionary) -> float:
	var total := _px(16)  # room for the gap between the two groups
	for group in ["left", "right"]:
		var first := true
		for cell in _status_cells:
			if str(cell["group"]) != group or hidden.has(cell["key"]):
				continue
			total += (cell["holder"] as Control).get_combined_minimum_size().x
			if not first:
				total += _px(25)
			first = false
	return total


func _apply_status_visibility(hidden: Dictionary) -> void:
	for group in ["left", "right"]:
		var first := true
		for cell in _status_cells:
			if str(cell["group"]) != group:
				continue
			var shown := not hidden.has(cell["key"])
			(cell["root"] as Control).visible = shown
			(cell["sep"] as Control).visible = shown and not first
			if shown:
				first = false


## Top of the table column. The search starts exactly where the table starts and takes the width
## that is left; Save and Cancel (with "Unsaved changes") appear at its right only while you have edits.
func _build_right_tools() -> Control:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", int(_px(4)))
	_toolbar = row
	_right_tools = row

	_data_filter = LineEdit.new()
	_data_filter.placeholder_text = "Search data..."
	_data_filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_data_filter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_data_filter.custom_minimum_size = Vector2(_px(80), _px(26))
	_data_filter.tooltip_text = "Filter the rows of the data table by name, value or type"
	_data_filter.text_changed.connect(_apply_data_filter)
	var search_icon := _icon("Search")
	if search_icon != null:
		_data_filter.right_icon = search_icon
	row.add_child(_data_filter)

	_unsaved_label = Label.new()
	_unsaved_label.text = "Unsaved changes"
	_unsaved_label.add_theme_color_override("font_color", _status_color("warn"))
	_unsaved_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_unsaved_label.visible = false
	row.add_child(_unsaved_label)
	_pending_apply = _add_button(row, "Save", _apply_slot_changes, "Save")
	_pending_apply.tooltip_text = "Write your edits to this save. A backup of the current file is kept first."
	_pending_apply.focus_mode = Control.FOCUS_NONE
	_style_row_button(_pending_apply, true)
	_pending_apply.visible = false
	_pending_cancel = _add_button(row, "Cancel", _cancel_pending_changes, "Close")
	_pending_cancel.tooltip_text = "Throw away your edits. Nothing is written."
	_pending_cancel.focus_mode = Control.FOCUS_NONE
	_style_row_button(_pending_cancel, false)
	_pending_cancel.visible = false

	# More sits at the far right, next to the search: export / import and the other
	# panel-level actions. Plain word; blue on hover.
	_more_button = MenuButton.new()
	_more_button.text = "More"
	_more_button.flat = false
	_more_button.focus_mode = Control.FOCUS_NONE
	_more_button.tooltip_text = "Compare, export, import, trash, panel settings and other save actions"
	_style_more_button(_more_button)
	var popup := _more_button.get_popup()
	# More keeps panel-level actions only. Per-item actions
	# (restore/repair/delete a save, add/delete a key) live in the
	# right-click menu of the item they act on.
	popup.add_item("Compare saves…", 5)
	popup.add_item("Export readable JSON", 2)
	popup.add_item("Export save file…", 6)
	popup.add_item("Import save file…", 7)
	popup.add_item("Export diagnostic JSON…", 8)
	popup.add_item("Undo last save edit", 13)
	popup.add_item("Trash…", 15)
	popup.add_item("Open saves folder", 4)
	popup.add_item("Panel settings…", 14)
	popup.add_separator()
	popup.add_item("Delete all test saves", 0)
	popup.id_pressed.connect(_on_save_actions_menu)
	_inspector_view_popup = popup
	row.add_child(_more_button)
	return row


## The editor theme leaves a few pixels above the column titles. Remove them so the titles start
## at the very top of the table box, level with the top of the explorer box.
func _flatten_tree_top(tree: Tree, overlay: Control) -> void:
	if tree == null or not tree.is_inside_tree():
		return
	var native := tree.get_theme_stylebox("panel")
	if native == null:
		return
	var flat := native.duplicate() as StyleBox
	flat.set_content_margin(SIDE_TOP, 0.0)
	tree.add_theme_stylebox_override("panel", flat)
	if overlay != null:
		overlay.queue_redraw()


## The theme gives a LineEdit generous padding, which made the whole top row taller than the
## buttons. Trim the padding so the search box is as tall as they are.
func _slim_search_box() -> void:
	if _data_filter == null or not _data_filter.is_inside_tree():
		return
	for style_name in ["normal", "read_only"]:
		var native := _data_filter.get_theme_stylebox(style_name)
		if native == null:
			continue
		var slim := native.duplicate() as StyleBox
		slim.set_content_margin(SIDE_TOP, _px(1))
		slim.set_content_margin(SIDE_BOTTOM, _px(1))
		_data_filter.add_theme_stylebox_override(style_name, slim)


## The search box should begin where the table's first title box begins and end where the last one
## ends. The table tells us where that is (its panel margin, its column widths and the scrollbar).
func _queue_search_sync() -> void:
	if _search_sync_pending:
		return
	_search_sync_pending = true
	_sync_search_margins.call_deferred()


func _sync_search_margins() -> void:
	_search_sync_pending = false
	if _right_margin == null or _data_tree == null or not _data_tree.is_inside_tree():
		return
	var left := float(_data_tree.get_theme_stylebox("panel").get_margin(SIDE_LEFT))
	var used := left
	for column in _data_tree.columns:
		used += float(_data_tree.get_column_width(column))
	var wanted := Vector2i(int(round(left)), int(round(maxf(0.0, _data_tree.size.x - used))))
	if wanted == _search_margin_cache:
		return
	_search_margin_cache = wanted
	_right_margin.add_theme_constant_override("margin_left", wanted.x)
	_right_margin.add_theme_constant_override("margin_right", wanted.y)


## Gives the tool row a fixed height and makes the search box, More and Save / Cancel line up on it.
func _align_tool_rows() -> void:
	if _right_tools == null or not is_instance_valid(_right_tools):
		return
	_slim_search_box()
	var height := ceilf(maxf(_px(26), _right_tools.get_combined_minimum_size().y))
	_right_tools.custom_minimum_size.y = height
	for child in _right_tools.get_children():
		if child is Control:
			(child as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER if child is MenuButton else Control.SIZE_FILL
	if _more_button != null:
		_more_button.custom_minimum_size.y = height - _px(3)
	# Search box: 3 px shorter than the row and centred, so it keeps a gap above the table.
	if _data_filter != null:
		_data_filter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_data_filter.custom_minimum_size.y = height - _px(3)
	_flatten_tree_top(_data_tree, _grid_overlay)
	_flatten_tree_top(_cmp_tree, _cmp_overlay)
	_queue_search_sync()
	_style_compare_row()


## "More": a dark box at rest (the same colour as the status strip below), a little lighter on hover and while open.
func _style_more_button(b: Button) -> void:
	var fc := _ec("font_color", Color(0.85, 0.85, 0.85))
	var dark := _ec("dark_color_2", Color(0.12, 0.13, 0.16))
	var radius := int(_px(5))
	var rest := StyleBoxFlat.new()
	rest.bg_color = dark
	var hover := StyleBoxFlat.new()
	hover.bg_color = dark.lightened(0.08)
	var active := StyleBoxFlat.new()
	active.bg_color = dark.lightened(0.04)
	var hover_active := StyleBoxFlat.new()
	hover_active.bg_color = dark.lightened(0.1)
	for style in [rest, hover, active, hover_active]:
		var box := style as StyleBoxFlat
		box.set_corner_radius_all(radius)
		box.content_margin_left = _px(8)
		box.content_margin_right = _px(8)
		box.content_margin_top = _px(3)
		box.content_margin_bottom = _px(3)
	b.add_theme_stylebox_override("normal", rest)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", active)
	b.add_theme_stylebox_override("hover_pressed", hover_active)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(state, fc)
	b.custom_minimum_size.y = _px(26)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER


## Rounded, compact button for the tool row. The primary one (Save) is filled with the accent colour.
func _style_row_button(b: Button, primary: bool) -> void:
	var fc := _ec("font_color", Color(0.85, 0.85, 0.85))
	var accent := _ec("accent_color", Color(0.34, 0.6, 1.0))
	var radius := int(_px(5))
	var states := {}
	for state in ["normal", "hover", "pressed", "hover_pressed"]:
		var style := StyleBoxFlat.new()
		style.set_corner_radius_all(radius)
		style.set_border_width_all(1)
		style.content_margin_left = _px(8)
		style.content_margin_right = _px(8)
		style.content_margin_top = _px(3)
		style.content_margin_bottom = _px(3)
		var lift := 0.0 if state == "normal" else 0.12
		if primary:
			style.bg_color = accent.lightened(lift) if state != "pressed" else accent.darkened(0.15)
			style.border_color = accent.darkened(0.2)
		else:
			style.bg_color = Color(fc.r, fc.g, fc.b, 0.06 + lift * 0.5)
			style.border_color = Color(fc.r, fc.g, fc.b, 0.22)
		states[state] = style
		b.add_theme_stylebox_override(state, style)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	b.custom_minimum_size.y = _px(26)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if primary:
		for font_state in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
			b.add_theme_color_override(font_state, Color.WHITE)


## Save and Cancel (and the "Unsaved changes" note) appear only while there are edits.
func _update_toolbar_state() -> void:
	if _toolbar == null:
		return
	var editing := _pending_changes and _selected_slot >= 0 and _selected_backup == 0
	_unsaved_label.visible = editing
	_pending_apply.visible = editing
	_pending_cancel.visible = editing


func _update_pending_bar() -> void:
	_update_toolbar_state()


func _on_save_actions_menu(id: int) -> void:
	match id:
		0: _delete_all_dialog.popup_centered()
		2: _export_slot()
		4: _open_folder()
		5: _open_compare_tab()
		6: _start_save_export()
		7: _start_save_import()
		8: _start_diagnostic_export()
		13: _undo_last_commit()
		14: _show_panel_settings()
		15: _show_trash_dialog()
		10: _set_inspector_view(0)


func _make_status_dot(color: Color) -> Texture2D:
	var image := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in range(16):
		for x in range(16):
			if Vector2(x - 7.5, y - 7.5).length() <= 5.0:
				image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)


func _update_bottom_tab_titles() -> void:
	if _stack == null:
		return
	# Resolve tabs by page name and guard against transient TabContainer states.
	# Tab indices can change during plugin startup/shutdown and must never be assumed.
	var check_index := _bottom_tab_index("check")
	if check_index >= 0 and check_index < _stack.get_tab_count():
		_stack.set_tab_title(check_index, "Project Check")
		if _project_check_errors > 0:
			_stack.set_tab_icon(check_index, _make_status_dot(_status_color("error")))
		elif _project_check_warnings > 0:
			_stack.set_tab_icon(check_index, _make_status_dot(_status_color("warn")))
		else:
			_stack.set_tab_icon(check_index, null)
	# Errors and warnings are not a separate tab: they are the Logs tab's own badge (the Logs view
	# already filters by level, so a second tab would only repeat the same lines).
	var debugger_index := _bottom_tab_index("Logs")
	if debugger_index >= 0 and debugger_index < _stack.get_tab_count():
		var debugger_title := "Logs"
		if _debugger_error_count > 0:
			debugger_title += "  ! %d" % _debugger_error_count
		if _debugger_warning_count > 0:
			debugger_title += "  ⚠ %d" % _debugger_warning_count
		_stack.set_tab_title(debugger_index, debugger_title)
		if _debugger_error_count > 0:
			_stack.set_tab_icon(debugger_index, _icon("Error"))
		elif _debugger_warning_count > 0:
			_stack.set_tab_icon(debugger_index, _icon("Warning"))
		else:
			_stack.set_tab_icon(debugger_index, null)


func _bottom_tab_index(page_name: String) -> int:
	if _stack == null:
		return -1
	for i in _stack.get_tab_count():
		if str(_stack.get_child(i).name) == page_name:
			return i
	return -1


func _on_debugger_issues_changed(errors: int, warnings: int) -> void:
	_debugger_error_count = errors
	_debugger_warning_count = warnings
	_update_bottom_tab_titles()

## safety net for a missed explorer click. item_selected
## fires before item_mouse_selected in the engine's mouse handling, so in
## the normal case the selection handler has already run and panel state
## matches the clicked row — this returns immediately. If the click was
## somehow missed (e.g. it landed during a rebuild), the row stays
## highlighted while the data tree still shows the previous save; this
## guard loads the clicked row instead. Non-left buttons are ignored so
## the right-click explorer menu is unaffected. Rows without a "slot"
## metadata key (profiles, groups, the new-profile row) are ignored.
func _on_explorer_mouse_selected(_pos: Vector2, button: MouseButton) -> void:
	if button != MOUSE_BUTTON_LEFT:
		return
	if _save_tree == null:
		return
	var item := _save_tree.get_selected()
	if item == null:
		return
	var meta := item.get_metadata(0)
	if not (meta is Dictionary) or not (meta as Dictionary).has("slot"):
		return
	var slot := int((meta as Dictionary).get("slot", -1))
	var backup := int((meta as Dictionary).get("backup", 0))
	if slot < 0:
		return
	if _selected_slot == slot and _selected_backup == backup:
		# Matching panel state is not enough
		# to skip the reload — the data table may still be empty
		# because its fill was refused (the click raced the poll
		# rebuild) or was cleared afterwards. Only skip when the
		# table actually shows this slot's rows.
		if _data_tree_has_rows():
			return
	_on_tree_selected()


func _build_explorer() -> Control:
	var left := VBoxContainer.new()
	left.custom_minimum_size.x = _px(100)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", int(_px(2)))

	_save_tree = Tree.new()
	_save_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_save_tree.hide_root = true
	# The rounded explorer panel provides the background; the Tree draws no square frame of its own.
	_save_tree.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_save_tree.columns = 1
	_save_tree.column_titles_visible = false
	_save_tree.set_column_expand(0, true)
	_save_tree.select_mode = Tree.SELECT_ROW
	_save_tree.allow_reselect = true
	_save_tree.item_selected.connect(_on_tree_selected)
	# item_mouse_selected fires on EVERY click on a row,
	# including an already-selected one; item_selected can be missed when
	# the click lands while the explorer is being rebuilt. The guard in
	# _on_explorer_mouse_selected only fires when panel state does not
	# already match the clicked row, so it is a no-op in the normal case
	# (item_selected runs first, before this signal).
	_save_tree.item_mouse_selected.connect(_on_explorer_mouse_selected)
	_enable_click_to_toggle(_save_tree)
	_save_tree.gui_input.connect(_on_explorer_gui_input)
	left.add_child(_save_tree)
	# No Refresh button: the explorer refreshes itself every 2 seconds
	# (the _save_poll_timer fingerprint) and on every return to this tab
	# (_activate_bottom_page calls _refresh_slots), so a manual button
	# only saved a <= 2 s wait — and forcing a refresh while on another
	# tab has no observable effect, since switching back refreshes
	# anyway. _refresh_slots() itself stays: the poll, the tab switch
	# and every write path call it.
	_explorer_menu = PopupMenu.new()
	_explorer_menu.id_pressed.connect(_on_explorer_menu)
	left.add_child(_explorer_menu)
	_profile_menu = PopupMenu.new()
	_profile_menu.id_pressed.connect(_on_profile_menu)
	left.add_child(_profile_menu)
	return left


func _build_editor() -> Control:
	var right := VBoxContainer.new()
	right.custom_minimum_size.x = _px(144)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", int(_px(2)))

	# Keep the workspace aligned directly with the Explorer. Selected-item details
	# live in the compact bottom status strip, not in a header that wastes height.

	_editor_col = right

	_right_margin = MarginContainer.new()
	_right_margin.add_child(_build_right_tools())
	right.add_child(_right_margin)

	_editor_tabs = TabContainer.new()
	_editor_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_editor_tabs.clip_contents = true
	_editor_tabs.tabs_visible = false
	# Tabs are hidden, so drop the TabContainer's own panel inset that left a gap under the view buttons.
	_editor_tabs.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_editor_tabs.add_child(_build_data_tab())
	_editor_tabs.add_child(_build_compare_tab())
	right.add_child(_editor_tabs)
	return right


func _build_data_tab() -> Control:
	var box := VBoxContainer.new()
	box.name = "Data"
	box.add_theme_constant_override("separation", int(_px(2)))
	_data_tree = Tree.new()
	_data_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_data_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_data_tree.hide_root = true
	_data_tree.columns = 3
	_data_tree.column_titles_visible = true
	_data_tree.set_column_title(0, "Item")
	_data_tree.set_column_title(1, "Value")
	_data_tree.set_column_title(2, "Type")
	for header_column in 3:
		_data_tree.set_column_title_alignment(header_column, HORIZONTAL_ALIGNMENT_LEFT)
	_data_tree.set_column_expand(0, true)
	_data_tree.set_column_expand(1, true)
	_data_tree.set_column_expand(2, false)
	# 104 px fits "Dictionary (2)" — the typical Type
	# cell. 76 px still clipped it to "Diction…". A 120 px floor on Item
	# keeps keys readable.
	_data_tree.set_column_custom_minimum_width(0, int(_px(120)))
	_data_tree.set_column_custom_minimum_width(2, int(_px(104)))
	_data_tree.set_column_clip_content(1, true)
	_data_tree.set_column_clip_content(2, true)
	_data_tree.select_mode = Tree.SELECT_ROW
	_data_tree.item_edited.connect(_on_data_item_edited)
	_data_tree.draw.connect(_queue_search_sync)
	# Per-item actions live in the data tree's own right-click
	# menu (Add key / Delete key / Copy value), not in More.
	_data_menu = PopupMenu.new()
	_data_menu.id_pressed.connect(_on_data_menu)
	box.add_child(_data_menu)
	_data_tree.gui_input.connect(_on_data_tree_gui_input)
	_enable_click_to_toggle(_data_tree)
	_grid_overlay = _add_table_dividers(_data_tree, 1)
	box.add_child(_data_tree)
	return box


func _build_compare_tab() -> Control:
	var box := VBoxContainer.new()
	box.name = "Compare"
	box.add_theme_constant_override("separation", int(_px(2)))
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL

	# One row: first file, the hide-unchanged eye, second file. The result shows as soon as a file is picked.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(_px(4)))
	_cmp_row = row
	box.add_child(row)
	_cmp_a = OptionButton.new()
	_cmp_a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cmp_a.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_cmp_a.fit_to_longest_item = false
	_cmp_a.custom_minimum_size.x = _px(60)
	_cmp_a.tooltip_text = "First file"
	row.add_child(_cmp_a)
	_cmp_unchanged = Button.new()
	_cmp_unchanged.toggle_mode = true
	_cmp_unchanged.button_pressed = true
	_cmp_unchanged.icon = _icon_any(["GuiVisibilityHidden", "GuiVisibilityVisible"])
	if _cmp_unchanged.icon == null:
		_cmp_unchanged.text = "Hide"
	_cmp_unchanged.focus_mode = Control.FOCUS_NONE
	_cmp_unchanged.custom_minimum_size = Vector2(_px(26), 0.0)
	_cmp_unchanged.tooltip_text = "Hide the rows that did not change (on = only differences are shown)"
	_style_view_button(_cmp_unchanged)
	_cmp_unchanged.toggled.connect(_on_cmp_hide_unchanged)
	row.add_child(_cmp_unchanged)
	_cmp_b = OptionButton.new()
	_cmp_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cmp_b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_cmp_b.fit_to_longest_item = false
	_cmp_b.custom_minimum_size.x = _px(60)
	_cmp_b.tooltip_text = "Second file"
	row.add_child(_cmp_b)
	_cmp_a.item_selected.connect(func(_i: int) -> void: _run_comparison())
	_cmp_b.item_selected.connect(func(_i: int) -> void: _run_comparison())
	# Back to the Data view (picking a save in the explorer does the same).
	var back := Button.new()
	back.icon = _icon_any(["Close", "GuiClose"])
	if back.icon == null:
		back.text = "Back"
	back.focus_mode = Control.FOCUS_NONE
	back.custom_minimum_size = Vector2(_px(26), 0.0)
	back.tooltip_text = "Close the comparison and go back to the data of the selected save"
	_style_view_button(back)
	back.pressed.connect(_set_inspector_view.bind(VIEW_DATA))
	row.add_child(back)

	# The result line appears only when there is something to say.
	_cmp_summary = _dim("")
	_cmp_summary.visible = false
	_cmp_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cmp_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cmp_summary.add_theme_font_size_override("font_size", int(_px(10)))
	box.add_child(_cmp_summary)

	# Same table look as the Data view: native Tree, left-aligned titles, dark column dividers.
	_cmp_tree = Tree.new()
	_cmp_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cmp_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_cmp_tree.hide_root = true
	_cmp_tree.columns = 4
	_cmp_tree.column_titles_visible = true
	_cmp_tree.set_column_title(0, "Item")
	_cmp_tree.set_column_title(1, "Change")
	_cmp_tree.set_column_title(2, "File A")
	_cmp_tree.set_column_title(3, "File B")
	for header_column in 4:
		_cmp_tree.set_column_title_alignment(header_column, HORIZONTAL_ALIGNMENT_LEFT)
	_cmp_tree.set_column_expand(0, true)
	_cmp_tree.set_column_expand(1, false)
	_cmp_tree.set_column_expand(2, true)
	_cmp_tree.set_column_expand(3, true)
	_cmp_tree.set_column_custom_minimum_width(1, int(_px(64)))
	_cmp_tree.set_column_clip_content(1, true)
	_cmp_tree.set_column_clip_content(2, true)
	_cmp_tree.set_column_clip_content(3, true)
	_cmp_tree.select_mode = Tree.SELECT_ROW
	_enable_click_to_toggle(_cmp_tree)
	_cmp_overlay = _add_table_dividers(_cmp_tree, 3)
	box.add_child(_cmp_tree)
	return box


## Compact pickers: our own flat boxes with small padding, so a picker is only as tall as the file
## name inside it (the theme's drop-down padding made it far too tall).
func _style_compare_row() -> void:
	if _cmp_a == null or _cmp_row == null or not _cmp_a.is_inside_tree():
		return
	var dark := _ec("dark_color_2", Color(0.12, 0.13, 0.16))
	var fills := {
		"normal": dark,
		"hover": dark.lightened(0.08),
		"pressed": dark.lightened(0.04),
		"disabled": dark.darkened(0.1),
	}
	for picker in [_cmp_a, _cmp_b]:
		var option := picker as OptionButton
		for style_name in fills:
			var style := StyleBoxFlat.new()
			style.bg_color = fills[style_name]
			style.set_corner_radius_all(int(_px(4)))
			style.content_margin_left = _px(8)
			style.content_margin_right = _px(8)
			style.content_margin_top = _px(2)
			style.content_margin_bottom = _px(2)
			option.add_theme_stylebox_override(style_name, style)
		option.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		option.add_theme_font_size_override("font_size", int(_px(11)))
		option.custom_minimum_size.y = 0.0
		# The drop-down list that opens is left exactly as the editor theme draws it.
	# Every control fills the row, so they share one height and the row hugs the search box above it.
	for child in _cmp_row.get_children():
		if child is Control:
			(child as Control).size_flags_vertical = Control.SIZE_FILL
	_cmp_row.custom_minimum_size.y = 0.0


func _set_cmp_summary(text: String) -> void:
	if _cmp_summary == null:
		return
	_cmp_summary.text = text
	_cmp_summary.visible = text != ""


# ============================ READING ============================


func _pw() -> String:
	if not bool(Cfg.get_value("encrypt_saves", true)) and not bool(Cfg.get_value("sign_saves", true)):
		return ""
	return str(Cfg.get_value("encryption_password", ""))


func _ik() -> String:
	if not bool(Cfg.get_value("encrypt_saves", true)) and not bool(Cfg.get_value("sign_saves", true)):
		return ""
	return str(Cfg.get_value("integrity_key", ""))


func _slot_file(slot: int) -> String:
	return GLOBAL_FILE if slot == 0 else "slot_%d.sav" % slot


func _slot_path(slot: int) -> String:
	return _directory_for_slot(slot).path_join(_slot_file(slot))


func _directory_for_slot(slot: int) -> String:
	return DEFAULT_PROFILE_DIR if slot == 0 else _active_save_directory()


func _normalized_directory(path: String) -> String:
	return ProjectSettings.globalize_path(path) if path.begins_with("user://") else path


func _save_directories() -> Array[String]:
	var active := _active_save_directory()
	var active_path := _normalized_directory(active)
	var default_path := _normalized_directory(DEFAULT_PROFILE_DIR)
	var result: Array[String] = [active_path]
	if active_path != default_path:
		result.append(default_path)
	return result


func _active_save_directory() -> String:
	# Reuse the runtime path when SaveManager exists (e.g. in a running game).
	# Off-tree callers (headless tests calling panel helpers directly) have
	# no tree to query: get_node_or_null() on an absolute path errors loudly
	# there, so fall through to the profile folder instead.
	var manager = Util.manager(self) if is_inside_tree() else null
	if manager != null and manager.has_method("get_save_folder"):
		var runtime_path := str(manager.get_save_folder())
		return runtime_path if runtime_path.ends_with("/") else runtime_path + "/"
	var profiles := SaveProfileManager.new()
	var profile_id := profiles.get_active_id()
	var directory := str(profiles.folder_for(profile_id))
	if not OS.has_feature("web") and not OS.has_feature("mobile"):
		var custom_root := _saved_custom_save_folder()
		if custom_root != "":
			var root := custom_root if custom_root.ends_with("/") else custom_root + "/"
			profiles.migrate_legacy_root(root)
			var selected := root.path_join("profiles").path_join(profile_id) + "/"
			if DirAccess.dir_exists_absolute(root) and (DirAccess.dir_exists_absolute(selected) or DirAccess.make_dir_recursive_absolute(selected) == OK):
				directory = selected
	return directory if directory.ends_with("/") else directory + "/"


func _saved_custom_save_folder() -> String:
	# Delegate to the shared reader: settings.save is signed
	# ("SIG:...\n<body>") whenever an integrity key is set, so
	# parsing the whole file as JSON here always failed and the
	# panel never saw the chosen folder — diagnostic/readable
	# exports then accepted its sibling-profile and Trash corners.
	return Util.chosen_save_folder()


## Path of one inspectable item: a slot's main file (backup 0) or one of its backups.
func _item_path(slot: int, backup: int) -> String:
	var path := _slot_path(slot)
	if backup <= 0:
		return path
	return path + (".bak" if backup == 1 else ".bak%d" % backup)


## "Slot 1", "Slot 1 · Backup 2" or "Shared data": short enough for a column title.
func _short_label(slot: int, backup: int) -> String:
	var name := "Shared data" if slot == 0 else "Slot %d" % slot
	return "%s · Backup %d" % [name, backup] if backup > 0 else name


func _item_label(slot: int, backup: int) -> String:
	var name := "Shared data" if slot == 0 else "Slot %d" % slot
	if backup > 0:
		return "%s · Backup %d" % [name, backup]
	return name + " · current save"


## One storage instance wired exactly like the runtime: same directory, same
## encryption/integrity keys, same serialization provider, same backup policy.
func _editor_storage(allow_recovery := true):
	var store = SaveStorage.new()
	var providers = ProviderRegistry.new()
	var provider_id := str(Cfg.get_value("serialization_provider", "binary"))
	if not providers.set_active(provider_id):
		providers.set_active("var_text")
	store.recovery_enabled = allow_recovery  # checksum + recovery always on (not settings)
	store.checksum_enabled = true
	# The fixed internal read-size cap, same as the runtime.
	store.set_max_read_bytes(67108864)
	store.setup(_active_save_directory(), _pw(), _ik(), providers.get_active(), int(Cfg.get_value("backup_count", 3)))
	return store


## A provider other than the active one, used only as a read fallback for files
## written before the format was changed in Settings.
func _fallback_provider():
	var reg = ProviderRegistry.new()
	var active := reg.get_active_id()
	var ids: Array = []
	for entry in reg.list_providers():
		ids.append(str(entry["id"]))
	for id in ids:
		if id != active:
			return reg.get_provider(id)
	return null


## Read one item. mode:
## "inspect" - the historical behaviour: crash recovery may run for a slot's main file.
## "readonly" - verification first, and nothing is read unless it verifies, so a
## comparison can never rewrite a source save (used by Compare).
## Returns {slot, backup, path, exists, ok, status, data, error}.
func _read_item(slot: int, backup: int, mode := "inspect") -> Dictionary:
	var path := _item_path(slot, backup)
	var exists := FileAccess.file_exists(path)
	var out := {
		"slot": slot, "backup": backup, "path": path, "exists": exists,
		"ok": false, "status": "Empty", "data": {}, "error": OK,
	}
	if not exists:
		return out
	var allow_recovery := mode == "inspect" and backup == 0
	var store = _editor_storage(allow_recovery)
	if mode != "inspect" and not store.verify(path):
		out["status"] = "Unreadable"
		out["error"] = ERR_FILE_CORRUPT
		return out
	var data: Dictionary = store.read(path)
	var status := ""
	if data.is_empty():
		var alt = _fallback_provider()
		if alt != null:
			var second: Dictionary = store.read_with(path, alt)
			if not second.is_empty():
				data = second
				status = "Other format"
	if data.is_empty():
		out["status"] = "Unreadable"
		out["error"] = int(store.last_read_error)
		return out
	out["data"] = data
	out["ok"] = true
	out["error"] = OK
	out["status"] = status if status != "" else ("Recovered" if bool(store.last_read_tampered) else "Valid")
	return out


# ============================ EXPLORER ============================

## user:// save data is outside EditorFileSystem, so poll lightweight file metadata.
## Refresh the tree only when files are created, removed, or rewritten.
func _save_files_fingerprint() -> String:
	var records := PackedStringArray()
	var active_path := _normalized_directory(_active_save_directory())
	var default_path := _normalized_directory(DEFAULT_PROFILE_DIR)
	var directories := _save_directories()
	for directory_path in directories:
		var dir_key := "dir:" + str(directory_path)
		if records.has(dir_key):
			continue
		records.append(dir_key)
		var dir := DirAccess.open(str(directory_path))
		if dir != null: dir.include_hidden = true  # leading-dot save templates too
		if dir == null:
			records.append("missing:" + str(directory_path))
			continue
		# normalise once per directory, not once per file —
		# this fingerprint runs on the panel's 2 s poll.
		var is_default_dir := _normalized_directory(str(directory_path)) == default_path
		for name in dir.get_files():
			if is_default_dir and active_path != default_path \
				and name.begins_with("slot_"):
				continue
			if name != GLOBAL_FILE and not name.begins_with("slot_"):
				continue
			if name.ends_with(".tmp") or name.ends_with(".sha256") or name.ends_with(".txn"):
				continue
			var path := str(directory_path).path_join(name)
			records.append("%s/%s:%d:%d" % [directory_path, name, _size_of(path), int(FileAccess.get_modified_time(path))])
	# profiles.json too: a profile created / renamed / deleted / switched
	# outside this panel (the running game, another editor) must refresh
	# the Profiles group, not just slot files.
	var profiles_path := SAVE_DIR + "profiles.json"
	records.append("profiles:%d:%d" % [_size_of(profiles_path), int(FileAccess.get_modified_time(profiles_path))])
	records.sort()
	return "\n".join(records)


func _update_save_polling() -> void:
	if _save_poll_timer == null or _stack == null:
		return
	var should_poll := is_visible_in_tree() and _stack.current_tab == 0
	if should_poll and _save_poll_timer.is_stopped():
		# Do NOT re-baseline the signature here: files may have changed
		# while the panel was hidden or on another tab, and the next tick
		# must see that (this is what makes the old manual Refresh button
		# unnecessary — the poll catches the change within 2 s of the
		# panel coming back). Re-baselining would silently absorb those
		# changes and leave a stale tree until the next tab switch.
		_save_poll_timer.start()
	elif not should_poll and not _save_poll_timer.is_stopped():
		_save_poll_timer.stop()


## whether a Tree has an inline cell editor open.
## The editor is a Popup child of the Tree (popup_editor for text/range
## cells, popup_menu for range cells with a value list). Godot 4.7 does
## not bind Tree.is_editing() to GDScript, and get_edited() only tracks
## CELL_MODE_CUSTOM edits, so the only reliable GDScript-visible test is
## whether one of those internal popups is visible. get_children(true)
## includes internal children.
static func _tree_has_open_editor(tree: Tree) -> bool:
	if tree == null:
		return false
	for child in tree.get_children(true):
		if child is Popup and (child as Popup).visible:
			return true
	return false


func _poll_save_files() -> void:
	if _save_poll_timer == null or not is_visible_in_tree() or _stack == null:
		return
	if _stack.current_tab != 0:
		return
	var current := _save_files_fingerprint()
	if current == _save_files_signature:
		return
	if _tree_has_open_editor(_data_tree):
		# an inline cell editor is open in the data
		# tree. Refreshing now would rebuild it (Tree.clear()) and drop
		# the edit the user is typing. Leave the signature untouched so
		# the next tick retries after the edit commits or cancels.
		return
	_save_files_signature = current
	if _pending_changes:
		_say("Save files changed on disk, but your unapplied edits were kept. Apply or cancel to reload the selected save.")
		_refresh_save_summary()
		return
	_refresh_slots()
	_refresh_save_summary()
	_say("Save files updated automatically.")


func _refresh_slots() -> void:
	if _save_tree == null:
		return
	if _pending_changes:
		_say("Refresh paused: apply or cancel the pending edits first. Your edits have not been discarded.")
		return
	if _tree_has_open_editor(_data_tree):
		# same deferral as _poll_save_files — a rebuild
		# now would clear the open cell editor and drop the typed edit.
		# Covers the poll and every other caller uniformly.
		_say("Refresh paused while a cell edit is open. Finish the edit (Enter) or cancel it (Esc) to reload.")
		return
	_save_files_signature = _save_files_fingerprint()
	var keep_slot := _selected_slot
	var keep_backup := _selected_backup
	# Remember the two compare picks by identity (slot/backup), not by list position.
	var keep_cmp_a: Dictionary = {}
	var keep_cmp_b: Dictionary = {}
	if _cmp_a != null:
		keep_cmp_a = _cmp_entry(_cmp_a.selected)
		keep_cmp_b = _cmp_entry(_cmp_b.selected)
	_save_tree.clear()

	var root := _save_tree.create_item()
	_add_profiles_group(root)
	_slots_group = _make_group(root, "Slots", ["Folder"])
	_backups_group = _make_group(root, "Backups", ["History", "Reload"])
	_add_slot_item(_slots_group, 0)
	for s in _editor_storage(false).get_slot_ids():
		_add_slot_item(_slots_group, s)
	if keep_slot >= 0:
		_rebuild_backup_items(keep_slot)

	# Restore the previous selection so a refresh (or a write) does not lose context.
	if keep_slot >= 0:
		var item := _find_item(keep_slot, keep_backup)
		if item != null:
			_keep_view_on_select = true  # an automatic refresh must not leave the Compare view
			item.select(0)
			_on_tree_selected()
			_keep_view_on_select = false
		else:
			# The item is gone (deleted backup, removed slot): drop everything that
			# belonged to it instead of leaving its data on screen.
			_clear_selection()

	# Files may have changed on disk: a finished comparison no longer describes them.
	var had_comparison := not _cmp_cache.is_empty()
	if had_comparison:
		_cmp_tree.clear()
		_cmp_cache = {}
		_cmp_summary.remove_theme_color_override("font_color")
	if _cmp_a != null:
		_refresh_compare_pickers(keep_cmp_a, keep_cmp_b)
		# The files may have changed on disk: run the comparison again right away.
		if had_comparison:
			_run_comparison()


# ============================ EXPLORER RIGHT-CLICK ============================

## Right-click on a save or backup: the row is selected (like the FileSystem dock) and a small menu
## offers the comparisons and the per-item actions for that save (restore / repair / delete).
func _on_explorer_gui_input(event: InputEvent) -> void:
	# Delete key on a selected profile row opens the same delete
	# confirmation as the right-click menu (never deletes directly).
	# A profile row only stays selected after a right-click (a left
	# click switches to it and the tree refreshes), so this cannot
	# fire while the user is browsing slots.
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_DELETE:
		var selected := _save_tree.get_selected() if _save_tree != null else null
		if selected != null:
			var selected_meta: Variant = selected.get_metadata(0)
			if typeof(selected_meta) == TYPE_DICTIONARY and str((selected_meta as Dictionary).get("profile", "")) != "":
				_ask_delete_profile(str((selected_meta as Dictionary)["profile"]))
				_save_tree.accept_event()
		return
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_RIGHT:
		return
	var item := _save_tree.get_item_at_position(mouse.position)
	if item == null:
		return
	var meta: Variant = item.get_metadata(0)
	if typeof(meta) != TYPE_DICTIONARY:
		return
	if str((meta as Dictionary).get("profile", "")) != "" or bool((meta as Dictionary).get("new_profile", false)):
		# Highlight the row WITHOUT selecting it through the signal:
		# item_selected on a profile row switches the active profile,
		# and right-clicking to rename or delete must not switch first.
		_save_tree.set_block_signals(true)
		item.select(0)
		_save_tree.set_block_signals(false)
		_open_profile_menu(str((meta as Dictionary).get("profile", "")), _save_tree.get_screen_position() + mouse.position)
		_save_tree.accept_event()
		return
	if not (meta as Dictionary).has("slot"):
		return
	var target := {"slot": int(meta["slot"]), "backup": int(meta.get("backup", 0))}
	if _save_tree.get_selected() != item:
		# Selecting from here must not flip the view; the menu choice decides what is shown.
		_keep_view_on_select = true
		item.select(0)
		_keep_view_on_select = false
		if _save_tree.get_selected() != item:
			return  # refused (unsaved edits): the message was already shown
	_open_explorer_menu(target, _save_tree.get_screen_position() + mouse.position)
	_save_tree.accept_event()


func _open_explorer_menu(target: Dictionary, screen_position: Vector2) -> void:
	if _explorer_menu == null:
		return
	_explorer_menu_target = target
	_explorer_menu.clear()
	var exists := FileAccess.file_exists(_item_path(int(target["slot"]), int(target["backup"])))
	var previous := _previous_backup_of(int(target["slot"]), int(target["backup"]))
	_explorer_menu.add_item("Compare with previous backup", MENU_COMPARE_PREVIOUS)
	_explorer_menu.set_item_disabled(_explorer_menu.get_item_index(MENU_COMPARE_PREVIOUS), not exists or previous < 1)
	if exists and previous < 1:
		_explorer_menu.set_item_tooltip(_explorer_menu.get_item_index(MENU_COMPARE_PREVIOUS), "There is no older backup to compare with.")
	_explorer_menu.add_item("Compare with another save…", MENU_COMPARE_OTHER)
	_explorer_menu.set_item_disabled(_explorer_menu.get_item_index(MENU_COMPARE_OTHER), not exists)
	var current_exists := FileAccess.file_exists(_item_path(int(target["slot"]), 0))
	_explorer_menu.add_item("Migration dry run", MENU_MIGRATION_DRY_RUN)
	_explorer_menu.set_item_disabled(_explorer_menu.get_item_index(MENU_MIGRATION_DRY_RUN), not current_exists)
	_explorer_menu.set_item_tooltip(_explorer_menu.get_item_index(MENU_MIGRATION_DRY_RUN), "Run the migrations on a copy of this slot's save and show what would change. Nothing is written." if current_exists else "The slot has no current save to dry-run.")
	_explorer_menu.add_separator()
	# The per-item actions moved out of More live here, on the
	# save they act on. Restore needs a backup row; Repair and Delete need
	# the current save (Delete removes the whole save, backups included).
	var is_current := int(target["backup"]) == 0
	_explorer_menu.add_item("Restore backup", MENU_RESTORE_BACKUP)
	_explorer_menu.set_item_disabled(_explorer_menu.get_item_index(MENU_RESTORE_BACKUP), is_current or not exists)
	if is_current:
		_explorer_menu.set_item_tooltip(_explorer_menu.get_item_index(MENU_RESTORE_BACKUP), "Only a backup can be restored — select a backup row.")
	_explorer_menu.add_item("Repair this save", MENU_REPAIR_SAVE)
	_explorer_menu.set_item_disabled(_explorer_menu.get_item_index(MENU_REPAIR_SAVE), not is_current or not exists)
	if not is_current:
		_explorer_menu.set_item_tooltip(_explorer_menu.get_item_index(MENU_REPAIR_SAVE), "Backups are read-only — select the current save to repair it.")
	_explorer_menu.add_item("Delete save", MENU_DELETE_SAVE)
	_explorer_menu.set_item_disabled(_explorer_menu.get_item_index(MENU_DELETE_SAVE), not is_current or int(target["slot"]) < 0)
	_explorer_menu.set_item_tooltip(_explorer_menu.get_item_index(MENU_DELETE_SAVE), "Deletes the whole save, including its backups. This cannot be undone.")
	_explorer_menu.set_position(Vector2i(screen_position))
	_explorer_menu.reset_size()
	_explorer_menu.popup()


## The next older backup of an item: for the current save the newest backup, for Backup N the
## smallest backup number above N. 0 when there is none (or for the shared data file).
func _previous_backup_of(slot: int, backup: int) -> int:
	var best := 0
	for entry in _backups_of(slot):
		var index := int((entry as Dictionary).get("index", 0))
		if index > backup and (best == 0 or index < best):
			best = index
	return best


func _on_explorer_menu(id: int) -> void:
	if _explorer_menu_target.is_empty():
		return
	var slot := int(_explorer_menu_target["slot"])
	var backup := int(_explorer_menu_target["backup"])
	match id:
		MENU_COMPARE_PREVIOUS:
			var previous := _previous_backup_of(slot, backup)
			if previous >= 1:
				# A = the older file, B = the one that was clicked: the table reads old -> new.
				_open_compare_with({"slot": slot, "backup": previous}, {"slot": slot, "backup": backup})
		MENU_COMPARE_OTHER:
			# A = the clicked file; B is the next item in the list and can be changed with its picker.
			_open_compare_with({"slot": slot, "backup": backup}, {})
		MENU_MIGRATION_DRY_RUN:
			_show_migration_dry_run(slot)
		MENU_RESTORE_BACKUP:
			_restore_backup()
		MENU_REPAIR_SAVE:
			_repair_selected_save()
		MENU_DELETE_SAVE:
			_ask_delete()


## Opens the Compare view with the two given items (identity: slot / backup). An empty B keeps the default.
func _open_compare_with(a: Dictionary, b: Dictionary) -> void:
	if _cmp_a == null:
		return
	_refresh_compare_pickers(a, b if not b.is_empty() else {"slot": -1, "backup": -1})
	if b.is_empty():
		var index_a := _cmp_index_of(a)
		if index_a >= 0 and _cmp_items.size() > 1:
			_cmp_b.select((index_a + 1) % _cmp_items.size())
	_set_inspector_view(VIEW_COMPARE)


func _make_group(parent: TreeItem, title: String, icon_names: Array) -> TreeItem:
	var group := _save_tree.create_item(parent)
	if group == null:
		return null
	group.set_text(0, title)
	group.set_icon(0, _icon_any(icon_names))
	if icon_names.has("Folder"):
		group.set_icon_modulate(0, _folder_color())
	group.set_selectable(0, false)
	group.collapsed = false
	return group


## Profiles are listed for orientation AND for switching: click a row to
## make it the active profile, right-click a row to switch / rename /
## delete it, or "+ New profile…" to create one.
## The Inspector always shows the active profile's saves.
func _add_profiles_group(parent: TreeItem) -> void:
	var group := _make_group(parent, "Profiles", ["Groups", "Skeleton2D"])
	if group == null:
		return
	_profiles_group = group
	_fill_profiles_group(group)


func _fill_profiles_group(group: TreeItem) -> void:
	var manager := SaveProfileManager.new()
	var active_id := manager.get_active_id()
	for profile in manager.list_profiles():
		var is_active := str(profile.id) == active_id
		var item := _save_tree.create_item(group)
		if item == null:
			continue
		item.set_text(0, str(profile.display_name))
		item.set_icon(0, _make_status_dot(_ec("accent_color", Color(0.34, 0.6, 1.0)) if is_active else _theme_dim_color(0.5)))
		item.set_selectable(0, true)
		item.set_metadata(0, {"profile": str(profile.id)})
		item.set_tooltip_text(0, "Savestead Lite: one profile only — the Full edition adds unlimited profiles. Right-click for details." if is_active else "Click to switch to this profile. The Inspector will show its saves. Right-click for details.")
	## LITE EDITION: one profile only — the "+ New profile…" row is hidden, and
	## the single row carries a Lite tooltip. (Creation is also refused in
	## SaveProfileManager, so this hiding is presentation, not the enforcement.)
	# LITE: no "+ New profile…" row (see note above).
	return

## Rebuild ONLY the Profiles group after a create / rename / delete.
## A full _refresh_slots() would reload the selected save and discard
## pending edits, which a profile rename must never do; the slot rows,
## the data table and the selection stay exactly as they are.
func _refresh_profiles_group(select_profile_id := "") -> void:
	if _save_tree == null or _profiles_group == null or not is_instance_valid(_profiles_group):
		return
	var child := _profiles_group.get_first_child()
	while child != null:
		var next := child.get_next()
		child.free()
		child = next
	_fill_profiles_group(_profiles_group)
	if select_profile_id != "":
		for item in _profiles_group.get_children():
			var meta: Variant = item.get_metadata(0)
			if typeof(meta) == TYPE_DICTIONARY and str((meta as Dictionary).get("profile", "")) == select_profile_id:
				_save_tree.set_block_signals(true)
				item.select(0)
				_save_tree.set_block_signals(false)
				break
	# Our own profiles.json write must not come back through the poll
	# as "Save files updated automatically." over the result message.
	_save_files_signature = _save_files_fingerprint()


## Switch the active profile and refresh the explorer for it. Returns false
## when the id does not exist. Safe to call headless (the tree refreshes
## are null-guarded); switching only persists profiles.json, it never
## touches a running game — there is no live SaveManager in the editor.
func _switch_profile(profile_id: String) -> bool:
	if _refuse_while_game_running("switching profiles"):
		return false
	var manager := SaveProfileManager.new()
	if _pending_changes and manager.get_active_id() != profile_id:
		# The left-click path refuses this in _on_tree_selected; the
		# right-click menu reaches here directly, so guard here too —
		# switching clears the pending edits below.
		_say("Apply or cancel the pending edits before switching profiles. Your edits were kept.")
		return false
	if manager.get_active_id() == profile_id:
		_say("Profile '%s' is already active." % str(manager.get_active_profile().display_name))
		return true
	# A linked profile folder (default root or chosen folder)
	# would make every panel edit/delete write through the link.
	var link_probe := DirAccess.open("user://")
	for folder in _profile_folders(profile_id, manager):
		if link_probe != null and link_probe.is_link(str(folder).trim_suffix("/")):
			_say("That profile's folder is a link, so switching into it was refused. Nothing was written.")
			return false
	if not manager.set_active_id(profile_id):
		_say("Could not switch to that profile.")
		return false
	_selected_slot = -1
	_selected_backup = 0
	_selected_data = {}
	_pending_data = {}
	_pending_changes = false
	# A Tree refuses to clear/create items while it is emitting item_selected,
	# and this runs inside that signal — refresh right after, like _rebuild_backup_items.
	_refresh_slots.call_deferred()
	_refresh_save_summary()
	_say("Switched to profile '%s'. The Inspector now shows its saves." % str(manager.get_active_profile().display_name))
	return true


func _ask_new_profile() -> void:
	# LITE EDITION: no "+ New profile…" row exists; guard the callers too.
	_say("Savestead Lite: only one profile is available in the free Lite edition.")


func _confirm_new_profile() -> void:
	if _refuse_while_game_running("creating a profile"):
		return
	# LITE EDITION: profile creation is refused (see SaveProfileManager).
	# The "+ New profile…" row is hidden, but guard the dialog too.
	_say("Savestead Lite: only one profile is available in the free Lite edition.")
	return


# ============================ PROFILE RIGHT-CLICK ============================

## Right-click on a profile row: Switch / Rename… / Delete…, with the
## unavailable actions disabled AND labelled with the reason (a disabled
## item's tooltip alone is easy to miss). profile_id "" is the
## "+ New profile…" row.
func _open_profile_menu(profile_id: String, screen_position: Vector2) -> void:
	if _profile_menu == null:
		return
	_profile_menu_target = profile_id
	_profile_menu.clear()
	if profile_id == "":
		_profile_menu.add_item("New profile…", MENU_PROFILE_NEW)
		_profile_menu.set_position(Vector2i(screen_position))
		_profile_menu.reset_size()
		_profile_menu.popup()
		return
	var manager := SaveProfileManager.new()
	var profile = manager.get_profile(profile_id)
	if profile == null:
		_say("That profile no longer exists.")
		_refresh_profiles_group()
		return
	var is_active := manager.get_active_id() == profile_id
	var is_default := profile_id == "default"
	_profile_menu.add_separator(str(profile.display_name))
	_profile_menu.add_item("Switch to this profile (already active)" if is_active else "Switch to this profile", MENU_PROFILE_SWITCH)
	_profile_menu.set_item_disabled(_profile_menu.get_item_index(MENU_PROFILE_SWITCH), is_active)
	_profile_menu.set_item_tooltip(_profile_menu.get_item_index(MENU_PROFILE_SWITCH), "This is the active profile: the Inspector shows its saves." if is_active else "Make this the active profile. The Inspector will show its saves.")
	# LITE EDITION: one profile only. The menu still opens so the row
	# explains itself instead of ignoring the right-click, but every
	# action is disabled: Switch/Delete by the default+active rules
	# above, Rename here (renaming would rewrite profiles.json and
	# destroy pre-existing Full profiles — see SaveProfileManager).
	_profile_menu.add_item("Rename… (Full edition only)", MENU_PROFILE_RENAME)
	_profile_menu.set_item_disabled(_profile_menu.get_item_index(MENU_PROFILE_RENAME), true)
	_profile_menu.set_item_tooltip(_profile_menu.get_item_index(MENU_PROFILE_RENAME), "Savestead Lite: profiles cannot be renamed in the free Lite edition.")
	var delete_label := "Delete…"
	var delete_reason := "Delete this profile. You will be asked whether its save files go too."
	if is_default:
		delete_label = "Delete… (default profile cannot be deleted)"
		delete_reason = "The default profile cannot be deleted. Rename it, or delete another profile."
	elif is_active:
		delete_label = "Delete… (switch to another profile first)"
		delete_reason = "The active profile cannot be deleted. Switch to another profile first."
	_profile_menu.add_item(delete_label, MENU_PROFILE_DELETE)
	_profile_menu.set_item_disabled(_profile_menu.get_item_index(MENU_PROFILE_DELETE), is_default or is_active)
	_profile_menu.set_item_tooltip(_profile_menu.get_item_index(MENU_PROFILE_DELETE), delete_reason)
	_profile_menu.set_position(Vector2i(screen_position))
	_profile_menu.reset_size()
	_profile_menu.popup()


func _on_profile_menu(id: int) -> void:
	match id:
		MENU_PROFILE_NEW:
			_ask_new_profile()
		MENU_PROFILE_SWITCH:
			if _profile_menu_target != "":
				_switch_profile(_profile_menu_target)
		MENU_PROFILE_RENAME:
			if _profile_menu_target != "":
				_ask_rename_profile(_profile_menu_target)
		MENU_PROFILE_DELETE:
			if _profile_menu_target != "":
				_ask_delete_profile(_profile_menu_target)


## The name as the core stores it (SaveProfile._clean_name / rename_profile).
func _clean_profile_name(text: String) -> String:
	return text.strip_edges().strip_escapes().left(32)


## Why a name cannot be used, or "" when it can. Mirrors the core's
## rename rules — blank and duplicate (case-insensitive) names are
## refused — and applies them to creation too, so the Inspector can
## never create two profiles it cannot tell apart. (The core API
## create_profile() itself still allows duplicates for games that
## want them; rename_profile() refuses them.)
func _profile_name_problem(name: String, exclude_id: String) -> String:
	var clean := _clean_profile_name(name)
	if clean == "":
		return "Type a profile name first."
	var manager := SaveProfileManager.new()
	for profile in manager.list_profiles():
		if str(profile.id) != exclude_id and Util.fold_case(str(profile.display_name).strip_edges()) == Util.fold_case(clean):
			return "Another profile already uses that name."
	return ""


## Live validation in the New / Rename dialogs: the reason shows under
## the field and the confirm button stays disabled until it clears.
func _validate_profile_name_field(field: LineEdit, error_label: Label, dialog: ConfirmationDialog, exclude_id: String) -> void:
	if field == null or dialog == null:
		return
	var problem := _profile_name_problem(field.text, exclude_id)
	if error_label != null:
		error_label.text = problem
	var ok := dialog.get_ok_button()
	if ok != null:
		ok.disabled = problem != ""


## Enter in the name field confirms, when the name is usable.
func _submit_profile_name_dialog(dialog: ConfirmationDialog) -> void:
	if dialog == null:
		return
	var ok := dialog.get_ok_button()
	if ok != null and not ok.disabled:
		dialog.hide()
		dialog.confirmed.emit()


func _ask_rename_profile(_profile_id: String) -> void:
	# LITE EDITION: refused (see the menu note in _open_profile_menu).
	_say("Savestead Lite: profiles cannot be renamed in the free Lite edition.")


func _confirm_rename_profile() -> void:
	if _rename_profile_target == "" or _rename_profile_name == null:
		return
	_rename_profile(_rename_profile_target, _rename_profile_name.text)


## Rename through the core (profiles.json only; the folder and saves
## do not move). Safe to call headless: the tree refresh is null-guarded.
func _rename_profile(_profile_id: String, _new_name: String) -> bool:
	if _refuse_while_game_running("renaming a profile"):
		return false
	# LITE EDITION: refused before the core, whose rename would push_error.
	_say("Savestead Lite: profiles cannot be renamed in the free Lite edition.")
	return false


func _ask_delete_profile(_profile_id: String) -> void:
	# LITE EDITION: the only profile is the default, which can never be
	# deleted; pre-existing Full profiles are never loaded in Lite, so
	# there is nothing here to clean up — and deleting them would
	# destroy data an upgrade to Full restores.
	_say("Savestead Lite: the default profile cannot be deleted, and Lite loads no other profile.")


func _confirm_delete_profile() -> void:
	if _delete_profile_target == "":
		return
	var delete_files := _delete_profile_files_check != null and _delete_profile_files_check.button_pressed
	_delete_profile(_delete_profile_target, delete_files)
	_delete_profile_target = ""


## Delete a profile through the core. With delete_files the files are
## purged FIRST, while the profile still exists: purge_profile_files()
## refuses unknown ids, so after delete_profile() the files could no
## longer be purged by id. If a purge fails the profile is kept, so
## the user can retry or delete keeping the files. Safe headless.
func _delete_profile(_profile_id: String, _delete_files: bool) -> bool:
	if _refuse_while_game_running("deleting a profile"):
		return false
	# LITE EDITION: refused (see _ask_delete_profile).
	_say("Savestead Lite: the default profile cannot be deleted, and Lite loads no other profile.")
	return false


func _profile_folders(profile_id: String, manager) -> Array[String]:
	var folders: Array[String] = [str(manager.folder_for(profile_id))]
	if not OS.has_feature("web") and not OS.has_feature("mobile"):
		var custom_root := _saved_custom_save_folder()
		if custom_root != "":
			var root := custom_root if custom_root.ends_with("/") else custom_root + "/"
			var custom_folder := root.path_join("profiles").path_join(profile_id) + "/"
			if not folders.has(custom_folder):
				folders.append(custom_folder)
	return folders


## Recursive file count + total size over the profile's folders
## (backups and the .trash subfolder included — they go too).
func _profile_file_stats(profile_id: String, manager) -> Dictionary:
	var stats := {"files": 0, "bytes": 0}
	for folder in _profile_folders(profile_id, manager):
		_count_folder_files(folder, stats)
	return stats


func _count_folder_files(folder: String, stats: Dictionary) -> void:
	var dir := DirAccess.open(folder)
	if dir == null:
		return
	dir.include_hidden = true  # the .trash subfolder counts too
	for fname in dir.get_files():
		stats["files"] = int(stats["files"]) + 1
		stats["bytes"] = int(stats["bytes"]) + _size_of(folder.path_join(fname))
	for child in dir.get_directories():
		# never follow a symlinked directory — the count (and
		# the purge below) must stay inside the profile folder.
		if not dir.is_link(child):
			_count_folder_files(folder.path_join(child) + "/", stats)





## One slot (or the shared-data file) as a single row.
func _add_slot_item(parent: TreeItem, slot: int) -> void:
	var current_path := _slot_path(slot)
	var has_current := FileAccess.file_exists(current_path)
	var backups := _backups_of(slot)
	var item := _save_tree.create_item(parent)
	if item == null:
		return
	item.set_text(0, "Shared data" if slot == 0 else "Slot %d" % slot)
	item.set_icon(0, _icon_any(["Object", "Save", "File"]) if slot == 0 else _icon_any(["Save", "File"]))
	if not has_current:
		item.set_icon_modulate(0, Color(1, 1, 1, 0.4))
	item.set_metadata(0, {"slot": slot, "backup": 0})
	item.set_tooltip_text(0, "%s\nSize: %s\n%d backup%s" % [ProjectSettings.globalize_path(current_path), "empty" if not has_current else String.humanize_size(_size_of(current_path)), backups.size(), "" if backups.size() == 1 else "s"])
	if not has_current:
		item.set_custom_color(0, Color(1, 1, 1, 0.45))


## The Backups group always shows the backups of the selected slot.
func _rebuild_backup_items(slot: int) -> void:
	if _backups_group == null or not is_instance_valid(_backups_group) or _save_tree == null:
		return
	var child := _backups_group.get_first_child()
	while child != null:
		var next := child.get_next()
		child.free()
		child = next
	for entry in _backups_of(slot):
		var e: Dictionary = entry
		var index := int(e.get("index", 1))
		var bpath := _item_path(slot, index)
		var item := _save_tree.create_item(_backups_group)
		if item == null:
			continue
		item.set_text(0, "Backup %d" % index)
		item.set_tooltip_text(0, "%s\nSize: %s\n%s" % [ProjectSettings.globalize_path(bpath), String.humanize_size(_size_of(bpath)), Time.get_datetime_string_from_unix_time(int(e.get("time", 0)), true)])
		item.set_icon(0, _icon_any(["History", "Reload"]))
		item.set_metadata(0, {"slot": slot, "backup": index})


func _apply_data_filter(_text := "") -> void:
	if _data_tree == null or _data_filter == null:
		return
	var root := _data_tree.get_root()
	if root == null:
		return
	var query := _data_filter.text.strip_edges().to_lower()
	var child := root.get_first_child()
	while child != null:
		_filter_data_item(child, query, false)
		child = child.get_next()


## Shows a row when it matches, when its parent matched, or when something below it matches.
func _filter_data_item(item: TreeItem, query: String, parent_matched: bool) -> bool:
	var first_meta: Variant = item.get_metadata(0)
	if typeof(first_meta) == TYPE_DICTIONARY and bool((first_meta as Dictionary).get("note", false)):
		item.visible = query == ""
		return false
	var matched := query == "" or parent_matched
	if not matched:
		var haystack := item.get_text(0) + " " + item.get_tooltip_text(0) + " " + item.get_text(2)
		var meta: Variant = item.get_metadata(0)
		if typeof(meta) == TYPE_DICTIONARY and (meta as Dictionary).has("value"):
			var value: Variant = (meta as Dictionary)["value"]
			if typeof(value) != TYPE_DICTIONARY and typeof(value) != TYPE_ARRAY:
				haystack += " " + str(value)
		matched = haystack.to_lower().contains(query)
	var any_child := false
	var child := item.get_first_child()
	while child != null:
		if _filter_data_item(child, query, matched):
			any_child = true
		child = child.get_next()
	item.visible = matched or any_child
	if any_child and query != "" and not parent_matched:
		item.collapsed = false
	return matched or any_child


func _backups_of(slot: int) -> Array:
	if slot < 1:
		return []
	return _editor_storage(false).get_backups(slot)


## File size without relying on a version-specific static helper: open, measure, close.
func _size_of(path: String) -> int:
	if not FileAccess.file_exists(path):
		return 0
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var size := int(f.get_length())
	f.close()
	return size


func _find_item(slot: int, backup: int) -> TreeItem:
	var root := _save_tree.get_root()
	if root == null:
		return null
	for group in root.get_children():
		for item in group.get_children():
			var meta: Variant = item.get_metadata(0)
			if typeof(meta) == TYPE_DICTIONARY and int(meta.get("slot", -1)) == slot and int(meta.get("backup", 0)) == backup:
				return item
	return null


func _on_tree_selected() -> void:
	var item := _save_tree.get_selected()
	if item == null:
		return
	var meta: Variant = item.get_metadata(0)
	if typeof(meta) != TYPE_DICTIONARY:
		return
	var next_slot := int(meta.get("slot", -1))
	var next_backup := int(meta.get("backup", 0))
	if _selection_would_discard_pending(next_slot, next_backup):
		_restore_selected_tree_item()
		_say("Apply or cancel the pending edits before selecting another save. Your edits were kept.")
		return
	# Profile rows switch the active profile; "+ New profile…" opens
	# the creation dialog. (Pending edits already refused the selection above.)
	if bool(meta.get("new_profile", false)):
		_ask_new_profile()
		return
	if str(meta.get("profile", "")) != "":
		_switch_profile(str(meta["profile"]))
		return
	if _is_compare_view() and not _keep_view_on_select:
		_set_inspector_view(VIEW_DATA)
	var slot_changed := next_slot != _selected_slot
	_selected_slot = next_slot
	_selected_backup = next_backup
	if next_backup == 0 and (slot_changed or _backups_group == null or not is_instance_valid(_backups_group) or _backups_group.get_first_child() == null):
		# A Tree refuses to add items while it is emitting item_selected, so do it right after.
		_rebuild_backup_items.call_deferred(next_slot)
	# Viewing is always readonly: crash recovery must not run on selection,
	# so merely LOOKING at a save cannot rewrite its file. Recovery runs
	# only from the explicit "Repair this save" action in the More menu
	# (see _repair_selected_save).
	var read := _read_item(_selected_slot, _selected_backup, "readonly")
	_selected_data = read["data"]
	_slot_read_status[_selected_slot] = str(read["status"])
	_slot_read_error[_selected_slot] = int(read["error"])
	# The Size column always shows size; the read status goes on the name (colour),
	# the tooltip, the editor header badge and the status bar.
	_apply_status_color(item, str(read["status"]))
	item.set_tooltip_text(0, "%s\nStatus: %s\nSize: %s" % [ProjectSettings.globalize_path(str(read["path"])), str(read["status"]), String.humanize_size(_size_of(str(read["path"])))])
	if bool(read.get("delta_invalid", false)):
		item.set_tooltip_text(0, item.get_tooltip_text(0) + "\nDelta was ignored because it was invalid or did not match the base fingerprint.")
	_show_selected(read)
	_refresh_save_summary()
	_say("")


func _selection_would_discard_pending(next_slot: int, next_backup: int) -> bool:
	return _pending_changes and (next_slot != _selected_slot or next_backup != _selected_backup)


func _restore_selected_tree_item() -> void:
	var previous := _find_item(_selected_slot, _selected_backup)
	if previous == null:
		return
	_save_tree.set_block_signals(true)
	previous.select(0)
	_save_tree.set_block_signals(false)


func _apply_status_color(item: TreeItem, status: String) -> void:
	# slot-status colours come from the panel palette.
	# "Valid" is the ok colour; anything wrong is error/warn; "Other
	# format" is the neutral "other" blue; "Empty" is muted white.
	var color := Color(1, 1, 1, 0.85)
	match status:
		"Valid":
			color = _status_color("ok")
		"Recovered":
			color = _status_color("warn")
		"Other format":
			color = _status_color("other")
		"Warning: Delta rejected (base shown)":
			color = _status_color("warn")
		"Unreadable":
			color = _status_color("error")
		"Empty":
			color = _status_color("muted")
			color.a = 0.45
	item.set_icon_modulate(0, color)
	if status == "Valid":
		item.set_custom_color(0, _ec("font_color", Color(0.85, 0.85, 0.85)))
	else:
		item.set_custom_color(0, color)


# ============================ EDITOR: HEADER + DATA ============================


func _show_selected(read: Dictionary) -> void:
	# The old header labels (title/badge/meta)
	# were never added to the panel and never visible — the selected
	# item's details live in the bottom status strip
	# (_refresh_selection_footer). Only the data fill remains here.
	var data: Dictionary = read["data"]

	if bool(read["ok"]):
		_pending_data = data.duplicate(true)
		_pending_changes = false
		_fill_data_tree(data)
	else:
		_show_data_error(read)
		_pending_data = {}
		_pending_changes = false
		_update_pending_bar()
	if bool(read.get("delta_invalid", false)):
		_show_data_note("Warning: Delta was rejected or ignored. The Inspector is showing the verified base save only; this is different from a corrupted base file.")
	_refresh_selection_footer()


func _show_data_error(read: Dictionary) -> void:
	_data_tree.clear()
	var backup := int(read["backup"])
	if not bool(read["exists"]):
		_show_data_note("No save file exists here yet. Save the game to create it."
			if backup == 0 else "This backup does not exist.")
		return
	# Never render a partially decoded payload: one clear error instead.
	_show_data_note("Could not decode this file with the current provider and protection settings. "
		+ "It is corrupted, written with different encryption/integrity keys, or in a format this project no longer reads.")


## A message (empty save, decode error, display limit) shown as the first row of the table, so it
## takes no space of its own when there is nothing to say.
func _show_data_note(text: String) -> void:
	if text == "" or _data_tree == null:
		return
	var root := _data_tree.get_root()
	if root == null:
		root = _data_tree.create_item()
	if root == null:
		# Creation refused — no row to write the note into.
		return
	var row := _data_tree.create_item(root, 0)
	if row == null:
		return
	row.set_text(0, text)
	row.set_autowrap_mode(0, TextServer.AUTOWRAP_WORD_SMART)
	row.set_expand_right(0, true)
	row.set_custom_color(0, _theme_dim_color(0.8))
	row.set_tooltip_text(0, text)
	row.set_selectable(0, false)
	row.set_selectable(1, false)
	row.set_selectable(2, false)
	row.set_metadata(0, {"note": true})


## The table shows a slot's data exactly when its root has at least one
## row: a filled table has the save container, an unreadable or empty
## save has the note row. A root with no children means the fill never
## landed (or was cleared after the selection).
func _data_tree_has_rows() -> bool:
	if _data_tree == null:
		return false
	var root := _data_tree.get_root()
	return root != null and root.get_first_child() != null


## A fill refused by the Tree (items cannot be created while the tree
## is handling a mouse-selection event) is retried once, after the
## event finishes. Deferred calls run outside input handling, so the
## retry cannot hit the same refusal; the flag bounds it to one retry.
func _queue_data_fill_retry(data: Dictionary) -> void:
	if _data_fill_retry_queued:
		return
	_data_fill_retry_queued = true
	_retry_data_fill.call_deferred(data)


## The deferred half of _queue_data_fill_retry: replay the fill only
## when it is still the current selection's data. A newer fill (poll
## restore, reselect) or a cleared/error state replaces _selected_data,
## so replaying stale data would overwrite it. A refused fill leaves
## stale rows behind (its clear was refused too), so the table having
## rows is NOT a reason to skip — the data comparison is the guard.
## The flag stays set during the replay, so a second refusal cannot
## re-queue: exactly one retry.
func _retry_data_fill(data: Dictionary) -> void:
	if _data_tree == null or _selected_slot < 0 or _selected_data != data:
		_data_fill_retry_queued = false
		return
	_fill_data_tree(data)
	_data_fill_retry_queued = false


## Readable row label for the data table. The saved key itself never
## changes (metadata path keeps it); only what the row shows does.
## Node-state entries are keyed "uuid::<uuid>" and world entities by
## bare "<uuid>" — one per saved node/entity (a cherry's collected
## flag, a crate's position, the player's position) — so the row shows
## the node's scene name instead of the raw UUID, with the full key
## kept in the tooltip. Names resolve dynamically for any project:
## a stored display name on the record first, then the scene scan
## (uuid -> Parent/NodeName from the user's own .tscn files), then
## the record's scene file name. Unknown ids get a short clean label,
## never the raw UUID.
func _data_row_display_name(name: String, path: Array, value: Variant = null) -> String:
	if path.size() == 1:
		match name:
			"states":
				return "Node states"
			"flags":
				return "Flags"
			"custom":
				return "Custom data"
			"extra":
				return "Extra data"
			"spawned":
				return "Spawned nodes"
			"world_state":
				return "World state"
			"respawn":
				return "Respawn point"
			"scene":
				return "Scene"
			"timestamp":
				return "Saved at"
			"playtime":
				return "Play time"
			"completion":
				return "Completion"
			"summary":
				return "Summary"
			"profile":
				return "Profile"
			"slot_index":
				return "Slot"
			"version":
				return "Game version"
			"app_version":
				return "App version"
			"format":
				return "Format"
			"format_version":
				return "Format version"
			"sync":
				return "Sync"
			"utc_bias_minutes":
				return "Time zone offset (minutes)"
		return name
	if path.size() == 2 and str(path[0]) == "world_state":
		match name:
			"entities":
				return "Entities"
			"regions":
				return "Regions"
			"relationships":
				return "Relationships"
			"tombstones":
				return "Deleted entities"
			"current_region":
				return "Current region"
			"version":
				return "World format version"
	var uuid := ""
	if name.begins_with("uuid::"):
		uuid = name.substr(6)
	elif _is_uuid_like(name):
		uuid = name
	if uuid != "":
		var names := _uuid_node_name_map()
		if names.has(uuid):
			return str(names[uuid])
		var stored := _stored_record_name(value)
		if stored != "":
			return stored
		var kind := "Saved entity" if str(path[0]) in ["world_state", "spawned"] else "Saved node"
		if str(path[0]) == "sync":
			kind = "Device"
		return "%s \u2026%s" % [kind, uuid.substr(maxi(0, uuid.length() - 6))]
	if name.begins_with("global::"):
		return name.substr(8)
	return name


## True for a bare UUID-shaped key (8-4-4-4-12 hex), whatever section
## it sits in, so no raw UUID is ever a primary row label.
static func _is_uuid_like(text: String) -> bool:
	if text.length() != 36:
		return false
	for i in text.length():
		var c := text[i]
		if i in [8, 13, 18, 23]:
			if c != "-":
				return false
		elif not (c in "0123456789abcdefABCDEF"):
			return false
	return true


## A friendly name stored on the record itself (any project may set
## one), or the base name of its scene file. Empty when neither exists.
static func _stored_record_name(value: Variant) -> String:
	if typeof(value) != TYPE_DICTIONARY:
		return ""
	var record: Dictionary = value
	for field in ["display_name", "entity_name", "label", "name"]:
		var stored := str(record.get(field, "")).strip_edges()
		if stored != "" and not _is_uuid_like(stored):
			return stored
	var parent_path := str(record.get("parent", "")).strip_edges()
	if parent_path != "":
		var parts := parent_path.split("/", false)
		if parts.size() >= 2:
			return "%s/%s" % [parts[parts.size() - 2], parts[parts.size() - 1]]
		if parts.size() == 1:
			return parts[0]
	var scene := str(record.get("scene", record.get("scene_path", ""))).strip_edges()
	if scene != "":
		var base := scene.get_file().get_basename()
		if base != "":
			return base
	return ""


## uuid -> "Parent/NodeName" for every node carrying a uuid property in
## the project's scenes. Scanned once per panel; display only.
func _uuid_node_name_map() -> Dictionary:
	if _uuid_node_names_loaded:
		return _uuid_node_names
	_uuid_node_names_loaded = true
	var stack: Array[String] = ["res://"]
	var scanned := 0
	while not stack.is_empty() and scanned < 4000:
		var dir_path: String = stack.pop_back()
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		dir.list_dir_begin()
		var entry := dir.get_next()
		while entry != "":
			if entry != "." and entry != ".." and entry != ".godot":
				var full := dir_path.path_join(entry)
				if dir.current_is_dir():
					stack.append(full)
				elif entry.ends_with(".tscn"):
					scanned += 1
					_uuid_names_from_scene_text(FileAccess.get_file_as_string(full), _uuid_node_names)
			entry = dir.get_next()
		dir.list_dir_end()
	return _uuid_node_names


## Extracts uuid -> readable name pairs from one .tscn's text: the node
## header above each `uuid = "..."` line names the node, and its parent
## path's last segment tells identical child names apart (Cherry1/...).
static func _uuid_names_from_scene_text(text: String, into: Dictionary) -> void:
	var node_name := ""
	var parent_path := ""
	for line in text.split("\n"):
		if line.begins_with("[node name=\""):
			node_name = line.get_slice("\"", 1)
			parent_path = ""
			var parent_at := line.find("parent=\"")
			if parent_at >= 0:
				parent_path = line.substr(parent_at + 8).get_slice("\"", 0)
		elif line.begins_with("uuid = \"") and node_name != "":
			var uuid := line.get_slice("\"", 1)
			if uuid != "" and not into.has(uuid):
				var parent_name := parent_path.get_file()
				into[uuid] = node_name if parent_name == "" or parent_name == "." else parent_name + "/" + node_name

func _fill_data_tree(data: Dictionary) -> void:
	if _data_tree == null:
		return
	_data_tree.clear()
	var root := _data_tree.create_item()
	if root == null:
		# Creation refused — never touch a null item. The stale
		# tree stays up; the next refresh retries.
		# A refused fill must not stay lost — panel state already matching
		# the slot would let the click guard skip the reload, and the poll
		# would never re-run (stable fingerprint). Retry once the mouse
		# event finishes, like the Live editor's deferred rebuild.
		_queue_data_fill_retry(data)
		return
	# One big box that holds everything: the save itself, with all its sections inside it.
	var container := _data_tree.create_item(root)
	if container == null:
		_queue_data_fill_retry(data)
		return
	container.set_text(0, _item_label(_selected_slot, _selected_backup))
	container.set_text(1, "{%d}" % data.size())
	container.set_text(2, "Save")
	container.set_icon(0, _icon_any(["Folder"]))
	container.set_icon_modulate(0, _folder_color())
	container.set_custom_color(2, Color(1, 1, 1, 0.45))
	container.set_metadata(0, {"root": true})
	container.set_selectable(1, false)
	container.set_selectable(2, false)
	var budget := {"left": DATA_NODE_LIMIT, "cut": false, "deep": false}
	# The user's own data first, under friendly section names; empty
	# sections are hidden. Everything Savestead manages itself
	# (format, versions, timestamps, sync, profile/slot bookkeeping)
	# sits in one collapsed group at the bottom, so the two are never
	# mixed. Saved keys and editing paths are unchanged.
	var user_sections := ["states", "flags", "custom", "extra", "world_state", "spawned", "respawn"]
	var shown_user := 0
	for key in user_sections:
		if data.has(key) and not _is_empty_container(data[key]):
			_add_data_rows(container, data[key], key, 0, budget, [key])
			shown_user += 1
	var managed_keys: Array = []
	for key in _sorted_keys(data):
		var key_name := str(key)
		if key_name in user_sections:
			continue
		# A non-empty dictionary section Savestead does not know is a
		# custom section the game registered: it is user data.
		if typeof(data[key]) == TYPE_DICTIONARY and not _is_empty_container(data[key]) and not (key_name in ["sync"]):
			_add_data_rows(container, data[key], key_name, 0, budget, [key])
			shown_user += 1
		else:
			managed_keys.append(key)
	if shown_user == 0:
		var empty_note := _data_tree.create_item(container)
		if empty_note != null:
			empty_note.set_text(0, "No saved data yet.")
			empty_note.set_custom_color(0, Color(1, 1, 1, 0.45))
			empty_note.set_metadata(0, {"note": true})
			empty_note.set_selectable(1, false)
			empty_note.set_selectable(2, false)
	if not managed_keys.is_empty():
		var info := _data_tree.create_item(container)
		if info != null:
			info.set_text(0, "Save info \u2014 managed by Savestead")
			info.set_text(1, "{%d}" % managed_keys.size())
			info.set_text(2, "Info")
			info.set_icon(0, _icon_any(["Folder"]))
			info.set_icon_modulate(0, _folder_color())
			info.set_custom_color(2, Color(1, 1, 1, 0.45))
			info.set_tooltip_text(0, "Save info \u2014 managed by Savestead\nFormat, versions, time, profile and sync bookkeeping. Your own data is in the sections above.")
			info.set_metadata(0, {"root": true})
			info.set_selectable(1, false)
			info.set_selectable(2, false)
			for key in managed_keys:
				_add_data_rows(info, data[key], str(key), 1, budget, [key])
			info.collapsed = true
	var note := PackedStringArray()
	if bool(budget["cut"]):
		note.append("Display limit reached: only the first %d entries are shown and the rest are not displayed here. Export JSON includes the complete save." % DATA_NODE_LIMIT)
	if bool(budget["deep"]):
		note.append("Data nested deeper than %d levels is not displayed; hover its row to see the value." % DATA_MAX_DEPTH)
	_show_data_note("  ·  ".join(note))
	_apply_data_filter()
	_update_pending_bar()


func _add_data_rows(parent: TreeItem, value: Variant, name: String, depth: int, budget: Dictionary, path: Array) -> void:
	if int(budget["left"]) <= 0:
		budget["cut"] = true
		return
	var item := _data_tree.create_item(parent)
	if item == null:
		# Creation refused — skip this row (and its children)
		# rather than calling set_text on null.
		return
	var display_name := _data_row_display_name(name, path, value)
	item.set_text(0, display_name)
	item.set_text(1, _cell_value(value))
	item.set_text(2, type_string(typeof(value)))
	item.set_tooltip_text(0, name if display_name == name else "%s\nSaved key: %s" % [display_name, name])
	item.set_tooltip_text(1, _cell_value(value, 0))
	item.set_icon(0, _type_icon(typeof(value)))
	if typeof(value) == TYPE_DICTIONARY:
		item.set_icon_modulate(0, _folder_color())
	item.set_metadata(0, {"value": value, "path": path.duplicate(true)})
	item.set_custom_color(2, Color(1, 1, 1, 0.45))
	budget["left"] = int(budget["left"]) - 1
	_configure_inline_editor(item, value, path)

	var is_dict := typeof(value) == TYPE_DICTIONARY
	var is_array := typeof(value) == TYPE_ARRAY
	if not is_dict and not is_array:
		return
	if depth >= DATA_MAX_DEPTH:
		if not _is_empty_container(value):
			budget["deep"] = true
			item.set_text(1, "%s (contents not displayed)" % _cell_value(value, 100))
			item.set_custom_color(1, Color(1, 1, 1, 0.45))
		return
	item.collapsed = depth >= 1
	if is_dict:
		var d: Dictionary = value
		for key in _sorted_keys(d):
			if path.size() == 1 and str(path[0]) == "world_state" and (str(key) == "version" or (typeof(d[key]) in [TYPE_DICTIONARY, TYPE_ARRAY] and _is_empty_container(d[key])) or (typeof(d[key]) == TYPE_STRING and str(d[key]) == "")):
				continue
			var child_path := path.duplicate(true)
			child_path.append(key)
			_add_data_rows(item, d[key], str(key), depth + 1, budget, child_path)
	else:
		var arr: Array = value
		for i in arr.size():
			var child_path := path.duplicate(true)
			child_path.append(i)
			_add_data_rows(item, arr[i], "[%d]" % i, depth + 1, budget, child_path)


## Divider colour: clearly darker than the table's own background, so it follows the editor theme.
func _divider_color(tree: Tree) -> Color:
	var panel_style := tree.get_theme_stylebox("panel")
	if panel_style is StyleBoxFlat:
		return (panel_style as StyleBoxFlat).bg_color.darkened(0.6)
	return _ec("dark_color_1", Color(0.1, 0.11, 0.13))


## Height of the title row of a table.
func _table_header_height(tree: Tree) -> float:
	var height := tree.get_theme_stylebox("title_button_normal").get_minimum_size().y
	var font := tree.get_theme_font("title_button_font")
	if font != null:
		height += font.get_height(tree.get_theme_font_size("title_button_font_size"))
	return maxf(height, _px(20))


## Adds the column dividers over a table. `elastic_column` is the one column that stretches with the
## window; all the others keep the width you give them. Returns the overlay that draws the dividers.
func _add_table_dividers(tree: Tree, elastic_column: int) -> Control:
	var overlay := Control.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.draw.connect(_draw_table_grid.bind(tree, overlay))
	tree.add_child(overlay)
	tree.draw.connect(overlay.queue_redraw)
	tree.set_meta("elastic_column", elastic_column)
	_add_column_resize_handles(tree)
	return overlay


## Invisible grab strips on the column dividers: hold one and move the mouse to change the widths.
func _add_column_resize_handles(tree: Tree) -> void:
	var handles: Array = []
	for index in tree.columns - 1:
		var handle := Control.new()
		handle.mouse_filter = Control.MOUSE_FILTER_STOP
		handle.mouse_default_cursor_shape = Control.CURSOR_HSIZE
		handle.gui_input.connect(_on_divider_input.bind(tree, index, handle))
		tree.add_child(handle)
		handles.append(handle)
	tree.set_meta("divider_handles", handles)
	tree.draw.connect(_place_divider_handles.bind(tree))


func _place_divider_handles(tree: Tree) -> void:
	var handles: Array = tree.get_meta("divider_handles", [])
	var x := float(tree.get_theme_stylebox("panel").get_margin(SIDE_LEFT))
	for index in handles.size():
		x += float(tree.get_column_width(index))
		var handle := handles[index] as Control
		if handle == null:
			continue
		var wanted_position := Vector2(x - 4.0, 0.0)
		var wanted_size := Vector2(6.0, tree.size.y)
		if handle.position != wanted_position:
			handle.position = wanted_position
		if handle.size != wanted_size:
			handle.size = wanted_size


func _on_divider_input(event: InputEvent, tree: Tree, index: int, handle: Control) -> void:
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		handle.set_meta("dragging", button.pressed)
		handle.accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and bool(handle.get_meta("dragging", false)):
		_drag_divider(tree, index, tree.get_local_mouse_position().x)
		handle.accept_event()


## Column widths are plain numbers: every column except the elastic one gets a fixed width, and the
## elastic one takes whatever is left. (The Tree's own "ratio" stretching mixes minimum widths into
## the maths, which made the dividers jump around.) Done once, at the first drag.
func _ensure_fixed_columns(tree: Tree) -> void:
	if bool(tree.get_meta("fixed_columns", false)):
		return
	var elastic := int(tree.get_meta("elastic_column", tree.columns - 1))
	var widths: Array = []
	for column in tree.columns:
		widths.append(tree.get_column_width(column))
	for column in tree.columns:
		tree.set_column_clip_content(column, true)
		if column == elastic:
			tree.set_column_expand(column, true)
			tree.set_column_expand_ratio(column, 1)
			tree.set_column_custom_minimum_width(column, int(MIN_COLUMN_WIDTH))
		else:
			tree.set_column_expand(column, false)
			tree.set_column_custom_minimum_width(column, int(widths[column]))
	tree.set_meta("fixed_columns", true)


## Moves the divider after column `index` to mouse_x by giving the two neighbours new widths.
func _drag_divider(tree: Tree, index: int, mouse_x: float) -> void:
	_ensure_fixed_columns(tree)
	var elastic := int(tree.get_meta("elastic_column", tree.columns - 1))
	var left := float(tree.get_theme_stylebox("panel").get_margin(SIDE_LEFT))
	for column in index:
		left += float(tree.get_column_width(column))
	var total := float(tree.get_column_width(index) + tree.get_column_width(index + 1))
	if total < MIN_COLUMN_WIDTH * 2.0:
		return
	var new_first := clampf(mouse_x - left, MIN_COLUMN_WIDTH, total - MIN_COLUMN_WIDTH)
	var new_second := total - new_first
	if index != elastic:
		tree.set_column_custom_minimum_width(index, int(round(new_first)))
	if index + 1 != elastic:
		tree.set_column_custom_minimum_width(index + 1, int(round(new_second)))
	tree.queue_redraw()


## Between the title boxes: a 3 px bar covering only the middle third of the title row (the top and
## bottom thirds are left out). Below the titles: a thin line down to the bottom edge of the table.
func _draw_table_grid(tree: Tree, overlay: Control) -> void:
	if tree == null or overlay == null:
		return
	var color := _divider_color(tree)
	var panel := tree.get_theme_stylebox("panel")
	var top := float(panel.get_margin(SIDE_TOP))
	var header := _table_header_height(tree)
	var x := float(panel.get_margin(SIDE_LEFT))
	for column in tree.columns - 1:
		x += float(tree.get_column_width(column))
		overlay.draw_line(Vector2(x - 1.5, top + header * 0.33), Vector2(x - 1.5, top + header * 0.67), color, 3.0)
		overlay.draw_line(Vector2(x - 1.5, top + header + 1.0), Vector2(x - 1.5, overlay.size.y), color, 1.0)


## The blue Godot uses for folders in the FileSystem dock (falls back to the accent colour).
func _folder_color() -> Color:
	var editor_theme := _editor_theme()
	if editor_theme != null and editor_theme.has_color("folder_icon_color", "FileDialog"):
		return editor_theme.get_color("folder_icon_color", "FileDialog")
	return _ec("accent_color", Color(0.34, 0.6, 1.0))


## Like the FileSystem dock: one click only selects a row; a double-click on a row that has
## children opens or closes it (the arrow still works with a single click).
func _enable_click_to_toggle(tree: Tree) -> void:
	tree.gui_input.connect(_on_tree_gui_input.bind(tree))


func _on_tree_gui_input(event: InputEvent, tree: Tree) -> void:
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_LEFT or not mouse.double_click:
		return
	var item := tree.get_item_at_position(mouse.position)
	if item == null or item.get_first_child() == null:
		return
	_finish_row_toggle.call_deferred(item, item.collapsed)


## A double-click on the arrow already toggled the row; one elsewhere on the row did not, so do it here.
func _finish_row_toggle(item: TreeItem, collapsed_before: bool) -> void:
	if is_instance_valid(item) and item.collapsed == collapsed_before:
		item.collapsed = not collapsed_before


## Editor icon for a value type (Dictionary rows use the folder icon); null when the theme has none.
func _type_icon(type_id: int) -> Texture2D:
	match type_id:
		TYPE_DICTIONARY:
			return _icon_any(["Folder"])
		TYPE_ARRAY:
			return _icon_any(["Array", "Groups"])
		TYPE_STRING, TYPE_STRING_NAME:
			return _icon_any(["String", "Label"])
		TYPE_INT:
			return _icon_any(["int"])
		TYPE_FLOAT:
			return _icon_any(["float"])
		TYPE_BOOL:
			return _icon_any(["bool"])
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return _icon_any(["Vector2"])
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return _icon_any(["Vector3"])
		TYPE_COLOR:
			return _icon_any(["Color"])
	return null


func _is_empty_container(value: Variant) -> bool:
	if typeof(value) == TYPE_DICTIONARY:
		return (value as Dictionary).is_empty()
	if typeof(value) == TYPE_ARRAY:
		return (value as Array).is_empty()
	return true


func _configure_inline_editor(item: TreeItem, value: Variant, path: Array) -> void:
	if not _is_inline_editable_path(path, value):
		return
	item.set_editable(1, true)
	match typeof(value):
		TYPE_BOOL:
			item.set_cell_mode(1, TreeItem.CELL_MODE_CHECK)
			item.set_checked(1, bool(value))
		TYPE_INT, TYPE_FLOAT:
			item.set_cell_mode(1, TreeItem.CELL_MODE_RANGE)
			item.set_range_config(1, -1000000000.0, 1000000000.0, 1.0 if typeof(value) == TYPE_INT else 0.01)
			item.set_range(1, float(value))
		TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_COLOR:
			# Edited as plain comma-separated numbers; the tooltip
			# shows the expected shape.
			item.set_cell_mode(1, TreeItem.CELL_MODE_STRING)
			item.set_text(1, _typed_edit_text(value))
			item.set_tooltip_text(1, "Edit as numbers separated by commas, e.g. " + _typed_edit_text(value))
		_:
			item.set_cell_mode(1, TreeItem.CELL_MODE_STRING)


## The editable text for a Vector/Color value: plain comma-separated
## components ("1, 2" / "1, 0.5, 0, 1"), without the parentheses Godot's
## str() adds — _parse_typed_text accepts both spellings.
static func _typed_edit_text(value: Variant) -> String:
	match typeof(value):
		TYPE_VECTOR2:
			var v2 := value as Vector2
			return "%s, %s" % [_num_text(v2.x), _num_text(v2.y)]
		TYPE_VECTOR2I:
			var v2i := value as Vector2i
			return "%d, %d" % [v2i.x, v2i.y]
		TYPE_VECTOR3:
			var v3 := value as Vector3
			return "%s, %s, %s" % [_num_text(v3.x), _num_text(v3.y), _num_text(v3.z)]
		TYPE_VECTOR3I:
			var v3i := value as Vector3i
			return "%d, %d, %d" % [v3i.x, v3i.y, v3i.z]
		TYPE_COLOR:
			var c := value as Color
			return "%s, %s, %s, %s" % [_num_text(c.r), _num_text(c.g), _num_text(c.b), _num_text(c.a)]
	return str(value)


static func _num_text(v: float) -> String:
	return str(int(v)) if v == float(int(v)) else str(v)


## Parses text the user typed for a value of the ORIGINAL type. Returns
## {"ok": bool, "value": Variant}: ok is false (and the row is left alone)
## when the text does not fit the type — an invalid edit never writes a
## mistyped value into the pending save. Accepts both "1, 2" and "(1, 2)".
static func _parse_typed_text(text: String, original: Variant) -> Dictionary:
	var kind := typeof(original)
	if kind == TYPE_STRING or kind == TYPE_STRING_NAME:
		return {"ok": true, "value": StringName(text) if kind == TYPE_STRING_NAME else text}
	if kind == TYPE_INT:
		var t := text.strip_edges()
		return {"ok": t.is_valid_int(), "value": int(t) if t.is_valid_int() else original}
	if kind == TYPE_FLOAT:
		var tf := text.strip_edges()
		return {"ok": tf.is_valid_float(), "value": float(tf) if tf.is_valid_float() else original}
	if kind in [TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_COLOR]:
		var parts := _split_number_list(text)
		var want := 4 if kind == TYPE_COLOR else (3 if kind in [TYPE_VECTOR3, TYPE_VECTOR3I] else 2)
		if parts.size() != want:
			return {"ok": false, "value": original}
		var nums: Array[float] = []
		for p in parts:
			if not p.is_valid_float():
				return {"ok": false, "value": original}
			nums.append(float(p))
		match kind:
			TYPE_VECTOR2:
				return {"ok": true, "value": Vector2(nums[0], nums[1])}
			TYPE_VECTOR2I:
				return {"ok": true, "value": Vector2i(int(nums[0]), int(nums[1]))}
			TYPE_VECTOR3:
				return {"ok": true, "value": Vector3(nums[0], nums[1], nums[2])}
			TYPE_VECTOR3I:
				return {"ok": true, "value": Vector3i(int(nums[0]), int(nums[1]), int(nums[2]))}
			TYPE_COLOR:
				return {"ok": true, "value": Color(nums[0], nums[1], nums[2], nums[3])}
	return {"ok": false, "value": original}


static func _split_number_list(text: String) -> PackedStringArray:
	var clean := text.strip_edges().trim_prefix("(").trim_suffix(")").strip_edges()
	if clean == "":
		return PackedStringArray()
	var out := PackedStringArray()
	for p in clean.split(","):
		out.append(p.strip_edges())
	return out


func _is_inline_editable_path(path: Array, value: Variant) -> bool:
	if _selected_backup != 0 or _selected_slot < 0:
		return false
	if path.size() == 1 and str(path[0]) == "playtime":
		return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT
	if path.size() < 2:
		return false
	var section := str(path[0])
	# Player-facing data only: flags, shared data (slot 0) and the slot's custom values
	# (SaveManager.set_custom). Values nested inside Dictionaries are editable at any depth.
	if section != "flags" and not (section == "data" and _selected_slot == 0) and not (section == "custom" and _selected_slot > 0):
		return false
	# Scalars as before, plus Vector2/3 (and int variants) and Color,
	# edited as comma-separated text ("x,y" / "r,g,b,a"). Array elements are
	# editable too (their parent is the Array, addressed by index).
	if not (typeof(value) in [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME,
			TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_COLOR]):
		return false
	var parent: Variant = _value_at_path(_pending_data, path.slice(0, path.size() - 1))
	return typeof(parent) == TYPE_DICTIONARY or typeof(parent) == TYPE_ARRAY


func _on_data_item_edited() -> void:
	var item := _data_tree.get_edited()
	if item == null or _data_tree.get_edited_column() != 1:
		return
	var meta: Variant = item.get_metadata(0)
	if typeof(meta) != TYPE_DICTIONARY:
		return
	var path: Array = (meta as Dictionary).get("path", [])
	var original: Variant = _value_at_path(_pending_data, path)
	var value: Variant
	match item.get_cell_mode(1):
		TreeItem.CELL_MODE_CHECK:
			value = item.is_checked(1)
		TreeItem.CELL_MODE_RANGE:
			value = item.get_range(1)
			if typeof(original) == TYPE_INT:
				value = int(round(float(value)))
		TreeItem.CELL_MODE_STRING:
			# Strings keep their text; Vector/Color are parsed back
			# from comma-separated numbers. A bad parse changes nothing.
			var parsed := _parse_typed_text(item.get_text(1), original)
			if not bool(parsed["ok"]):
				_say("That value does not fit a %s. Nothing was changed." % type_string(typeof(original)))
				# This runs inside _data_tree's own item_edited
				# signal, where the tree refuses clear()/create_item().
				# Rebuilding synchronously here would abort with SCRIPT ERRORs
				# (set_text on a null item). Defer the rebuild one frame; the bad
				# text stays visible until then and is reverted by the rebuild.
				_fill_data_tree.call_deferred(_pending_data)
				return
			value = parsed["value"]
		_:
			return
	_store_edit(item, path, value)


## Writes one edited value into the pending copy and marks the save as changed.
func _store_edit(item: TreeItem, path: Array, value: Variant) -> bool:
	if not _set_value_at_path(_pending_data, path, value):
		return false
	_pending_changes = true
	if item != null and is_instance_valid(item):
		item.set_metadata(0, {"value": value, "path": path.duplicate(true)})
		match item.get_cell_mode(1):
			TreeItem.CELL_MODE_CHECK:
				item.set_checked(1, bool(value))
			TreeItem.CELL_MODE_RANGE:
				item.set_range(1, float(value))
			_:
				item.set_text(1, _cell_value(value))
		item.set_tooltip_text(1, _cell_value(value, 0))
	_update_pending_bar()
	return true


## Add a key to the Dictionary/Array at `parent_path` in the pending
## save. For an Array the key name is ignored and the value is appended.
## Returns false when the parent is not an editable container, the name is
## empty, or the key already exists (Dictionary). Only the same player-facing
## sections as inline editing may gain keys (flags / shared data / custom).
func _add_pending_key(parent_path: Array, key: String, value: Variant) -> bool:
	if parent_path.is_empty() or _selected_backup != 0 or _selected_slot < 0 or _pending_data.is_empty():
		return false
	var section := str(parent_path[0])
	if section != "flags" and not (section == "data" and _selected_slot == 0) and not (section == "custom" and _selected_slot > 0):
		return false
	var parent: Variant = _value_at_path(_pending_data, parent_path)
	if typeof(parent) == TYPE_ARRAY:
		(parent as Array).append(value)
	elif typeof(parent) == TYPE_DICTIONARY:
		var clean := key.strip_edges()
		if clean == "" or (parent as Dictionary).has(clean):
			return false
		(parent as Dictionary)[clean] = value
	else:
		return false
	_pending_changes = true
	_fill_data_tree(_pending_data)
	_update_pending_bar()
	return true


## Delete the key at `path` from the pending save (Array elements by
## index). Container rows themselves are deleted by deleting their parent
## key. Same section rule as _add_pending_key.
func _delete_pending_key(path: Array) -> bool:
	if path.is_empty() or _selected_backup != 0 or _selected_slot < 0 or _pending_data.is_empty():
		return false
	var section := str(path[0])
	if section != "flags" and not (section == "data" and _selected_slot == 0) and not (section == "custom" and _selected_slot > 0):
		return false
	var parent: Variant = _value_at_path(_pending_data, path.slice(0, path.size() - 1))
	var last = path[path.size() - 1]
	if typeof(parent) == TYPE_ARRAY:
		if typeof(last) != TYPE_INT or int(last) < 0 or int(last) >= (parent as Array).size():
			return false
		(parent as Array).remove_at(int(last))
	elif typeof(parent) == TYPE_DICTIONARY:
		if not (parent as Dictionary).has(last):
			return false
		(parent as Dictionary).erase(last)
	else:
		return false
	_pending_changes = true
	_fill_data_tree(_pending_data)
	_update_pending_bar()
	return true


## Path of the selected row in the data tree ([] when nothing is selected).
func _selected_data_path() -> Array:
	if _data_tree == null:
		return []
	var item := _data_tree.get_selected()
	if item == null:
		return []
	var meta: Variant = item.get_metadata(0)
	if typeof(meta) != TYPE_DICTIONARY:
		return []
	return (meta as Dictionary).get("path", [])


func _ask_add_key() -> void:
	var parent_path := _add_key_parent_path(_selected_data_path())
	if parent_path.is_empty():
		_say("Select a section (flags, custom, or a group inside one) first.")
		return
	_add_key_dialog.set_meta("parent_path", parent_path)
	if _add_key_name != null:
		_add_key_name.text = ""
	if _add_key_dialog != null:
		# Explicit size: popup_centered() with no size let the dialog come
		# up ~885 px tall in the editor (same trap as the Trash dialog).
		_add_key_dialog.popup_centered(Vector2(_px(420), _px(190)))
	if _add_key_name != null:
		_add_key_name.grab_focus.call_deferred()


func _confirm_add_key() -> void:
	var parent_path: Array = _add_key_dialog.get_meta("parent_path", []) if _add_key_dialog != null else []
	var kind := int(_add_key_type.selected) if _add_key_type != null else 0
	var value: Variant = ""
	match kind:
		1:
			value = 0
		2:
			value = 0.0
		3:
			value = false
	if _add_pending_key(parent_path, _add_key_name.text if _add_key_name != null else "", value):
		_say("Key added to the pending edits. Apply the edit with Save to write it.")
	else:
		_say("Could not add that key (empty or duplicate name, or a read-only section).")


func _delete_selected_key() -> void:
	var path := _selected_data_path()
	if path.is_empty():
		_say("Select a key to delete first.")
		return
	if _delete_pending_key(path):
		_say("Key deleted from the pending edits. Apply the edit with Save to write it.")
	else:
		_say("That row cannot be deleted (read-only section, or a container row).")

## Right-click on a data row — the row is selected and a small
## menu offers the actions for that key/section — the same handlers
## More offers, only in a different place.
func _on_data_tree_gui_input(event: InputEvent) -> void:
	var mouse := event as InputEventMouseButton
	if mouse == null or not mouse.pressed or mouse.button_index != MOUSE_BUTTON_RIGHT:
		return
	if _data_tree == null:
		return
	var item := _data_tree.get_item_at_position(mouse.position)
	if item == null:
		return
	item.select(0)
	_open_data_menu(_data_tree.get_screen_position() + mouse.position)
	_data_tree.accept_event()


func _open_data_menu(screen_position: Vector2) -> void:
	if _data_menu == null:
		return
	var path := _selected_data_path()
	_data_menu.clear()
	_data_menu.add_item("Add key to selected section…", DATA_ADD_KEY)
	_data_menu.set_item_disabled(_data_menu.get_item_index(DATA_ADD_KEY), _add_key_parent_path(path).is_empty())
	_data_menu.add_item("Delete selected key", DATA_DELETE_KEY)
	_data_menu.set_item_disabled(_data_menu.get_item_index(DATA_DELETE_KEY), not _can_delete_pending_key(path))
	_data_menu.add_separator()
	_data_menu.add_item("Copy value", DATA_COPY_VALUE)
	_data_menu.set_item_disabled(_data_menu.get_item_index(DATA_COPY_VALUE), path.is_empty())
	_data_menu.set_position(Vector2i(screen_position))
	_data_menu.reset_size()
	_data_menu.popup()


func _on_data_menu(id: int) -> void:
	match id:
		DATA_ADD_KEY:
			_ask_add_key()
		DATA_DELETE_KEY:
			_delete_selected_key()
		DATA_COPY_VALUE:
			var path := _selected_data_path()
			if not path.is_empty():
				DisplayServer.clipboard_set(str(_value_at_path(_pending_data, path)))
				_say("Copied the value.")


## The section an Add-key would land in for this row (itself when it is a
## Dictionary/Array, else its parent) — [] when the row is not in a section.
func _add_key_parent_path(path: Array) -> Array:
	if path.is_empty():
		return []
	var value: Variant = _value_at_path(_pending_data, path)
	var parent_path := path
	if typeof(value) != TYPE_DICTIONARY and typeof(value) != TYPE_ARRAY:
		parent_path = path.slice(0, path.size() - 1)
		value = _value_at_path(_pending_data, parent_path)
	if typeof(value) != TYPE_DICTIONARY and typeof(value) != TYPE_ARRAY:
		return []
	return parent_path


## Same guards as _delete_pending_key, without deleting anything — so the
## menu can disable Delete on rows that cannot be deleted.
func _can_delete_pending_key(path: Array) -> bool:
	if path.is_empty() or _selected_backup != 0 or _selected_slot < 0 or _pending_data.is_empty():
		return false
	var section := str(path[0])
	if section != "flags" and not (section == "data" and _selected_slot == 0) and not (section == "custom" and _selected_slot > 0):
		return false
	var parent: Variant = _value_at_path(_pending_data, path.slice(0, path.size() - 1))
	var last = path[path.size() - 1]
	if typeof(parent) == TYPE_ARRAY:
		return typeof(last) == TYPE_INT and int(last) >= 0 and int(last) < (parent as Array).size()
	if typeof(parent) == TYPE_DICTIONARY:
		return (parent as Dictionary).has(last)
	return false


func _value_at_path(data: Dictionary, path: Array) -> Variant:
	var current: Variant = data
	for key in path:
		# Array elements are addressed by their integer index.
		if typeof(current) == TYPE_ARRAY:
			if typeof(key) != TYPE_INT or int(key) < 0 or int(key) >= (current as Array).size():
				return null
			current = (current as Array)[int(key)]
		elif typeof(current) == TYPE_DICTIONARY and (current as Dictionary).has(key):
			current = (current as Dictionary)[key]
		else:
			return null
	return current


func _set_value_at_path(data: Dictionary, path: Array, value: Variant) -> bool:
	if path.is_empty():
		return false
	var current: Variant = data
	for i in range(path.size() - 1):
		var key = path[i]
		# Array elements are addressed by their integer index.
		if typeof(current) == TYPE_ARRAY:
			if typeof(key) != TYPE_INT or int(key) < 0 or int(key) >= (current as Array).size():
				return false
			current = (current as Array)[int(key)]
		elif typeof(current) == TYPE_DICTIONARY and (current as Dictionary).has(key):
			current = (current as Dictionary)[key]
		else:
			return false
	var last = path[path.size() - 1]
	if typeof(current) == TYPE_ARRAY:
		if typeof(last) != TYPE_INT or int(last) < 0 or int(last) >= (current as Array).size():
			return false
		(current as Array)[int(last)] = value
		return true
	if typeof(current) != TYPE_DICTIONARY:
		return false
	(current as Dictionary)[last] = value
	return true


func _cell_value(value: Variant, max_chars := 120) -> String:
	return PanelFormat.cell_value(value, max_chars)


## Strings first in alphabetical order, then any other key type in its own order.
func _sorted_keys(d: Dictionary) -> Array:
	return PanelFormat.sorted_keys(d)


func _refresh_selection_footer() -> void:
	_update_toolbar_state()
	var menu := _find_save_actions_menu()
	if menu != null:
		# Disabled states are refreshed in place; invalid clicks are also rejected by their handlers.
		# Only Export readable JSON is still in More (ids 1 and 3 —
		# restore/delete a save — moved to the explorer's right-click menu).
		menu.set_item_disabled(menu.get_item_index(2), _selected_data.is_empty())
	if _selected_slot < 0:
		_set_stat("selection", "-")
		_set_stat("backups", "-")
		_set_stat("size", "-")
	else:
		_set_stat("backups", "-" if _selected_slot == 0 else str(_backups_of(_selected_slot).size()))
		var selected_name := "Shared data" if _selected_slot == 0 else "Slot %d" % _selected_slot
		if _selected_backup > 0:
			selected_name += " · Backup %d" % _selected_backup
		_set_stat("selection", selected_name)
		var selected_path := _item_path(_selected_slot, _selected_backup)
		_set_stat("size", String.humanize_size(_size_of(selected_path)) if FileAccess.file_exists(selected_path) else "-")


func _find_save_actions_menu() -> PopupMenu:
	return _inspector_view_popup


func _apply_slot_changes() -> void:
	if _selected_slot < 0 or _selected_data.is_empty():
		_say("Pick a used save first.")
		return
	if _selected_backup > 0:
		_say("Backups are read-only. Restore this backup to a slot before editing.")
		return
	_edit_warning_dialog.popup_centered()


func _cancel_pending_changes() -> void:
	if not _pending_changes:
		return
	_pending_data = _selected_data.duplicate(true)
	_pending_changes = false
	_refresh_slots()
	_refresh_save_summary()
	_fill_data_tree(_pending_data)
	_say("Pending changes canceled. Nothing was written.")


func _commit_slot_changes() -> void:
	if _refuse_while_game_running("editing a save file"):
		return
	if _selected_slot < 0 or _selected_data.is_empty() or _selected_backup > 0 or not _pending_changes:
		return
	# The file may have changed on disk since it was read (the
	# poll keeps pending edits and warns, but Apply then wrote
	# the stale pending copy over the newer save). Refuse: cancel
	# to reload the current save, then re-apply the edit.
	var current_read := _read_item(_selected_slot, 0, "readonly")
	if not bool(current_read.get("ok", false)) or (current_read.get("data", {}) as Dictionary) != _selected_data:
		_say("This save changed on disk since you opened it. Your pending edits were kept; cancel them to reload the current save before editing.")
		return
	var updated: Dictionary = _pending_data.duplicate(true)
	var validation := SaveValidator.new().validate(updated)
	if not validation.is_ok():
		_say("Changes rejected: " + "; ".join(PackedStringArray(validation.errors)))
		return
	var store = _editor_storage()
	var write_err: Error = store.write(_slot_path(_selected_slot), updated)
	var delta_stale := false
	if write_err == OK and (FileAccess.file_exists(_slot_path(_selected_slot) + ".delta")
			or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(_slot_path(_selected_slot) + ".delta"))):
		if store.delete_file(_slot_path(_selected_slot) + ".delta") != OK:
			delta_stale = true
	# The edit is on disk from here, delta cleanup or not: the
	# old code folded the delta failure into write_err and then
	# reported "No changes were applied" over an applied edit,
	# kept the pending edits armed, and recorded no Undo entry.
	if write_err == OK:
		# Remember the save as it was BEFORE this commit, so Undo can
		# restore it. Only recorded on a successful write; capped at 10.
		# Tag the entry with the profile, folder and post-commit
		# file fingerprint: Undo used to write the pre-edit save
		# into whichever profile was active later (overwriting
		# that profile's slot), and over a save imported/restored
		# after the commit.
		_commit_history.append({"slot": _selected_slot, "data": _selected_data.duplicate(true),
			"label": _item_label(_selected_slot, 0),
			"profile": SaveProfileManager.new().get_active_id(),
			"dir": _active_save_directory(),
			"after_md5": FileAccess.get_md5(_slot_path(_selected_slot))})
		while _commit_history.size() > 10:
			_commit_history.pop_front()
		_selected_data = updated
		_pending_data = updated.duplicate(true)
		_pending_changes = false
		_say("Saved, but the stale delta sidecar could not be removed — it may overlay the edited save." if delta_stale else "Saved your changes.")
		_refresh_slots()
		_refresh_save_summary()
		_fill_data_tree(_pending_data)
	else:
		_say("Could not write the file (error %d). No changes were applied." % write_err)


## Undo the last committed edit (More > Undo last save edit). Writes
## the pre-commit data back through the same storage (with backup rotation),
## then selects that slot so the display matches. Returns false when there
## is nothing to undo or the write fails. Pending (uncommitted) edits are
## refused first: apply or cancel them, they are not silently discarded.
func _undo_last_commit() -> bool:
	if _refuse_while_game_running("undoing a save edit"):
		return false
	if _commit_history.is_empty():
		_say("Nothing to undo: no save edit has been committed in this session.")
		return false
	if _pending_changes:
		_say("Apply or cancel the pending edits first. Undo only reverses committed edits.")
		return false
	# Peek, do not pop: popping first meant a failed undo write
	# destroyed the only copy of the pre-edit save, so the undo
	# could never be retried. The entry is retired only once
	# the undo has fully landed.
	var entry: Dictionary = _commit_history[_commit_history.size() - 1]
	var slot := int(entry.get("slot", -1))
	var data: Dictionary = entry.get("data", {})
	if slot < 0 or data.is_empty():
		return false
	if str(entry.get("profile", "")) != "" and str(entry.get("profile", "")) != SaveProfileManager.new().get_active_id():
		_say("That edit was made in another profile. Switch back to that profile to undo it; nothing was written.")
		return false
	if str(entry.get("dir", "")) != "" and Util.canonical_path(str(entry.get("dir", ""))).to_lower() != Util.canonical_path(_active_save_directory()).to_lower():
		_say("That edit was made in another save folder. Switch back to that folder to undo it; nothing was written.")
		return false
	if str(entry.get("after_md5", "")) != "" and FileAccess.get_md5(_slot_path(slot)) != str(entry.get("after_md5", "")) \
			and not bool(entry.get("undo_armed", false)):
		# First refusal arms the entry: a failed Undo (blocked
		# file, since removed) must stay retryable, and a user who
		# really means to overwrite the newer save confirms by
		# choosing Undo again after this warning.
		entry["undo_armed"] = true
		_say("That save changed since the edit (imported, restored or deleted), so Undo would overwrite the newer save. Nothing was written; choose Undo again only if you really mean to overwrite it.")
		return false
	var store = _editor_storage()
	var write_err: Error = store.write(_slot_path(slot), data)
	if write_err != OK:
		_say("Undo failed: could not write the file (error %d)." % write_err)
		return false
	if FileAccess.file_exists(_slot_path(slot) + ".delta") \
			and store.delete_file(_slot_path(slot) + ".delta") != OK:
		_say("Undo written, but the stale delta sidecar could not be removed — it may overlay the restored save.")
		return false
	_commit_history.pop_back()
	_selected_slot = slot
	_selected_backup = 0
	_selected_data = data.duplicate(true)
	_pending_data = data.duplicate(true)
	_pending_changes = false
	_refresh_slots()
	_refresh_save_summary()
	_fill_data_tree(_pending_data)
	_say("Undid the last edit to %s." % str(entry.get("label", "Slot %d" % slot)))
	return true


## Where readable JSON exports go — OUTSIDE user://saves/, in their
## own folder, so a plaintext copy of a protected save never sits next to
## the protected files (where cloud sync / backups would pick it up).
## The folder is a panel setting (bottom of the Save Inspector tab); this const
## is only the default the setting falls back to.
const READABLE_EXPORT_DIR := "user://savestead_exports/"


## Writes the readable JSON export for one slot and returns its user://
## path ("" on failure). No UI side effects, so tests can call it directly.
## The file is plaintext by design (that is the point of a readable
## export) — the caller must say so.
func _write_readable_export(slot: int, data: Dictionary) -> String:
	_say("Savestead Lite: readable JSON export is a Full-edition feature.")
	return ""


func _export_slot() -> void:
	# LITE EDITION: readable JSON export is an export feature (Full edition).
	_say("Savestead Lite: save export is a Full-edition feature.")
	return


func _start_save_export() -> void:
	# LITE EDITION: .ssave export is a Full-edition feature (see SaveTransfer).
	_say("Savestead Lite: .ssave export is a Full-edition feature.")
	return


func _on_save_export_path_selected(path: String) -> void:
	_say("Savestead Lite: .ssave export/import is a Full-edition feature.")
	return


## True when an export/diagnostic target would overwrite
## Savestead's own data (any profile under the saves root or
## the chosen folder, the user settings file, res://). The
## manager's export refuses these; the panel diagnostic export
## wrote straight through and reported success over a destroyed
## save. Exports belong outside the saves folder.
func _export_target_is_internal(target_path: String, slot := -1) -> bool:
	var clean := target_path.strip_edges()
	# A relative target resolves against the working directory
	# (the project folder), bypassing every root check below.
	if clean == "" or clean.begins_with("res://") \
			or not (clean.begins_with("user://") or clean.is_absolute_path()) or Util.has_bad_scheme(target_path):
		return true
	# Canonical (symlink-resolved, case-folded): a symlinked
	# folder into the saves data and the absolute spelling of a
	# res:// project file bypassed the lexical check.
	# Share scratch too: the next share export/import deletes
	# slot_<n>.ssave there, so an export parked in it vanished.
	var roots: Array = [SAVE_DIR, _active_save_directory(), "res://",
			"user://savestead_share_tmp"]
	var chosen := _saved_custom_save_folder()
	if chosen != "":
		roots.append(chosen)
	if Util.path_is_inside(clean, roots):
		return true
	if Util.is_regenerable_export_file(clean, true, slot):
		return true
	return Util.is_owned_user_file(clean)

func _write_save_export(overwrite: bool) -> void:
	_say("Savestead Lite: .ssave export/import is a Full-edition feature.")
	return


func _start_save_import() -> void:
	_import_slot_spin.value = _selected_slot if _selected_slot > 0 else 1
	_import_target_dialog.popup_centered()


func _on_import_target_chosen() -> void:
	_say("Savestead Lite: .ssave export/import is a Full-edition feature.")
	return


func _on_save_import_path_selected(path: String) -> void:
	# LITE EDITION: .ssave import is a Full-edition feature (see SaveTransfer).
	_say("Savestead Lite: .ssave import is a Full-edition feature.")
	return


func _confirm_import_replace() -> void:
	_say("Savestead Lite: .ssave export/import is a Full-edition feature.")
	return


func _perform_save_import(allow_overwrite: bool) -> void:
	if _refuse_while_game_running("importing a save"):
		_pending_transfer_path = ""
		return
	_say("Savestead Lite: .ssave export/import is a Full-edition feature.")
	return


func _slot_is_occupied(slot: int) -> bool:
	if slot <= 0:
		return false
	if FileAccess.file_exists(_slot_path(slot)):
		return true
	if FileAccess.file_exists(_slot_path(slot) + ".delta"):
		return true
	return not _editor_storage(false).get_backups(slot).is_empty()


func _start_diagnostic_export() -> void:
	if _selected_slot <= 0 or _selected_backup > 0:
		_say("Select a current numbered save slot first.")
		return
	if _pending_changes:
		_say("Apply or cancel the pending edits first; the report would describe the pre-edit save.")
		return
	_diagnostic_export_dialog.current_file = "slot_%d_diagnostic.json" % _selected_slot
	_diagnostic_export_dialog.popup_centered_ratio(0.72)


func _on_diagnostic_path_selected(path: String) -> void:
	_pending_diagnostic_path = path if path.get_extension().to_lower() == "json" else path + ".json"
	if FileAccess.file_exists(_pending_diagnostic_path):
		_overwrite_kind = "diagnostic"
		_overwrite_dialog.title = "Overwrite Diagnostic Report"
		_overwrite_dialog.dialog_text = "The selected report file already exists. Replace it?"
		_overwrite_dialog.popup_centered()
	else:
		_write_diagnostic_export(false)


func _confirm_external_overwrite() -> void:
	match _overwrite_kind:
		"save_export": _write_save_export(true)
		"diagnostic": _write_diagnostic_export(true)
	_overwrite_kind = ""


func _write_diagnostic_export(overwrite: bool) -> void:
	if _export_target_is_internal(_pending_diagnostic_path):
		_say("Diagnostic export refused: that file is inside the saves data itself; choose a file outside the saves folder.")
		_pending_diagnostic_path = ""
		return
	var report := _build_diagnostic_report(_selected_slot)
	var err: Error = SaveTransfer._atomic_write(_pending_diagnostic_path, JSON.stringify(report, "\t").to_utf8_buffer(), overwrite)
	_say("Diagnostic report exported." if err == OK else "Diagnostic export failed (error %d)." % err)
	_pending_diagnostic_path = ""


func _build_diagnostic_report(slot: int) -> Dictionary:
	var item := _read_item(slot, 0, "readonly")
	var errors: Array[String] = []
	var error_codes: Array[String] = []
	var metadata := {"slot": slot}
	if bool(item.get("ok", false)):
		var data: Dictionary = item.get("data", {})
		var validation = SaveValidator.new().validate(data)
		for error in validation.errors:
			errors.append(_safe_diagnostic_error(str(error)))
			error_codes.append(_diagnostic_error_code(str(error)))
		metadata["format_version"] = SaveVersioning.read_format_version(data)
		metadata["save_version"] = SaveVersioning.read_version(data)
		var counts := {}
		for section in ["flags", "states", "custom", "spawned"]:
			var value: Variant = data.get(section, {})
			counts[section] = (value as Dictionary).size() if typeof(value) == TYPE_DICTIONARY else -1
		metadata["section_counts"] = counts
		if bool(item.get("delta_invalid", false)):
			errors.append("A delta companion failed validation.")
			error_codes.append("validation:delta_invalid")
	else:
		errors.append("The save is missing, unreadable, or failed integrity/decryption checks.")
		error_codes.append("validation:unreadable")
	# The report contains the Project Check results the
	# README promises ("check results"), plus the context support needs:
	# active profile, slot file size, backup count, provider and delta state.
	# The check runs fresh here (a diagnostic export is an explicit,
	# infrequent action); only a summary + the first 10 findings are kept.
	var checker := Check.new()
	var findings: Array = checker.run()
	var check_texts: Array[String] = []
	for finding in findings:
		if check_texts.size() >= 10:
			break
		check_texts.append("[%s] %s" % [str((finding as Dictionary).get("level", "")), str((finding as Dictionary).get("text", ""))])
	var check_results := {
		"errors": checker.count("error"),
		"warnings": checker.count("warn"),
		"info": checker.count("info"),
		"scenes_checked": checker._paths.size(),
		"findings": check_texts,
	}
	var manager := SaveProfileManager.new()
	metadata["profile"] = manager.get_active_id()
	metadata["slot_size_bytes"] = _size_of(_slot_path(slot))
	metadata["backup_count"] = _backups_of(slot).size() if slot > 0 else 0
	metadata["provider"] = str(Cfg.get_value("serialization_provider", "binary"))
	metadata["delta"] = FileAccess.file_exists(_slot_path(slot) + ".delta")
	return {
		"report": "savestead_save_diagnostic",
		"report_version": 1,
		"savestead_version": SaveVersion.addon_version(),
		"godot_version": str(Engine.get_version_info().get("string", "unknown")),
		"status": "valid" if bool(item.get("ok", false)) and errors.is_empty() else "needs_attention",
		"protection": "enabled" if bool(Cfg.get_value("encrypt_saves", true)) or bool(Cfg.get_value("sign_saves", true)) else "disabled",
		"metadata": metadata,
		"validation_errors": errors,
		"validation_error_codes": error_codes,
		"check_results": check_results,
	}


func _safe_diagnostic_error(error: String) -> String:
	var text := error.to_lower()
	if text.contains("scene") or text.contains("path"):
		return "Scene path validation failed."
	if text.contains("world"):
		return "World-state validation failed."
	if text.contains("respawn"):
		return "Respawn metadata validation failed."
	if text.contains("version") or text.contains("format"):
		return "Save version/format is unsupported."
	if text.contains("playtime") or text.contains("timestamp"):
		return "Save timing metadata is invalid."
	if text.contains("section") or text.contains("record"):
		return "A save data section is malformed."
	return "Save validation failed."


## The machine-readable companion to _safe_diagnostic_error. The
## human sentence stays generic (no save contents leak into a support
## bundle), but the code tells support exactly which validator rule fired.
static func _diagnostic_error_code(error: String) -> String:
	var text := error.to_lower()
	if text.contains("scene") or text.contains("path"):
		return "validation:bad_scene_path"
	if text.contains("world"):
		return "validation:world_state"
	if text.contains("respawn"):
		return "validation:respawn"
	if text.contains("version") or text.contains("format"):
		return "validation:unsupported_version"
	if text.contains("playtime") or text.contains("timestamp"):
		return "validation:bad_timing"
	if text.contains("section") or text.contains("record"):
		return "validation:malformed_section"
	if text.contains("flag"):
		return "validation:bad_flag"
	if text.contains("custom"):
		return "validation:bad_custom"
	if text.contains("state"):
		return "validation:bad_state"
	return "validation:failed"


# ============================ EDITOR: COMPARE ============================


func _open_compare_tab() -> void:
	if _editor_tabs == null:
		return
	for i in _editor_tabs.get_child_count():
		if str(_editor_tabs.get_child(i).name) == "Compare":
			_set_inspector_view(i)
			break


## Every item the explorer can show, flat, for the two pickers.
func _refresh_compare_pickers(keep_a := {}, keep_b := {}) -> void:
	if _cmp_a == null:
		return
	if keep_a.is_empty() and keep_b.is_empty():
		keep_a = _cmp_entry(_cmp_a.selected)
		keep_b = _cmp_entry(_cmp_b.selected)
	_cmp_items.clear()
	var store = _editor_storage(false)
	if FileAccess.file_exists(_slot_path(0)):
		_cmp_items.append({"label": _item_label(0, 0), "slot": 0, "backup": 0})
	for slot in store.get_slot_ids():
		if FileAccess.file_exists(_slot_path(slot)):
			_cmp_items.append({"label": _item_label(slot, 0), "slot": slot, "backup": 0})
		for entry in store.get_backups(slot):
			var index := int((entry as Dictionary).get("index", 1))
			_cmp_items.append({"label": _item_label(slot, index), "slot": slot, "backup": index})
	for picker in [_cmp_a, _cmp_b]:
		(picker as OptionButton).clear()
		for i in _cmp_items.size():
			var entry: Dictionary = _cmp_items[i]
			(picker as OptionButton).add_item(str(entry["label"]), i)
	# Default: the selected item as A, the next item as B.
	var a_index := 0
	for i in _cmp_items.size():
		var entry: Dictionary = _cmp_items[i]
		if int(entry["slot"]) == _selected_slot and int(entry["backup"]) == _selected_backup:
			a_index = i
			break
	# Avoid OptionButton.select(0) when the picker is empty (Godot emits an index error).
	if _cmp_items.size() > 0:
		_cmp_a.select(mini(a_index, _cmp_items.size() - 1))
		_cmp_b.select(mini(a_index + 1, _cmp_items.size() - 1))
		var index_a := _cmp_index_of(keep_a)
		var index_b := _cmp_index_of(keep_b)
		if index_a >= 0:
			_cmp_a.select(index_a)
		if index_b >= 0:
			_cmp_b.select(index_b)
	_cmp_a.disabled = _cmp_items.is_empty()
	_cmp_b.disabled = _cmp_items.is_empty()


func _cmp_index_of(entry: Dictionary) -> int:
	if entry.is_empty():
		return -1
	for i in _cmp_items.size():
		var candidate: Dictionary = _cmp_items[i]
		if int(candidate["slot"]) == int(entry["slot"]) and int(candidate["backup"]) == int(entry["backup"]):
			return i
	return -1


func _cmp_entry(index: int) -> Dictionary:
	if index < 0 or index >= _cmp_items.size():
		return {}
	return _cmp_items[index]


func _run_comparison() -> void:
	if _cmp_tree == null:
		return
	if _cmp_items.size() < 2:
		_cmp_tree.clear()
		_cmp_cache = {}
		_set_cmp_summary("At least two save or backup entries are needed to compare.")
		return
	var a := _cmp_entry(_cmp_a.selected)
	var b := _cmp_entry(_cmp_b.selected)
	_cmp_tree.clear()
	_cmp_cache = {}
	_cmp_summary.remove_theme_color_override("font_color")
	if a.is_empty() or b.is_empty():
		_set_cmp_summary("Choose two items to compare.")
		return
	if int(a["slot"]) == int(b["slot"]) and int(a["backup"]) == int(b["backup"]):
		_set_cmp_summary("Pick two different items.")
		return
	# "readonly": both files are verified first and never rewritten by this read.
	var ra := _read_item(int(a["slot"]), int(a["backup"]), "readonly")
	var rb := _read_item(int(b["slot"]), int(b["backup"]), "readonly")
	if not bool(ra["ok"]) or not bool(rb["ok"]):
		var bad := PackedStringArray()
		if not bool(ra["ok"]):
			bad.append(str(a["label"]) + " (" + str(ra["status"]).to_lower() + ")")
		if not bool(rb["ok"]):
			bad.append(str(b["label"]) + " (" + str(rb["status"]).to_lower() + ")")
		_set_cmp_summary("Cannot compare: " + ", ".join(bad) + ". Nothing was shown, because a partial decode would be misleading.")
		return
	var diff := SaveDiff.compare(ra["data"], rb["data"], {"max_rows": CMP_NODE_LIMIT})
	_cmp_cache = {"diff": diff, "a": a, "b": b}
	_render_comparison()


func _on_cmp_hide_unchanged(_pressed: bool) -> void:
	if _cmp_cache.is_empty():
		return
	_render_comparison()


func _render_comparison() -> void:
	if _cmp_cache.is_empty():
		return
	var diff: Dictionary = _cmp_cache["diff"]
	var a: Dictionary = _cmp_cache["a"]
	var b: Dictionary = _cmp_cache["b"]
	_cmp_tree.clear()
	_cmp_tree.set_column_title(2, _short_label(int(a["slot"]), int(a["backup"])))
	_cmp_tree.set_column_title(3, _short_label(int(b["slot"]), int(b["backup"])))
	_cmp_tree.set_column_title_tooltip_text(2, str(a["label"]))
	_cmp_tree.set_column_title_tooltip_text(3, str(b["label"]))
	var counts: Dictionary = diff["counts"]
	var summary := "%d added · %d removed · %d changed · %d unchanged" % [
		int(counts["added"]), int(counts["removed"]), int(counts["changed"]), int(counts["unchanged"])]
	var incomplete := bool(diff["truncated"])
	if incomplete:
		# Never claim "identical" (or trust the counters as final) for a cut-short run.
		summary = "INCOMPLETE: stopped at the %d-row limit; the rest was not compared. Found so far: %s" % [CMP_NODE_LIMIT, summary]
	elif bool(diff["identical"]):
		summary = "No differences: both saves decode to the same data."
	_set_cmp_summary("%s → %s: %s" % [str(a["label"]), str(b["label"]), summary])
	if incomplete:
		_cmp_summary.add_theme_color_override("font_color", Color(0.95, 0.8, 0.35))
	else:
		_cmp_summary.remove_theme_color_override("font_color")

	var root := _cmp_tree.create_item()
	var hide_unchanged := _cmp_unchanged != null and _cmp_unchanged.button_pressed
	var parents := {"": root}
	for row in diff["rows"]:
		var r: Dictionary = row
		var kind := int(r["kind"])
		var is_container := bool(r["container"])
		# Anything unchanged is hidden while the toggle is on: leaves, empty {} / [] and whole
		# unchanged branches. A container on the path to a difference is CHANGED (never
		# UNCHANGED), so the hierarchy still reads as a path.
		if hide_unchanged and kind == SaveDiff.Kind.UNCHANGED:
			continue
		var path := str(r["path"])
		var parent_path := path.get_base_dir() if path.find("/") >= 0 else ""
		var parent: TreeItem = parents.get(parent_path, root)
		var item := _cmp_tree.create_item(parent)
		parents[path] = item
		var name := str(r["name"])
		if path == "":
			name = "%s ↔ %s" % [str(a["label"]), str(b["label"])]
		item.set_text(0, name)
		var shown: Variant = r["left"] if r["right"] == null else r["right"]
		item.set_icon(0, _icon_any(["Folder"]) if path == "" else _type_icon(typeof(shown)))
		if path == "" or typeof(shown) == TYPE_DICTIONARY:
			item.set_icon_modulate(0, _folder_color())
		item.set_text(1, SaveDiff.kind_label(kind))
		item.set_text(2, _side_text(r, "left", is_container))
		item.set_text(3, _side_text(r, "right", is_container))
		var color := _kind_color(kind)
		for col in 4:
			item.set_custom_color(col, color)
		item.set_tooltip_text(0, path if path != "" else "(root)")
		item.set_tooltip_text(2, _side_tooltip(r, "left"))
		item.set_tooltip_text(3, _side_tooltip(r, "right"))
		item.collapsed = int(r["depth"]) >= 1
	if _cmp_tree.get_root() != null and _cmp_tree.get_root().get_child_count() == 0:
		var only := _cmp_tree.create_item(root)
		only.set_text(0, "No visible rows.")
		only.set_custom_color(0, Color(1, 1, 1, 0.5))


func _side_text(row: Dictionary, side: String, is_container: bool) -> String:
	var value: Variant = row[side]
	var kind := int(row["kind"])
	if value == null:
		var missing := "-"
		if kind == SaveDiff.Kind.ADDED and side == "left":
			return "-"
		if kind == SaveDiff.Kind.REMOVED and side == "right":
			return "-"
		return missing
	if is_container:
		var label := ""
		match typeof(value):
			TYPE_DICTIONARY:
				label = "{%d}" % (value as Dictionary).size()
			TYPE_ARRAY:
				label = "[%d]" % (value as Array).size()
			_:
				label = _cell_value(value, 80)
		return label
	return _cell_value(value, 80)


func _side_tooltip(row: Dictionary, side: String) -> String:
	var value: Variant = row[side]
	if value == null:
		return "not present on this side"
	return "%s: %s" % [type_string(typeof(value)), SaveDiff.format_value(value, 0)]


func _kind_color(kind: int) -> Color:
	match kind:
		SaveDiff.Kind.ADDED:
			return Color(0.5, 0.85, 0.5)
		SaveDiff.Kind.REMOVED:
			return Color(0.95, 0.5, 0.45)
		SaveDiff.Kind.CHANGED:
			return Color(0.95, 0.8, 0.35)
		_:
			return Color(1, 1, 1, 0.6)


# ============================ SUMMARY + ACTIONS ============================

## Global statistics only: the status bar carries what the tree and the editor do
## not already say, so nothing is repeated three times.
func _refresh_save_summary() -> void:
	if _stat_labels.is_empty():
		return
	var bytes_total := 0
	var last_time := 0
	var active_path := _normalized_directory(_active_save_directory())
	var default_path := _normalized_directory(DEFAULT_PROFILE_DIR)
	for directory_path in _save_directories():
		var dir := DirAccess.open(directory_path)
		if dir != null: dir.include_hidden = true  # leading-dot save templates too
		if dir == null:
			continue
		for filename in dir.get_files():
			if directory_path == default_path and active_path != default_path \
				and filename.begins_with("slot_"):
				continue
			if not (filename.begins_with("slot_") or filename.begins_with("global")):
				continue
			if filename.ends_with(".tmp") or filename.ends_with(".sha256") or filename.ends_with(".txn"):
				continue
			var path := directory_path.path_join(filename)
			var size := _size_of(path)
			if size > 0:
				bytes_total += size
			if filename.begins_with("slot_") and filename.ends_with(".sav"):
				var slot_id := int(filename.trim_prefix("slot_").trim_suffix(".sav"))
				if slot_id > 0:
					var modified := int(FileAccess.get_modified_time(path))
					if modified > last_time:
						last_time = modified
	_set_stat("storage", String.humanize_size(bytes_total))
	if last_time > 0:
		_set_stat("last", _compact_time(last_time), _full_time(last_time))
	else:
		_set_stat("last", "none yet")


## "26/11 14:05": day/month and hour:minute in local time. The tooltip has the full date.
func _local_time_dict(unix: int) -> Dictionary:
	return PanelFormat.local_time_dict(unix)


func _compact_time(unix: int) -> String:
	return PanelFormat.compact_time(unix)


func _full_time(unix: int) -> String:
	return PanelFormat.full_time(unix)


func _set_stat(key: String, text: String, tooltip := "") -> void:
	if _stat_labels.has(key):
		var label := _stat_labels[key] as Label
		var changed := label.text != text
		label.text = text
		label.tooltip_text = tooltip if tooltip != "" else text
		if changed:
			_queue_status_fit()


func _clear_selection() -> void:
	_selected_slot = -1
	_selected_backup = 0
	_pending_data = {}
	_pending_changes = false
	_set_stat("selection", "-")
	_set_stat("size", "-")
	_selected_data = {}
	if _save_tree != null:
		_save_tree.deselect_all()
	if _data_tree != null:
		_data_tree.clear()
	_update_pending_bar()
	_set_stat("selection", "-")
	_refresh_selection_footer()


# ============================ EXISTING ACTIONS ============================


func _restore_backup() -> void:
	if _selected_slot < 1:
		_say("Pick a slot first (shared data has no backups).")
		return
	if _selected_backup < 1:
		_say("Select the backup you want to restore in the explorer first.")
		return
	_restore_dialog.popup_centered()


func _confirm_restore_backup() -> void:
	if _refuse_while_game_running("restoring a backup"):
		return
	if _pending_changes:
		# The pending edits stayed armed against the restored
		# file; the next Apply overwrote the restore.
		_say("Apply or cancel the pending edits before restoring a backup. Your edits were kept.")
		return
	if _selected_slot < 1 or _selected_backup < 1:
		return
	var err: Error = _editor_storage().restore_backup(_selected_slot, _selected_backup)
	_say("Backup restored." if err == OK else "Backup restore failed (%d)." % err)
	_refresh_slots()
	_refresh_save_summary()


## The ONLY place that runs crash recovery on purpose. Re-reads the
## selected save with recovery enabled, then
## shows the result. Viewing a save never does this. Returns true
## when the save reads cleanly afterwards.
func _repair_selected_save() -> bool:
	if _refuse_while_game_running("repairing a save file"):
		return false
	if _pending_changes:
		# Repair replaced the pending edits with the repaired
		# data and cleared the flag — the edits vanished silently.
		_say("Apply or cancel the pending edits before repairing. Your edits were kept.")
		return false
	if _selected_slot < 0 or _selected_backup > 0:
		_say("Select a current save first (backups are read-only).")
		return false
	var read := _read_item(_selected_slot, 0, "inspect")
	if not bool(read.get("ok", false)):
		_say("Repair did not produce a readable save. The file was left as it was.")
		return false
	_selected_data = read["data"]
	_pending_data = (read["data"] as Dictionary).duplicate(true)
	_pending_changes = false
	_show_selected(read)
	_refresh_save_summary()
	_say("Repair finished: the save now reads as '%s'." % str(read["status"]))
	return true


func _on_delete_all_confirmed() -> void:
	if _refuse_while_game_running("deleting all saves"):
		return
	# Exact file names only (storage enumeration for every slot number a
	# test run could plausibly have used, custom templates included) —
	# never a prefix sweep, which deleted unrelated slot_*/global* files
	# and missed custom-named saves entirely.
	var names := {}
	for slot in range(0, 513):
		for f in _slot_delete_files(slot):
			names[str(f)] = true
	# Slot ids are unbounded: a slot past 512 survived delete-all
	# while the panel reported a clean sweep. Discover the ids
	# actually on disk (default naming) and include them.
	for directory_path in _save_directories():
		var scan := DirAccess.open(directory_path)
		if scan == null:
			continue
		scan.include_hidden = true
		for f in scan.get_files():
			if f.begins_with("slot_"):
				var digits := f.substr(5).split(".")[0]
				if digits.is_valid_int() and int(digits) > 512:
					for extra in _slot_delete_files(int(digits)):
						names[str(extra)] = true
	var removed := 0
	var failed := 0
	var active_path := _normalized_directory(_active_save_directory())
	var default_path := _normalized_directory(DEFAULT_PROFILE_DIR)
	for directory_path in _save_directories():
		var dir := DirAccess.open(directory_path)
		if dir != null: dir.include_hidden = true  # leading-dot save templates too
		if dir == null:
			continue
		for f in dir.get_files():
			if not names.has(f):
				continue
			# Slot files in the default root belong to the default
			# profile; when another profile is active only the shared
			# data (slot 0) is removed from there.
			if directory_path == default_path and active_path != default_path \
					and not f.begins_with("global"):
				continue
			if dir.remove(f) == OK:
				removed += 1
			else:
				failed += 1
	# The trash is part of the active profile's saves: leaving it
	# meant "deleted" saves stayed restorable after delete-all.
	var trash_store = _editor_storage(false)
	var trash_count: int = trash_store.list_trash().size()
	if trash_count > 0:
		if trash_store.clear_trash() == OK:
			removed += trash_count
		else:
			failed += 1
	# A partial delete-all reported a clean "Deleted N files." —
	# say what actually remains so it can be retried.
	_say("Deleted %d files." % removed if failed == 0 else "Deleted %d files, but %d could not be deleted — some saves remain. Check the saves folder and try again." % [removed, failed])
	_clear_selection()
	_refresh_slots()
	_refresh_save_summary()


func _ask_delete() -> void:
	if _selected_slot >= 0:
		_delete_dialog.dialog_text = ("Delete shared data for all slots? This cannot be undone." \
			if _selected_slot == 0 else "Delete Slot %d? This cannot be undone." % _selected_slot)
		_delete_dialog.popup_centered()


## Every file name that belongs to a slot (save, backups, delta,
## thumbnails, sidecars), using storage's own enumeration and the live
## custom name templates when a game is running.
func _slot_delete_files(slot: int) -> Array:
	var files: Array = []
	if slot > 0:
		var store = _editor_storage(false)
		var manager = Util.manager(self) if is_inside_tree() else null
		if manager != null and manager.get("storage") != null:
			var live = manager.get("storage")
			if live.get("slot_name_template") != null:
				store.slot_name_template = str(live.get("slot_name_template"))
			if live.get("thumb_name_template") != null:
				store.thumb_name_template = str(live.get("thumb_name_template"))
		files = store.slot_file_names(slot)
		if store.slot_name(slot) != "slot_%d.sav" % slot:
			var legacy = _editor_storage(false)
			files.append_array(legacy.slot_file_names(slot))
	else:
		# The hand list this replaced left backup checksums,
		# key-migration stages and rotation/cloud leftovers
		# behind a reported delete. One enumeration source.
		var global_store = _editor_storage(false)
		global_store.set_dir(_directory_for_slot(0))
		files = global_store.all_companion_paths(_slot_file(0))
	return files


func _on_delete_confirmed() -> void:
	if _refuse_while_game_running("deleting a save"):
		return
	if _selected_slot < 0:
		return
	var dir := DirAccess.open(_directory_for_slot(_selected_slot))
	var failed := 0
	if dir != null:
		var files: Array = _slot_delete_files(_selected_slot)
		for f in files:
			var name := str(f)
			if dir.file_exists(name) or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir.get_current_dir().path_join(name))):
				if dir.remove(name) != OK:
					failed += 1
		for f in files:
			var name := str(f)
			if dir.file_exists(name) or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir.get_current_dir().path_join(name))):
				failed += 1
	else:
		failed = 1
	_say("Deleted." if failed == 0 else "Could not delete everything — some files remain. Check the saves folder and try again.")
	_clear_selection()
	_refresh_slots()
	_refresh_save_summary()
