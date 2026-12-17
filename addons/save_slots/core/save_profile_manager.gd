@tool
extends RefCounted
## SaveProfileManager - player profiles: create / delete / rename / activate.
## The list is stored in <saves root>/profiles.json (plain JSON - names only,
## not save data, so it needs no encryption). It is the one file that
## stays in the saves root by design: it is the index OF the profiles,
## so it cannot live inside one of them. Every profile's saves —
## the default profile's included — live in <saves root>profiles/<id>/.
##
## The manager (SaveManager) calls these and emits the events.
##
## To change where the profile list is stored: set_root_dir() (the saves root
## moves profiles.json, the default profile folder and every profile folder
## with it). PROFILES_PATH below is only the default location.

const SaveProfile = preload("res://addons/save_slots/core/save_profile.gd")

const PROFILES_PATH := "user://saves/profiles.json"

var _profiles := {}  # id -> SaveProfile
var _active_id := SaveProfile.DEFAULT_ID
var _logger = null
## The saves root in force (default "user://saves/"). set_root_dir() moves it.
var _root_dir := "user://saves/"
## Where the profile list lives under the current root.
var _profiles_path := PROFILES_PATH


func _init(logger = null) -> void:
	_logger = logger
	_load_profiles()


## Read the list from disk (or start with just the default). Called automatically in _init.
func _load_profiles() -> void:
	# Adopt a pre-profiles tree in place before anything reads it:
	# legacy root saves move into profiles/default/ (lossless, see
	# migrate_legacy_root). A fresh tree has nothing to move.
	migrate_legacy_root(_root_dir)
	# Lite build: exactly one profile (the default) exists in code.
	# A profiles.json left by the Full edition is never read here.
	_profiles = {SaveProfile.DEFAULT_ID: SaveProfile.default_profile()}
	_active_id = SaveProfile.DEFAULT_ID




## Write the list (tmp + rename: a power cut never leaves a corrupt file).
func save() -> bool:
	return true  # Lite: nothing to persist, the default profile is implicit


## Move the profile list (and every profile folder) under another saves root.
## The profile list is reloaded
## from the new location, so the active profile falls back to the default when
## the new root has no list yet. Returns false when the new root cannot be used.
func set_root_dir(new_root: String) -> bool:
	var root := new_root.strip_edges()
	# backslash traversal ("user://saves\\..\\x" on Windows) and
	# control characters slipped past the ".." check.
	if root == "" or root.length() > 1024 or root.contains("..") or root.contains("\\"):
		return false
	for i in root.length():
		if root.unicode_at(i) < 32:
			return false
	if not root.ends_with("/"):
		root += "/"
	if root == _root_dir:
		return true
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(root)) != OK:
		return false
	_root_dir = root
	_profiles_path = root + "profiles.json"
	SaveProfile.set_saves_root(root)
	_load_profiles()
	return true


func get_root_dir() -> String:
	return _root_dir

## Report of the most recent legacy-layout migration (see below):
## {"root": String, "moved": Array, "conflicts": Array}.
var last_legacy_migration := {}

static var _legacy_conflicts_logged := {}


