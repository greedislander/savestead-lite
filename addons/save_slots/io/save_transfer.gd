extends RefCounted
## Savestead Lite stub: .ssave transfer (export / import) is a
## Full-edition feature. No envelope packing, unpacking or install
## implementation ships in Lite; both entry points refuse before
## touching any file. The small atomic-write helper below is generic
## file IO kept for the editor panel's diagnostic JSON report.

const MAX_TRANSFER_BYTES := 96 * 1024 * 1024
const Util = preload("res://addons/save_slots/save_util.gd")


static func export_slot(_slot: int, _data: Dictionary, _provider, _provider_id: String, _target_path: String, _password: String, _integrity_key: String, _protected: bool, _overwrite := false, _allow_share_scratch := false) -> Error:
	push_error("Savestead Lite: .ssave export is a Full-edition feature.")
	return ERR_UNAUTHORIZED


static func import_slot(_source_path: String, _target_slot: int, _target_path: String, _destination_storage, _providers, _password: String, _integrity_key: String, _allow_overwrite := false, _game_validator = null) -> Error:
	push_error("Savestead Lite: .ssave import is a Full-edition feature.")
	return ERR_UNAUTHORIZED


## Generic atomic write (tmp + rename), used by the panel's diagnostic
## report. Refuses to overwrite unless asked; never follows a symlink
## at the target.
static func _atomic_write(path: String, bytes: PackedByteArray, overwrite: bool) -> Error:
	if Util.existing_nonfile_entry(path):
		return ERR_FILE_BAD_PATH
	if Util.existing_entry(path) and not overwrite:
		return ERR_ALREADY_EXISTS
	var dir := path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		var mk := DirAccess.make_dir_recursive_absolute(dir)
		if mk != OK:
			return mk
	var d := DirAccess.open(dir if dir != "" else "user://")
	if d != null and d.is_link(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var tmp := path + ".tmp"
	if FileAccess.file_exists(tmp) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(tmp)):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_buffer(bytes)
	f.close()
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path))
	if err != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return err
	# Verified: the installed file holds exactly these bytes.
	var check := FileAccess.open(path, FileAccess.READ)
	var verified := check != null and check.get_buffer(check.get_length()) == bytes
	if check != null:
		check.close()
	return OK if verified else ERR_FILE_CORRUPT
