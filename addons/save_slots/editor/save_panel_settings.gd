@tool
extends RefCounted
## Panel settings for the Savestead bottom panel.
##
## These are *editor* preferences, not game settings: they live in a small
## ConfigFile next to the saves (`user://savestead_panel_settings.cfg`) so
## they survive editor restarts but never ship inside the game and never
## touch `project.godot`. A project that has no file yet just gets the
## defaults below.
##
## - `export_dir`: where the readable-JSON export goes. It must stay a
## `user://` folder outside `user://saves/`, so a plaintext copy of a
## protected save never sits next to the protected files.
## - `log_limit`: how many live log entries the Logs tab keeps (50–1000,
## default 200 — the same cap the logger itself has always used).
## - `hidden_tabs`: which bottom-panel tabs are hidden (any of "check",
## "Logs"). The Save Inspector tab ("saves") is pinned — the panel
## settings live at its bottom, so hiding it would trap the developer
## with no way back — and
## so is the Live tab ("live"), the only live-editing surface.
## Unknown names are ignored on apply — including a stale
##     "Runtime Flags" entry left by an older settings file (that tab was
## merged into the Save Inspector's live view and split back
## out into its own Live tab, so it simply drops out).
## - `palette`: the status colours (error / warn / info / ok / other /
##     muted) as HTML hex strings — the one place to change them.
## An invalid value falls back to its default, so a typo can never
## produce an invisible status.
##
## (A `visible_pages` value in a settings file is simply ignored — the
## setting no longer exists; with four tabs left, all of them are
## always shown.)
## Tab visibility is a list of hidden tabs, not visible ones: the pinned
## Save Inspector tab can never be hidden, so a new tab added by
## a later version shows up instead of silently hiding.

const Util = preload("res://addons/save_slots/save_util.gd")

const SETTINGS_PATH := "user://savestead_panel_settings.cfg"
const DEFAULT_EXPORT_DIR := "user://savestead_exports/"
const DEFAULT_LOG_LIMIT := 200
const MIN_LOG_LIMIT := 50
const MAX_LOG_LIMIT := 1000
const ALL_PAGES: Array[String] = ["saves", "live", "Logs", "check"]
## Tabs the developer may hide. "saves" is deliberately absent: it is
## pinned (see the header note). "live" is absent for the same reason —
## it is the only live-editing surface. "Runtime Flags" is
## gone — flags are a section of the Live tab's live data now.
const HIDEABLE_PAGES: Array[String] = ["Logs", "check"]
const PINNED_PAGE := "saves"
## Status colours, HTML hex (no leading "#"). Defaults are the exact
## colours the panel hardcoded.
const DEFAULT_PALETTE := {
	"error": "f25959", "warn": "f2b840", "info": "7fc8ff", "ok": "7be07b",
	"other": "99ccf2", "muted": "ffffff",
}
const PALETTE_KEYS: Array[String] = ["error", "warn", "info", "ok", "other", "muted"]

var export_dir := DEFAULT_EXPORT_DIR
var log_limit := DEFAULT_LOG_LIMIT
var hidden_tabs: Array[String] = []
var palette: Dictionary = DEFAULT_PALETTE.duplicate()


## Read the file if it exists, otherwise keep the defaults. Never fails:
## a missing or broken file just means defaults.
func load_settings(path := SETTINGS_PATH) -> void:
	# A relative caller path resolved against the working
	# directory (the project folder): a config planted there
	# set the panel export dir / log limit. Same plain-path
	# rule save_settings() already makes; defaults stay.
	var clean_load := path.strip_edges()
	if clean_load == "" or clean_load.begins_with("res://") \
			or not (clean_load.begins_with("user://") or clean_load.is_absolute_path()) or Util.has_bad_scheme(path):
		return
	# unbounded ConfigFile load and str()/int() on forged
	# container values (stringify whole / SCRIPT ERROR abort).
	if FileAccess.file_exists(path):
		var probe := FileAccess.open(path, FileAccess.READ)
		if probe == null or probe.get_length() > 1024 * 1024:
			if probe != null:
				probe.close()
			return
		probe.close()
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	var raw_dir: Variant = cfg.get_value("panel", "export_dir", DEFAULT_EXPORT_DIR)
	export_dir = validated_export_dir(raw_dir if typeof(raw_dir) == TYPE_STRING else DEFAULT_EXPORT_DIR)
	var raw_limit: Variant = cfg.get_value("panel", "log_limit", DEFAULT_LOG_LIMIT)
	if typeof(raw_limit) == TYPE_INT:
		log_limit = clampi(int(raw_limit), MIN_LOG_LIMIT, MAX_LOG_LIMIT)
	elif typeof(raw_limit) == TYPE_FLOAT and is_finite(float(raw_limit)):
		log_limit = clampi(int(clampf(float(raw_limit), -100000.0, 100000.0)), MIN_LOG_LIMIT, MAX_LOG_LIMIT)
	else:
		log_limit = DEFAULT_LOG_LIMIT
	hidden_tabs = validated_hidden_tabs(cfg.get_value("panel", "hidden_tabs", []))
	palette = validated_palette(cfg.get_value("panel", "palette", {}))