## One-time, lossless move of the old flat layout into the default
## profile's folder. Older builds kept the default profile's saves
## directly in the saves root (slot_1.sav, global.sav, .trash/, ...);
## every profile — the default included — now lives in
## <root>profiles/<id>/. This runs whenever a profile manager loads a
## root (game start, editor panel, set_root_dir()) and for a
## player-chosen save folder before it is used, so an old tree is
## adopted in place instead of looking empty. It is idempotent: a
## tree already in the new layout has nothing to move.
##
## Safety rules: nothing is ever overwritten or deleted — a name that
## already exists in profiles/default/ (case-folded, so Windows/macOS
## aliases count) is archived inside profiles/default/.legacy_conflicts/
## and reported as a conflict, never left loose in the root; a
## symlinked profiles/, profiles/default/ or legacy .trash/ (etc.) is
## never entered or moved through; foreign files in the root
## (profiles.json, .install, notes, ...) are not touched. Only the
## default profile's own names move: slot_<n>.* (save, thumbnail,
## backups, delta, checksum and staging companions), global.sav.*,
## and the .trash/.cloud_tmp/.cloud_conflict folders. Saves written
## under a custom slot-name template or a custom global name are
## recognised by their save-shaped extension (.sav/.ssave and
## companions) and move in too; only a template with a foreign
## extension (hero_1.dat) is indistinguishable from a foreign file
## and stays untouched. Returns the report Dictionary.
func migrate_legacy_root(root_dir: String) -> Dictionary:
	var report := {"root": root_dir, "moved": [], "archived": [], "archive_dir": "", "conflicts": []}
	last_legacy_migration = report
	var root := root_dir.strip_edges()
	if root == "" or root.length() > 1024 or root.contains("..") or root.contains("\\"):
		return report
	for i in root.length():
		if root.unicode_at(i) < 32:
			return report
	if not root.ends_with("/"):
		root += "/"
	report["root"] = root
	# Never move saves under a game running from this editor: that
	# process may still hold the old paths. The game itself migrates
	# on its own start (is_editor_hint() is false there).
	if Engine.is_editor_hint() and Engine.has_singleton("EditorInterface"):
		var ei = Engine.get_singleton("EditorInterface")
		if ei != null and ei.has_method("is_playing_scene") and bool(ei.call("is_playing_scene")):
			return report
	var d := DirAccess.open(root)
	if d == null:
		return report
	d.include_hidden = true
	var legacy_files: Array = []
	for f in d.get_files():
		if _is_legacy_save_name(str(f)):
			legacy_files.append(str(f))
	var legacy_dirs: Array = []
	var blocked_dirs: Array = []
	for child in d.get_directories():
		if str(child).to_lower() in [".trash", ".cloud_tmp", ".cloud_conflict"]:
			legacy_dirs.append(str(child))
		elif _is_legacy_save_name(str(child)):
			blocked_dirs.append(str(child))
	if legacy_files.is_empty() and legacy_dirs.is_empty() and blocked_dirs.is_empty():
		return report
	var dest := root + "profiles/" + SaveProfile.DEFAULT_ID + "/"
	if _is_link(root + "profiles") or _is_link(dest.trim_suffix("/")):
		_legacy_conflict(report, root, "profiles/ is a link; legacy saves were left in the saves root")
		return report
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dest)) != OK \
			or not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dest)):
		_legacy_conflict(report, root, "profiles/default/ could not be created; legacy saves were left in the saves root")
		return report
	for child in blocked_dirs:
		# A folder squatting on a save name is still save-shaped data
		# in the root: archive it inside profiles/default/ whole
		# (a link is renamed as a link, never followed).
		if not _archive_legacy(report, dest, root + str(child), str(child)):
			_legacy_conflict(report, root, "'%s' in the saves root is a folder, not a save file, and could not be archived inside profiles/default/" % str(child))
	legacy_files.sort()
	for f in legacy_files:
		_migrate_legacy_entry(report, root, dest, str(f), str(f), dest)
	legacy_dirs.sort()
	for child in legacy_dirs:
		_migrate_legacy_dir(report, root, dest, str(child))
	if not (report["moved"] as Array).is_empty() or not (report["archived"] as Array).is_empty():
		_log_info("profiles", "moved %d legacy save entr%s from the saves root into profiles/default/ (%d conflicted entr%s archived inside profiles/default/.legacy_conflicts/, never left in the root)" % [(report["moved"] as Array).size(), "y" if (report["moved"] as Array).size() == 1 else "ies", (report["archived"] as Array).size(), "y" if (report["archived"] as Array).size() == 1 else "ies"])
	return report


