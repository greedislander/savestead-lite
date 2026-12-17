class_name SSSaveShare
extends RefCounted
## In-game save export / import on top of the existing transfer
## envelope (`io/save_transfer.gd` — base64 + SHA-256, validated by the same
## `SaveValidator` a normal load uses).
##
## Two shapes, one implementation:
## - a `.ssave` FILE (written to `user://savestead_exports/`, or any folder
## the game passes), and
## - a ONE-LINE share CODE (the same envelope JSON, compacted, prefixed
## `SV2:`) the player can copy/paste — e.g. into chat — with no file at all.
##
## the protected manager API exists now, so this file
## DELEGATES to it whenever the running SaveManager offers it
## (export_slot_to_string / import_slot_from_string / export_slot_to_file /
## import_slot_from_file). Those calls protect the envelope with the game's
## own keys and use the `SV2:` prefix. The old unprotected `SV1:` path
## below is only the fallback for a manager that does not offer the API —
## and for importing SV1 codes, which the manager
## deliberately refuses. Both paths go through `SaveTransfer.export_slot` /
## `import_slot` with the live manager's own storage and provider registry,
## so an imported save is re-protected with the game's own keys on install
## and is judged by the game's own validator (`SaveManager` passed as
## `game_validator`).


## Prefix marking a share code (so a pasted code is never confused with a
## file path or stray text).
const CODE_PREFIX := "SV1:"
## Folder an exported `.ssave` goes to when the game does not pick one.
const DEFAULT_EXPORT_FOLDER := "user://savestead_exports"
## Scratch folder for the envelope file a code round-trips through.
const _TMP_FOLDER := "user://savestead_share_tmp"

## Export a slot as a one-line share code. Returns
## `{"ok": bool, "code": String, "error": Error}`.
## prefers the manager's protected export (SV2: code);
## the SV1 path below is only for managers without the API.
static func export_code(sm: Node, slot: int) -> Dictionary:
	return {"ok": false, "code": "", "error": ERR_UNAUTHORIZED}  # Lite: .ssave sharing is Full-only


## Export a slot as a `.ssave` file. Returns
## `{"ok": bool, "path": String, "error": Error}`.
## prefers the manager's protected file export; the
## unprotected path below is only for managers without the API.
static func export_file(sm: Node, slot: int, folder := DEFAULT_EXPORT_FOLDER) -> Dictionary:
	return {"ok": false, "path": "", "error": ERR_UNAUTHORIZED}


## Import a share code into a slot (which must be empty unless
## `allow_overwrite` is true). The code is verified (envelope SHA-256, then
## the game's own validator) before anything is written; a bad code returns
## an Error and writes nothing. Returns an Error code.
## SV2: (protected) codes go to the manager API; SV1 codes
## keep the old unprotected path below.
static func import_code(sm: Node, code: String, target_slot: int, allow_overwrite := false) -> Error:
	return ERR_UNAUTHORIZED


## Import a `.ssave` file into a slot (same verification as `import_code`).
## Returns an Error code.
## prefers the manager's protected file import; the
## unprotected path below is only for managers without the API.
static func import_file(sm: Node, source_path: String, target_slot: int, allow_overwrite := false) -> Error:
	return ERR_UNAUTHORIZED




static func _unlink_if_link(path: String) -> void:
	# A hard link aliases its target exactly like a symlink
	# for a truncating WRITE, but is_link() cannot see it and
	# canonical paths differ — so whatever plain file sits at
	# this staging path is unlinked, never written through.
	var probe := DirAccess.open("user://")
	if probe != null and (probe.is_link(path) or (FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


