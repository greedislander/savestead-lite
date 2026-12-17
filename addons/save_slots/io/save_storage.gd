extends RefCounted
## SaveStorage - everything about files on disk:
## paths, atomic writes (tmp -> backups -> swap), reads with fallback
## to backups, background writes (WorkerThreadPool) and encryption.
##
## Layers above it: game data -> serializer -> provider (bytes) -> this file.
##
## To change the backup order or the naming scheme: this file is the place.

const Keys = preload("res://addons/save_slots/editor/save_keys.gd")
const Util = preload("res://addons/save_slots/save_util.gd")
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
## whole-file GZIP, see io/save_compression.gd.
const Compression = preload("res://addons/save_slots/io/save_compression.gd")

signal write_finished(path: String, err: int)  # internal: the manager forwards the result to the events

const LOCAL_DIR := "user://saves/"
## raised from 5 to 10 so the backup_count setting
## (0-10) is effective end to end. 0 = keep no backups.
const MAX_BACKUPS := 1  # Lite: one backup, no history (Full: rotating 0-10)
const THUMB_NAME := "slot_%d.png"
const SLOT_NAME := "slot_%d.sav"
const GLOBAL_NAME := "global.sav"
const TXN_SUFFIX := ".txn"
const CHECKSUM_SUFFIX := ".sha256"
const STAGE_SUFFIX := ".stage"  # verified copy waiting to be installed
const OLD_SUFFIX := ".old"      # file set aside during an install (rolled back on failure)
const ROTATION_SUFFIX := ".rotate.txn"
const ROTATION_COPY_SUFFIX := ".rotate.copy"
const MAX_READ_BYTES := 64 * 1024 * 1024
## the effective read/write size cap (fixed internal 64 MB; SaveManager
## pushes it here on every _refresh_storage_setup()). Every guard reads
## this var — read(), _read_raw(), _read_payload(), _raw_hash(),
## _copy_file(), the restore path and the _write_bytes() guard — so a
## save that could not be read back is never written in the first place.
## this var caps STORED bytes only (file on disk /
## payload bytes). The uncompressed text is bounded separately, by
## Keys.max_unpacked_bytes() inside the providers — a well-compressed
## save whose text is larger than this cap is legitimate and loads.
var max_read_bytes := MAX_READ_BYTES

var dir := LOCAL_DIR + "profiles/default/"  # standalone default: the default profile folder
var password := ""        # empty = no encryption
var integrity_key := ""   # empty = no signature
var provider = null  # from ProviderRegistry - does serialize/deserialize
var backup_count := 1
## File naming the file-name template and the root folder are
## configurable instead of frozen in consts. The template must contain exactly
## one "%d" (the slot number) and no path separator; an invalid template is
## refused and the previous one kept.
var slot_name_template := SLOT_NAME   # e.g. "slot_%d.sav"
var global_name := GLOBAL_NAME        # e.g. "global.sav" (no %d: one shared file)
var thumb_name_template := THUMB_NAME # e.g. "slot_%d.png" (its extension is replaced by thumbnail_format)
## Thumbnail format override . "" = follow the thumbnail_format
## Project Setting (read via SaveSettings.get_value("thumbnail_format", "png"));
## otherwise "png" | "jpg" | "jpeg" | "webp". The manager pushes the setting
## here in _refresh_storage_setup(); the Project Setting is the fallback.
var thumbnail_format := ""
## Whole-file compression . "none" (default) =
## the old behaviour exactly; "gzip" compresses the provider bytes on write
## (see io/save_compression.gd). Reads always auto-detect, so this value
## never affects loading an old save. The manager pushes the `compression`
## Project Setting here in _refresh_storage_setup().
var compression := "none"
## Name of the trash folder inside a profile folder
## (profiles/<id>/.trash/ — each profile has its own trash).
const TRASH_DIR_NAME := ".trash"
var last_read_tampered := false  # last read: the main file was corrupt and a backup was used
var last_read_error: int = OK
var recovery_enabled := true
var checksum_enabled := true
var recovery_report: Array = []
var last_payload_size := 0  # bytes produced by the most recent completed write (set before write_finished)
var last_fingerprint := ""  # content fingerprint computed by the most recent completed write job, when one was requested (set before write_finished)
var last_stage_ms: Dictionary = {}  # worker stage timings of the most recent completed write job (serialize/compress/fingerprint/write/verify), set before write_finished

var _slot_pattern_cache: RegEx = null  # compiled _slot_name_pattern(), keyed below
var _slot_pattern_template := ""
var _slot_file_pattern_cache: RegEx = null
var _slot_file_pattern_template := ""
var _thumb_pattern_cache: RegEx = null
var _thumb_pattern_template := ""
var _slot_file_names_cache := {}  # slot -> Array, keyed also by templates below
var _slot_file_name_sets := {}  # slot -> Dictionary name set, same key
var _slot_file_names_key := ""
var _write_task := -1
var _keep_alive = null  # self-reference while an async job runs: RefCounted storage dropped by its owner mid-write must stay alive until the worker + deferred completion finish (cleared in _complete_job)
var _queued_jobs: Array = []
var _emitting_completion := false  # write_finished handlers run before the next queued job starts
var _job_serial := 0
var _active_serial := 0
var _completed_serial := 0
var _active_job: Dictionary = {}
var _logger = null


func _init(logger = null) -> void:
	_logger = logger


func setup(p_dir: String, p_password: String, p_ikey: String, p_provider, p_backups: int) -> void:
	wait_writes()
	# a dir without a trailing slash made slot_path() concatenate
	# "user://savesslot_1.sav"; an empty/control dir pointed saves at
	# the process working directory. Normalize, fall back to local.
	dir = _normalize_dir(p_dir)
	if dir == "":
		dir = LOCAL_DIR + "profiles/default/"
	password = p_password
	integrity_key = p_ikey
	provider = p_provider
	backup_count = clampi(p_backups, 0, 1)
	DirAccess.make_dir_recursive_absolute(dir)
	if recovery_enabled:
		recover_pending_transactions()


func set_dir(p_dir: String) -> void:
	wait_writes()
	var normalized := _normalize_dir(p_dir)
	if normalized == "":
		_log_warn("storage", "refused an empty or invalid save folder; kept " + dir)
		return
	dir = normalized
	DirAccess.make_dir_recursive_absolute(dir)
	# recovery follows the resolved dir (startup custom/profile
	# folder, profile switch, set_save_folder) — setup() only ever
	# recovered the pre-resolution dir. Still gated on
	# recovery_enabled, so pending .tmp/.txn survive while the
	# manager's keys are unresolved or blocked.
	if recovery_enabled:
		recover_pending_transactions()


static func _normalize_dir(p_dir: String) -> String:
	var clean := p_dir.strip_edges()
	if clean == "" or clean.length() > 1024:
		return ""
	for i in clean.length():
		if clean.unicode_at(i) < 32:
			return ""
	return clean if clean.ends_with("/") else clean + "/"


## The saves root folder. Same as set_dir(): the storage root is the
## folder the manager points at (a profile folder, or the player's cloud
## folder). Kept as a named alias so the manager can say what it means.
func set_root_dir(p_dir: String) -> void:
	set_dir(p_dir)


func get_root_dir() -> String:
	return dir


## Change the slot file-name template. Returns false (and keeps the old
## template) when the template has no "%d", has more than one "%", or holds
## a path separator — any of those would make slots collide or escape the folder.
func set_slot_name_template(template: String) -> bool:
	if template == slot_name_template:
		return true  # unchanged: already judged; refresh stays cheap
	if not _valid_name_template(template):
		_log_warn("storage", "slot name template must contain exactly one %d and no path separator; kept " + slot_name_template)
		return false
	# A template rendering the thumbnail's (or the global
	# file's) name made every thumbnail/global write overwrite
	# the save itself while both setters reported success.
	if _primary_name_is_companion_shaped(template % 1) or _primary_name_is_companion_shaped(template % 12) or _template_collides(template, thumb_name_template) or _name_collides_template(global_name, template, false) or _template_hits_reserved(template, false):
		_log_warn("storage", "slot name template collides with the thumbnail/global file name; kept " + slot_name_template)
		return false
	slot_name_template = template
	return true


## Change the thumbnail file-name template. Same rules as the slot template.
## The extension in the template is a placeholder: thumbnail_format decides it.
func set_thumb_name_template(template: String) -> bool:
	if template == thumb_name_template:
		return true  # unchanged: already judged; refresh stays cheap
	# "%d" only in the extension ("slot.%d") renders the SAME
	# thumbnail name for every slot — the format decides the
	# extension, so the number must live in the base name.
	if not _valid_name_template(template) or not template.get_basename().contains("%d"):
		_log_warn("storage", "thumbnail name template must contain exactly one %d and no path separator; kept " + thumb_name_template)
		return false
	if _template_collides(slot_name_template, template) or _name_collides_template(global_name, template, true) or _template_hits_reserved(template, true):
		_log_warn("storage", "thumbnail name template collides with the slot/global file name; kept " + thumb_name_template)
		return false
	thumb_name_template = template
	return true


## Change the shared global file name. One file, no "%d", no path separator.
func set_global_name(file_name: String) -> bool:
	var clean := file_name.strip_edges()
	if clean == global_name:
		return true  # unchanged: already judged; refresh stays cheap
	# ".." / "." passed the separator check, so global_path()
	# pointed at the PARENT folder; a ":" name is an NTFS alternate
	# data stream on Windows. Same plain-name rule as templates.
	if not _valid_plain_file_name(clean):
		_log_warn("storage", "global file name must be a plain file name; kept " + global_name)
		return false
	if Util.fold_case(clean) in _RESERVED_ROOT_NAMES \
			or _primary_name_is_companion_shaped(clean) \
			or _name_collides_template(clean, slot_name_template, false) or _name_collides_template(clean, thumb_name_template, true):
		_log_warn("storage", "global file name collides with a slot/thumbnail file name; kept " + global_name)
		return false
	global_name = clean
	return true


## Companion suffixes a save file spawns beside itself (delta,
## backups, checksum, staging/rotation/restore leftovers). A name
## template or global name rendering any of these for another
## file overwrites that companion — e.g. global "slot_1.sav.bak"
## is slot 1's backup, and slot template "global.sav.bak%d"
## renders the global file's backup 2 at slot 2.
## Every suffix companion_paths() can spawn beside a save (delta
## and backups 1-10 with their own checksum/stage/old/rotation
## files), plus the key-migration .convert/.preconvert stages.
## The hand list this replaced missed e.g. ".bak3.sha256", so a
## global file of that name overwrote backup 3's checksum.
## Tails a backup file itself can carry: every staging/rotation/
## restore/cloud companion of the main file, plus its own delta
## sidecar. The short list this replaced missed e.g. ".bak.tmp" and
## ".bak.delta" (backup 1 has no digit), so those full copies
## survived delete/trash/restore and a global/template rendering
## one overwrote it while both setters reported success.
static func _bak_tails() -> Array:
	return ["", ".sha256", ".txn", ".tmp", ".sha256.tmp", ".stage",
		".sha256.stage", ".stage.sha256", ".old", ".sha256.old",
		".old.sha256", ".cloud_stage", ".cloud_old", ".restore.tmp",
		".sha256.restore.tmp", ".restore.previous",
		".sha256.restore.previous", ".rotate.txn", ".rotate.copy",
		".rotate.copy.sha256", ".convert", ".preconvert",
		".sha256.convert", ".restore", ".delta", ".delta.sha256",
		".previous", ".copy", ".rotate", ".quarantine",
		".savestead_tmp", ".savestead_old"]


static func _main_tails() -> Array:
	return ["", ".sha256", ".txn", ".tmp", ".sha256.tmp", ".stage",
		".sha256.stage", ".stage.sha256", ".old", ".sha256.old",
		".old.sha256", ".cloud_stage", ".cloud_old", ".restore.tmp",
		".sha256.restore.tmp", ".restore.previous",
		".sha256.restore.previous", ".rotate.txn", ".rotate.copy",
		".rotate.copy.sha256", ".convert", ".preconvert",
		".sha256.convert", ".restore", ".previous", ".copy", ".rotate",
		".quarantine", ".savestead_tmp", ".savestead_old"]


static func _companion_suffixes() -> Array:
	var out: Array = []
	var main := _main_tails()
	var bak := _bak_tails()
	for delta in ["", ".delta"]:
		for suffix in main:
			out.append(delta + suffix)
		for i in range(1, 11):
			var name: String = delta + (".bak" if i <= 1 else ".bak%d" % i)
			for suffix in bak:
				out.append(name + suffix)
	return out

## Names Savestead itself owns in the saves root: a global file
## (or a template rendering one) under any of these overwrites
## the profile list, the install secret or the setting guard.
const _RESERVED_ROOT_NAMES := ["profiles.json", "profiles.json.tmp",
	".install", ".savestead_setting_guard.json", "settings.save",
	"settings.save.bak", "settings.save.tmp", ".trash", "profiles",
	".cloud_tmp", ".cloud_conflict", ".key_migration.json",
	# Savestead-owned user:// names: a save folder can BE a folder
	# holding these (the user root, the settings folder, an export
	# folder), and a global/template rendering one overwrote that
	# state while both setters reported success.
	"savestead_device.id", "savestead_cloud_sync.json",
	"savestead_folder_sync.json", "savestead_steam_sync.json",
	"savestead_panel_settings.cfg", "savestead_first_run.cfg",
	"savestead_key_backup.json", "savestead_keys_export.txt",
	"game_settings.json", "uuid_registry.json",
	"savestead_exports", "savestead_share_tmp", "settings",
	"save_slots"]


static func _companion_names(name: String) -> Array:
	var out: Array = []
	for suffix in _companion_suffixes():
		out.append(name + suffix)
	return out


## --- Analytic template-collision judging ---
## Sampling slot numbers missed collisions that only appear at
## large ids (slot "%d.png" vs thumbnail "123456%d.xxx" collide
## at slot 1234561; global "x9slot_123456.sav" vs slot template
## "x9slot_%d.sav"), and slot ids have no ceiling. Templates are
## judged as languages instead: prefix + digits(no leading zero)
## + suffix, with any companion suffix optionally appended, and
## two such languages collide iff their NFAs intersect.

static func _nfa_new() -> Dictionary:
	return {"lit": [], "dig": [], "eps": [], "accept": []}


static func _nfa_state(nfa: Dictionary) -> int:
	(nfa["lit"] as Array).append({})
	(nfa["dig"] as Array).append([])
	(nfa["eps"] as Array).append([])
	(nfa["accept"] as Array).append(false)
	return (nfa["lit"] as Array).size() - 1


static func _nfa_chain(nfa: Dictionary, from_state: int, text: String) -> int:
	# Trie sharing: companion suffixes are alternatives from one
	# root, so a shared prefix shares states. Separate chains per
	# suffix made the intersection search explode once the backup
	# tail list grew (a valid template setter never returned).
	var cur := from_state
	for i in text.length():
		var edges: Dictionary = (nfa["lit"] as Array)[cur]
		var ch := text[i]
		if edges.has(ch) and not (edges[ch] as Array).is_empty():
			cur = int((edges[ch] as Array)[0])
			continue
		var nxt := _nfa_state(nfa)
		edges[ch] = [nxt]
		cur = nxt
	return cur


static func _nfa_digit_loop(nfa: Dictionary, from_state: int) -> int:
	var loop := _nfa_state(nfa)
	(nfa["dig"] as Array)[from_state].append([0, 9, loop])
	(nfa["dig"] as Array)[loop].append([0, 9, loop])
	return loop


## Unique-leftover tail (".quarantine_<pid>_<usec>" and kin, optional
## checksum tail) as an NFA fragment starting at `from_state`.
static func _nfa_unique_tail(nfa: Dictionary, from_state: int, hub: int) -> void:
	for marker in [".quarantine_", ".savestead_tmp_", ".savestead_old_"]:
		var cur := _nfa_chain(nfa, from_state, marker)
		var loop := _nfa_digit_loop(nfa, cur)
		# A single-stamp leftover (".quarantine_111") is the same
		# full copy with a truncated/renamed stamp: accept it too,
		# or a global/template rendering it overwrote the copy.
		(nfa["accept"] as Array)[loop] = true
		(nfa["eps"] as Array)[loop].append(hub)
		var under := _nfa_chain(nfa, loop, "_")
		var loop2 := _nfa_digit_loop(nfa, under)
		(nfa["accept"] as Array)[loop2] = true
		# Any number of stamp groups (".quarantine_1_2_3"): a
		# renamed leftover with an extra group is the same full
		# copy; judging only one/two groups accepted a global
		# rendering it. Epsilon back to the first digit loop
		# re-arms the "_" fragment.
		(nfa["eps"] as Array)[loop2].append(loop)
		# Back to the hub: a unique leftover carrying its own
		# backup/delta/staging tail (".quarantine_1_2.bak",
		# ".quarantine_1_2.delta.tmp") or a second unique stamp
		# is still a copy of the save it came from, at any depth.
		(nfa["eps"] as Array)[loop2].append(hub)


## Backup fragment: ".bak" (digitless backup 1) or ".bak<digits>"
## (reachable and out-of-range alike), each with its own tails.
## Enumerating bak1..bak10 as literal suffixes made the template
## setters take seconds once the tail list grew; the digit loop
## says the same language with a handful of states. Returns the
## state after ".bak" so callers can hang unique leftovers there.
static func _nfa_bak_fragment(nfa: Dictionary, from_state: int, hub: int) -> int:
	var cur := _nfa_chain(nfa, from_state, ".bak")
	(nfa["accept"] as Array)[cur] = true
	(nfa["eps"] as Array)[cur].append(hub)
	for suffix in _bak_tails():
		if suffix == "":
			continue
		var end := _nfa_chain(nfa, cur, suffix)
		(nfa["accept"] as Array)[end] = true
		(nfa["eps"] as Array)[end].append(hub)
	var loop := _nfa_digit_loop(nfa, cur)
	(nfa["accept"] as Array)[loop] = true
	# After the digits, the same tails apply: epsilon back to
	# the digitless state (which itself returns to the hub).
	(nfa["eps"] as Array)[loop].append(cur)
	return cur


static func _nfa_companion_tail(nfa: Dictionary, from_state: int) -> void:
	# Hub closure: a companion file spawns its own companions
	# (".bak.delta.tmp", ".tmp.tmp", ".stage.tmp",
	# ".quarantine_1_2.bak"), so every tail returns to the hub
	# and tails repeat at any depth. The fixed-depth fragment
	# this replaced accepted a global/template rendering those
	# deeper copies, overwriting them while reporting success.
	var hub := _nfa_state(nfa)
	(nfa["eps"] as Array)[from_state].append(hub)
	(nfa["accept"] as Array)[hub] = true
	for suffix in _main_tails():
		if suffix == "":
			continue
		var end := _nfa_chain(nfa, hub, suffix)
		(nfa["accept"] as Array)[end] = true
		(nfa["eps"] as Array)[end].append(hub)
	var delta_end := _nfa_chain(nfa, hub, ".delta")
	(nfa["accept"] as Array)[delta_end] = true
	(nfa["eps"] as Array)[delta_end].append(hub)
	_nfa_bak_fragment(nfa, hub, hub)
	_nfa_unique_tail(nfa, hub, hub)