## A default-profile save name from the flat layout: slot_<n> with any
## companion tail (slot_1.sav, slot_1.png, slot_1.sav.bak2,
## slot_1_thumb.png), or global.sav with any companion tail.
static func _is_legacy_save_name(fname: String) -> bool:
	var folded := fname.to_lower()
	if folded == "global.sav" or folded.begins_with("global.sav."):
		return true
	# A custom slot/global template still writes a save-shaped file
	# (hero_1.sav, hero_1.sav.bak, hero_1.ssave): it belongs inside
	# profiles/default/ too, never loose in the root. Foreign names
	# (notes.txt, hero_1.dat, settings.save) are not save-shaped.
	if folded.ends_with(".sav") or ".sav." in folded \
			or folded.ends_with(".ssave") or ".ssave." in folded:
		return true
	if not folded.begins_with("slot_"):
		return false
	var rest := folded.substr(5)
	var digits := 0
	while digits < rest.length() and rest.unicode_at(digits) >= 48 and rest.unicode_at(digits) <= 57:
		digits += 1
	if digits == 0:
		return false
	return digits == rest.length() or rest[digits] == "." or rest[digits] == "_"


## True when `dest_dir` already holds an entry whose name folds to
## `folded_name` (case and trailing dot/space aliases included).
static func _dest_has_folded(dest_dir: String, folded_name: String) -> bool:
	var dd := DirAccess.open(dest_dir)
	if dd == null:
		return true
	dd.include_hidden = true
	for entry in dd.get_files():
		if str(entry).to_lower().rstrip(". ") == folded_name:
			return true
	for entry in dd.get_directories():
		if str(entry).to_lower().rstrip(". ") == folded_name:
			return true
	return false


func _legacy_conflict(report: Dictionary, root: String, message: String) -> void:
	(report["conflicts"] as Array).append(message)
	var key := root + "|" + message
	if not _legacy_conflicts_logged.has(key):
		_legacy_conflicts_logged[key] = true
		_log_warn("profiles", message)


## Archive one conflicted legacy entry INSIDE profiles/default/
## (.legacy_conflicts/<stamp>/<label>), preserving its bytes and
## relative path. A conflict must never leave a save loose in the
## saves root next to the current copy inside profiles/ — that is
## exactly the duplicate the player sees. The archive folder is
## created once per migration run and recorded in the report.
## Renaming a link archives the link itself; it is never followed.
func _archive_legacy(report: Dictionary, dest: String, src_path: String, label: String) -> bool:
	var archive_dir := str(report.get("archive_dir", ""))
	if archive_dir == "":
		var stamp := "%d_%d" % [int(Time.get_unix_time_from_system()), randi() % 1000000]
		archive_dir = dest + ".legacy_conflicts/" + stamp + "/"
		var guard := 0
		while DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(archive_dir)) and guard < 16:
			guard += 1
			archive_dir = dest + ".legacy_conflicts/" + stamp + "_" + str(guard) + "/"
		if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(archive_dir)) != OK:
			return false
		report["archive_dir"] = archive_dir
	var target := archive_dir + label
	var parent := target.get_base_dir()
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(parent)) != OK:
		return false
	if _dest_has_folded(parent + "/", target.get_file().to_lower().rstrip(". ")):
		var n := 2
		while _dest_has_folded(parent + "/", (target.get_file() + "." + str(n)).to_lower()):
			n += 1
		target += "." + str(n)
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(src_path),
			ProjectSettings.globalize_path(target)) != OK:
		return false
	(report["archived"] as Array).append(label)
	return true


## Move one legacy file src_dir/name -> dest_dir/name, never
## overwriting: an existing (or case-aliased) destination name sends
## the legacy copy to the archive inside profiles/default/ instead
## of leaving a duplicate save in the saves root.
func _migrate_legacy_entry(report: Dictionary, src_dir: String, dest_dir: String, name: String, label: String, archive_dest := "") -> void:
	var dest := archive_dest if archive_dest != "" else dest_dir
	if _dest_has_folded(dest_dir, name.to_lower().rstrip(". ")):
		if _archive_legacy(report, dest, src_dir + name, label):
			_legacy_conflict(report, str(report["root"]), "'%s' already exists in profiles/default/; the legacy copy was archived inside profiles/default/.legacy_conflicts/ (not left in the saves root)" % label)
		else:
			_legacy_conflict(report, str(report["root"]), "'%s' already exists in profiles/default/ and the legacy copy could not be archived" % label)
		return
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(src_dir + name),
			ProjectSettings.globalize_path(dest_dir + name)) != OK:
		if _archive_legacy(report, dest, src_dir + name, label):
			_legacy_conflict(report, str(report["root"]), "'%s' could not be moved into profiles/default/; it was archived inside profiles/default/.legacy_conflicts/" % label)
		else:
			_legacy_conflict(report, str(report["root"]), "'%s' could not be moved into profiles/default/ or archived" % label)
		return
	(report["moved"] as Array).append(label)