## Write the current values. Returns the ConfigFile error (OK on success).
func save_settings(path := SETTINGS_PATH) -> int:
	# A relative caller path resolved against the working
	# directory (the project folder) and planted the panel
	# config there while reporting success.
	var clean_path := path.strip_edges()
	if clean_path == "" or clean_path.begins_with("res://") \
			or not (clean_path.begins_with("user://") or clean_path.is_absolute_path()) or Util.has_bad_scheme(path):
		return ERR_FILE_BAD_PATH
	# A caller path through a symlinked folder into the saves
	# (or res://) wrote the panel config over a save file.
	# Share scratch too: a file parked there under a share
	# name is deleted by the next share export/import.
	var roots: Array = ["user://saves/", "res://",
			"user://savestead_share_tmp"]
	var chosen := Util.chosen_save_folder()
	if chosen != "":
		roots.append(chosen)
	if Util.path_is_inside(path, roots) \
			or Util.is_regenerable_export_file(path) \
			or Util.is_owned_user_file(path, [SETTINGS_PATH]):
		return ERR_FILE_BAD_PATH
	# A FIFO/socket/directory occupant was unlinked and
	# replaced while the save reported success.
	if Util.existing_nonfile_entry(path):
		return ERR_FILE_BAD_PATH
	export_dir = validated_export_dir(export_dir)
	log_limit = clampi(log_limit, MIN_LOG_LIMIT, MAX_LOG_LIMIT)
	hidden_tabs = validated_hidden_tabs(hidden_tabs)
	palette = validated_palette(palette)
	# ConfigFile.save() writes through a planted symlink.
	var parent := path.get_base_dir()
	var dir := DirAccess.open(parent if parent != "" else "user://")
	if dir != null and (dir.is_link(path.get_file()) or (FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var cfg := ConfigFile.new()
	cfg.set_value("panel", "export_dir", export_dir)
	cfg.set_value("panel", "log_limit", log_limit)
	cfg.set_value("panel", "hidden_tabs", hidden_tabs)
	cfg.set_value("panel", "palette", palette)
	return cfg.save(path)


func set_export_dir(dir: String) -> void:
	export_dir = validated_export_dir(dir)


func set_log_limit(limit: int) -> void:
	log_limit = clampi(limit, MIN_LOG_LIMIT, MAX_LOG_LIMIT)


## Hide or show one tab. The pinned Save Inspector tab ("saves") and
## unknown names are ignored — hiding them would trap the developer or
## do nothing, and silently ignoring keeps a misclick harmless.
func set_tab_hidden(page: String, hidden: bool) -> void:
	if page == PINNED_PAGE or not HIDEABLE_PAGES.has(page):
		return
	if hidden:
		if not hidden_tabs.has(page):
			hidden_tabs.append(page)
	else:
		hidden_tabs.erase(page)


func is_tab_hidden(page: String) -> bool:
	return hidden_tabs.has(page)


## The status colour for a kind ("error" / "warn" / "info" / "ok" /
## "other" / "muted"). Unknown kinds and invalid stored values fall back
## to the default for that kind (or plain white for an unknown kind), so
## the panel can never render an invisible status.
func palette_color(kind: String) -> Color:
	var fallback := Color.html(str(DEFAULT_PALETTE.get(kind, "ffffff")))
	var raw_value: Variant = palette.get(kind, "")
	var raw := raw_value if typeof(raw_value) == TYPE_STRING else ""
	if raw == "" or raw.length() > 16 or not Color.html_is_valid(raw):
		return fallback
	return Color.html(raw)


## Change one palette colour (stored as HTML hex, no leading "#").
## Invalid values are ignored, so a typo keeps the previous colour.
func set_palette_color(kind: String, color: Color) -> void:
	if not PALETTE_KEYS.has(kind):
		return
	palette[kind] = color.to_html(false)


func reset_to_defaults() -> void:
	export_dir = DEFAULT_EXPORT_DIR
	log_limit = DEFAULT_LOG_LIMIT
	hidden_tabs = []
	palette = DEFAULT_PALETTE.duplicate()


func to_dict() -> Dictionary:
	return {"export_dir": export_dir, "log_limit": log_limit,
		"hidden_tabs": hidden_tabs.duplicate(), "palette": palette.duplicate()}


## Only hideable, known tab names survive; anything else in an old or
## hand-edited file is dropped rather than applied.
static func validated_hidden_tabs(value: Variant) -> Array[String]:
	var out: Array[String] = []
	if value is Array:
		for page in value:
			if typeof(page) != TYPE_STRING and typeof(page) != TYPE_STRING_NAME:
				continue
			var name := String(page)
			if HIDEABLE_PAGES.has(name) and not out.has(name):
				out.append(name)
	return out


## Only known keys with valid HTML colours survive; anything else falls
## back to its default, so a hand-edited file can never break the panel.
static func validated_palette(value: Variant) -> Dictionary:
	var out := DEFAULT_PALETTE.duplicate()
	if value is Dictionary:
		for key in value:
			if typeof(key) != TYPE_STRING and typeof(key) != TYPE_STRING_NAME:
				continue
			var name := String(key)
			var raw: Variant = value[key]
			if PALETTE_KEYS.has(name) and typeof(raw) == TYPE_STRING \
					and (raw as String).length() <= 16 and Color.html_is_valid(raw):
				out[name] = raw
	return out


## A folder is usable only as a `user://` path outside `user://saves/`
## (and never the saves folder itself). Anything else falls back to the
## default, so a typo can never park plaintext exports beside saves.
static func validated_export_dir(dir: String) -> String:
	# "user://x/../saves/", backslash and case/trailing-dot
	# spellings bypassed the saves/ check, parking plaintext
	# exports beside protected saves. Normalize segment by segment.
	if Util.has_bad_scheme(dir):
		return DEFAULT_EXPORT_DIR
	var cleaned := dir.strip_edges()
	if cleaned == "" or cleaned.length() > 512 or not cleaned.begins_with("user://") \
			or cleaned.contains("\\") or cleaned.contains("%") or cleaned.contains("?") \
			or cleaned.contains("#") or cleaned.contains("::"):
		return DEFAULT_EXPORT_DIR
	for i in cleaned.length():
		if cleaned.unicode_at(i) < 32:
			return DEFAULT_EXPORT_DIR
	var segments: Array[String] = []
	for part in cleaned.trim_prefix("user://").split("/"):
		if part == "" or part == ".":
			continue
		# An overlong segment can never be created (255-byte name
		# limit): the setting was accepted, then every readable
		# export failed while it reported success. Windows-illegal
		# characters and 8.3 alias segments fall back through
		# has_bad_scheme on the candidate below; a FIFO/file/link
		# folder through existing_path_is_not_dir.
		if part == ".." or part.ends_with(".") or part.ends_with(" ") \
				or part.to_utf8_buffer().size() > 255:
			return DEFAULT_EXPORT_DIR
		segments.append(part)
	if segments.is_empty() or segments[0].to_lower() in ["saves", "savestead_share_tmp",
			"settings", "save_slots"]:
		return DEFAULT_EXPORT_DIR
	var candidate := "user://" + "/".join(segments) + "/"
	if Util.has_bad_scheme(candidate):
		return DEFAULT_EXPORT_DIR
	# Inside (or equal to) the CHOSEN save folder the setting was
	# accepted, then every readable export failed against its own
	# guard — the share-scratch class, wider. Fall back instead.
	var chosen := Util.chosen_save_folder()
	if chosen != "" and Util.path_is_inside(candidate, [chosen]):
		return DEFAULT_EXPORT_DIR
	# A symlinked folder into an own folder (or the user:// root)
	# passed the lexical segment check, then readable exports
	# parked in the settings/registry/root namespace while the
	# setting reported success. Judge the canonical folder; the
	# default exports folder itself stays usable.
	if Util.canonical_path(candidate).to_lower() != Util.canonical_path(DEFAULT_EXPORT_DIR).to_lower() \
			and (Util.canonical_path(candidate).to_lower() == Util.canonical_path("user://").to_lower() \
				or Util.path_is_inside(candidate, ["user://saves",
					"user://savestead_share_tmp", "user://settings",
					"user://save_slots", "res://"])):
		return DEFAULT_EXPORT_DIR
	# A symlinked folder to the filesystem root, an ancestor of
	# the user root, or a system tree (/proc, /sys, /dev) passed
	# the checks above: readable exports then parked at the root
	# or failed against the system tree while the setting
	# reported success.
	var cand_canon := Util.fold_case(Util.canonical_path(candidate))
	var user_canon := Util.fold_case(Util.canonical_path("user://"))
	var cand_prefix := cand_canon if cand_canon.ends_with("/") else cand_canon + "/"
	if Util.is_system_path(candidate) or user_canon.begins_with(cand_prefix):
		return DEFAULT_EXPORT_DIR
	# A plain file (or a dangling/looping link) named as the
	# export folder passed the lexical check, then every
	# readable export failed while the setting reported
	# success. Fall back, like the shared reader does.
	if Util.existing_path_is_not_dir(candidate):
		return DEFAULT_EXPORT_DIR
	return candidate