## NFA for prefix + %d + suffix (+ optional companion suffix).
static func _pattern_nfa(prefix: String, suffix: String) -> Dictionary:
	var nfa := _nfa_new()
	var start := _nfa_state(nfa)
	var cur := _nfa_chain(nfa, start, prefix)
	var loop := _nfa_state(nfa)
	(nfa["dig"] as Array)[cur].append([1, 9, loop])
	(nfa["dig"] as Array)[loop].append([0, 9, loop])
	var after := _nfa_state(nfa)
	(nfa["eps"] as Array)[loop].append(after)
	cur = _nfa_chain(nfa, after, suffix)
	_nfa_companion_tail(nfa, cur)
	nfa["start"] = start
	return nfa


## NFA for one literal name (+ optional companion suffix).
static func _literal_nfa(name: String) -> Dictionary:
	var nfa := _nfa_new()
	var start := _nfa_state(nfa)
	var cur := _nfa_chain(nfa, start, name)
	_nfa_companion_tail(nfa, cur)
	nfa["start"] = start
	return nfa


static func _nfa_closure(nfa: Dictionary, states: Array) -> Array:
	var seen := {}
	var stack: Array = states.duplicate()
	while not stack.is_empty():
		var s := int(stack.pop_back())
		if seen.has(s):
			continue
		seen[s] = true
		for nxt in (nfa["eps"] as Array)[s]:
			stack.append(int(nxt))
	var out: Array = seen.keys()
	out.sort()
	return out


## True when the two NFAs accept a common string.
static func _nfa_intersects(a: Dictionary, b: Dictionary) -> bool:
	var start_a := _nfa_closure(a, [int(a["start"])])
	var start_b := _nfa_closure(b, [int(b["start"])])
	var visited := {}
	var queue: Array = [[start_a, start_b]]
	while not queue.is_empty():
		var pair: Array = queue.pop_back()
		var key := str(pair[0]) + "|" + str(pair[1])
		if visited.has(key):
			continue
		visited[key] = true
		var states_a: Array = pair[0]
		var states_b: Array = pair[1]
		var acc_a := false
		for s in states_a:
			if bool((a["accept"] as Array)[int(s)]):
				acc_a = true
		var acc_b := false
		for s in states_b:
			if bool((b["accept"] as Array)[int(s)]):
				acc_b = true
		if acc_a and acc_b:
			return true
		# Candidate next characters: every literal either side
		# offers, plus a digit both sides' digit edges accept.
		var chars := {}
		for s in states_a:
			for ch in ((a["lit"] as Array)[int(s)] as Dictionary).keys():
				chars[ch] = true
		for s in states_b:
			for ch in ((b["lit"] as Array)[int(s)] as Dictionary).keys():
				chars[ch] = true
		chars["1"] = true
		chars["0"] = true
		for ch in chars.keys():
			var next_a: Array = []
			for s in states_a:
				var edges: Dictionary = (a["lit"] as Array)[int(s)]
				if edges.has(ch):
					next_a.append_array(edges[ch])
				if ch >= "0" and ch <= "9":
					for edge in (a["dig"] as Array)[int(s)]:
						if int(ch) >= int(edge[0]) and int(ch) <= int(edge[1]):
							next_a.append(int(edge[2]))
			if next_a.is_empty():
				continue
			var next_b: Array = []
			for s in states_b:
				var edges_b: Dictionary = (b["lit"] as Array)[int(s)]
				if edges_b.has(ch):
					next_b.append_array(edges_b[ch])
				if ch >= "0" and ch <= "9":
					for edge in (b["dig"] as Array)[int(s)]:
						if int(ch) >= int(edge[0]) and int(ch) <= int(edge[1]):
							next_b.append(int(edge[2]))
			if next_b.is_empty():
				continue
			queue.append([_nfa_closure(a, next_a), _nfa_closure(b, next_b)])
	return false


## NFAs a template renders: one for a slot template, one per
## thumbnail extension for a thumbnail template (the template
## extension is a placeholder; the format decides it).
static func _template_nfas(template: String, is_thumb: bool) -> Array:
	var folded := Util.fold_case(template)
	var out: Array = []
	if is_thumb:
		var base := folded.get_basename()
		var parts := base.split("%d")
		for ext in ["png", "jpg", "jpeg", "webp"]:
			out.append(_pattern_nfa(parts[0], parts[1] + "." + ext))
	else:
		var parts := folded.split("%d")
		out.append(_pattern_nfa(parts[0], parts[1]))
	return out


## True when two %d templates can render the same file name
## (case-folded: Windows/macOS fold case), at the same slot or
## at different slots, counting every companion file.
func _template_collides(slot_template: String, thumb_template: String) -> bool:
	for a in _template_nfas(slot_template, false):
		for b in _template_nfas(thumb_template, true):
			if _nfa_intersects(a, b):
				return true
	return false


## True when a template can render a name Savestead itself owns
## in the saves root (or a companion of one, or the profiles
## quarantine name).
## NFA for the key-quarantine folder name "_unverified_<unix>"
## (optionally "_<n>"): a global/template rendering it blocks the
## quarantine mkdir, stranding unverifiable saves in the live root.
static func _unverified_nfa() -> Dictionary:
	var nfa := _nfa_new()
	var start := _nfa_state(nfa)
	var cur := _nfa_chain(nfa, start, "_unverified_")
	var loop := _nfa_state(nfa)
	(nfa["dig"] as Array)[cur].append([1, 9, loop])
	(nfa["dig"] as Array)[loop].append([0, 9, loop])
	var after := _nfa_state(nfa)
	(nfa["eps"] as Array)[loop].append(after)
	_nfa_companion_tail(nfa, after)
	var under := _nfa_chain(nfa, after, "_")
	var loop2 := _nfa_state(nfa)
	(nfa["dig"] as Array)[under].append([0, 9, loop2])
	(nfa["dig"] as Array)[loop2].append([0, 9, loop2])
	var after2 := _nfa_state(nfa)
	(nfa["eps"] as Array)[loop2].append(after2)
	_nfa_companion_tail(nfa, after2)
	nfa["start"] = start
	return nfa


static var _reserved_nfas_cache: Array = []


## Reserved-name NFAs, built once: rebuilding 25+ companion-tail
## NFAs per setter call dominated its cost.
static func _reserved_nfas() -> Array:
	if _reserved_nfas_cache.is_empty():
		for reserved in _RESERVED_ROOT_NAMES:
			_reserved_nfas_cache.append(_literal_nfa(reserved))
		_reserved_nfas_cache.append(_pattern_nfa("profiles.json.corrupt-", ""))
		_reserved_nfas_cache.append(_unverified_nfa())
	return _reserved_nfas_cache


func _template_hits_reserved(template: String, is_thumb: bool) -> bool:
	for nfa in _template_nfas(template, is_thumb):
		for reserved_nfa in _reserved_nfas():
			if _nfa_intersects(nfa, reserved_nfa):
				return true
	return false


func _name_collides_template(name: String, template: String, is_thumb: bool) -> bool:
	var folded := Util.fold_case(name)
	if folded.begins_with("profiles.json.corrupt-"):
		return true
	var literal := _literal_nfa(folded)
	for reserved_nfa in _reserved_nfas():
		if _nfa_intersects(literal, reserved_nfa):
			return true
	for nfa in _template_nfas(template, is_thumb):
		if _nfa_intersects(literal, nfa):
			return true
	return false


## Override the thumbnail format. "" = follow the thumbnail_format
## Project Setting. "png" | "jpg" | "jpeg" | "webp". Anything else is refused
## and the previous value kept, so a typo can never orphan the thumbnails.
func set_thumbnail_format(fmt: String) -> bool:
	var clean := fmt.strip_edges().to_lower()
	if clean == "":
		thumbnail_format = ""
		return true
	if clean not in ["png", "jpg", "jpeg", "webp"]:
		_log_warn("storage", "unsupported thumbnail format '%s'; kept '%s'" % [fmt, _thumbnail_extension()])
		return false
	thumbnail_format = clean
	return true


## Set the effective save-size cap (internal 64 MB default; the manager
## pushes it). Clamped to 1-256 MB.
func set_max_read_bytes(value: int) -> void:
	max_read_bytes = clampi(value, 1048576, 268435456)

## set the whole-file compression mode.
## "gzip" compresses later writes; "none" (and any unknown value) stores
## plain. Reads are unaffected — they auto-detect per file.
func set_compression(mode: String) -> void:
	# Lite never writes compressed saves (GZIP writing is Full-only);
	# compressed saves still load via decode_if() auto-detection.
	if mode.strip_edges().to_lower() != "none":
		_log_warn("storage", "Savestead Lite: whole-file GZIP compression is a Full-edition feature; storing plain.")
	compression = "none"


## the compression mode in force for later writes.
func get_compression() -> String:
	return "none"


func _valid_name_template(template: String) -> bool:
	# judged on the rendered name too — a template could render
	# ".." -adjacent, colon/ADS, reserved-device or trailing-dot
	# names that alias other files on Windows, or exceed the
	# 255-byte file-name limit for large slot numbers.
	if template.strip_edges() == "" or template.count("%d") != 1 or template.count("%") != 1:
		return false
	return _valid_plain_file_name(template % 1) and _valid_plain_file_name(template % 999999999)


## A plain file name on every platform: no separators, no Windows
## ADS colon / reserved device base / trailing dot-or-space, no
## control characters, within the 255-byte name limit.
static func _valid_plain_file_name(name: String) -> bool:
	if name == "" or name == "." or name == ".." or name.to_utf8_buffer().size() > 255:
		return false
	if name.ends_with(".") or name.ends_with(" "):
		return false
	for bad in ["/", "\\", ":", "<", ">", "\"", "|", "?", "*"]:
		if name.contains(bad):
			return false
	for i in name.length():
		if name.unicode_at(i) < 32:
			return false
	# An 8.3-alias-shaped primary name ("ABCDEF~1.sav", or a
	# template rendering one) can name another long-named file
	# on Windows through a spelling no collision check matches.
	# A compatibility spelling (invisible joiner, superscript
	# digit) is the same alias class: the template was accepted
	# and its rendered names folded onto plain names (or hid
	# from discovery) while both setters reported success.
	# Fold-alias letters (sharp s, ligatures) stay accepted:
	# the collision judges already fold those.
	return not Util.is_windows_device_component(name) \
			and not Util.is_8_3_alias_component(name) \
			and Util.compatibility_fold(name) == name


## True when a PRIMARY save name itself ends in a companion tail
## ("hero.tmp", "hero_%d.stage", "hero.bak2", ".tmp"): every
## subsystem judges those tails as staging/backup copies, so a
## folder copy skipped the main save as transient while reporting
## success. A primary name must not be companion-shaped.
static func _primary_name_is_companion_shaped(name: String) -> bool:
	# Folded, not merely lowercased: "hero.\u017fha256" is the
	# checksum companion on Windows/macOS while to_lower()
	# left the long s and the name was accepted as primary.
	var folded := Util.fold_case(name)
	for marker in [".quarantine_", ".savestead_tmp_", ".savestead_old_"]:
		if folded.begins_with(marker):
			return true
	if folded in _stale_tails() and folded != "":
		return true
	var stem := _strip_one_companion_tail(folded)
	return stem != "" and stem != folded


## The thumbnail extension in force: the explicit override, else the
## thumbnail_format Project Setting ("png" when the setting is absent or
## holds an unsupported value).
func _thumbnail_extension() -> String:
	var fmt := thumbnail_format.strip_edges().to_lower()
	if fmt == "":
		fmt = str(Cfg.get_value("thumbnail_format", "png")).strip_edges().to_lower()
	return fmt if fmt in ["png", "jpg", "jpeg", "webp"] else "png"


## The thumbnail file name without its extension ("slot_3" for the default template).
func _thumb_base(slot: int) -> String:
	return (thumb_name_template % slot).get_basename()


# ====================== Paths ======================

func slot_name(slot: int) -> String:
	return slot_name_template % slot


func slot_path(slot: int) -> String:
	return dir + slot_name(slot)


## The thumbnail name honours thumbnail_format: the extension comes from
## the format in force, not from the template. "slot_3.jpg" when the format is jpg.
func thumb_name(slot: int) -> String:
	return _thumb_base(slot) + "." + _thumbnail_extension()


func thumb_path(slot: int) -> String:
	return dir + thumb_name(slot)


func global_path() -> String:
	return dir + global_name


func backup_name(fname: String, i: int) -> String:
	return fname + (".bak" if i <= 1 else ".bak%d" % i)


func candidate_paths(path: String) -> Array:
	# Order matters: the main file, then the newest backup first. A leftover
	# .tmp is an unfinished write, never a trusted save, so it is tried last
	# and only when its transaction record proves it complete (see read()).
	var list := [path]
	for i in range(1, 2):
		list.append(backup_name(path, i))
	list.append(path + ".tmp")
	return list


# ====================== Writing ======================

## Write a Dictionary (already encoded) to a path - synchronous, with an atomic swap.
func write(path: String, data: Dictionary) -> Error:
	wait_writes()
	if provider == null or not provider.has_method("serialize"):
		return ERR_UNCONFIGURED
	var raw_bytes: Variant = provider.serialize(data, _context(path))
	if typeof(raw_bytes) != TYPE_PACKED_BYTE_ARRAY:
		return ERR_INVALID_DATA
	var bytes: PackedByteArray = raw_bytes
	# whole-file GZIP, opt-in. The checksum / transaction /
	# rotation below all work on the STORED bytes, so nothing else changes.
	last_payload_size = bytes.size()
	return _write_bytes(path, bytes)


## The same write, but in the background. The result arrives on write_finished.
## Serialisation + compression run INSIDE the worker job, not on the main
## thread: at thousands of entities provider.serialize() alone was a
## visible frame hitch on every save. `data` must be a detached encoded
## Dictionary nobody mutates after this call (the manager's encoded
## payload always is). last_payload_size is set when the job completes,
## before write_finished is emitted.
## `verify`: after a successful write, re-read + checksum + deserialize
## the file ON THE WORKER (verification for awaited saves). This
## used to run on the main thread in the manager's completion handler —
## a full decrypt+parse of the save inside one frame.
func write_async(path: String, data: Dictionary, fingerprint_data: Dictionary = {}, verify := false) -> void:
	if provider == null or not provider.has_method("serialize"):
		# Still report through write_finished: awaiters must not hang.
		_queue_job({"path": path, "bytes": PackedByteArray(), "force_error": ERR_UNCONFIGURED})
		return
	var job := {"path": path, "data": data, "provider": provider,
		"context": _context(path), "compression": "none", "verify": verify}
	if not fingerprint_data.is_empty():
		# The manager's skip-if-unchanged fingerprint (var_to_bytes +
		# SHA-256 over the whole encoded save) runs in the worker job
		# instead of on the main thread; the result lands in
		# last_fingerprint before write_finished. fingerprint_data is a
		# detached, read-only encoded Dictionary, like `data`.
		job["fingerprint_data"] = fingerprint_data
	_queue_job(job)


## Background write of bytes that are ALREADY serialised + compressed
## (the staged autosave prepares them on its own worker). Same queue,
## same atomic write, same write_finished as write_async().
func write_async_bytes(path: String, bytes: PackedByteArray, verify := false) -> void:
	_queue_job({"path": path, "bytes": bytes, "verify": verify})


func _queue_job(job: Dictionary) -> void:
	if _write_task != -1 or _emitting_completion:
		_queued_jobs.append(job)
		return
	_start_job(job)


## Wait for any running write to finish (before load / quit / profile switch).
func wait_writes() -> void:
	while _write_task != -1 or not _queued_jobs.is_empty():
		if _write_task != -1:
			var task_id := _write_task
			var serial := _active_serial
			WorkerThreadPool.wait_for_task_completion(task_id)
			var job := _active_job
			_complete_job(serial, str(job.get("path", "")), int(job.get("result", ERR_BUG)))
		if _write_task == -1 and not _queued_jobs.is_empty():
			_start_job(_queued_jobs.pop_front())


func is_writing() -> bool:
	return _write_task != -1 or not _queued_jobs.is_empty()


## The real write: tmp -> backup chain -> rename. Safe against interruption.
## Thread-safe: it only touches its arguments and files.
## rotate_backups = false writes the file WITHOUT rotating its own backup chain
## (used when copying a backup to another slot: the destination backup must not
## push the destination's own backups around).
func _write_bytes(path: String, bytes: PackedByteArray, rotate_backups := true) -> Error:
	# a size refusal is ERR_PARAMETER_RANGE_ERROR,
	# not ERR_FILE_CANT_OPEN — the file opened fine; the payload is over
	# the max_save_bytes cap. (Godot 4.7 has no ERR_FILE_TOO_BIG, so the
	# range error is the honest distinct code for "too big to write".)
	if bytes.size() > max_read_bytes:
		return ERR_PARAMETER_RANGE_ERROR
	# A FIFO/socket/directory squatting on the save name, its
	# checksum sidecar or a backup-chain name was renamed
	# aside and deleted by the install/rotation while the
	# write reported success. Refuse before touching
	# anything; a dangling link still installs over the link
	# entry, as before.
	if Util.existing_nonfile_entry(path) \
			or Util.existing_nonfile_entry(path + CHECKSUM_SUFFIX) \
			or Util.existing_nonfile_entry(path + OLD_SUFFIX) \
			or Util.existing_nonfile_entry(path + CHECKSUM_SUFFIX + OLD_SUFFIX):
		return ERR_FILE_CANT_WRITE
	for bak_i in range(1, MAX_BACKUPS + 1):
		var bak_path := backup_name(path, bak_i)
		if Util.existing_nonfile_entry(bak_path) \
				or Util.existing_nonfile_entry(bak_path + CHECKSUM_SUFFIX) \
				or Util.existing_nonfile_entry(bak_path + OLD_SUFFIX) \
				or Util.existing_nonfile_entry(bak_path + CHECKSUM_SUFFIX + OLD_SUFFIX):
			return ERR_FILE_CANT_WRITE
	var base := path.get_base_dir()
	# the folder is (re)created here, not only in setup()/set_dir():
	# a player (or a cleaner, or the game itself) can delete the saves folder
	# mid-session, and without this every later save failed ERR_CANT_OPEN
	# on DirAccess.open(base) below. Recreating is idempotent and cheap.
	DirAccess.make_dir_recursive_absolute(base)
	var d := DirAccess.open(base)
	if d == null:
		return ERR_CANT_OPEN
	var fname := path.get_file()
	var checksum := _bytes_hash(bytes)
	var txn_err := _write_transaction(path, checksum, bytes.size())
	if txn_err != OK:
		return txn_err
	var tmp := path + ".tmp"
	var sum_stage := (fname + CHECKSUM_SUFFIX + STAGE_SUFFIX) if checksum_enabled else ""
	var f := _open(tmp, FileAccess.WRITE)
	if f == null:
		var open_err := FileAccess.get_open_error()
		_abort_write(d, path, sum_stage)
		return open_err if open_err != OK else ERR_CANT_OPEN
	f.store_buffer(bytes)
	f.flush()
	f.close()
	var written_payload := _read_payload(tmp)
	if written_payload.is_empty() or _bytes_hash(written_payload) != checksum:
		_abort_write(d, path, sum_stage)
		return ERR_FILE_CORRUPT
	if checksum_enabled:
		var stage_err := _write_text_verified(base.path_join(sum_stage), checksum)
		if stage_err != OK:
			_abort_write(d, path, sum_stage)
			return stage_err
	# Rotation is journaled separately from the primary transaction. If the
	# process stops after one backup moved but before the primary is committed,
	# recovery can restore the complete previous chain. With backup_count 0
	# there is no chain to rotate, so the whole journaled step is skipped.
	if rotate_backups and backup_count > 0:
		var rotation_started := _begin_rotation_transaction(path, base, fname, checksum)
		if rotation_started != OK:
			_abort_write(d, path, sum_stage)
			return rotation_started
		var rotate_err := _rotate_backups(d, base, fname)
		if rotate_err != OK:
			_restore_rotation_transaction(path)
			_abort_write(d, path, sum_stage)
			return rotate_err
	var tmp_hash := _raw_hash(tmp)
	var sum_hash := _raw_hash(base.path_join(sum_stage)) if checksum_enabled else ""
	if tmp_hash == "" or (checksum_enabled and sum_hash == ""):
		_abort_write(d, path, sum_stage)
		return ERR_FILE_CORRUPT
	var commit_err := _install_pair(d, base, fname + ".tmp", sum_stage, fname, tmp_hash, sum_hash)
	if commit_err != OK:
		_restore_rotation_transaction(path)
		# _install_pair already restored the previous save. If the current save is
		# somehow still missing, keep tmp + txn so recover_transaction() can use them.
		if d.file_exists(fname):
			_abort_write(d, path, sum_stage)
		return commit_err
	if rotate_backups and backup_count > 0:
		_finish_rotation_transaction(path)
	_remove_transaction(path)
	return OK