## Move one legacy folder (.trash/.cloud_tmp/.cloud_conflict) into
## profiles/default/: whole when the destination folder does not
## exist yet, entry by entry (conflicts left behind) when it does.
func _migrate_legacy_dir(report: Dictionary, root: String, dest: String, child: String) -> void:
	var src := root + child + "/"
	var dst := dest + child.to_lower() + "/"
	if _is_link(src.trim_suffix("/")):
		# Archive the link itself inside profiles/default/; never
		# follow it, and never leave it sitting in the root.
		if not _archive_legacy(report, dest, src.trim_suffix("/"), child):
			_legacy_conflict(report, root, "'%s' in the saves root is a link and could not be archived inside profiles/default/" % child)
		return
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dst)):
		if _dest_has_folded(dest, child.to_lower()):
			if _archive_legacy(report, dest, src.trim_suffix("/"), child):
				_legacy_conflict(report, root, "'%s' already exists in profiles/default/; the legacy folder was archived inside profiles/default/.legacy_conflicts/" % child)
			else:
				_legacy_conflict(report, root, "'%s' already exists in profiles/default/ and the legacy folder could not be archived" % child)
			return
		if DirAccess.rename_absolute(ProjectSettings.globalize_path(src.trim_suffix("/")),
				ProjectSettings.globalize_path(dst.trim_suffix("/"))) != OK:
			if _archive_legacy(report, dest, src.trim_suffix("/"), child):
				_legacy_conflict(report, root, "'%s' could not be moved into profiles/default/; it was archived inside profiles/default/.legacy_conflicts/" % child)
			else:
				_legacy_conflict(report, root, "'%s' could not be moved into profiles/default/ or archived" % child)
			return
		(report["moved"] as Array).append(child + "/")
		return
	if _is_link(dst.trim_suffix("/")):
		if _archive_legacy(report, dest, src.trim_suffix("/"), child):
			_legacy_conflict(report, root, "'%s' in profiles/default/ is a link; the legacy folder was archived inside profiles/default/.legacy_conflicts/" % child.to_lower())
		else:
			_legacy_conflict(report, root, "'%s' in profiles/default/ is a link and the legacy folder could not be archived" % child.to_lower())
		return
	var sd := DirAccess.open(src)
	if sd == null:
		return
	sd.include_hidden = true
	var files: Array = []
	for f in sd.get_files():
		files.append(str(f))
	files.sort()
	for f in files:
		_migrate_legacy_entry(report, src, dst, str(f), child + "/" + str(f), dest)
	var subs: Array = []
	for sub in sd.get_directories():
		subs.append(str(sub))
	subs.sort()
	for sub in subs:
		if sd.is_link(str(sub)):
			if not _archive_legacy(report, dest, src + str(sub), child + "/" + str(sub)):
				_legacy_conflict(report, root, "'%s/%s' is a link and could not be archived inside profiles/default/" % [child, str(sub)])
			continue
		if _dest_has_folded(dst, str(sub).to_lower().rstrip(". ")):
			if _archive_legacy(report, dest, src + str(sub), child + "/" + str(sub)):
				_legacy_conflict(report, root, "'%s/%s' already exists in profiles/default/; the legacy copy was archived inside profiles/default/.legacy_conflicts/" % [child, str(sub)])
			else:
				_legacy_conflict(report, root, "'%s/%s' already exists in profiles/default/ and the legacy copy could not be archived" % [child, str(sub)])
			continue
		if DirAccess.rename_absolute(ProjectSettings.globalize_path(src + str(sub)),
				ProjectSettings.globalize_path(dst + str(sub))) != OK:
			if _archive_legacy(report, dest, src + str(sub), child + "/" + str(sub)):
				_legacy_conflict(report, root, "'%s/%s' could not be moved into profiles/default/; it was archived inside profiles/default/.legacy_conflicts/" % [child, str(sub)])
			else:
				_legacy_conflict(report, root, "'%s/%s' could not be moved into profiles/default/ or archived" % [child, str(sub)])
			continue
		(report["moved"] as Array).append(child + "/" + str(sub) + "/")
	# The legacy folder itself goes only once it is empty.
	var check := DirAccess.open(src)
	if check != null:
		check.include_hidden = true
		if check.get_files().is_empty() and check.get_directories().is_empty():
			DirAccess.remove_absolute(ProjectSettings.globalize_path(src.trim_suffix("/")))



