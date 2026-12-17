@tool
extends RefCounted
## Project > Tools > Savestead: small developer actions that do not belong in Project Settings
## (Godot cannot put buttons there). Nothing here runs by itself; every item is a click.

const Keys = preload("res://addons/save_slots/editor/save_keys.gd")
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
const Check = preload("res://addons/save_slots/editor/save_check.gd")
const UuidTool = preload("res://addons/save_slots/editor/save_uuid_tool.gd")
const SaveWizard = preload("res://addons/save_slots/editor/save_wizard.gd")

const ID_COLLECT_FLAGS := 0
const ID_SCAN_UUIDS := 1
const ID_STEAM := 2
const ID_KEYS := 3
const ID_GENERATE_UUIDS := 4
const ID_WIZARD := 5
const ID_KEYS_BACKUP := 6
const ID_KEYS_EXPORT := 7
const ID_KEYS_ROTATE := 8
const ID_KEYS_RESTORE := 9
const ID_DOCS := 10
const ID_SETTINGS_GUIDE := 11


static func fill(menu: PopupMenu) -> void:
	menu.add_item("Setup Wizard...", ID_WIZARD)
	menu.add_item("Documentation (online)", ID_DOCS)
	menu.add_item("What each setting does...", ID_SETTINGS_GUIDE)
	menu.add_separator()
	menu.add_item("Collect flag names from my scenes", ID_COLLECT_FLAGS)
	menu.add_item("Scan UUIDs (report only)", ID_SCAN_UUIDS)
	menu.add_item("Generate missing UUIDs", ID_GENERATE_UUIDS)
	menu.add_item("Steam Auto-Cloud values...", ID_STEAM)
	menu.add_separator()
	menu.add_item("Create protection keys", ID_KEYS)
	# key backup / export / rotation. Losing the keys
	# invalidates every existing player save, so the menu now offers the
	# whole lifecycle, not just creation — see Keys.backup_keys /
	# export_keys / rotate_keys / restore_keys in save_keys.gd and the
	# "Protection keys" section of the README for the recovery path.
	menu.add_item("Back up protection keys...", ID_KEYS_BACKUP)
	menu.add_item("Export protection keys...", ID_KEYS_EXPORT)
	menu.add_item("Rotate protection keys...", ID_KEYS_ROTATE)
	menu.add_item("Restore protection keys from backup...", ID_KEYS_RESTORE)


static func run(id: int) -> void:
	# Creating / rotating / restoring protection keys rewrites every
	# save file and project.godot from the EDITOR process. A game
	# running from this editor is another process and keeps the old
	# keys in memory (the live-manager refresh cannot reach it), so
	# its next autosave would write an old-key save over the migrated
	# file — unreadable under the new keys on the next launch.
	if id in [ID_KEYS, ID_KEYS_ROTATE, ID_KEYS_RESTORE] \
			and Engine.is_editor_hint() and Engine.has_singleton("EditorInterface") \
			and EditorInterface.is_playing_scene():
		_show("Protection keys", "Stop the game first: changing protection keys while it runs would leave the running game writing saves under the old keys, over the migrated files. Stop the game, then run this again.")
		return
	match id:
		ID_WIZARD: SaveWizard.open_wizard()
		ID_DOCS: OS.shell_open(Cfg.DOCS_URL)
		ID_SETTINGS_GUIDE: _show("What each setting does", Cfg.settings_guide_text())
		ID_COLLECT_FLAGS: _show("Collect flag names", _collect_flags())
		ID_SCAN_UUIDS: _show("Scan UUIDs", _uuid_report_text(UuidTool.new().scan()))
		ID_GENERATE_UUIDS: _show("Generate missing UUIDs", _generate_uuids())
		ID_STEAM: _show("Steam Auto-Cloud values", _steam_text())
		ID_KEYS: _show("Protection keys", _create_keys())
		ID_KEYS_BACKUP: _pick_file("Back up protection keys", Keys.DEFAULT_KEY_BACKUP_PATH, "*.json ; Savestead key backup", _backup_keys_at)
		ID_KEYS_EXPORT: _pick_file("Export protection keys", Keys.DEFAULT_KEY_EXPORT_PATH, "*.txt ; Savestead key export", _export_keys_at)
		ID_KEYS_ROTATE: _confirm("Rotate protection keys", _rotate_warning_text(), _do_rotate_keys)
		ID_KEYS_RESTORE: _pick_file("Restore protection keys from backup", Keys.DEFAULT_KEY_BACKUP_PATH, "*.json ; Savestead key backup", _restore_keys_at, FileDialog.FILE_MODE_OPEN_FILE)