## Discard an unfinished write. Only ever removes files that belong to the NEW save
## (tmp, staged checksum, transaction record) - never the current save or a backup.
func _abort_write(d: DirAccess, path: String, sum_stage: String) -> void:
	if FileAccess.file_exists(path + ".tmp"):
		DirAccess.remove_absolute(path + ".tmp")
	if sum_stage != "" and d.file_exists(sum_stage) \
			and not Util.existing_nonfile_entry(d.get_current_dir().path_join(sum_stage)):
		d.remove(sum_stage)
	_remove_transaction(path)


func _begin_rotation_transaction(path: String, base: String, fname: String, checksum: String) -> Error:
	if not FileAccess.file_exists(base.path_join(fname)):
		return OK
	var manifest_path := path + ROTATION_SUFFIX
	var entries: Array = []
	for i in range(1, mini(backup_count, 1) + 1):
		var target := backup_name(fname, i)
		var source := base.path_join(target)
		entries.append({"target": target, "data": target + ROTATION_COPY_SUFFIX,
			"sum": target + ROTATION_COPY_SUFFIX + CHECKSUM_SUFFIX,
			"had_data": FileAccess.file_exists(source),
			"had_sum": FileAccess.file_exists(source + CHECKSUM_SUFFIX)})
	var meta := {"version": 1, "path": path, "checksum": checksum,
		"phase": "preparing", "entries": entries}
	var err := _write_rotation_manifest(manifest_path, meta)
	if err != OK:
		return err
	for entry in entries:
		var target_path := base.path_join(str(entry["target"]))
		if bool(entry["had_data"]) and not _copy_file(target_path, base.path_join(str(entry["data"]))):
			_cleanup_rotation_transaction(path, entries)
			return ERR_CANT_OPEN
		if bool(entry["had_sum"]) and not _copy_file(target_path + CHECKSUM_SUFFIX, base.path_join(str(entry["sum"]))):
			_cleanup_rotation_transaction(path, entries)
			return ERR_CANT_OPEN
	meta["phase"] = "rotating"
	err = _write_rotation_manifest(manifest_path, meta)
	if err != OK:
		_cleanup_rotation_transaction(path, entries)
	return err


