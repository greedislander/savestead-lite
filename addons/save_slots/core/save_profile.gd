@tool
extends RefCounted
## SaveProfile - one player profile: a stable id, a name, a creation date,
## and a folder holding all of its slots. EVERY profile, the first
## (default) one included, keeps its saves in its own folder:
## user://saves/profiles/<id>/ (the default is profiles/default/).
## Nothing save-shaped lives in the saves root itself; the root holds
## only the profile list (profiles.json) and small bookkeeping files.
## Saves written by older builds directly in the root are moved into
## profiles/default/ once, losslessly, by
## SaveProfileManager.migrate_legacy_root().
##
## Example:
## var p := SaveManager.create_profile("Alex")
## SaveManager.set_active_profile(p.id)

const Ids = preload("res://addons/save_slots/core/save_ids.gd")

const DEFAULT_ID := "default"
const PROFILES_ROOT := "user://saves/profiles/"
const GLOBAL_NAME := "global.sav"

## The saves root every profile folder hangs off. The manager (or a
## game that relocates its saves) changes it with set_saves_root(); the defaults
## keep every existing path exactly where it was. profiles_root always follows
## saves_root ("<root>profiles/"). Static because from_dict() / create() /
## default_profile() rebuild folders without a manager instance.
static var saves_root := "user://saves/"
static var profiles_root := PROFILES_ROOT


## Point every profile folder (and the default profile's folder) at another
## saves root. Empty input is ignored. The profile manager calls this from
## set_root_dir(); call it directly only when no manager instance exists yet.
static func set_saves_root(root_dir: String) -> void:
	var root := root_dir.strip_edges()
	# the direct entry point accepted traversal/backslash/control
	# roots the profile manager refuses — every profile folder (and
	# purge) then hung off an attacker-chosen path.
	if root == "" or root.length() > 1024 or root.contains("..") or root.contains("\\"):
		return
	for i in root.length():
		if root.unicode_at(i) < 32:
			return
	if not root.ends_with("/"):
		root += "/"
	saves_root = root
	profiles_root = root + "profiles/"

var id := ""
var display_name := ""
var created_at := 0
var folder := ""  # relative path with a trailing "/"


static func create(display: String) -> RefCounted:
	var p = new()
	p.id = Ids.new_uuid()
	p.display_name = _clean_name(display)
	if p.display_name == "":
		p.display_name = "Player"
	p.created_at = Time.get_unix_time_from_system()
	p.folder = folder_for_id(p.id)
	return p


static func default_profile() -> RefCounted:
	var p = new()
	p.id = DEFAULT_ID
	p.display_name = "Player 1"
	p.created_at = 0
	p.folder = folder_for_id(DEFAULT_ID)
	return p


## profiles.json is a plain file anyone can edit (or a cloud service can replace), so nothing in it is
## trusted: the id must be a plain token and the folder is ALWAYS rebuilt from the id, never read from the file.
## Windows device names: a profile folder named "con"/"nul"/"com1"
## cannot be created (or aliases a device) on Windows.
const _RESERVED_IDS := ["con", "prn", "aux", "nul",
		"com0", "com1", "com2", "com3", "com4", "com5", "com6", "com7", "com8", "com9",
		"lpt0", "lpt1", "lpt2", "lpt3", "lpt4", "lpt5", "lpt6", "lpt7", "lpt8", "lpt9"]


static func is_valid_id(value: String) -> bool:
	if value == DEFAULT_ID:
		return true
	if value.length() < 1 or value.length() > 64:
		return false
	# reserved device names, and a trailing dot/space is stripped
	# by Windows ("abc." == "abc" folder) — both alias another folder.
	if _RESERVED_IDS.has(value.to_lower()) or value.ends_with(".") or value.ends_with(" "):
		return false
	for i in value.length():
		var c := value.unicode_at(i)
		var ok := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 45 or c == 95
		if not ok:
			return false
	return true


static func from_dict(d: Dictionary) -> RefCounted:
	var p = new()
	# type-check before converting — str() of a container id/name
	# stringified it whole, and int({}) / int(1e30) for "created"
	# printed a SCRIPT ERROR / wrapped to INT64_MIN (sorting first
	# forever). Only real strings and a sane timestamp are read.
	var raw_id: Variant = d.get("id", "")
	if typeof(raw_id) != TYPE_STRING or not is_valid_id(raw_id):
		return p  # empty id: the loader skips it
	p.id = raw_id
	var raw_name: Variant = d.get("name", "Player")
	p.display_name = _clean_name(raw_name if typeof(raw_name) == TYPE_STRING else "Player")
	var raw_created: Variant = d.get("created", 0)
	# the int path had no upper bound (the float path did), so a
	# forged 9e18 sorted/displayed as a year-285-billion profile.
	p.created_at = int(raw_created) if typeof(raw_created) == TYPE_INT and int(raw_created) >= 0 and int(raw_created) < 253402300800 \
			else (int(float(raw_created)) if typeof(raw_created) == TYPE_FLOAT \
					and is_finite(float(raw_created)) and float(raw_created) >= 0.0 \
					and float(raw_created) < 253402300800.0 else 0)
	p.folder = folder_for_id(raw_id)
	return p


## The one folder rule for every profile, default included:
## <saves root>profiles/<id>/.
static func folder_for_id(id: String) -> String:
	return profiles_root + id + "/"


func to_dict() -> Dictionary:
	return {"id": id, "name": display_name, "created": created_at, "folder": folder}


func is_default() -> bool:
	return id == DEFAULT_ID


## The name shown in lists. Empty = the default name such as "Slot 3", depending on context.
static func _clean_name(text: String) -> String:
	# strip_escapes() leaves bidi overrides / zero-width marks,
	# so a forged profile name could visually impersonate another.
	var cleaned := text.strip_edges().strip_escapes()
	var out := ""
	for i in cleaned.length():
		var c := cleaned.unicode_at(i)
		if c < 32 or c == 127 or (c >= 0x202A and c <= 0x202E) or (c >= 0x2066 and c <= 0x2069) \
				or c == 0x200B or c == 0x200E or c == 0x200F or c == 0xFEFF:
			continue
		out += cleaned[i]
	return out.strip_edges().left(32)