## Path of the shared-data file: profiles/default/global.sav, the
## default profile's own file (Lite has no other profile).
func global_file_for(id: String) -> String:
	return folder_for(id) + SaveProfile.GLOBAL_NAME


func create_profile(display_name: String):
	_log_error("profile", "Savestead Lite: multiple profiles are a Full-edition feature.")
	return null


## Remove the profile from the list. With delete_files = true its save folder
## is deleted too; with false (the default) the files are kept.
## Use purge_profile_files() to delete them later. The default and
## the active profile can never be deleted. When the file purge fails, the list
## entry is already gone and false is returned (the files stay on disk).
func delete_profile(id: String, delete_files := false) -> bool:
	_log_error("profile", "Savestead Lite: multiple profiles are a Full-edition feature.")
	return false


## Delete the profile folder and all its files (a separate call so the player can confirm first).
func purge_profile_files(id: String) -> bool:
	_log_error("profile", "Savestead Lite: multiple profiles are a Full-edition feature.")
	return false






func rename_profile(id: String, new_name: String) -> bool:
	_log_error("profile", "Savestead Lite: profile renaming is a Full-edition feature.")
	return false


func list_profiles() -> Array:
	var out := (_profiles.values() as Array).duplicate()
	out.sort_custom(func(a, b) -> bool:
		if bool(a.is_default()) != bool(b.is_default()):
			return bool(a.is_default())
		return int(a.created_at) < int(b.created_at))
	return out


func has_profile(id: String) -> bool:
	return _profiles.has(id)


func get_profile(id: String):
	return _profiles.get(id, null)


func get_active_profile():
	return _profiles.get(_active_id, _profiles[SaveProfile.DEFAULT_ID])


func get_active_id() -> String:
	return _active_id


## Activate a profile: the manager calls this, then switches the storage folder and emits.
func set_active_id(id: String) -> bool:
	if id == SaveProfile.DEFAULT_ID:
		_active_id = id
		return true
	_log_error("profile", "Savestead Lite: multiple profiles are a Full-edition feature.")
	return false


func folder_for(id: String) -> String:
	# Lite's one profile is the default: profiles/default/ under the
	# current root, exactly where Full keeps it.
	return _root_dir + "profiles/" + SaveProfile.DEFAULT_ID + "/"


func _log_info(category: String, message: String) -> void:
	if _logger != null and _logger.has_method("info"):
		_logger.info(category, message)
	else:
		print("Savestead: " + message)


func _log_warn(category: String, message: String) -> void:
	if _logger != null and _logger.has_method("warn"):
		_logger.warn(category, message)
	else:
		push_warning("Savestead: " + message)


func _log_error(category: String, message: String) -> void:
	if _logger != null and _logger.has_method("error"):
		_logger.error(category, message)
	else:
		push_error("Savestead: " + message)


## True when `path` itself is a symlink (never follows it).
static func _is_link(path: String) -> bool:
	var d := DirAccess.open("user://")
	return d != null and d.is_link(path)


## Remove a planted symlink itself instead of writing through it.
static func _unlink_if_link(path: String) -> void:
	# Hard links alias like symlinks for a truncating WRITE
	# but is_link() cannot see them: unlink any plain file
	# sitting at this staging path, never write through it.
	if _is_link(path) or (FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