func _write_rotation_manifest(path: String, meta: Dictionary) -> Error:
	if Util.existing_nonfile_entry(path):
		return ERR_FILE_CANT_WRITE
	_unlink_if_link(path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	var text := JSON.stringify(meta)
	f.store_string(text)
	f.flush()
	f.close()
	var check := FileAccess.open(path, FileAccess.READ)
	if check == null:
		return ERR_FILE_CANT_READ
	var parsed: Variant = JSON.parse_string(check.get_as_text())
	check.close()
	return OK if typeof(parsed) == TYPE_DICTIONARY else ERR_FILE_CORRUPT


func _finish_rotation_transaction(path: String) -> void:
	var meta: Variant = _read_rotation_meta(path)
	if typeof(meta) == TYPE_DICTIONARY and _valid_rotation_entries(path, meta.get("entries", [])):
		_cleanup_rotation_transaction(path, meta.get("entries", []))


func _restore_rotation_transaction(path: String) -> void:
	var meta: Variant = _read_rotation_meta(path)
	if typeof(meta) != TYPE_DICTIONARY:
		return
	var base := path.get_base_dir()
	var d := DirAccess.open(base)
	if d == null:
		return
	var entries: Variant = meta.get("entries", [])
	if not _valid_rotation_entries(path, entries):
		_log_warn("storage", "ignored malformed backup rotation journal: " + path.get_file())
		return
	var restored_all := true
	for entry in entries:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var target := str(entry.get("target", ""))
		if target == "":
			continue
		var source_path := str(entry.get("data", ""))
		var source_sum := str(entry.get("sum", ""))
		var had_data := bool(entry.get("had_data", false))
		var had_sum := bool(entry.get("had_sum", false))
		if had_data:
			if not d.file_exists(source_path) or d.file_exists(source_path + CHECKSUM_SUFFIX) != had_sum:
				restored_all = false
				_log_warn("storage", "rotation recovery copy is incomplete for " + target)
				continue
			if _replace_with_copy(d, base, source_path, target) != OK \
					or _raw_hash(base.path_join(target)) != _raw_hash(base.path_join(source_path)) \
					or (had_sum and _raw_hash(base.path_join(target + CHECKSUM_SUFFIX)) != _raw_hash(base.path_join(source_sum))):
				restored_all = false
				_log_warn("storage", "could not restore rotated backup " + target)
		else:
			if had_sum:
				restored_all = false
				_log_warn("storage", "rotation journal has a checksum without data for " + target)
				continue
			if d.file_exists(target) and d.remove(target) != OK:
				restored_all = false
			if d.file_exists(target + CHECKSUM_SUFFIX) and d.remove(target + CHECKSUM_SUFFIX) != OK:
				restored_all = false
			if d.file_exists(target) or d.file_exists(target + CHECKSUM_SUFFIX):
				restored_all = false
	if restored_all:
		_cleanup_rotation_transaction(path, entries)
	else:
		_log_warn("storage", "backup rotation rollback is incomplete; recovery journal and copies were retained")


func _cleanup_rotation_transaction(path: String, entries: Variant) -> void:
	var base := path.get_base_dir()
	var d := DirAccess.open(base)
	if d != null and _valid_rotation_entries(path, entries):
		for entry in entries:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			_remove_if_exists(d, str(entry.get("data", "")))
			_remove_if_exists(d, str(entry.get("sum", "")))
	if FileAccess.file_exists(path + ROTATION_SUFFIX):
		DirAccess.remove_absolute(path + ROTATION_SUFFIX)


func _valid_rotation_entries(path: String, entries: Variant) -> bool:
	# the journal was judged against the CURRENT backup_count,
	# so lowering backup_count between a crash and recovery made a
	# perfectly good journal "malformed" and the rotation was never
	# rolled back. Any 1..MAX_BACKUPS distinct backup targets are a
	# plausible journal; the names themselves are still exact.
	if typeof(entries) != TYPE_ARRAY or entries.is_empty() or entries.size() > MAX_BACKUPS:
		return false
	var fname := path.get_file()
	var allowed := {}
	for i in range(1, 2):
		allowed[backup_name(fname, i)] = true
	var seen := {}
	for entry in entries:
		if typeof(entry) != TYPE_DICTIONARY:
			return false
		if typeof(entry.get("target", null)) != TYPE_STRING \
				or typeof(entry.get("data", null)) != TYPE_STRING \
				or typeof(entry.get("sum", null)) != TYPE_STRING:
			return false
		var target := str(entry["target"])
		var data_copy := str(entry["data"])
		var sum_copy := str(entry["sum"])
		if not allowed.has(target) or seen.has(target):
			return false
		if data_copy != target + ROTATION_COPY_SUFFIX:
			return false
		if sum_copy != data_copy + CHECKSUM_SUFFIX:
			return false
		if typeof(entry.get("had_data", null)) != TYPE_BOOL or typeof(entry.get("had_sum", null)) != TYPE_BOOL:
			return false
		seen[target] = true
	return seen.size() == entries.size()


func _read_rotation_meta(path: String) -> Variant:
	var manifest := path + ROTATION_SUFFIX
	if not FileAccess.file_exists(manifest):
		return null
	var f := FileAccess.open(manifest, FileAccess.READ)
	if f == null:
		return null
	# rotation journals are a few hundred bytes; cap the read.
	if f.get_length() > 1048576:
		f.close()
		return null
	var result: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return result


func _recover_rotation_transaction(path: String) -> void:
	var meta: Variant = _read_rotation_meta(path)
	if typeof(meta) != TYPE_DICTIONARY:
		return
	var entries: Variant = meta.get("entries", [])
	if typeof(meta.get("phase", null)) == TYPE_STRING and str(meta["phase"]) == "preparing":
		_cleanup_rotation_transaction(path, entries)
		return
	var expected := str(meta["checksum"]) if typeof(meta.get("checksum", null)) == TYPE_STRING else ""
	var current := _read_payload(path)
	var committed := not current.is_empty() and expected != "" and _bytes_hash(current) == expected
	if committed:
		_finish_rotation_transaction(path)
	else:
		_restore_rotation_transaction(path)


## Shift the backup chain by one. Runs from the oldest slot to the newest, copying
## `src` over `dst` only through a verified staged copy.
func _rotate_backups(d: DirAccess, base: String, fname: String) -> Error:
	if not d.file_exists(fname):
		return OK
	for i in range(mini(backup_count, 1), 0, -1):
		var src := fname if i == 1 else backup_name(fname, i - 1)
		var dst := backup_name(fname, i)
		if not d.file_exists(src):
			continue
		# A source that fails its own checksum must not overwrite an older good backup.
		if not _source_is_sound(base.path_join(src)):
			_log_warn("storage", "backup rotation skipped an unreadable or corrupt source: " + src)
			continue
		var err := _replace_with_copy(d, base, src, dst)
		if err != OK:
			_log_error("storage", "backup rotation failed (%s -> %s): %d" % [src, dst, err])
			return err
	return OK


## rotate `path`'s backup chain exactly like a local write
## does (journaled, checksum-verified sources), for an installer
## that replaces the file with verbatim bytes afterwards — the
## cloud download install. Before this, a cloud install overwrote
## the local save with NO backup rotation, so the pre-download
## local copy was unrecoverable even though backup_count > 0.
## `new_payload_sha` is the SHA-256 of the incoming decrypted
## payload, recorded in the rotation journal so crash recovery can
## tell whether the install committed. Pair with
## finish_install_rotation() on success / abort_install_rotation()
## on failure. No-op (OK) with backup_count 0 or no existing file.
func rotate_backups_for_install(path: String, new_payload_sha: String) -> Error:
	return ERR_UNAUTHORIZED  # Lite: no cloud install path in this build


func finish_install_rotation(path: String) -> void:
	_finish_rotation_transaction(path)


func abort_install_rotation(path: String) -> void:
	_restore_rotation_transaction(path)


## True if the file decodes and (when it has a checksum sidecar) matches it.
func _source_is_sound(path: String) -> bool:
	var payload := _read_payload(path)
	if payload.is_empty():
		return false
	return _checksum_matches(path, payload)


## Copy `src` (+ its checksum sidecar) to `dst`, verify byte-for-byte, then install.
## `dst` is untouched unless the verified copy exists.
func _replace_with_copy(d: DirAccess, base: String, src: String, dst: String) -> Error:
	var stage := dst + STAGE_SUFFIX
	var sum_stage := dst + CHECKSUM_SUFFIX + STAGE_SUFFIX
	var src_sum := src + CHECKSUM_SUFFIX
	_remove_if_exists(d, stage)
	_remove_if_exists(d, sum_stage)
	var src_hash := _raw_hash(base.path_join(src))
	if src_hash == "":
		return ERR_FILE_CORRUPT
	if not _copy_file(base.path_join(src), base.path_join(stage)) or _raw_hash(base.path_join(stage)) != src_hash:
		_remove_if_exists(d, stage)
		return ERR_FILE_CANT_WRITE
	var have_sum := d.file_exists(src_sum)
	var sum_hash := ""
	if have_sum:
		sum_hash = _raw_hash(base.path_join(src_sum))
		if sum_hash == "" or not _copy_file(base.path_join(src_sum), base.path_join(sum_stage)) \
				or _raw_hash(base.path_join(sum_stage)) != sum_hash:
			_remove_if_exists(d, stage)
			_remove_if_exists(d, sum_stage)
			return ERR_FILE_CANT_WRITE
	var err := _install_pair(d, base, stage, sum_stage if have_sum else "", dst, src_hash, sum_hash)
	if err != OK:
		_remove_if_exists(d, stage)
		_remove_if_exists(d, sum_stage)
	return err


## Replace `target` (and its checksum sidecar) with already-verified staged files.
## The existing files are only renamed aside (.old) and are deleted after the new
## ones are installed AND re-verified. On any failure the old files are put back and
## the new ones return to their staging names. `staged_sum == ""` means the target
## must end up without a sidecar. Names are relative to `d` / `base`.
func _install_pair(d: DirAccess, base: String, staged: String, staged_sum: String, target: String, expected_hash: String, expected_sum_hash: String) -> Error:
	var target_sum := target + CHECKSUM_SUFFIX
	# Same occupant rule at the install itself (restore /
	# slot copy reach here without _write_bytes): a non-file
	# entry on the target or its sidecar is never renamed
	# aside and destroyed.
	var old := target + OLD_SUFFIX
	var old_sum := target_sum + OLD_SUFFIX
	# The .old aside names too: settling a FIFO/socket squatting
	# there deleted it while the install reported success.
	if Util.existing_nonfile_entry(base.path_join(target)) \
			or Util.existing_nonfile_entry(base.path_join(target_sum)) \
			or Util.existing_nonfile_entry(base.path_join(old)) \
			or Util.existing_nonfile_entry(base.path_join(old_sum)):
		return ERR_FILE_CANT_WRITE
	# Leftovers of an interrupted install: restore if the target is missing, else drop.
	if _settle_aside(d, target) != OK or _settle_aside(d, target_sum) != OK:
		return ERR_FILE_CANT_WRITE
	var had_t := d.file_exists(target)
	var had_s := d.file_exists(target_sum)
	# Remember the previous pair's hashes so a rollback can PROVE it
	# restored that pair, not just files with the right names.
	var old_hash := _raw_hash(base.path_join(target)) if had_t else ""
	var old_sum_hash := _raw_hash(base.path_join(target_sum)) if had_s else ""
	if had_t and d.rename(target, old) != OK:
		return ERR_FILE_CANT_WRITE
	if had_s and d.rename(target_sum, old_sum) != OK:
		_rollback_install(d, staged, staged_sum, target, had_t, had_s, false, false, old_hash, old_sum_hash)
		return ERR_FILE_CANT_WRITE
	var installed_t := false
	var installed_s := false
	var err: Error = d.rename(staged, target)
	if err == OK:
		installed_t = true
		if staged_sum != "":
			err = d.rename(staged_sum, target_sum)
			installed_s = err == OK
	var good := err == OK \
		and _raw_hash(base.path_join(target)) == expected_hash \
		and (_raw_hash(base.path_join(target_sum)) == expected_sum_hash if staged_sum != "" else not d.file_exists(target_sum))
	if not good:
		var rollback_err := _rollback_install(d, staged, staged_sum, target, had_t, had_s, installed_t, installed_s, old_hash, old_sum_hash)
		if rollback_err != OK:
			_log_error("storage", "install of " + target + " failed AND its rollback could not be verified; the .old files were kept as repair evidence")
		return err if err != OK else ERR_FILE_CORRUPT
	# Committed and verified: only now may the previous files be dropped.
	# The drop is verified; a leftover .old is settled on next recovery,
	# so it warns instead of failing an install that already committed.
	if had_t and _remove_verified_name(d, old) != OK:
		_log_warn("storage", "could not remove " + old + " (cleaned up on next recovery)")
	if had_s and _remove_verified_name(d, old_sum) != OK:
		_log_warn("storage", "could not remove " + old_sum + " (cleaned up on next recovery)")
	return OK


## Undo a failed _install_pair: staged files go back to their staging
## names, the previous pair comes back from .old. Every rename is
## checked and the restored pair is verified (presence + the hashes
## captured before the install). On any mismatch the .old evidence is
## KEPT (never deleted here) and an Error is returned.
func _rollback_install(d: DirAccess, staged: String, staged_sum: String, target: String, had_t: bool, had_s: bool, installed_t: bool, installed_s: bool, old_hash := "", old_sum_hash := "") -> Error:
	var target_sum := target + CHECKSUM_SUFFIX
	var old := target + OLD_SUFFIX
	var old_sum := target_sum + OLD_SUFFIX
	var first_error := OK
	if installed_s:
		if not d.file_exists(target_sum) or staged_sum == "" \
				or d.rename(target_sum, staged_sum) != OK:
			first_error = ERR_FILE_CANT_WRITE
	if installed_t:
		if not d.file_exists(target) or d.rename(target, staged) != OK:
			first_error = ERR_FILE_CANT_WRITE
	if had_t and d.file_exists(old) and not _occupied(d, target):
		if d.rename(old, target) != OK:
			first_error = ERR_FILE_CANT_WRITE
	if had_s and d.file_exists(old_sum) and not _occupied(d, target_sum):
		if d.rename(old_sum, target_sum) != OK:
			first_error = ERR_FILE_CANT_WRITE
	# Verify the pair that is actually in place now.
	if d.file_exists(target) != had_t or d.file_exists(target_sum) != had_s:
		first_error = ERR_FILE_CANT_WRITE
	var base := d.get_current_dir()
	if first_error == OK and had_t and old_hash != "" \
			and _raw_hash(base.path_join(target)) != old_hash:
		first_error = ERR_FILE_CORRUPT
	if first_error == OK and had_s and old_sum_hash != "" \
			and _raw_hash(base.path_join(target_sum)) != old_sum_hash:
		first_error = ERR_FILE_CORRUPT
	if first_error != OK:
		_log_error("storage", "could not verify the rollback of " + target + " after a failed install; " + old + " / " + old_sum + " were kept as repair evidence")
	return first_error


## `name.old` left over from an interrupted install: put it back if `name` is
## missing, otherwise it is stale and removed.
func _settle_aside(d: DirAccess, name: String) -> Error:
	var old := name + OLD_SUFFIX
	# A FIFO/socket on the .old name is an occupant, never a
	# leftover to delete or rename into place.
	if Util.existing_nonfile_entry(d.get_current_dir().path_join(old)):
		return ERR_FILE_CANT_WRITE
	if not _occupied(d, old):
		return OK
	if _occupied(d, name):
		return _remove_verified_name(d, old)
	if not d.file_exists(old):
		return ERR_FILE_CANT_WRITE  # a directory squats on the .old name
	return d.rename(old, name)


## True when `name` (relative to `d`) is occupied by a file OR a
## directory — a squatted directory blocks a rename just the same.
func _occupied(d: DirAccess, name: String) -> bool:
	if d.file_exists(name):
		return true
	return DirAccess.dir_exists_absolute(
			ProjectSettings.globalize_path(d.get_current_dir().path_join(name)))


## Remove `name` (relative to `d`) and verify it is actually gone.
## OK when it was already absent. A directory squatting on the name
## only counts as removed when it really went.
func _remove_verified_name(d: DirAccess, name: String) -> Error:
	# Never cleanup-delete a FIFO/socket occupant (the .old
	# settle did, while the write reported success).
	if Util.existing_nonfile_entry(d.get_current_dir().path_join(name)):
		return ERR_FILE_CANT_WRITE
	if not _occupied(d, name):
		return OK
	var err := d.remove(name)
	if _occupied(d, name):
		return err if err != OK else ERR_FILE_CANT_WRITE
	return OK


## Path twin of _remove_verified_name().
func _remove_verified_path(path: String) -> Error:
	if Util.existing_nonfile_entry(path):
		return ERR_FILE_CANT_WRITE
	if not FileAccess.file_exists(path) \
			and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
		return OK
	var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	if FileAccess.file_exists(path) \
			or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
		return err if err != OK else ERR_FILE_CANT_WRITE
	return OK


func _remove_if_exists(d: DirAccess, name: String) -> void:
	# Never cleanup-delete a FIFO/socket occupant: a failed
	# checksum stage write removed the squatting FIFO and
	# reported only the write error.
	if Util.existing_nonfile_entry(d.get_current_dir().path_join(name)):
		return
	if d.file_exists(name):
		d.remove(name)


## SHA-256 of the file's raw on-disk bytes ("" if unreadable, empty or too big).
func _raw_hash(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var length := f.get_length()
	if length <= 0 or length > max_read_bytes + 4096:
		f.close()
		return ""
	# stream the hash in chunks. _raw_hash runs several times per
	# backup rotation / install verify, and loading the whole file
	# (up to the 64 MB cap) just to hash it was the rotation's peak
	# allocation. Same digest, same "" on a short read.
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	var remaining := length
	while remaining > 0:
		var chunk := f.get_buffer(mini(262144, remaining))
		if chunk.is_empty():
			f.close()
			return ""
		h.update(chunk)
		remaining -= chunk.size()
	f.close()
	return h.finish().hex_encode()


## Write a small text file and read it back to confirm.
func _write_text_verified(path: String, text: String) -> Error:
	if Util.existing_nonfile_entry(path):
		return ERR_FILE_CANT_WRITE
	_unlink_if_link(path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(text)
	f.flush()
	f.close()
	var r := FileAccess.open(path, FileAccess.READ)
	if r == null:
		return ERR_FILE_CANT_READ
	var back := r.get_as_text().strip_edges()
	r.close()
	return OK if back == text else ERR_FILE_CORRUPT


func _start_job(job: Dictionary) -> void:
	_job_serial += 1
	job["serial"] = _job_serial
	job["result"] = ERR_BUG
	_active_serial = _job_serial
	_active_job = job
	_keep_alive = self
	_write_task = WorkerThreadPool.add_task(_run_job.bind(job))


func _run_job(job: Dictionary) -> void:
	var stages := {}
	var t0 := Time.get_ticks_usec()
	var bytes: PackedByteArray = job.get("bytes", PackedByteArray())
	if job.has("force_error"):
		job["payload_size"] = 0
		job["stage_ms"] = stages
		job["result"] = int(job["force_error"])
		_job_done.call_deferred(int(job["serial"]), str(job["path"]), int(job["force_error"]))
		return
	if not job.has("bytes"):
		# a provider returning a non-bytes value aborted the
		# worker before _job_done, wedging the queue (is_writing()
		# forever, no write_finished, awaiters hanging).
		var produced: Variant = job["provider"].serialize(job["data"], job["context"]) \
			if job.get("provider") != null and job["provider"].has_method("serialize") else null
		if typeof(produced) != TYPE_PACKED_BYTE_ARRAY:
			job["payload_size"] = 0
			job["stage_ms"] = stages
			job["result"] = ERR_INVALID_DATA
			_job_done.call_deferred(int(job["serial"]), str(job["path"]), ERR_INVALID_DATA)
			return
		bytes = produced
		stages["serialize"] = float(Time.get_ticks_usec() - t0) / 1000.0
		t0 = Time.get_ticks_usec()
		stages["compress"] = float(Time.get_ticks_usec() - t0) / 1000.0
		job["bytes"] = bytes
	if job.has("fingerprint_data"):
		t0 = Time.get_ticks_usec()
		var _fp_ctx := HashingContext.new()
		_fp_ctx.start(HashingContext.HASH_SHA256)
		_fp_ctx.update(var_to_bytes(job["fingerprint_data"]))
		job["fingerprint"] = _fp_ctx.finish().hex_encode()
		stages["fingerprint"] = float(Time.get_ticks_usec() - t0) / 1000.0
	job["payload_size"] = bytes.size()
	t0 = Time.get_ticks_usec()
	var err := _write_bytes(job["path"], bytes)
	stages["write"] = float(Time.get_ticks_usec() - t0) / 1000.0
	if err == OK and bool(job.get("verify", false)):
		t0 = Time.get_ticks_usec()
		var verdict := _verify_detached(str(job["path"]), job.get("provider", provider), password, integrity_key, true)
		stages["verify"] = float(Time.get_ticks_usec() - t0) / 1000.0
		if not bool(verdict.get("ok", false)):
			err = ERR_FILE_CORRUPT
	job["stage_ms"] = stages
	job["result"] = int(err)
	_job_done.call_deferred(int(job["serial"]), str(job["path"]), int(err))


func _job_done(serial: int, path: String, err: int) -> void:
	if serial <= _completed_serial or serial != _active_serial or _active_job.is_empty():
		return
	if _write_task != -1:
		WorkerThreadPool.wait_for_task_completion(_write_task)
	_complete_job(serial, path, err)


func _complete_job(serial: int, path: String, err: int) -> void:
	if serial <= _completed_serial or serial != _active_serial:
		return
	_completed_serial = serial
	_write_task = -1
	last_payload_size = int(_active_job.get("payload_size", last_payload_size))
	last_fingerprint = str(_active_job.get("fingerprint", ""))
	last_stage_ms = (_active_job.get("stage_ms", {}) as Dictionary).duplicate()
	_active_job.clear()
	if err != OK:
		_log_error("storage", "async write failed for " + path + ": " + str(err))
	# Emit BEFORE starting the next queued job: handlers read
	# last_payload_size / last_fingerprint / last_stage_ms for THIS
	# write, and a handler that drains the queue (delete_file ->
	# wait_writes) must not complete a newer write nested inside this
	# completion, reversing saved/save_failed order. Jobs queued by
	# handlers wait in _queued_jobs (see _queue_job) and start below,
	# so two workers never run at once.
	_emitting_completion = true
	write_finished.emit(path, err)
	_emitting_completion = false
	if not _queued_jobs.is_empty():
		_start_job(_queued_jobs.pop_front())
	else:
		_keep_alive = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _write_task != -1:
		# RefCounted PREDELETE cannot call methods on itself (the script
		# instance is already detached), so wait inline: the worker
		# finishes the file write before this object disappears. Queued
		# jobs are drained properly by whoever owns the storage
		# (SaveManager._exit_tree / the cloud backend) calling
		# wait_writes() while it is still alive.
		WorkerThreadPool.wait_for_task_completion(_write_task)


# ====================== Reading ======================

## Worker-safe read: the candidate walk of read() with every piece of
## live state passed in explicitly — no wait_writes(), no recovery, no
## write-back, no last_read_* mutation, no logging (warnings are
## returned for the main thread to log). The caller must have waited
## for writes and run recover_transaction(path) on the main thread
## first, and must only pass a built-in provider (binary/var_text/json
## deserialize is pure data work; a custom provider is user code and is
## never called on a worker). Returns {data, tampered, error, source,
## stored_bytes, warnings, raw_stamp}: stored_bytes is only filled when
## a backup/tmp supplied the data (the main thread performs the
## recovery write-back with it, exactly like read()); raw_stamp is the
## SHA-256 of the source file's raw on-disk bytes when want_raw_stamp.
func read_detached(path: String, p_provider, p_password: String, p_ikey: String, p_checksum: bool, p_max_bytes: int, want_raw_stamp := false) -> Dictionary:
	var out := {"data": {}, "tampered": false, "error": OK, "source": "",
		"stored_bytes": PackedByteArray(), "warnings": [], "raw_stamp": ""}
	for p in candidate_paths(path):
		if not FileAccess.file_exists(p):
			continue
		var f := _open_with(p, FileAccess.READ, p_password)
		if f == null:
			out["tampered"] = true
			continue
		var file_len := f.get_length()
		if file_len > p_max_bytes:
			f.close()
			(out["warnings"] as Array).append("save file over the size limit (%d bytes > %d bytes), refused: %s" % [file_len, p_max_bytes, p.get_file()])
			out["error"] = ERR_PARAMETER_RANGE_ERROR
			out["tampered"] = true
			continue
		var bytes := f.get_buffer(f.get_length())
		f.close()
		if p.ends_with(".tmp") and not _tmp_matches_transaction(path, bytes):
			out["error"] = ERR_FILE_CORRUPT
			out["tampered"] = true
			(out["warnings"] as Array).append("unverifiable leftover tmp ignored: " + p.get_file())
			continue
		if p_checksum and not _checksum_matches(p, bytes):
			out["error"] = ERR_FILE_CORRUPT
			out["tampered"] = true
			(out["warnings"] as Array).append("checksum failed: " + p.get_file())
			continue
		var ctx := {"path": p, "ikey": p_ikey}
		var payload := Compression.decode_if(bytes)
		if payload.is_empty():
			out["tampered"] = true
			out["error"] = ERR_FILE_CORRUPT
			(out["warnings"] as Array).append("compressed save failed to decompress: " + p.get_file())
			continue
		var parsed: Dictionary = p_provider.deserialize(payload, ctx)
		if not parsed.is_empty():
			out["data"] = parsed
			out["source"] = p
			if p != path:
				out["tampered"] = true
				out["stored_bytes"] = bytes
			if want_raw_stamp:
				out["raw_stamp"] = _raw_hash(p)
			return out
		out["tampered"] = true
		out["error"] = int(ctx.get("error", ERR_FILE_CORRUPT))
		if bool(ctx.get("tampered", false)):
			(out["warnings"] as Array).append("file failed its integrity check: " + p.get_file())
	return out


## Worker-safe verify of the primary file: read payload, checksum,
## decompress, deserialize, signature verdict — pure given explicit
## config. Returns {ok, tampered, error}.
func _verify_detached(path: String, p_provider, p_password: String, p_ikey: String, p_checksum: bool) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "tampered": false, "error": ERR_FILE_NOT_FOUND}
	var bytes := _read_payload_with(path, p_password)
	if bytes.is_empty() or (p_checksum and not _checksum_matches(path, bytes)):
		return {"ok": false, "tampered": true, "error": ERR_FILE_CORRUPT}
	var ctx := {"path": path, "ikey": p_ikey}
	var decoded: Dictionary = p_provider.deserialize(Compression.decode_if(bytes), ctx)
	var tampered := bool(ctx.get("tampered", false))
	var ok := not decoded.is_empty() and not tampered
	return {"ok": ok, "tampered": not ok,
		"error": OK if ok else int(ctx.get("error", ERR_FILE_CORRUPT))}


## Read a path: the main file first, then the backups in order.
## Returns {} if all of them fail. last_read_tampered says whether the main file was corrupt.
func read(path: String, allow_recovery_writeback := true) -> Dictionary:
	# Recovery must never inspect or repair a path while an older async write is
	# still rotating that same file (or one of its backups).
	wait_writes()
	last_read_tampered = false
	last_read_error = OK
	if recovery_enabled:
		recover_transaction(path)
	for p in candidate_paths(path):
		if not FileAccess.file_exists(p):
			continue
		var f := _open(p, FileAccess.READ)
		if f == null:
			last_read_tampered = true
			continue
		var _file_len := f.get_length()
		if _file_len > max_read_bytes:
			f.close()
			# same size refusal as _write_bytes — the
			# file is over the size limit, not unopenable.
			# a refused read warns — the size limit
			# is an internal constant now (64 MB), so hitting it must be loud.
			_log_warn("storage", "save file over the size limit (%d bytes > %d bytes), refused: %s" % [_file_len, max_read_bytes, p.get_file()])
			last_read_error = ERR_PARAMETER_RANGE_ERROR
			last_read_tampered = true
			continue
		var bytes := f.get_buffer(f.get_length())
		f.close()
		if p.ends_with(".tmp") and not _tmp_matches_transaction(path, bytes):
			# A leftover .tmp has no checksum sidecar of its own, so an
			# interrupted write is indistinguishable from a complete one
			# without the transaction record (.txn) that carries the payload's
			# size and SHA-256. Never trust an unverifiable .tmp over a backup.
			last_read_error = ERR_FILE_CORRUPT
			last_read_tampered = true
			_log_warn("storage", "unverifiable leftover tmp ignored: " + p.get_file())
			continue
		if checksum_enabled and not _checksum_matches(p, bytes):
			last_read_error = ERR_FILE_CORRUPT
			last_read_tampered = true
			_log_warn("storage", "checksum failed: " + p.get_file())
			continue
		var ctx := _context(p)
		# a compressed file decodes here; anything else passes
		# through unchanged, so old uncompressed saves load as before. The
		# recovery re-write below still writes the STORED bytes, not the
		# decoded ones — the file on disk keeps its own form.
		var payload := Compression.decode_if(bytes)
		if payload.is_empty():
			last_read_tampered = true
			last_read_error = ERR_FILE_CORRUPT
			_log_warn("storage", "compressed save failed to decompress: " + p.get_file())
			continue
		var parsed: Dictionary = provider.deserialize(payload, ctx)
		if not parsed.is_empty():
			if p != path:
				last_read_tampered = true  # reading from a backup
				# a fallback-provider read must never heal the
				# primary with bytes that provider merely parsed —
				# garbage dictionaries overwrote the real save.
				var recovery_err := _write_bytes(path, bytes) if allow_recovery_writeback else ERR_SKIP
				if recovery_err == OK:
					recovery_report.append({"path": path, "source": p, "reason": "primary_corrupt"})
				else:
					_log_warn("storage", "automatic recovery could not replace " + path)
			return parsed
		last_read_tampered = true
		last_read_error = int(ctx.get("error", ERR_FILE_CORRUPT))
		if bool(ctx.get("tampered", false)):
			_log_warn("storage", "file failed its integrity check: " + p.get_file())
	return {}


## Same as read but with another provider (fallback when the active format is not the one the file was saved with).
func read_with(path: String, alt_provider) -> Dictionary:
	var saved: Variant = provider
	provider = alt_provider
	var out := read(path, false)
	provider = saved
	return out


func file_exists(path: String) -> bool:
	return FileAccess.file_exists(path)


## Backup indices enumerated for DELETION / trash / existence checks.
## Deliberately independent of MAX_BACKUPS: a Lite install (one
## backup) opening a folder written by Full must still delete, trash
## and detect .bak2-.bak10 and their companions, or deleted saves
## resurrect from the leftovers. Writing/rotation still honours
## MAX_BACKUPS; only enumeration is widened.
const ENUMERATED_BACKUPS := 10


## THE companion enumeration for one save file: every path that
## belongs to `path` and must die with it — checksum/transaction/
## stage/old/cloud/rotation leftovers, the delta sidecar and its own
## companions, and backups 1..ENUMERATED_BACKUPS with theirs.
## delete_file(), slot-file enumeration and the manager's global
## delete all derive from this one list so they cannot drift apart
## (each hand-rolled copy had left a different resurrection path).
static func companion_paths(path: String) -> Array:
	var out: Array = []
	var seen := {}
	for base in [path, path + ".delta"]:
		for suffix in ["", CHECKSUM_SUFFIX, TXN_SUFFIX, ".tmp",
				CHECKSUM_SUFFIX + ".tmp", STAGE_SUFFIX,
				CHECKSUM_SUFFIX + STAGE_SUFFIX, STAGE_SUFFIX + CHECKSUM_SUFFIX,
				OLD_SUFFIX, CHECKSUM_SUFFIX + OLD_SUFFIX,
				OLD_SUFFIX + CHECKSUM_SUFFIX, ".cloud_stage",
				".cloud_old", ".restore.tmp",
				CHECKSUM_SUFFIX + ".restore.tmp", ".restore.previous",
				CHECKSUM_SUFFIX + ".restore.previous", ROTATION_SUFFIX,
				ROTATION_COPY_SUFFIX, ROTATION_COPY_SUFFIX + CHECKSUM_SUFFIX,
				".convert", ".preconvert", CHECKSUM_SUFFIX + ".convert",
				".restore"]:
			var candidate: String = base + suffix
			if not seen.has(candidate):
				seen[candidate] = true
				out.append(candidate)
		for i in range(1, ENUMERATED_BACKUPS + 1):
			var bak: String = base + (".bak" if i <= 1 else ".bak%d" % i)
			for suffix in _bak_tails():
				var candidate: String = bak + suffix
				if not seen.has(candidate):
					seen[candidate] = true
					out.append(candidate)
	return out


## Unique-suffix leftovers a save spawns beside itself that no fixed
## list can enumerate: restore quarantine copies and the staged
## thumbnail / transfer / cloud-upload copies (".quarantine_<pid>_<usec>",
## ".savestead_tmp_<pid>_<usec>", ".savestead_old_<pid>_<usec>").
## A crash (or an unremovable .restore.previous) leaves a full copy of
## the save under such a name; permanent delete / trash / thumbnail
## clear reported success while that copy stayed live in the folder.
## Tails a stale companion can carry after its backup index or
## unique-leftover stamp (the stage/old/rotate/convert/checksum
## companions of companion_paths(), applied one level out).
static func _stale_tails() -> Array:
	return ["", ".sha256", ".stage", ".sha256.stage", ".stage.sha256",
		".old", ".sha256.old", ".old.sha256", ".rotate.copy",
		".rotate.copy.sha256", ".rotate.txn", ".convert", ".preconvert",
		".sha256.convert", ".tmp", ".sha256.tmp", ".txn", ".cloud_stage",
		".cloud_old", ".restore.tmp", ".sha256.restore.tmp",
		".restore.previous", ".sha256.restore.previous", ".restore",
		".delta", ".delta.sha256", ".previous", ".copy", ".rotate",
		".quarantine", ".savestead_tmp", ".savestead_old"]


static func _unique_leftover_stem(fname: String) -> String:
	for marker in [".quarantine_", ".savestead_tmp_", ".savestead_old_"]:
		var at := fname.rfind(marker)
		if at <= 0:
			continue
		var rest := fname.substr(at + marker.length())
		# "<pid>_<usec>" or a single stamp ("<pid>"), optionally
		# followed by a companion tail (".quarantine_111_222.sha256"
		# is the checksum of a quarantined copy and must die/move
		# with it; ".quarantine_111" survived every retirement path
		# while it reported success).
		var stamp_digits := 0
		while stamp_digits < rest.length() \
				and rest[stamp_digits] >= "0" and rest[stamp_digits] <= "9":
			stamp_digits += 1
		if stamp_digits == 0:
			continue
		var after_stamp := rest.substr(stamp_digits)
		# Any number of stamp groups (".quarantine_1_2_3"): the
		# two-group judge left that full copy live through every
		# retirement path while it reported success.
		var stamp_ok := true
		while after_stamp.begins_with("_"):
			var second := after_stamp.substr(1)
			var second_digits := 0
			while second_digits < second.length() \
					and second[second_digits] >= "0" and second[second_digits] <= "9":
				second_digits += 1
			if second_digits == 0:
				stamp_ok = false
				break
			after_stamp = second.substr(second_digits)
		if not stamp_ok:
			continue
		var tail := Util.fold_case(after_stamp)
		if tail in _stale_tails():
			var inner_stem := _unique_leftover_stem(fname.substr(0, at))
			return inner_stem if inner_stem != "" else fname.substr(0, at)
		# ".quarantine_1_2.bak11" / ".quarantine_1_2.bak11.stage":
		# the leftover's own backup tail.
		if tail.begins_with(".bak"):
			var bak_rest := tail.substr(4)
			var bak_digits := 0
			while bak_digits < bak_rest.length() \
					and bak_rest[bak_digits] >= "0" and bak_rest[bak_digits] <= "9":
				bak_digits += 1
			# Digitless backup 1 too (".quarantine_1_2.bak" /
			# ".bak.tmp"): requiring digits left those copies
			# live through every retirement path.
			if bak_rest.substr(bak_digits) in _stale_tails():
				return fname.substr(0, at)
		# A second unique stamp on the same leftover
		# (".restore.previous.quarantine_1_2.quarantine_3_4"):
		# judge the name before this stamp as a leftover itself.
		var inner := _unique_leftover_stem(fname.substr(0, at))
		if inner != "":
			return inner
	return ""


## True when folded `name` is an out-of-range backup of one of
## `folded_bases` (".bak0" / ".bak11" / ".delta.bak11"), optionally
## carrying a companion tail (".bak11.stage" is a full staged copy
## of that backup). Reachable backups 1..10 match too; callers
## exclude the fixed enumeration first.
static func _matches_stale_backup(folded: String, folded_bases: Array) -> bool:
	for base in folded_bases:
		for prefix in [str(base) + ".bak", str(base) + ".delta.bak"]:
			if not folded.begins_with(prefix):
				continue
			var rest := folded.substr(prefix.length())
			var digits := 0
			while digits < rest.length() \
					and rest[digits] >= "0" and rest[digits] <= "9":
				digits += 1
			if digits > 0 and rest.substr(digits) in _stale_tails():
				return true
	return false


## Names actually present in `scan_dir` that belong to one of `bases`
## but no fixed enumeration can list: unique-suffix leftovers of any
## companion, and backup indexes outside 1..ENUMERATED_BACKUPS
## (".bak0" / ".bak11" — recognised as slot files by the name
## pattern, so they must die / move with the slot too).
func scanned_companion_names(bases: Array, scan_dir: String = "") -> Array:
	var where := scan_dir if scan_dir != "" else dir
	var d := DirAccess.open(where)
	if d == null:
		return []
	d.include_hidden = true
	var known := {}
	var canonical := {}
	var folded_bases: Array = []
	for base in bases:
		folded_bases.append(Util.fold_case(str(base)))
		for candidate in companion_paths(str(base)):
			known[Util.fold_case(str(candidate))] = true
			canonical[str(candidate)] = true
	var out: Array = []
	var listing: Array = []
	listing.append_array(d.get_files())
	listing.append_array(d.get_directories())
	for fname in listing:
		var name := str(fname)
		# Folded, not merely lowercased: a long-s or decomposed
		# companion ("\u017flot_1.sav.bak") belongs to the slot
		# on Windows/macOS and must die/move with it, while
		# to_lower() judged it foreign and delete left a live
		# copy behind.
		var folded := Util.fold_case(name)
		if canonical.has(name):
			continue  # fixed enumeration, not a scanned leftover
		# A case variant of a known companion ("SLOT_1.SAV.BAK")
		# is a distinct live copy on a case-sensitive folder and
		# the same file on Windows/macOS: either way it belongs
		# to the slot and must die/move with it. Skipping every
		# folded-known name left it live through delete/trash.
		var belongs: bool = known.has(folded)
		if not belongs:
			# Companion of a companion, at any depth
			# (".bak.delta.tmp", ".tmp.tmp", ".stage.tmp",
			# ".quarantine_1_2.delta.tmp"): strip one tail at
			# a time until a known companion or base remains.
			# The one-level judge left those full copies live
			# while delete/trash/restore reported success.
			var stem := folded
			for _round in 128:
				stem = _strip_one_companion_tail(stem)
				if stem == "":
					break
				if known.has(stem) or folded_bases.has(stem):
					belongs = true
					break
		if belongs and not out.has(name):
			out.append(name)
	return out


## One companion tail stripped from a folded name, or "" when the
## name carries no companion tail: a stale tail (".tmp", ".delta",
## ".restore.previous", ...), a backup fragment (".bak" /
## ".bak11"), or a unique-leftover stamp. Foreign lookalikes keep
## their names (".bakery" / ".tmpfile" strip nothing).
static func _strip_one_companion_tail(folded: String) -> String:
	var unique_stem := _unique_leftover_stem(folded)
	if unique_stem != "" and unique_stem.length() < folded.length():
		return Util.fold_case(unique_stem)
	var best := ""
	for tail in _stale_tails():
		if tail != "" and folded.ends_with(tail) \
				and folded.length() > tail.length() \
				and tail.length() > best.length():
			best = tail
	if best != "":
		return folded.substr(0, folded.length() - best.length())
	var at := folded.rfind(".bak")
	if at > 0:
		var rest := folded.substr(at + 4)
		var digits_only := true
		for i in rest.length():
			if rest[i] < "0" or rest[i] > "9":
				digits_only = false
		if digits_only:
			return folded.substr(0, at)
	return ""


## companion_paths() plus the scanned pattern leftovers of `path`
## in its own folder — the enumeration every destructive path uses.
func all_companion_paths(path: String) -> Array:
	var out: Array = companion_paths(path)
	var parent := path.get_base_dir()
	if parent == "":
		parent = dir
	for name in scanned_companion_names([path.get_file()], parent):
		var candidate := parent.path_join(str(name))
		if not out.has(candidate):
			out.append(candidate)
	return out


## The bases whose scanned leftovers belong to a slot.
func _slot_companion_bases(slot: int) -> Array:
	var bases: Array = [slot_name(slot)]
	for ext in ["png", "jpg", "jpeg", "webp"]:
		bases.append(_thumb_base(slot) + "." + ext)
	return bases


## Delete a save file and its companions. Returns OK only when every
## companion is actually gone — a squatted/undeletable file used to be
## silently kept while callers reported the delete as done.
func delete_file(path: String) -> Error:
	wait_writes()
	var first_error := OK
	for candidate in all_companion_paths(path):
		if FileAccess.file_exists(candidate):
			var err := DirAccess.remove_absolute(ProjectSettings.globalize_path(candidate))
			if err != OK and first_error == OK:
				first_error = err
		if FileAccess.file_exists(candidate) \
				or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(candidate)):
			if first_error == OK:
				first_error = ERR_FILE_CANT_WRITE
	return first_error


# ====================== Deleting and backups ======================

## Delete the files of one slot (main + tmp + thumbnail + all backups).
func _bytes_hash(bytes: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	return h.finish().hex_encode()

func _read_raw(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedByteArray()
	if f.get_length() > max_read_bytes:
		f.close()
		return PackedByteArray()
	var b := f.get_buffer(f.get_length())
	f.close()
	return b


## Read the provider payload through the configured encryption layer. `_read_raw`
## remains reserved for byte-for-byte copies of encrypted files on disk.
func _read_payload(path: String) -> PackedByteArray:
	return _read_payload_with(path, password)


func _read_payload_with(path: String, p_password: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var f := _open_with(path, FileAccess.READ, p_password)
	if f == null:
		return PackedByteArray()
	var length := f.get_length()
	if length <= 0 or length > max_read_bytes:
		f.close()
		return PackedByteArray()
	var payload := f.get_buffer(length)
	f.close()
	return payload

func _write_transaction(path: String, checksum: String, size: int) -> Error:
	if Util.existing_nonfile_entry(path + TXN_SUFFIX):
		return ERR_FILE_CANT_WRITE
	_unlink_if_link(path + TXN_SUFFIX)
	var f := FileAccess.open(path + TXN_SUFFIX, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify({"path": path, "checksum": checksum, "size": size, "time": Time.get_unix_time_from_system()}))
	f.flush()
	f.close()
	return OK

func _remove_transaction(path: String) -> Error:
	return _remove_verified_path(path + TXN_SUFFIX)

func _write_checksum(path: String, checksum: String) -> Error:
	var d := DirAccess.open(path.get_base_dir())
	if d == null:
		return ERR_CANT_OPEN
	var sum_name := path.get_file() + CHECKSUM_SUFFIX
	var stage := sum_name + STAGE_SUFFIX
	var old := sum_name + OLD_SUFFIX
	var stage_err := _write_text_verified(path.get_base_dir().path_join(stage), checksum)
	if stage_err != OK:
		_remove_if_exists(d, stage)
		return stage_err
	if _settle_aside(d, sum_name) != OK:
		_remove_if_exists(d, stage)
		return ERR_FILE_CANT_WRITE
	var had := d.file_exists(sum_name)
	if had and d.rename(sum_name, old) != OK:
		_remove_if_exists(d, stage)
		return ERR_FILE_CANT_WRITE
	var err: Error = d.rename(stage, sum_name)
	if err != OK:
		if had and not _occupied(d, sum_name):
			if d.rename(old, sum_name) != OK:
				_log_error("storage", "could not restore " + sum_name + " after a failed checksum install; " + old + " was kept")
		_remove_if_exists(d, stage)
		return err
	if had and _remove_verified_name(d, old) != OK:
		_log_warn("storage", "could not remove " + old + " after a checksum install (cleaned up on next recovery)")
		return ERR_FILE_CANT_WRITE
	return OK

func _copy_file(from_path: String, to_path: String) -> bool:
	var source := FileAccess.open(from_path, FileAccess.READ)
	if source == null:
		return false
	var length := source.get_length()
	if length < 0 or length > max_read_bytes + 4096:
		source.close()
		return false
	# stream copy + hash (see _raw_hash) — the whole-file buffer
	# plus two whole-file hashes made every backup copy allocate the
	# save size several times over. Verification is unchanged: the
	# installed copy must hash to the source bytes' digest.
	if Util.existing_nonfile_entry(to_path):
		source.close()
		return false
	_unlink_if_link(to_path)
	var target := FileAccess.open(to_path, FileAccess.WRITE)
	if target == null:
		source.close()
		return false
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	var remaining := length
	while remaining > 0:
		var chunk := source.get_buffer(mini(262144, remaining))
		if chunk.is_empty():
			source.close()
			target.close()
			return false
		h.update(chunk)
		target.store_buffer(chunk)
		remaining -= chunk.size()
	source.close()
	target.flush()
	target.close()
	# _raw_hash() reads an empty file as "" (its unreadable sentinel),
	# so an empty thumbnail / companion copy always "failed" verify —
	# after copy_slot had already replaced the destination save.
	if length == 0:
		return FileAccess.file_exists(to_path) and _size_of_file(to_path) == 0
	return FileAccess.file_exists(to_path) and _raw_hash(to_path) == h.finish().hex_encode()

func _copy_checksum(from_path: String, to_path: String) -> void:
	if not FileAccess.file_exists(from_path):
		return
	var d := DirAccess.open(to_path.get_base_dir())
	if d != null:
		if d.file_exists(to_path.get_file()):
			d.remove(to_path.get_file())
		_copy_file(from_path, to_path)

func _checksum_matches(path: String, bytes: PackedByteArray) -> bool:
	var sidecar := path + CHECKSUM_SUFFIX
	if not FileAccess.file_exists(sidecar):
		return true
	var f := FileAccess.open(sidecar, FileAccess.READ)
	if f == null:
		return false
	# a checksum sidecar is 64 hex chars; never load an unbounded
	# forged sidecar into memory to learn it does not match.
	if f.get_length() > 4096:
		f.close()
		return false
	var expected := f.get_as_text().strip_edges()
	f.close()
	return expected == _bytes_hash(bytes)


## A leftover .tmp is only trustworthy when the transaction record (.txn)
## written before the payload proves it: same byte size and same SHA-256.
## Without a matching record the file may be a partial write and must be skipped.
func _tmp_matches_transaction(path: String, bytes: PackedByteArray) -> bool:
	var meta: Variant = _read_transaction_meta(path)
	if typeof(meta) != TYPE_DICTIONARY:
		return false
	# forged size/checksum types aborted int()/str() here.
	var raw_size: Variant = (meta as Dictionary).get("size", -1)
	var raw_sum: Variant = (meta as Dictionary).get("checksum", "")
	if typeof(raw_size) != TYPE_INT and typeof(raw_size) != TYPE_FLOAT:
		return false
	if typeof(raw_size) == TYPE_FLOAT and (not is_finite(float(raw_size)) or float(raw_size) != floorf(float(raw_size))):
		return false
	return typeof(raw_sum) == TYPE_STRING and float(raw_size) == float(bytes.size()) \
		and _bytes_hash(bytes) == str(raw_sum)

func recover_transaction(path: String) -> bool:
	if not recovery_enabled:
		return false  # never delete .tmp/.txn while recovery is deferred (keys unavailable)
	_recover_rotation_transaction(path)
	var meta: Variant = _read_transaction_meta(path)
	var recovered := _recover_transaction_core(path)
	_settle_all_asides(path)
	if not recovered and typeof(meta) == TYPE_DICTIONARY and typeof(meta.get("checksum", null)) == TYPE_STRING:
		_repair_stale_checksum(path, str(meta["checksum"]))
	return recovered


func _read_transaction_meta(path: String) -> Variant:
	if not FileAccess.file_exists(path + TXN_SUFFIX):
		return null
	var f := FileAccess.open(path + TXN_SUFFIX, FileAccess.READ)
	if f == null:
		return null
	# transaction records are a few hundred bytes; cap the read.
	if f.get_length() > 1048576:
		f.close()
		return null
	var meta: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return meta


## Crash after the new save was installed but before its checksum was: when the save
## matches the transaction record, bring the sidecar up to date (never the reverse).
func _repair_stale_checksum(path: String, expected: String) -> void:
	if not checksum_enabled or expected == "" or not FileAccess.file_exists(path):
		return
	var current := _read_payload(path)
	if current.is_empty() or _bytes_hash(current) != expected:
		return
	if not FileAccess.file_exists(path + CHECKSUM_SUFFIX) or not _checksum_matches(path, current):
		if _write_checksum(path, expected) == OK:
			recovery_report.append({"path": path, "reason": "stale_checksum"})


## Finish or clean up anything an interrupted write/rotation left next to `path`:
## files set aside (.old) are restored when their target is missing, staged copies
## (.stage) are dropped. Nothing that is the only copy of a save is ever deleted.
## (A staged sidecar is installed when its data file was already installed.)
func _settle_all_asides(path: String) -> void:
	var base := path.get_base_dir()
	var d := DirAccess.open(base)
	if d == null:
		return
	var fname := path.get_file()
	var names: Array = [fname]
	for i in range(1, 2):
		names.append(backup_name(fname, i))
	for n in names:
		_settle_pair(d, n)


## Settle one data file + its checksum sidecar after an interrupted install.
## - new data already installed (n and n.old both exist): n.old is dropped, and so is
## the old sidecar (it belongs to the OLD data); a staged sidecar is moved into place.
## - otherwise the new data was never installed: aside files are restored.
## Staged copies that were never installed are always discarded.
func _settle_pair(d: DirAccess, n: String) -> void:
	var sum := n + CHECKSUM_SUFFIX
	if d.file_exists(n + OLD_SUFFIX) and d.file_exists(n):
		if d.remove(n + OLD_SUFFIX) != OK:
			_log_warn("storage", "could not remove " + n + OLD_SUFFIX)
		if d.file_exists(sum + OLD_SUFFIX) and d.remove(sum + OLD_SUFFIX) != OK:
			_log_warn("storage", "could not remove " + sum + OLD_SUFFIX)
		if not d.file_exists(sum) and d.file_exists(sum + STAGE_SUFFIX):
			d.rename(sum + STAGE_SUFFIX, sum)
	else:
		if _settle_aside(d, n) != OK:
			_log_warn("storage", "could not settle " + n + OLD_SUFFIX)
		if _settle_aside(d, sum) != OK:
			_log_warn("storage", "could not settle " + sum + OLD_SUFFIX)
	_remove_if_exists(d, n + STAGE_SUFFIX)
	_remove_if_exists(d, sum + STAGE_SUFFIX)


## True when the EXACT file at `path` is a sound save: payload reads,
## checksum matches, decompresses and deserializes untampered.
func _candidate_sound(path: String) -> bool:
	if provider == null or not FileAccess.file_exists(path):
		return false
	var payload := _read_payload(path)
	if payload.is_empty():
		return false
	if checksum_enabled and not _checksum_matches(path, payload):
		return false
	var ctx := _context(path)
	var parsed: Dictionary = provider.deserialize(Compression.decode_if(payload), ctx)
	return not parsed.is_empty() and not bool(ctx.get("tampered", false))


func _recover_transaction_core(path: String) -> bool:
	var txn_path := path + TXN_SUFFIX
	if not FileAccess.file_exists(txn_path):
		return false
	if provider == null:
		return false  # cannot judge anything yet; tmp/txn stay untouched
	var meta: Variant = _read_transaction_meta(path)
	var tmp := path + ".tmp"
	var bytes := _read_payload(tmp) if FileAccess.file_exists(tmp) else PackedByteArray()
	var tmp_verified := typeof(meta) == TYPE_DICTIONARY \
			and not bytes.is_empty() and _tmp_matches_transaction(path, bytes)
	if tmp_verified:
		var ctx := _context(path)
		var parsed: Dictionary = provider.deserialize(Compression.decode_if(bytes), ctx)
		if parsed.is_empty() or bool(ctx.get("tampered", false)):
			# The transaction record proves these exact bytes, but they
			# do not decode under the current provider/keys. They may
			# be the only copy of a real save — preserve, never delete.
			_log_warn("storage", "verified leftover tmp for " + path.get_file() + " does not decode with the current keys/provider; kept for repair")
			return false
		# Judge the main file and every backup BEFORE touching the tmp:
		# a sound candidate makes the tmp redundant (no silent
		# promotion over a sound main); no sound candidate makes the
		# verified tmp the only good copy, so it is rescued.
		var any_sound := _candidate_sound(path)
		if not any_sound:
			for i in range(1, ENUMERATED_BACKUPS + 1):
				if _candidate_sound(backup_name(path, i)):
					any_sound = true
					break
		if any_sound:
			if _remove_verified_path(tmp) != OK or _remove_transaction(path) != OK:
				_log_warn("storage", "could not clean the redundant tmp for " + path.get_file())
			return false
		var base := path.get_base_dir()
		var d := DirAccess.open(base)
		if d == null:
			return false
		var fname := path.get_file()
		var sum_stage := ""
		var sum_hash := ""
		if checksum_enabled:
			sum_stage = fname + CHECKSUM_SUFFIX + STAGE_SUFFIX
			if _write_text_verified(base.path_join(sum_stage), str(meta["checksum"])) != OK:
				_remove_verified_name(d, sum_stage)
				return false
			sum_hash = _raw_hash(base.path_join(sum_stage))
		var install_err := _install_pair(d, base, fname + ".tmp", sum_stage,
				fname, _raw_hash(tmp), sum_hash)
		if install_err != OK:
			# The rollback put the tmp back under its staging name (or
			# kept .old evidence); the txn stays so a later recovery
			# can retry instead of the only good copy being deleted.
			_log_error("storage", "could not rescue the verified tmp for " + fname + "; tmp and transaction record were kept")
			return false
		recovery_report.append({"path": path, "reason": "unfinished_transaction"})
		_remove_transaction(path)
		return true
	# Unverifiable tmp: a partial write. It is never trusted over a
	# backup (see read()) and is cleaned up, verified.
	if _remove_verified_path(tmp) != OK or _remove_transaction(path) != OK:
		_log_warn("storage", "could not clean the unverifiable tmp for " + path.get_file())
	return false

func recover_pending_transactions() -> int:
	if not recovery_enabled:
		return 0  # deferred until keys + dir are resolved; files are left untouched
	# Recovery inspects .tmp/.txn pairs: never race a background write
	# that is still rotating the same files (read() already waits for
	# exactly this reason; recover_saves() reached here without it).
	wait_writes()
	var count := 0
	var d := DirAccess.open(dir)
	if d == null:
		return 0
	d.include_hidden = true  # a leading-dot name template is still a save
	var recovered_paths := {}
	for fname in d.get_files():
		if fname.ends_with(ROTATION_SUFFIX):
			var rotation_path := dir + fname.trim_suffix(ROTATION_SUFFIX)
			recovered_paths[rotation_path] = true
			recover_transaction(rotation_path)
	for fname in d.get_files():
		if fname.ends_with(TXN_SUFFIX):
			var transaction_path := dir + fname.trim_suffix(TXN_SUFFIX)
			if recovered_paths.has(transaction_path):
				continue
			if recover_transaction(transaction_path):
				count += 1
	return count

## Verify the primary save file without falling back to a backup. Also refreshes
## last_read_tampered / last_read_error for THIS file, so get_save_health() and
## any later reader report the file that was just checked, not a stale read.
func verify(path: String) -> bool:
	# Same verdict as _verify_detached (which the write worker runs for
	# verify_after_save), plus the last_read_* bookkeeping for THIS file.
	var verdict := _verify_detached(path, provider, password, integrity_key, true)
	last_read_tampered = bool(verdict.get("tampered", true))
	last_read_error = int(verdict.get("error", ERR_FILE_CORRUPT))
	return bool(verdict.get("ok", false))

func get_recovery_report() -> Array:
	return recovery_report.duplicate(true)


## Permanently remove every file of a slot and VERIFY none remain in the
## live folder. Returns OK only when the slot is really gone; a missing
## folder is OK only because no slot file can exist inside it. Any remove
## failure or surviving remnant (including a directory squatting on a
## slot-file path) returns that error instead of a false success.
func delete_slot_files(slot: int) -> Error:
	if slot < 1:
		return ERR_INVALID_PARAMETER
	wait_writes()
	var d := DirAccess.open(dir)
	if d == null:
		return OK if not has_slot_files(slot) else ERR_CANT_OPEN
	var first_error := OK
	var names: Array = _slot_file_names(slot).duplicate()
	for extra in scanned_companion_names(_slot_companion_bases(slot)):
		if not names.has(extra):
			names.append(extra)
	for f in names:
		var name := str(f)
		if d.file_exists(name) or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir + name)):
			var err := d.remove(name)
			if err != OK and first_error == OK:
				first_error = err
	if has_slot_files(slot):
		return first_error if first_error != OK else ERR_FILE_CANT_WRITE
	return OK


## True while any known file of the slot still sits in the live folder
## (main, backups, delta, thumbnails, transaction leftovers). A directory
## squatting on a slot-file path counts: it blocks the slot just the same.
func has_slot_files(slot: int) -> bool:
	if slot < 1:
		return false
	# One directory listing instead of two stats per known companion
	# name (hundreds): a missing slot paid the full scan on every
	# delete/panel refresh. A directory squatting on a slot-file path
	# still counts — it is in the listing either way.
	var d := DirAccess.open(dir)
	if d == null:
		return false
	d.include_hidden = true
	# Judge the few names actually present against the slot's cached
	# name set, not the hundreds of known companions against the folder.
	var known := _slot_file_name_set(slot)
	for fname in d.get_files():
		if known.has(fname):
			return true
	for dname in d.get_directories():
		if known.has(dname):
			return true
	# A lone quarantine / staged leftover is still a file of the
	# slot: without this, delete refused as "not found" forever and
	# the copy could never be cleaned up through the API.
	return not scanned_companion_names(_slot_companion_bases(slot)).is_empty()


## Public name for the slot-file list below, so the editor panel's
## delete reuses the exact same enumeration instead of hand-rolling
## its own (the panel's copy had drifted — backups 6-10 and
## jpg/webp thumbnails survived a panel delete).
func slot_file_names(slot: int) -> Array:
	# Public callers may append; internal callers use the cached list
	# directly and must not mutate it. Scanned pattern leftovers ride
	# along so a panel delete removes the same set delete_slot_files
	# does.
	var out: Array = _slot_file_names(slot).duplicate()
	for extra in scanned_companion_names(_slot_companion_bases(slot)):
		if not out.has(extra):
			out.append(extra)
	return out


func _slot_file_name_set(slot: int) -> Dictionary:
	_slot_file_names(slot)  # ensures the cache key is current
	if not _slot_file_name_sets.has(slot):
		var set := {}
		for f in _slot_file_names_cache[slot]:
			set[str(f)] = true
		_slot_file_name_sets[slot] = set
	return _slot_file_name_sets[slot]


## Every file that belongs to one slot (main + tmp + thumbnail in every known
## extension + all backups + delta + restore/rotation leftovers). Shared by
## delete_slot_files() (permanent) and trash_slot_files() (recoverable), so the
## two can never drift apart and orphan a file.
func _slot_file_names(slot: int) -> Array:
	# The companion list is hundreds of names built from the two
	# templates; rebuilding it per call taxed every delete/trash/panel
	# scan. Cache per slot, invalidated when either template changes.
	var key := slot_name_template + "\n" + thumb_name_template
	if key != _slot_file_names_key:
		_slot_file_names_key = key
		_slot_file_names_cache.clear()
		_slot_file_name_sets.clear()
	if _slot_file_names_cache.has(slot):
		return _slot_file_names_cache[slot]
	var built := _build_slot_file_names(slot)
	_slot_file_names_cache[slot] = built
	return built


func _build_slot_file_names(slot: int) -> Array:
	# One enumeration source (companion_paths): main + delta +
	# backups 1..10 with every companion, plus each thumbnail
	# extension's own companions. In Lite this still enumerates the
	# full Full-written chain — deletion/trash/existence must not
	# stop at Lite's one-backup writing cap.
	var files: Array = companion_paths(slot_name(slot))
	for ext in ["png", "jpg", "jpeg", "webp"]:
		for candidate in companion_paths(_thumb_base(slot) + "." + ext):
			if not files.has(candidate):
				files.append(candidate)
	return files

## Older copies of a slot: [{index: 1 (newest) ..., time: unix}]
## Remove every thumbnail file of a slot (every extension and its
## companions), verified. OK only when none remain. The cloud backend
## overrides this to tombstone the cloud copies as well, so a cleared
## picture cannot be resurrected by a later pull.
func clear_slot_thumbnail(slot: int) -> Error:
	if slot < 1:
		return ERR_INVALID_PARAMETER
	wait_writes()
	var first_error := OK
	for ext in ["png", "jpg", "jpeg", "webp"]:
		for candidate in all_companion_paths(dir + _thumb_base(slot) + "." + ext):
			var err := _remove_verified_path(str(candidate))
			if err != OK and first_error == OK:
				first_error = err
	return first_error


## Retire a replaced slot's scanned stale files (see
## _replaced_stale_names). The import path probes for this by
## name; without it a Lite import left the replaced save's
## out-of-range backups and unique leftovers live beside the
## imported save while reporting success.
func retire_scanned_stale(slot: int) -> Error:
	if slot < 1:
		return ERR_INVALID_PARAMETER
	wait_writes()
	var first_error := OK
	for extra in _replaced_stale_names(slot):
		var err := _remove_verified_path(dir + str(extra))
		if err != OK and first_error == OK:
			first_error = err
	return first_error


## Names a replacement of `slot` (restore/import/copy/resolve) must
## retire beside the installed save: scanned out-of-range/unique
## leftovers, plus every non-history companion of the reachable
## backups (".bak.tmp", ".bak.delta", ".bak.restore.previous" —
## staging/delta copies of the replaced occupant). The backups
## themselves and their checksums stay as history.
func _replaced_stale_names(slot: int) -> Array:
	var out: Array = scanned_companion_names(_slot_companion_bases(slot))
	# What stays: the installed main/delta/thumbnail files with
	# their checksums, and the reachable backups (history) with
	# theirs. Every other fixed companion present is a staging/
	# rotation/cloud/restore copy of the replaced occupant
	# (".stage", ".cloud_stage", ".convert", ".restore",
	# ".bak.tmp", thumbnail backups, ...) and must retire with
	# the replacement — retiring only backup companions left
	# the main file's staging copies live beside the installed
	# save while restore/copy/import/resolve reported success.
	var keep := {}
	for base_name in [slot_name(slot), slot_name(slot) + ".delta"]:
		keep[base_name] = true
		keep[base_name + CHECKSUM_SUFFIX] = true
		for i in range(1, ENUMERATED_BACKUPS + 1):
			var bak: String = backup_name(base_name, i)
			keep[bak] = true
			keep[bak + CHECKSUM_SUFFIX] = true
	for ext in ["png", "jpg", "jpeg", "webp"]:
		keep[_thumb_base(slot) + "." + ext] = true
		keep[_thumb_base(slot) + "." + ext + CHECKSUM_SUFFIX] = true
	for name in _slot_file_names(slot):
		var candidate := str(name)
		if keep.has(candidate) or out.has(candidate):
			continue
		if FileAccess.file_exists(dir + candidate):
			out.append(candidate)
	return out


func get_backups(slot: int) -> Array:
	var out := []
	if slot < 1:
		return out
	# slot_name() formats the template; it was recomputed for
	# every backup index on every call (slot-menu rows call this
	# twice per slot — see SaveManager.get_slot_info).
	var base_name := slot_name(slot)
	for i in range(1, 2):
		var p := dir + backup_name(base_name, i)
		if FileAccess.file_exists(p):
			out.append({"index": i, "time": FileAccess.get_modified_time(p)})
	return out


## Numbered Slot IDs found in this storage directory. Primary, backup, and delta
## companion files all identify the same slot; temporary transaction files do not.
## The pattern is built from slot_name_template, so a custom template keeps
## discovery working; a template without "%d" cannot hold a slot number, so it
## discovers nothing.
func get_slot_ids() -> Array[int]:
	var found: Dictionary = {}
	var directory := DirAccess.open(dir)
	if directory == null or not slot_name_template.contains("%d"):
		return []
	# cache the compiled pattern — get_slot_ids() runs on every
	# slot-menu rebuild and editor poll, and recompiling the same
	# template each time was pure waste. Keyed by the template, so
	# set_slot_name_template() can never serve a stale pattern.
	if _slot_pattern_cache == null or _slot_pattern_template != slot_name_template:
		_slot_pattern_cache = RegEx.new()
		_slot_pattern_cache.compile(_slot_name_pattern())
		_slot_pattern_template = slot_name_template
	var pattern := _slot_pattern_cache
	directory.include_hidden = true  # leading-dot templates discover too
	for filename in directory.get_files():
		var matched := pattern.search(Util.fold_case(filename))
		if matched == null:
			continue
		var digits := matched.get_string(1)
		var slot_id := digits.to_int()
		# Reject values outside Godot's signed int representation rather than
		# aliasing an overflowing filename to a different Slot ID.
		if slot_id != 1 or str(slot_id) != digits:  # Lite: slot 1 only
			continue
		found[slot_id] = true
	var result: Array[int] = []
	for slot_id in found.keys():
		result.append(int(slot_id))
	result.sort()
	return result


## Slot id a file name belongs to under the current template, or 0.
## Backups/deltas of the slot count as the slot (same pattern as
## get_slot_ids); anything else is 0.
func slot_id_from_name(fname: String) -> int:
	if not slot_name_template.contains("%d"):
		return 0
	# Case-folded, unlike get_slot_ids() discovery: a case-variant
	# name still belongs to its slot for destination/cloud
	# judging, or a copy onto it mixed two occupants.
	var pattern := RegEx.new()
	if pattern.compile("(?i)" + _slot_name_pattern()) != OK:
		return 0
	var matched := pattern.search(Util.fold_case(fname))
	if matched == null:
		return 0
	var digits := matched.get_string(1)
	var slot_id := digits.to_int()
	return slot_id if slot_id > 0 and str(slot_id) == digits else 0


## The slot-name template as a regex: "%d" becomes the slot-number group,
## everything else is escaped. "slot_%d.sav" ->
## ^slot_([1-9][0-9]*)\.sav(?:\.bak[0-9]*|\.delta(?:\.bak[0-9]*)?)?$
static func _escape_regex(text: String) -> String:
	var out := ""
	for i in text.length():
		var c := text.substr(i, 1)
		out += ("\\" + c) if c in "\\.^$|?*+()[]{}" else c
	return out


func _slot_name_pattern() -> String:
	var rx := ""
	# Built from the folded template and searched against
	# folded names: a long-s/decomposed spelling of a slot
	# file belongs to its slot on Windows/macOS.
	var t := Util.fold_case(slot_name_template)
	var i := 0
	while i < t.length():
		if t.substr(i, 2) == "%d":
			rx += "([1-9][0-9]*)"
			i += 2
		else:
			var c := t.substr(i, 1)
			rx += ("\\" + c) if c in "\\.^$|?*+()[]{}" else c
			i += 1
	return "^" + rx + "(?:\\.bak[0-9]*)?(?:\\.delta(?:\\.bak[0-9]*)?)?(?:\\.delta)?$"


## Put an older copy back in place of the main save ("restore the previous version").
func restore_backup(slot: int, index: int = 1) -> Error:
	if slot != 1 or index != 1:
		return ERR_INVALID_PARAMETER
	wait_writes()
	var d := DirAccess.open(dir)
	if d == null:
		return ERR_CANT_OPEN
	var bak := backup_name(slot_name(slot), index)
	if not d.file_exists(bak):
		return ERR_FILE_NOT_FOUND
	var source_path := dir + bak
	var target_path := slot_path(slot)
	var staged := target_path + ".restore.tmp"
	var staged_checksum := target_path + CHECKSUM_SUFFIX + ".restore.tmp"
	var previous := target_path + ".restore.previous"
	var previous_checksum := target_path + CHECKSUM_SUFFIX + ".restore.previous"
	var bytes := _read_payload(source_path)
	if bytes.is_empty() or bytes.size() > max_read_bytes or not _checksum_matches(source_path, bytes):
		return ERR_FILE_CORRUPT
	var ctx := _context(target_path)
	# the backup may be compressed (written while gzip was on);
	# validate the DECODED bytes. The staged copy below still copies the
	# stored bytes verbatim, so the restored file keeps its own form.
	if provider == null or provider.deserialize(Compression.decode_if(bytes), ctx).is_empty() or bool(ctx.get("tampered", false)):
		return ERR_FILE_CORRUPT
	# Do not discard recovery material before the selected backup is known-good.
	# A previous file may be the only remaining copy after an interrupted swap.
	if FileAccess.file_exists(previous):
		if FileAccess.file_exists(target_path):
			if not verify(target_path):
				return ERR_FILE_CORRUPT
			# The new target was fully installed and verified before interruption.
			if DirAccess.remove_absolute(previous) != OK:
				return ERR_FILE_CANT_WRITE
			if FileAccess.file_exists(previous_checksum) and DirAccess.remove_absolute(previous_checksum) != OK:
				return ERR_FILE_CANT_WRITE
		else:
			if d.rename(previous.get_file(), target_path.get_file()) != OK:
				return ERR_FILE_CANT_WRITE
			if FileAccess.file_exists(previous_checksum):
				if FileAccess.file_exists(target_path + CHECKSUM_SUFFIX) or d.rename(previous_checksum.get_file(), (target_path + CHECKSUM_SUFFIX).get_file()) != OK:
					return ERR_FILE_CANT_WRITE
			if not verify(target_path):
				return ERR_FILE_CORRUPT
	elif FileAccess.file_exists(previous_checksum):
		# A checksum without its corresponding previous payload is ambiguous;
		# preserve it rather than silently deleting potentially useful evidence.
		return ERR_FILE_CORRUPT
	# Staging files are disposable only after validating the requested backup and
	# dealing with the prior transaction. Check cleanup results before proceeding.
	for stale in [staged, staged_checksum]:
		if FileAccess.file_exists(stale) and DirAccess.remove_absolute(stale) != OK:
			return ERR_FILE_CANT_WRITE
	var checksum := _bytes_hash(bytes)
	if not _copy_file(source_path, staged):
		return ERR_CANT_CREATE
	if checksum_enabled:
		_unlink_if_link(staged_checksum)
		var checksum_file := FileAccess.open(staged_checksum, FileAccess.WRITE)
		if checksum_file == null:
			DirAccess.remove_absolute(staged)
			return ERR_CANT_CREATE
		checksum_file.store_string(checksum)
		checksum_file.flush()
		checksum_file.close()
	var staged_payload := _read_payload(staged)
	if staged_payload.is_empty() or _bytes_hash(staged_payload) != checksum or (checksum_enabled and not _checksum_matches(staged, staged_payload)):
		DirAccess.remove_absolute(staged)
		if FileAccess.file_exists(staged_checksum):
			DirAccess.remove_absolute(staged_checksum)
		return ERR_FILE_CORRUPT
	var had_target := FileAccess.file_exists(target_path)
	var had_checksum := FileAccess.file_exists(target_path + CHECKSUM_SUFFIX)
	if had_target and d.rename(slot_name(slot), previous.get_file()) != OK:
		DirAccess.remove_absolute(staged)
		if FileAccess.file_exists(staged_checksum): DirAccess.remove_absolute(staged_checksum)
		return ERR_FILE_CANT_WRITE
	if had_checksum and d.rename((slot_name(slot) + CHECKSUM_SUFFIX), previous_checksum.get_file()) != OK:
		if had_target: d.rename(previous.get_file(), slot_name(slot))
		DirAccess.remove_absolute(staged)
		if FileAccess.file_exists(staged_checksum): DirAccess.remove_absolute(staged_checksum)
		return ERR_FILE_CANT_WRITE
	var swapped := d.rename(staged.get_file(), slot_name(slot)) == OK
	var checksum_swapped := not checksum_enabled or d.rename(staged_checksum.get_file(), slot_name(slot) + CHECKSUM_SUFFIX) == OK
	if not swapped or not checksum_swapped or not verify(target_path):
		if FileAccess.file_exists(target_path): DirAccess.remove_absolute(target_path)
		if FileAccess.file_exists(target_path + CHECKSUM_SUFFIX): DirAccess.remove_absolute(target_path + CHECKSUM_SUFFIX)
		if had_target and FileAccess.file_exists(previous): d.rename(previous.get_file(), slot_name(slot))
		if had_checksum and FileAccess.file_exists(previous_checksum): d.rename(previous_checksum.get_file(), slot_name(slot) + CHECKSUM_SUFFIX)
		if FileAccess.file_exists(staged): DirAccess.remove_absolute(staged)
		if FileAccess.file_exists(staged_checksum): DirAccess.remove_absolute(staged_checksum)
		return ERR_FILE_CORRUPT
	if FileAccess.file_exists(previous): DirAccess.remove_absolute(previous)
	if FileAccess.file_exists(previous_checksum): DirAccess.remove_absolute(previous_checksum)
	# The restored base replaces the newer save: its delta overlay
	# and thumbnail picture that newer save, and retaining them
	# resurrects / misdescribes it (the manager path retired both;
	# the editor panel calls storage directly and did not).
	for stale in all_companion_paths(target_path + ".delta"):
		if _remove_verified_path(str(stale)) != OK:
			_log_error("storage", "backup restored for slot %d but its stale delta could not be removed" % slot)
			return ERR_FILE_CANT_WRITE
	for ext in ["png", "jpg", "jpeg", "webp"]:
		for stale in all_companion_paths(dir + _thumb_base(slot) + "." + ext):
			if _remove_verified_path(str(stale)) != OK:
				_log_error("storage", "backup restored for slot %d but its stale thumbnail could not be removed" % slot)
				return ERR_FILE_CANT_WRITE
	# The replaced newer save's out-of-range backups and unique
	# leftovers are copies of the save this restore replaced;
	# leaving them resurrects it beside the restored one while
	# reporting success. Reachable backups stay as history.
	for extra in _replaced_stale_names(slot):
		if _remove_verified_path(dir + str(extra)) != OK:
			_log_error("storage", "backup restored for slot %d but its replaced save's stale files could not be removed" % slot)
			return ERR_FILE_CANT_WRITE
	return OK


# ====================== Trash and slot copying ======================

## Move every file of a slot into the trash folder (dir + ".trash/<trash_id>/").
## The trash lives in a subfolder, so get_slot_ids() / get_save_files() never see
## trashed saves as live ones. Returns {"error": Error, "trash_id": String,
## "files": int}. trash_id is "" when the slot had no files (nothing to trash)
## or when the move failed. Restore with restore_from_trash().
func trash_slot_files(slot: int) -> Dictionary:
	if slot < 1:
		return {"error": ERR_INVALID_PARAMETER, "trash_id": "", "files": 0}
	wait_writes()
	var d := DirAccess.open(dir)
	if d == null:
		return {"error": ERR_CANT_OPEN, "trash_id": "", "files": 0}
	var present: Array = []
	var trash_names: Array = _slot_file_names(slot).duplicate()
	for extra in scanned_companion_names(_slot_companion_bases(slot)):
		if not trash_names.has(extra):
			trash_names.append(extra)
	for f in trash_names:
		if d.file_exists(f):
			present.append(f)
	if present.is_empty():
		return {"error": OK, "trash_id": "", "files": 0}
	# a planted .trash symlink aimed the rename of the player's
	# saves at a folder outside the saves root.
	if _is_link(dir + TRASH_DIR_NAME):
		return {"error": ERR_CANT_CREATE, "trash_id": "", "files": 0}
	# a same-second trash_id collision merged into the previous
	# entry and renames overwrote its files; pick a fresh id.
	var trash_id := ""
	var trash_dir := ""
	for attempt in 100:
		trash_id = "slot_%d_%d_%d" % [slot, Time.get_unix_time_from_system(), (Time.get_ticks_usec() + attempt * 7919) % 1000000]
		trash_dir = dir + TRASH_DIR_NAME + "/" + trash_id + "/"
		if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(trash_dir)) \
				and not FileAccess.file_exists(trash_dir.trim_suffix("/")):
			break
		trash_id = ""
	if trash_id == "" or DirAccess.make_dir_recursive_absolute(trash_dir) != OK:
		return {"error": ERR_CANT_CREATE, "trash_id": "", "files": 0}
	var moved_files: Array = []
	for f in present:
		if d.rename(str(f), TRASH_DIR_NAME + "/" + trash_id + "/" + str(f)) == OK:
			moved_files.append(str(f))
		else:
			_log_warn("storage", "could not move " + str(f) + " to the trash")
	# a partial move reported OK and split the slot between the
	# live folder and the trash. Roll the moved files back instead.
	if moved_files.size() != present.size() or has_slot_files(slot):
		# Partial move (or a remnant still live): roll back so the slot is
		# never split between the live folder and the trash, and report
		# the failure — the caller must not announce a delete that did
		# not happen.
		for f in moved_files:
			d.rename(TRASH_DIR_NAME + "/" + trash_id + "/" + str(f), str(f))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(trash_dir.trim_suffix("/")))
		return {"error": ERR_FILE_CANT_WRITE, "trash_id": "", "files": 0}
	return {"error": OK, "trash_id": trash_id, "files": moved_files.size()}