static func _show(title: String, text: String) -> void:
	var dialog := AcceptDialog.new()
	dialog.title = title
	dialog.dialog_text = text
	dialog.dialog_autowrap = true
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	EditorInterface.get_base_control().add_child(dialog)
	var scale := EditorInterface.get_editor_scale()
	dialog.popup_centered(Vector2i(int(560 * scale), 0))


static func _collect_flags() -> String:
	var checker := Check.new()
	var found := checker.collect_flags()
	var current := PackedStringArray(Cfg.get_value("declared_flags", PackedStringArray()))
	var added := 0
	for f in found:
		if not current.has(str(f)):
			current.append(str(f))
			added += 1
	current.sort()
	ProjectSettings.set_setting(Cfg.path("declared_flags"), current)
	var err := ProjectSettings.save()
	if err != OK:
		return "Found %d new flag name(s) but the project settings could not be saved (error %d)." % [added, err]
	return "%d flag name(s) added to 'declared_flags' in Project Settings > General > Savestead.\nFlags you only use in code must be added by hand." % added


static func _uuid_report_text(report: Dictionary) -> String:
	var lines: PackedStringArray = [UuidTool.describe(report)]
	for d in report["duplicates"]:
		var places := PackedStringArray()
		for pl in (d as Dictionary)["places"]:
			places.append("%s:%s" % [str((pl as Dictionary)["scene"]).get_file(), str((pl as Dictionary)["path"])])
		lines.append("Duplicate %s (%s): %s" % [str((d as Dictionary)["uuid"]).substr(0, 8), str((d as Dictionary)["kind"]), ", ".join(places)])
	for inv in report["invalid"]:
		lines.append("Invalid UUID '%s' at %s:%s (not changed)" % [str((inv as Dictionary)["uuid"]), str((inv as Dictionary)["scene"]).get_file(), str((inv as Dictionary)["path"])])
	return "\n".join(lines)


static func _generate_uuids() -> String:
	var tool := UuidTool.new()
	var report := tool.scan()
	var result := tool.apply(report, false)
	var text := "%d UUID(s) written in %d scene(s). Scenes were backed up first; existing UUIDs were not changed." % [int(result["uuids_created"]), (result["written"] as Array).size()]
	if not (result["skipped_open"] as Array).is_empty():
		text += "\nNot done yet: these scenes were open in the editor, so they were skipped — save and close them, then run Generate missing UUIDs again: " + ", ".join(PackedStringArray(result["skipped_open"]))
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
	for warning in result.get("warnings", []):
		if not (report.get("warnings", []) as Array).has(warning):
			text += "\nApply warning: " + str(warning)
	for stale_scene in result.get("stale", []):
		text += "\nNot modified (changed since scan): " + str(stale_scene)
	return text


static func _steam_text() -> String:
	var project_name := str(ProjectSettings.get_setting("application/config/name", "YourGame"))
	var folder := "Godot/app_userdata/" + project_name
	if bool(ProjectSettings.get_setting("application/config/use_custom_user_dir", false)):
		folder = str(ProjectSettings.get_setting("application/config/custom_user_dir_name", project_name))
	var t := "Savestead Lite saves on this computer only (the built-in Steam bridge is a Full-edition feature). Steam itself can still sync the local save files with Steam Auto-Cloud (no code, Steamworks only) — add these Auto-Cloud rules in Steamworks:

"
	t += "Windows\n  Root: WinAppDataRoaming\n  Subdirectory: %s/saves\n\n" % folder
	t += "Linux / Steam Deck\n  Root: LinuxXdgDataHome\n  Subdirectory: godot/app_userdata/%s/saves\n\n" % project_name
	t += "macOS\n  Root: MacAppSupport\n  Subdirectory: %s/saves\n\n" % folder
	t += "File patterns (add one rule each, and enable Recursive so the profile folders under saves/profiles/ are included):\n  slot_*.sav\n  slot_*.png   (thumbnails, optional)\n  global.sav\n  profiles.json   (the profile list)\n\n"
	t += "Every profile keeps its saves in saves/profiles/<id>/ (the default profile is saves/profiles/default/), so without Recursive only the profile list would sync.\n"
	t += "Do not sync *.tmp or the .bak backups.\n\nTip: Project Settings > Application > Config > Use Custom User Dir gives a cleaner folder name.\n"
	t += "The field names above can change: compare with Valve's Steam Auto-Cloud documentation."
	return t


static func _create_keys() -> String:
	var result := Keys.ensure_keys(true, true, true)
	if bool(result.get("created", false)):
		return "Protection keys created. Existing test saves were converted (any that could not be verified were moved to saves/_unverified_*)."
	var reason := str(result.get("reason", ""))
	if reason == "keys already exist":
		return "The keys already exist. Nothing was changed."
	if reason == "protection is off":
		return "Protection is off (encrypt_saves and sign_saves are both off), so no keys are needed."
	return "Keys were not created: %s" % reason