## Trashed slots, newest first: [{id, slot, time (unix), files: [names], size (bytes)}].
func list_trash() -> Array:
	var out := []
	var d := DirAccess.open(dir + TRASH_DIR_NAME + "/")
	if d == null:
		return out
	d.include_hidden = true
	for entry in d.get_directories():
		var info := _trash_entry_info(entry)
		if not info.is_empty():
			out.append(info)
	out.sort_custom(func(a, b): return int(a.get("time", 0)) > int(b.get("time", 0)))
	return out


func _trash_entry_info(trash_id: String) -> Dictionary:
	# id format: slot_<slot>_<unix>_<random>
	var parts := trash_id.split("_")
	if parts.size() != 4 or parts[0] != "slot":
		return {}
	# int() of an over-long digit run clamps with an engine
	# ERROR and aliases another slot; judge the digit runs first.
	if parts[1].length() > 18 or parts[2].length() > 18 or not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return {}
	var slot := int(parts[1])
	var when := int(parts[2])
	if slot <= 0 or when <= 0 or str(slot) != parts[1]:
		return {}
	var folder := dir + TRASH_DIR_NAME + "/" + trash_id + "/"
	# a trash entry that is a symlink listed/restored/purged
	# the TARGET folder's files. It is not a trash entry.
	if _is_link(dir + TRASH_DIR_NAME) or _is_link(folder.trim_suffix("/")):
		return {}
	var d := DirAccess.open(folder)
	if d == null:
		return {}
	d.include_hidden = true  # trashed leading-dot saves list too
	var files: Array = []
	var size := 0
	for f in d.get_files():
		files.append(f)
		size += _size_of_file(folder + f)
	return {"id": trash_id, "slot": slot, "time": when, "files": files, "size": size}


## Move a trashed slot back into place. Refuses when any live file would be
## overwritten (ERR_ALREADY_EXISTS) or when the trashed main save fails
## verification (ERR_FILE_CORRUPT) — in both cases the trash entry stays intact.
func restore_from_trash(trash_id: String) -> Error:
	if trash_id == "" or trash_id == "." or trash_id.contains("/") or trash_id.contains("\\") or trash_id.contains(".."):
		return ERR_INVALID_PARAMETER
	wait_writes()
	var info := _trash_entry_info(trash_id)
	if info.is_empty():
		return ERR_FILE_NOT_FOUND
	var folder := dir + TRASH_DIR_NAME + "/" + trash_id + "/"
	var d := DirAccess.open(dir)
	if d == null:
		return ERR_CANT_OPEN
	# only this slot's own file names may come back. A planted
	# "profiles.json"/"global.sav" in a trash folder was renamed
	# into the live saves root (or blocked the restore by already
	# existing live), and a symlinked file came back as a live save
	# symlink pointing outside. Foreign/linked files stay in trash.
	var slot := int(info.get("slot", 0))
	var allowed := {}
	for own in _slot_file_names(slot):
		allowed[str(own)] = true
	for own in scanned_companion_names(_slot_companion_bases(slot), folder):
		allowed[str(own)] = true
	var files: Array = []
	for f in info.get("files", []):
		if allowed.has(str(f)) and not _is_link(folder + str(f)):
			files.append(str(f))
	# A partial restore must not claim success: foreign/linked files or a
	# missing main save leave the whole entry intact for inspection/purge.
	if files.size() != info.get("files", []).size() or not files.has(slot_name(slot)):
		return ERR_FILE_CORRUPT
	# Any live file of the slot refuses, not only a same-name one:
	# a live stale leftover (".bak11") beside the restored save
	# mixes two occupants while the restore reports success.
	if has_slot_files(slot):
		return ERR_ALREADY_EXISTS
	for f in files:
		if d.file_exists(str(f)):
			return ERR_ALREADY_EXISTS
	# The main save is verified before anything moves, so a corrupt trash
	# entry stays in the trash instead of replacing a (missing) live save.
	var main_name := slot_name(slot)
	if files.has(main_name) and not verify(folder + main_name):
		return ERR_FILE_CORRUPT
	var restored: Array = []
	for f in files:
		var fname := str(f)
		if d.rename(TRASH_DIR_NAME + "/" + trash_id + "/" + fname, fname) != OK:
			_log_error("storage", "could not restore " + fname + " from the trash")
			# roll back — a half-restored slot blocked every
			# retry with ERR_ALREADY_EXISTS and split the save.
			for done in restored:
				d.rename(str(done), TRASH_DIR_NAME + "/" + trash_id + "/" + str(done))
			return ERR_FILE_CANT_WRITE
		restored.append(fname)
	if DirAccess.remove_absolute(ProjectSettings.globalize_path(folder.trim_suffix("/"))) != OK or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(folder.trim_suffix("/"))):
		return ERR_FILE_CANT_WRITE
	return OK