## key backup / export / restore / rotate menu actions.
## _pick_file opens a FileDialog (default path inside user://) and hands
## the chosen path to the worker; _confirm shows the rotation warning
## and only runs on an explicit OK. Every worker returns a one-line
## result for the AcceptDialog — nothing here writes silently.
## Restore passes FILE_MODE_OPEN_FILE: a save-mode dialog would ask
## whether to overwrite the very backup being restored.

static func _pick_file(title: String, default_path: String, file_filter: String, worker: Callable, mode: FileDialog.FileMode = FileDialog.FILE_MODE_SAVE_FILE) -> void:
	var dialog := FileDialog.new()
	dialog.title = title
	dialog.file_mode = mode
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.add_filter(file_filter)
	dialog.current_path = ProjectSettings.globalize_path(default_path)
	dialog.file_selected.connect(func(path: String) -> void: _show(title, str(worker.call(path))))
	dialog.canceled.connect(dialog.queue_free)
	EditorInterface.get_base_control().add_child(dialog)
	# A real height: popup_centered with height 0 collapses the dialog to
	# ~136 px, leaving no usable file list — harmless in save mode (Save
	# is always enabled) but fatal in open mode, where Open needs a file
	# selected from that list.
	var scale := EditorInterface.get_editor_scale()
	dialog.popup_centered(Vector2i(int(640 * scale), int(420 * scale)))


static func _confirm(title: String, text: String, worker: Callable) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.title = title
	dialog.dialog_text = text
	dialog.dialog_autowrap = true
	dialog.confirmed.connect(func() -> void: _show(title, str(worker.call())))
	dialog.canceled.connect(dialog.queue_free)
	EditorInterface.get_base_control().add_child(dialog)
	dialog.popup_centered(Vector2i(int(560 * EditorInterface.get_editor_scale()), 0))


static func _backup_keys_at(path: String) -> String:
	var result := Keys.backup_keys(path)
	if bool(result.get("ok", false)):
		return "Keys backed up to %s.\nKeep that file somewhere safe (password manager, encrypted drive) — it holds the keys in plaintext, like project.godot does. Restore it with 'Restore protection keys from backup...'." % str(result.get("path", path))
	return "Backup failed: %s" % str(result.get("error", "unknown error"))


static func _export_keys_at(path: String) -> String:
	var result := Keys.export_keys(path)
	if bool(result.get("ok", false)):
		return "Keys exported to %s.\nKeep that file somewhere safe (password manager, encrypted drive) — it holds the keys in plaintext. It is a human-readable copy; the JSON backup is the one 'Restore protection keys from backup...' reads." % str(result.get("path", path))
	return "Export failed: %s" % str(result.get("error", "unknown error"))


static func _restore_keys_at(path: String) -> String:
	var result := Keys.restore_keys(path, true)
	if bool(result.get("ok", false)):
		return "Keys restored from %s.\nSaves written under those keys open again — no migration was needed. If the project already had different keys, the old saves under those keys no longer open; rotate them back or restore the other backup." % path
	return "Restore failed: %s\nNothing was changed." % str(result.get("error", "unknown error"))


static func _rotate_warning_text() -> String:
	var state: Dictionary = Keys.describe_key_state()
	var saves := int(state.get("saves", 0))
	var text := "Rotate the protection keys?\n\n"
	text += "New keys are generated and EVERY save is re-encrypted and re-signed with them (staged and verified first — any failure restores the originals and keeps the old keys).\n\n"
	if saves > 0:
		text += "%d save file(s) will be migrated.\n\n" % saves
	else:
		text += "There are no saves to migrate yet.\n\n"
	text += "After rotation, saves written under the OLD keys no longer open. Back up the old keys first if you still need them (Back up protection keys...).\n\n"
	text += "Stop any running game first — it keeps the old keys in memory and cannot switch mid-run."
	return text


static func _do_rotate_keys() -> String:
	var result := Keys.rotate_keys(true)
	if bool(result.get("ok", false)):
		var converted := int(result.get("converted", 0))
		var migrated := "1 save migrated to the new keys and verified." if converted == 1 else "%d saves migrated to the new keys and verified." % converted
		return "Keys rotated. %s\nOld saves under the previous keys no longer open — keep the old backup if you need them.\nStart the game again to play under the new keys." % migrated
	return "Rotation failed: %s\nNothing was changed — the old keys are still in place and every save still opens under them." % str(result.get("error", "unknown error"))