## Permanently delete one trash entry (all its files and its folder).
func purge_trash_entry(trash_id: String) -> Error:
	if trash_id == "" or trash_id == "." or trash_id.contains("/") or trash_id.contains("\\") or trash_id.contains(".."):
		return ERR_INVALID_PARAMETER
	var folder := dir + TRASH_DIR_NAME + "/" + trash_id + "/"
	# purging a symlinked entry deleted the target's files;
	# remove the link itself and nothing behind it.
	if _is_link(folder.trim_suffix("/")):
		return OK if DirAccess.remove_absolute(ProjectSettings.globalize_path(folder.trim_suffix("/"))) == OK else ERR_FILE_CANT_WRITE
	if _is_link(dir + TRASH_DIR_NAME):
		return ERR_INVALID_PARAMETER
	var d := DirAccess.open(folder)
	if d == null:
		return ERR_FILE_NOT_FOUND
	# a planted subdirectory made purge delete the files, fail
	# on the folder, and report failure forever. Remove the whole
	# entry iteratively (bounded depth, links unlinked never entered).
	var ok := true
	var stack: Array = [[folder, 0]]
	var order: Array = []
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var current := str(item[0])
		var depth := int(item[1])
		if depth > 32:
			ok = false
			continue
		var cd := DirAccess.open(current)
		if cd == null:
			ok = false
			continue
		cd.include_hidden = true
		order.append(current)
		for f in cd.get_files():
			if cd.remove(f) != OK:
				ok = false
		for child in cd.get_directories():
			if cd.is_link(child):
				if cd.remove(child) != OK:
					ok = false
			else:
				stack.append([current.path_join(child) + "/", depth + 1])
	for i in range(order.size() - 1, -1, -1):
		if DirAccess.remove_absolute(ProjectSettings.globalize_path(str(order[i]).trim_suffix("/"))) != OK:
			ok = false
	return OK if ok else ERR_FILE_CANT_WRITE


## Permanently delete every trash entry. Returns OK only when all of them went.
func clear_trash() -> Error:
	var err := OK
	for entry in list_trash():
		if purge_trash_entry(str(entry.get("id", ""))) != OK:
			err = ERR_FILE_CANT_WRITE
	var d := DirAccess.open(dir + TRASH_DIR_NAME + "/")
	if d != null:
		d.include_hidden = true
		if not d.get_files().is_empty() or not d.get_directories().is_empty():
			err = ERR_FILE_CANT_WRITE
	return err


## Copy a slot's backups (and thumbnail) to another slot, re-encoded for the
## destination slot. The MAIN save file is NOT copied here: its signature
## is bound to the source slot, so the manager rewrites it through the normal
## save path first and then calls this for the backups. Delta files are not
## copied: a delta is an overlay for the source slot's base fingerprint.
## Returns OK when the source had no backups (nothing to copy). A corrupt
## source backup aborts the whole copy before anything is written.
func copy_slot_backups(from_slot: int, to_slot: int) -> Error:
	return ERR_UNAUTHORIZED  # Lite: one slot, nothing to copy between


func _size_of_file(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var length := int(f.get_length())
	f.close()
	return length


# ====================== General utilities ======================

## Absolute paths of all save files (hand them to a cloud SDK).
func get_save_files() -> PackedStringArray:
	var out := PackedStringArray()
	var d := DirAccess.open(dir)
	if d == null:
		return out
	d.include_hidden = true  # leading-dot templates are save files too
	for f in d.get_files():
		if _is_save_file(f) and not _is_transient(f):
			out.append(ProjectSettings.globalize_path(dir + f))
	return out


## A file name that belongs to a slot or to the shared global file, judged by
## the configured templates rather than the hard-coded "slot_"/"global"
## prefixes. The trash subfolder is a directory, so its files never appear here.
func _is_save_file(fname: String) -> bool:
	# prefix matching handed every file to cloud SDKs when the
	# slot template starts with %d (empty prefix), and matched
	# foreign files sharing a prefix ("slot_evil.txt", "globalx").
	# Match the slot pattern (with companion suffixes) or the exact
	# global name / its companions instead.
	# Case-folded: a case-variant companion ("SLOT_1.SAV.BAK")
	# is a save file too — omitting it made folder copies and
	# get_save_files() report a whole copy that was not whole.
	var folded := Util.fold_case(fname)
	var folded_global := Util.fold_case(global_name)
	if folded == folded_global or folded.begins_with(folded_global + "."):
		return true
	if not slot_name_template.contains("%d"):
		return false
	if _slot_file_pattern_cache == null or _slot_file_pattern_template != slot_name_template:
		_slot_file_pattern_template = slot_name_template
		_slot_file_pattern_cache = RegEx.new()
		if _slot_file_pattern_cache.compile("(?i)" + _slot_file_pattern()) != OK:
			_slot_file_pattern_cache = null
	if _slot_file_pattern_cache != null and _slot_file_pattern_cache.search(folded) != null:
		return true
	# Thumbnails follow their own template (slot_N.png/.jpg/.webp).
	if _thumb_pattern_template != thumb_name_template:
		_thumb_pattern_template = thumb_name_template
		_thumb_pattern_cache = null
		# Build the pattern from the template basename itself:
		# deriving a prefix from the slot-1 rendering dropped
		# every thumbnail whose template has text after %d
		# ("slot_%d_thumb.png" never matched, so folder copies
		# and get_save_files() silently omitted thumbnails),
		# and only "." was escaped in the prefix.
		var thumb_parts := Util.fold_case(thumb_name_template).get_basename().split("%d")
		if thumb_parts.size() == 2:
			_thumb_pattern_cache = RegEx.new()
			# Companion suffixes too: "slot_1.png.bak" / ".sha256" /
			# ".delta" belong to the thumbnail (delete removes them),
			# so a folder copy omitting them reported a whole copy
			# that was not whole.
			var rx := "^" + _escape_regex(thumb_parts[0]) + "[1-9][0-9]*" \
				+ _escape_regex(thumb_parts[1]) + "\\.(?:png|jpg|jpeg|webp)" \
				+ "(?:\\.bak[0-9]*)?(?:\\.delta(?:\\.bak[0-9]*)?)?(?:\\.delta)?(?:\\.sha256)?$"
			if _thumb_pattern_cache.compile(rx) != OK:
				_thumb_pattern_cache = null
	return _thumb_pattern_cache != null and _thumb_pattern_cache.search(folded) != null


func _slot_file_pattern() -> String:
	var base := _slot_name_pattern()
	# _slot_name_pattern ends with the backup/delta group + "$";
	# widen it to every companion a slot file can carry.
	var stem := base.trim_suffix("(?:\\.bak[0-9]*)?(?:\\.delta(?:\\.bak[0-9]*)?)?(?:\\.delta)?$")
	return stem + "(?:(?:\\.bak[0-9]*)?(?:\\.delta(?:\\.bak[0-9]*)?)?(?:\\.delta)?|\\.sha256|\\.png|\\.jpg|\\.jpeg|\\.webp)?(?:\\.sha256)?$"


## The fixed text before "%d" in the slot template ("slot_" for the default).
func _slot_prefix() -> String:
	var idx := slot_name_template.find("%d")
	return slot_name_template.substr(0, idx) if idx >= 0 else slot_name_template


## The fixed text before the first "." in the global name ("global" for the default).
func _global_prefix() -> String:
	var dot := global_name.find(".")
	return global_name.substr(0, dot) if dot > 0 else global_name


## Copy the save files to another folder. A different file already
## there under a save name refuses the whole copy (ERR_ALREADY_EXISTS)
## before anything is copied — silently keeping it would make the
## current saves appear reverted once the folder becomes active.
## Returns OK only after every newly copied file is verified byte-for-byte.
## A destination file that belongs to a slot/global being copied
## but is not itself copied (a stale ".bak11" / ".bak11.stage" of
## the previous occupant) would mix two occupants in the new
## folder while the copy reported success. Returns its name, or
## "" when the destination holds no such mixing file. Extra saves
## of OTHER slots are the destination's own and stay adoptable.
func destination_stale_conflict(source_names: Array, dest_dir: String) -> String:
	var source := {}
	var slots := {}
	var global_copied := false
	for name in source_names:
		source[str(name)] = true
		var slot := slot_id_from_name(str(name))
		if slot >= 1:
			slots[slot] = true
		if str(name) == global_name or str(name).begins_with(global_name + "."):
			global_copied = true
	if slots.is_empty() and not global_copied:
		return ""
	var union := {}
	for slot in slots:
		for name in _slot_file_names(int(slot)):
			union[str(name)] = true
		for name in scanned_companion_names(_slot_companion_bases(int(slot)), dest_dir):
			union[str(name)] = true
	if global_copied:
		for name in companion_paths(global_name):
			union[str(name)] = true
		for name in scanned_companion_names([global_name], dest_dir):
			union[str(name)] = true
	var d := DirAccess.open(dest_dir)
	if d == null:
		return ""
	d.include_hidden = true
	var present: Array = []
	present.append_array(d.get_files())
	present.append_array(d.get_directories())
	for name in present:
		if union.has(str(name)) and not source.has(str(name)):
			return str(name)
	return ""


func copy_saves_to(to_dir: String) -> Error:
	wait_writes()  # never copy a folder mid-rotation
	if to_dir.strip_edges() == "":
		return ERR_INVALID_PARAMETER
	# A relative destination resolved against the process working
	# directory (the project folder in the editor), bypassing the
	# res:// refusal below and planting saves inside the project
	# while reporting success. Same plain-path rule as
	# set_save_folder: user:// or absolute only.
	var clean_dest := to_dir.strip_edges()
	if not (clean_dest.begins_with("user://") or clean_dest.is_absolute_path()) or Util.has_bad_scheme(to_dir):
		_log_error("storage", "save folder copy refused: the destination must be a user:// or absolute path")
		return ERR_FILE_BAD_PATH
	# Copying onto the source folder itself is a no-op; judging
	# its files as destination aliases below would unlink them.
	# Canonical: a symlinked spelling of the source folder was
	# treated as a different destination and every file was
	# unlinked and rewritten onto itself.
	if Util.canonical_path(to_dir).to_lower() == Util.canonical_path(dir).to_lower():
		return OK
	# The project folder is never a copy destination (the same
	# refusal set_save_folder/export/cloud already make): saves
	# copied into res:// land in the shipped project.
	if Util.path_is_inside(to_dir, ["res://"]):
		_log_error("storage", "save folder copy refused: the destination is inside the project")
		return ERR_FILE_BAD_PATH
	# The share scratch folder is wiped file-by-file by share
	# export/import (slot_<n>.ssave / import.ssave): a copy
	# parked there was overwritten and deleted by the next
	# share while the copy had reported success.
	if Util.path_is_inside(to_dir, ["user://savestead_share_tmp"]):
		_log_error("storage", "save folder copy refused: the destination is the share scratch folder")
		return ERR_FILE_BAD_PATH
	# Savestead's own folders (exports / settings / UUID registry)
	# and the panel readable-export folder exactly: a copy parked
	# there sits in a namespace other writers own, and with a
	# template rendering a regenerable name the next share/readable
	# export overwrote the copy that reported success.
	if Util.is_own_user_dir(to_dir):
		_log_error("storage", "save folder copy refused: the destination is one of Savestead's own folders; choose a folder outside it")
		return ERR_FILE_BAD_PATH
	# A destination INSIDE the source folder (saves/nested) planted
	# a full second copy of every save where delete/trash never
	# look, while the copy reported success — the same refusal
	# set_save_folder and export already make.
	if Util.path_is_inside(to_dir, [dir]):
		_log_error("storage", "save folder copy refused: the destination is inside the saves data itself; choose a folder outside it")
		return ERR_FILE_BAD_PATH
	# The mirror image: a destination that CONTAINS the saves
	# folder (the user:// root, a profile tree's root) planted
	# slot/global copies one level up, in Savestead's own
	# namespace or another profile's root, where delete/trash
	# never look — the same second-copy class as nesting inside.
	if Util.path_is_inside(dir, [to_dir]):
		_log_error("storage", "save folder copy refused: the destination contains the saves data itself; choose a folder outside it")
		return ERR_FILE_BAD_PATH
	# A destination in another corner of a save tree — a sibling
	# profile's folder or the trash, in the default root or the
	# chosen folder, while a different profile/folder is active —
	# passed the dir-only checks above: the copy parked where a
	# profile purge or emptying the trash deletes it, and where
	# delete/trash of the active saves never look, while the copy
	# reported success. The whole save trees are out, like the
	# export writers already judge them.
	var tree_roots: Array = [LOCAL_DIR]
	var chosen_root := Util.chosen_save_folder()
	if chosen_root != "":
		tree_roots.append(chosen_root)
	var canon_dir := Util.canonical_path(dir).to_lower()
	var profiles_at := canon_dir.rfind("/profiles/")
	if profiles_at >= 0:
		tree_roots.append(canon_dir.substr(0, profiles_at + 1))
	if Util.path_is_inside(to_dir, tree_roots):
		_log_error("storage", "save folder copy refused: the destination is inside a save tree; choose a folder outside it")
		return ERR_FILE_BAD_PATH
	# A socket/file/FIFO destination (or one under such an
	# entry) was accepted and make_dir_recursive replaced the
	# socket with a folder while the copy reported success.
	if Util.existing_path_is_not_dir(to_dir):
		_log_error("storage", "save folder copy refused: the destination is not a usable folder")
		return ERR_FILE_BAD_PATH
	if not DirAccess.dir_exists_absolute(to_dir) and DirAccess.make_dir_recursive_absolute(to_dir) != OK:
		return ERR_CANT_CREATE
	var d := DirAccess.open(dir)
	if d == null:
		return ERR_CANT_OPEN
	d.include_hidden = true  # leading-dot templates copy too
	# Preflight: a DIFFERENT save already sitting in the chosen folder
	# used to be silently kept while the copy reported success, so the
	# player's current saves appeared reverted after set_save_folder().
	# Refuse before copying anything; identical bytes are not a conflict.
	# Tree-metadata occupants: a FIFO/socket/directory on
	# profiles.json (or a non-directory on .trash / profiles)
	# left the copied folder unable to serve as a save tree
	# while the copy reported success.
	if Util.existing_nonfile_entry(to_dir.path_join("profiles.json")) \
			or _is_link(to_dir.path_join("profiles.json")) \
			or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(to_dir.path_join("profiles.json"))):
		_log_error("storage", "save folder copy refused: 'profiles.json' is blocked by a non-file entry in the destination")
		return ERR_ALREADY_EXISTS
	for tree_dir_name in [".trash", "profiles"]:
		var tree_dir_path: String = to_dir.path_join(tree_dir_name)
		if Util.existing_entry(tree_dir_path) \
				and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(tree_dir_path)):
			_log_error("storage", "save folder copy refused: '" + tree_dir_name + "' is blocked by a non-folder entry in the destination")
			return ERR_ALREADY_EXISTS
	var to_copy := PackedStringArray()
	var pre_existing := {}
	var folded_source := {}
	for f in d.get_files():
		if not _is_save_file(f) or _is_transient(f):
			continue
		# Two source names that fold to one ("slot_1.sav" +
		# "SLOT_1.SAV") cannot both live in a case-insensitive
		# destination: the second copy overwrote the first
		# while the copy reported success.
		if folded_source.has(Util.fold_case(f)):
			_log_error("storage", "save folder copy refused: '" + f + "' collides with another save file name when case is folded; nothing was copied")
			return ERR_ALREADY_EXISTS
		folded_source[Util.fold_case(f)] = true
		var target := to_dir.path_join(f)
		# A FIFO / socket / folder squatting on the destination
		# name is an occupant, not a free name: FileAccess.
		# file_exists misses it and the copy replaced it while
		# reporting success. A dangling LINK still installs a
		# real copy over the link entry (its target is never
		# touched), as before.
		if Util.existing_nonfile_entry(target):
			_log_error("storage", "save folder copy refused: '" + f + "' is blocked by a non-file entry in the destination")
			return ERR_ALREADY_EXISTS
		if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(target)):
			_log_error("storage", "save folder copy refused: '" + f + "' is blocked by a folder in the destination")
			return ERR_ALREADY_EXISTS
		if FileAccess.file_exists(target):
			var same := _size_of_file(dir.path_join(f)) == _size_of_file(target) \
				and (_size_of_file(target) == 0 or _raw_hash(dir.path_join(f)) == _raw_hash(target))
			if not same:
				_log_error("storage", "save folder copy refused: the destination already holds a different '" + f + "'; nothing was copied")
				return ERR_ALREADY_EXISTS
			# Identical bytes may still be a symlink/hard link
			# aliasing another file: skipping it reported a copy
			# that does not live in the destination. Fall through
			# and install a real copy over the alias entry.
			pre_existing[f] = true
		to_copy.append(f)
	# Different tree metadata already in the destination — a
	# profiles.json naming another tree, profile/trash contents
	# this flat copy does not carry, an extra save file — mixed
	# two trees while the copy reported success.
	var dest_access := DirAccess.open(to_dir)
	if dest_access != null:
		dest_access.include_hidden = true
		for dest_file in dest_access.get_files():
			if dest_file in to_copy:
				continue
			if dest_file == "profiles.json":
				if FileAccess.get_file_as_bytes(to_dir.path_join(dest_file)) \
						!= FileAccess.get_file_as_bytes(dir.path_join(dest_file)):
					_log_error("storage", "save folder copy refused: the destination already holds a different 'profiles.json'; nothing was copied")
					return ERR_ALREADY_EXISTS
				# Identical bytes may still be a hard link aliasing
				# the source (or another file): leaving it reported
				# a copy whose profile list does not live in the
				# destination, and a later write there truncated
				# the aliased file. Install a real copy over the
				# alias entry, like an identical save file.
				if FileAccess.file_exists(dir.path_join(dest_file)):
					to_copy.append(dest_file)
					pre_existing[dest_file] = true
				continue
			# Reserved companions too ("settings.save.sha256",
			# ".key_migration.json.old", "profiles.json.tmp",
			# "uuid_registry.json.tmp") and tree-folder names
			# held by a plain file (".cloud_tmp" /
			# ".cloud_conflict" / "_unverified_<stamp>"): the
			# switch judge refused these while this copy judge
			# merged the two trees and reported success.
			# A trailing-dot/space or ADS spelling of a reserved
			# name ("settings.save ", "settings.save:stream") IS
			# that reserved file on Windows.
			var folded_dest := Util.fold_case(dest_file.split(":")[0].rstrip(". \t"))
			var reserved_dest := [".install",
					".savestead_setting_guard.json", ".key_migration.json",
					"settings.save", "profiles.json",
					"uuid_registry.json", "savestead_device.id",
					"savestead_cloud_sync.json", "savestead_folder_sync.json",
					"savestead_steam_sync.json", "savestead_panel_settings.cfg",
					"savestead_first_run.cfg", "savestead_key_backup.json",
					"savestead_keys_export.txt", "game_settings.json"]
			var reserved_companion := false
			for reserved_name in reserved_dest:
				if folded_dest.begins_with(str(reserved_name) + "."):
					reserved_companion = true
					break
			if _is_save_file(dest_file) or _is_save_file(folded_dest) or folded_dest in reserved_dest \
					or Util.is_8_3_alias_of(dest_file, reserved_dest \
							+ [".trash", "profiles", ".cloud_tmp", ".cloud_conflict"] \
							+ Array(to_copy)) \
					or reserved_companion \
					or folded_dest in [".trash", "profiles",
						".cloud_tmp", ".cloud_conflict"] \
					or folded_dest.begins_with("_unverified_") \
					or folded_dest.begins_with("profiles.json.corrupt-"):
				_log_error("storage", "save folder copy refused: the destination already holds '" + dest_file + "' from a different save tree; nothing was copied")
				return ERR_ALREADY_EXISTS
		var tree_subs: Array = ["profiles", ".trash", ".cloud_tmp", ".cloud_conflict"]
		for dest_child in dest_access.get_directories():
			# A reserved root name held by a DIRECTORY
			# (".install/" / "settings.save/") blocks that
			# owned file in the copied tree. A reserved
			# COMPANION directory ("settings.save.sha256/" /
			# ".key_migration.json.old/") is another tree's
			# metadata the same way its file form is, and a
			# symlinked tree folder (profiles/.trash/.cloud_tmp
			# pointing at an empty foreign folder) would aim
			# the copied tree's later writes outside it.
			var folded_child := Util.fold_case(dest_child.split(":")[0].rstrip(". \t"))
			# A tree-folder name under a trailing/ADS/case spelling
			# ("profiles " / ".cloud_tmp:stream" / "PROFILES") IS
			# that tree folder on Windows/macOS: holding foreign
			# files it merged two trees, and even empty it is the
			# other tree's folder, not a free name.
			if folded_child in [".trash", "profiles", ".cloud_tmp", ".cloud_conflict"] \
					and (dest_child != folded_child \
						or _is_link(to_dir.path_join(dest_child))):
				_log_error("storage", "save folder copy refused: the destination already holds '" + dest_child + "' from a different save tree; nothing was copied")
				return ERR_ALREADY_EXISTS
			var companion_dir := false
			for reserved_name in [".install",
					".savestead_setting_guard.json", ".key_migration.json",
					"settings.save", "profiles.json",
					"uuid_registry.json", "savestead_device.id",
					"savestead_cloud_sync.json", "savestead_folder_sync.json",
					"savestead_steam_sync.json", "savestead_panel_settings.cfg",
					"savestead_first_run.cfg", "savestead_key_backup.json",
					"savestead_keys_export.txt", "game_settings.json"]:
				if folded_child.begins_with(str(reserved_name) + "."):
					companion_dir = true
					break
			if companion_dir or folded_child.begins_with("profiles.json.corrupt-") \
					or Util.is_8_3_alias_of(dest_child, [".install",
						".savestead_setting_guard.json", ".key_migration.json",
						"settings.save", "profiles.json", "uuid_registry.json",
						"savestead_device.id", "savestead_cloud_sync.json",
						"savestead_folder_sync.json", "savestead_steam_sync.json",
						"savestead_panel_settings.cfg", "savestead_first_run.cfg",
						"savestead_key_backup.json", "savestead_keys_export.txt",
						"game_settings.json", ".trash", "profiles",
						".cloud_tmp", ".cloud_conflict"] + Array(to_copy)):
				_log_error("storage", "save folder copy refused: the destination already holds '" + dest_child + "' from a different save tree; nothing was copied")
				return ERR_ALREADY_EXISTS
			if folded_child in [".install", ".savestead_setting_guard.json",
					".key_migration.json", "settings.save", "profiles.json",
					"uuid_registry.json", "savestead_device.id",
					"savestead_cloud_sync.json", "savestead_folder_sync.json",
					"savestead_steam_sync.json", "savestead_panel_settings.cfg",
					"savestead_first_run.cfg", "savestead_key_backup.json",
					"savestead_keys_export.txt", "game_settings.json"] \
					or _is_save_file(dest_child) or _is_save_file(folded_child):
				_log_error("storage", "save folder copy refused: the destination already holds '" + dest_child + "' from a different save tree; nothing was copied")
				return ERR_ALREADY_EXISTS
			if folded_child.begins_with("_unverified_"):
				tree_subs.append(dest_child)
		for tree_sub in tree_subs:
			if _tree_has_files(to_dir.path_join(str(tree_sub)), 0):
				_log_error("storage", "save folder copy refused: the destination already holds '" + str(tree_sub) + "' contents from a different save tree; nothing was copied")
				return ERR_ALREADY_EXISTS
	var stale_conflict := destination_stale_conflict(Array(to_copy), to_dir)
	if stale_conflict != "":
		_log_error("storage", "save folder copy refused: the destination already holds '" + stale_conflict + "', a stale file of a save being copied; nothing was copied")
		return ERR_ALREADY_EXISTS
	var created := PackedStringArray()
	for f in to_copy:
		var target := to_dir.path_join(f)
		if not _copy_file(dir.path_join(f), target):
			if pre_existing.has(f):
				# The destination already held identical bytes;
				# one restore attempt, never a rollback delete of
				# a file that was there before the copy started.
				_copy_file(dir.path_join(f), target)
			elif FileAccess.file_exists(target):
				# the failed copy's partial target stayed behind.
				DirAccess.remove_absolute(ProjectSettings.globalize_path(target))
			for made in created:
				DirAccess.remove_absolute(ProjectSettings.globalize_path(str(made)))
			return ERR_FILE_CANT_WRITE
		if not pre_existing.has(f):
			created.append(target)
	return OK


## True when the folder at `path` holds any file (bounded walk,
## links never followed: a link inside is itself tree content).
func _tree_has_files(path: String, depth: int) -> bool:
	if depth > 8:
		return true
	var d := DirAccess.open(path)
	if d == null:
		return false
	d.include_hidden = true
	if not d.get_files().is_empty():
		return true
	for child in d.get_directories():
		if d.is_link(child) or _tree_has_files(path.path_join(child), depth + 1):
			return true
	return false


## Working files of an in-flight write - never part of the user's saves.
func _is_transient(fname: String) -> bool:
	if _unique_leftover_stem(fname) != "":
		return true
	return fname.ends_with(".tmp") or fname.ends_with(TXN_SUFFIX) or fname.ends_with(STAGE_SUFFIX) or fname.ends_with(OLD_SUFFIX) \
		or fname.ends_with(ROTATION_SUFFIX) or fname.ends_with(ROTATION_COPY_SUFFIX) \
		or fname.ends_with(".convert") or fname.ends_with(".preconvert") \
		or fname.ends_with(".cloud_stage") or fname.ends_with(".cloud_old") \
		or fname.ends_with(".restore.tmp") or fname.ends_with(".restore.previous") \
		or fname.ends_with(".restore") or fname.ends_with(".rotate") \
		or fname.ends_with(".quarantine") or fname.ends_with(".savestead_tmp") \
		or fname.ends_with(".savestead_old")


func _open(path: String, mode: FileAccess.ModeFlags) -> FileAccess:
	return _open_with(path, mode, password)


## True when `path` itself is a symlink (never follows it).
static func _is_link(path: String) -> bool:
	var d := DirAccess.open("user://")
	return d != null and d.is_link(path)


## internal staging names (tmp/stage/txn/manifest) are
## predictable; a planted symlink at one of them made the write
## truncate the link TARGET outside the saves folder, and the
## install then renamed the link itself into place as the save.
## The link is removed and a real file written instead. (The saves
## ROOT being a symlink is the player's own setup and is untouched:
## only the final component is judged.)
static func _unlink_if_link(path: String) -> void:
	# Hard links alias like symlinks for a truncating WRITE
	# but is_link() cannot see them: unlink any plain file
	# sitting at this staging path, never write through it.
	if _is_link(path) or (FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _open_with(path: String, mode: FileAccess.ModeFlags, p_password: String) -> FileAccess:
	if mode == FileAccess.WRITE:
		_unlink_if_link(path)
	if p_password != "":
		# a protected READ of a file that is not a
		# valid encrypted save (foreign bytes, a zero-filled dummy, a
		# truncated file) made the engine itself print
		# `ERR_FILE_UNRECOGNIZED ... magic != 0x43454447` on EVERY read —
		# e.g. once per Saves-tab poll (every 2 s) for one corrupt slot.
		# The encrypted format starts with the magic value 0x43454447,
		# stored little-endian ("GDEC" on disk), so peek at those 4 bytes
		# with a plain open first: a mismatch returns null
		# here instead, which every caller already treats as "unreadable"
		# (verify() -> false / ERR_FILE_CORRUPT, the panel shows the slot as "Unreadable").
		# Valid files are untouched (magic matches -> encrypted open as
		# before); WRITE mode never peeks (a new file has no magic yet).
		if mode == FileAccess.READ and not _has_encrypted_magic(path):
			return null
		return FileAccess.open_encrypted_with_pass(path, mode, p_password)
	return FileAccess.open(path, mode)


## True when the file starts with the 4 encrypted-format magic bytes.
## The magic is the 32-bit value 0x43454447 ("CEDG") stored LITTLE-ENDIAN,
## so the on-disk bytes are 0x47 0x44 0x45 0x43 ("GDEC") — verified against
## a real protected save. Anything else can never be a protected save.
func _has_encrypted_magic(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var head := f.get_buffer(4)
	f.close()
	return head.size() == 4 and head[0] == 0x47 and head[1] == 0x44 and head[2] == 0x45 and head[3] == 0x43


func _context(path: String) -> Dictionary:
	return {"path": path, "ikey": integrity_key}


func _log_warn(category: String, message: String) -> void:
	call_deferred("_log_warn_main", category, message)


func _log_warn_main(category: String, message: String) -> void:
	if _logger != null and _logger.has_method("warn"):
		_logger.warn(category, message)
	else:
		push_warning("Savestead: " + message)


func _log_error(category: String, message: String) -> void:
	call_deferred("_log_error_main", category, message)


func _log_error_main(category: String, message: String) -> void:
	if _logger != null and _logger.has_method("error"):
		_logger.error(category, message)
	else:
		push_error("Savestead: " + message)
