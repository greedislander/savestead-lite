@tool
extends RefCounted
## Editor-side helpers for explicit protection-key generation and conversion
## the developer's own test saves when protection is switched on / off.

const Cfg = preload("res://addons/save_slots/core/save_settings.gd")
const Util = preload("res://addons/save_slots/save_util.gd")
const SAVE_DIR := "user://saves/"
const MAX_BYTES := 64 * 1024 * 1024
## the effective save-size cap for the guards in this
## file. It is the internal 64 MB stored-bytes cap now — the
## `max_save_bytes` setting is removed, so this const IS the cap (this file
## is static-only, no instance for a manager to push into, and it runs both
## in the editor and in exported games). A stale value in an old
## project.godot is cleared by the plugin and never read again.
##
## what max_bytes() measures — it is ONLY the
## cap on STORED bytes (the file on disk / the payload bytes: encrypted,
## zstd-packed). It does NOT cap the UNCOMPRESSED text in unpack() or
## safe_parse(): that would make a legitimate 9.7 MB file (100k entities,
## 70.5 MB of uncompressed text) fail with ERR_FILE_CORRUPT at the 64 MB
## default — the file is fine, the cap would measure the wrong thing. The uncompressed
## text now has its own guard, max_unpacked_bytes() below: a decompression
## bomb is still refused (the Z1 header declares the size, so the refusal
## happens BEFORE any allocation), but a well-compressed legitimate save is
## no longer refused for being large when expanded. Every guard that reads
## bytes off disk or counts stored payload bytes still uses max_bytes():
## _inspect()'s file-length check, the storage layer, the binary provider's
## payload check and SaveTransfer. Only guards on DECOMPRESSED text use
## max_unpacked_bytes(): unpack(), safe_parse() and the JSON provider.
static func max_bytes() -> int:
	# the internal 64 MB cap, not a setting.
	return MAX_BYTES


## the decompression-bomb guard — the largest uncompressed
## text a save may expand to. Derived from max_save_bytes, not a second
## setting: 8x the stored cap, floored at 256 MB and ceilinged at 1 GB.
## The 8x factor covers real var_text+zstd expansion with a small
## margin (at the 64 MB stored cap the unpacked cap is 512 MB).
## Trade-off, stated plainly: a save whose data
## compresses better than 8x AND expands past this cap is refused even
## though its stored size is legal — that combination (extremely repetitive
## data at the very top of the stored cap) is rare, and there is no setting
## to raise anymore: a save that legitimately needs more must split its
## data. The ceiling bounds the worst case a forged file can force the
## loader to allocate (1 GB); the floor keeps the guard meaningful (256 MB)
## for small stored caps.
static func max_unpacked_bytes() -> int:
	return clampi(max_bytes() * 8, 256 * 1024 * 1024, 1024 * 1024 * 1024)
const SUM_SUFFIX := ".sha256"
const STAGE_SUFFIX := ".convert"        # converted copy waiting to be installed
const PRE_SUFFIX := ".preconvert"       # the untouched original, kept until the migration is committed
const MANIFEST_NAME := ".key_migration.json"

## Directory the converter works in. Tests point it at a scratch folder.
static var _dir_override := ""

## where the player's settings file lives. It is signed with
## the integrity key (manager _save_user_settings) and holds the
## custom save-folder pointer, so key conversion must re-sign it
## and follow the pointer — rotation used to strand both: the
## settings file stopped verifying (every user setting, incl.
## the folder pointer, silently ignored) and saves in the
## player's custom folder stayed under the old keys.
static var _settings_path_override := ""


static func set_work_dir(path: String) -> void:
	_dir_override = path if path == "" or path.ends_with("/") else path + "/"


## Test seam: point conversion at a scratch settings.save. With a
## work-dir override and no settings override, conversion touches
## NO settings file (existing tests stay isolated from the real
## user://settings.save).
static func set_settings_path_override(path: String) -> void:
	_settings_path_override = path


static func _settings_path() -> String:
	if _settings_path_override != "":
		return _settings_path_override
	return "" if _dir_override != "" else "user://settings.save"


static func _dir() -> String:
	return _dir_override if _dir_override != "" else SAVE_DIR


static func _manifest() -> String:
	return _dir() + MANIFEST_NAME


## Name a signature is bound to: "slot_1.sav" for slot_1.sav, .bak, .bak2 ... so a file
## copied into another slot (or renamed) fails its check.
static func sig_name(path: String) -> String:
	var f := path.get_file()
	# ".sav" inside a custom template prefix ("my.sav_%d.dat")
	# truncated EVERY slot to the same signature name, so a save copied
	# to another slot still verified. Only real companion suffixes
	# (backup/delta/staging/checksum) are stripped.
	# stripping used to require ".sav" first, so a custom-named
	# save's companions ("hero_1.dat.convert" staged by key
	# conversion, "hero_1.dat.bak" rotated by storage) bound to a
	# different signature name than the primary they copy — the
	# staged conversion copy could never verify. Strip companion
	# suffixes from the END of any name, repeatedly
	# ("slot_1.sav.delta.bak2" -> "slot_1.sav", exactly as before;
	# "my.sav_1.dat" keeps its full name, distinct per slot).
	for _round in 4:
		var stripped := f
		for suffix in [".convert", ".preconvert", ".sha256", ".restore",
				".stage", ".delta", ".tmp", ".txn", ".old"]:
			if stripped.ends_with(suffix) and stripped.length() > suffix.length():
				stripped = stripped.trim_suffix(suffix)
				break
		if stripped == f:
			var bak := RegEx.new()
			bak.compile("\\.bak[0-9]*$")
			var m := bak.search(f)
			if m != null and m.get_start() > 0:
				stripped = f.substr(0, m.get_start())
		if stripped == f:
			break
		f = stripped
	return f


## build the HMAC message as bytes, not as
## one big String: concatenating `(sig_name + "\n" + body)`
## first — a second full-size String at ~4 bytes/char (~287 MiB at
## 100k) — and only then encoded it. The byte stream is identical
## (prefix bytes + body bytes; UTF-8 encodes per code point, so
## encoding the pieces separately gives exactly the bytes of the
## concatenation), and Crypto.hmac_digest is unchanged, so the digest
## is identical and old signed saves still verify. Only the transient
## String is gone. Measured at 100k (probe): verify-peak static_max
## 1036 -> ~743 MiB, so the parse peak (~857 MiB) now binds.
static func make_sig(body: String, key: String, path: String) -> String:
	var msg := (sig_name(path) + "\n").to_utf8_buffer()
	msg.append_array(body.to_utf8_buffer())
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, key.to_utf8_buffer(), msg).hex_encode()


## Sign a text body exactly as the text providers do: "SIG:<hex>\n<body>".
## Shared by var_text and json serialize so the two can never drift apart
## (same bytes for the same body/key/path). Binary uses a different wire
## format (fixed-width header, HMAC over the compressed payload) and does
## NOT use this.
static func sign_text(body: String, key: String, path: String) -> String:
	return "SIG:" + make_sig(body, key, path) + "\n" + body


## Verify a signed text body (var_text and json share this exact format).
## Returns {"status": String, "body": String} where status is one of:
## "ok" signature present and valid (body = text after the SIG line)
## "unsigned" no SIG line at all (body = the whole text)
## "malformed" SIG line present but no newline after it (body = "")
## "signed_no_key" signed file but key == "" (body = "")
## "mismatch" signature does not match body/key/path (body = "")
## Callers map the status to their own error reporting: var_text reports a
## verification failure as ERR_PARSE_ERROR via its caller, json as
## ERR_UNAUTHORIZED — that difference is intentional and preserved here by
## NOT setting context["error"]/["tampered"] in this helper.
static func verify_signed_text(text: String, key: String, path: String) -> Dictionary:
	if not text.begins_with("SIG:"):
		return {"status": "unsigned", "body": text}
	var nl := text.find("\n")
	if nl < 0:
		return {"status": "malformed", "body": ""}
	if key == "":
		return {"status": "signed_no_key", "body": ""}
	var sig := text.substr(4, nl - 4)
	var body := text.substr(nl + 1)
	if not sig_equal(make_sig(body, key, path), sig):
		return {"status": "mismatch", "body": ""}
	return {"status": "ok", "body": body}


## Constant-time comparison (no timing leak).
static func sig_equal(a: String, b: String) -> bool:
	if a.length() != b.length():
		return false
	var diff := 0
	for i in a.length():
		diff |= a.unicode_at(i) ^ b.unicode_at(i)
	return diff == 0


## Text -> file bytes. Big saves are compressed (zstd, "Z1" + original size); small stay plain text.
static func pack(text: String) -> PackedByteArray:
	var raw := text.to_utf8_buffer()
	if raw.size() < 2048:
		return raw
	var head := PackedByteArray([0x5A, 0x31, 0, 0, 0, 0])
	head.encode_u32(2, raw.size())
	head.append_array(raw.compress(FileAccess.COMPRESSION_ZSTD))
	return head


## File bytes -> text. Understands both formats; refuses a "decompression bomb".
## the Z1 header's declared size is judged against
## max_unpacked_bytes(), not max_bytes() — the stored file is already
## bounded by the stored-bytes cap before it gets here, and the text it
## expands to is legitimately ~8x larger (see max_unpacked_bytes()).
static func unpack(bytes: PackedByteArray) -> String:
	if bytes.size() >= 6 and bytes[0] == 0x5A and bytes[1] == 0x31:
		var size := bytes.decode_u32(2)
		if size == 0 or size > max_unpacked_bytes():
			return ""
		# bounded, exact decompress (same allocation hole
		# closed in the binary provider, still open here): decompress(size)
		# ALLOCATES the header-declared size up front, so a forged Z1
		# header over a 100-byte payload reserved 512 MB before failing
		# (probed: MEMORY_STATIC_MAX 582 MB). Grow from a stored-size
		# estimate (legit text expands ~7.6x, so 8x usually lands in one
		# pass) and require the output to match the declared size
		# exactly — a header that disagrees with its payload is corrupt,
		# not a shorter save to accept silently.
		var payload := bytes.slice(6)
		var buf := mini(size, maxi(65536, payload.size() * 8))
		while true:
			var out := payload.decompress(buf, FileAccess.COMPRESSION_ZSTD)
			if out.size() == size:
				return out.get_string_from_utf8()
			if not out.is_empty() or buf >= size:
				return ""
			buf = mini(size, buf * 2)
	return bytes.get_string_from_utf8()


## Key derivation: a different key per purpose and per device.
static func kdf(master: String, label: String) -> String:
	return Crypto.new().hmac_digest(HashingContext.HASH_SHA256, master.to_utf8_buffer(), label.to_utf8_buffer()).hex_encode()


## nesting cap for safe_parse. str_to_var() recurses in C++ with
## no depth guard: a forged var_text body nested ~20k deep SEGFAULTS
## the process (probed on Godot 4.8: 10k parses, 20k crashes) instead
## of failing as corrupt. Legitimate encoded saves nest at most the
## serializer's 32 levels plus envelope/wrapper layers, so 512 is
## generous headroom, not a gameplay limit.
const MAX_PARSE_DEPTH := 512


## True when `text` nests [{( deeper than MAX_PARSE_DEPTH outside
## quoted strings. The scan is exact and string-aware, always:
## removed the per-chunk net-balance heuristic that used to
## gate it, because brackets inside a quoted string offset the
## balance — [" ]]]..." (20k closes in a string), then 20k real
## nested opens] kept every chunk's net balance under the cap,
## skipped the exact scan, and handed str_to_var() a body nested
## deep enough to segfault. No net-balance shortcut can see that:
## string closes can hide real opens in the same chunk, or spread
## across chunks, in any proportion. The only shortcut kept is
## sound on its own: with at most MAX_PARSE_DEPTH opens in the
## whole text (counted in C++, strings included — an over-count),
## the depth cannot pass the cap whatever the strings hold.
## The exact scan walks the UTF-8 bytes: every delimiter it
## tracks (" \ { [ ( } ] )) is ASCII, and UTF-8 continuation
## bytes are >= 128, so no multi-byte character can alias one.
static func _parse_too_deep(text: String) -> bool:
	if text.length() <= MAX_PARSE_DEPTH:
		return false
	if text.count("{") + text.count("[") + text.count("(") <= MAX_PARSE_DEPTH:
		return false
	var depth := 0
	var in_string := false
	var escaped := false
	for ch in text.to_utf8_buffer():
		if in_string:
			if escaped:
				escaped = false
			elif ch == 92:  # backslash
				escaped = true
			elif ch == 34:  # "
				in_string = false
		elif ch == 34:
			in_string = true
		elif ch == 123 or ch == 91 or ch == 40:  # { [ (
			depth += 1
			if depth > MAX_PARSE_DEPTH:
				return true
		elif ch == 125 or ch == 93 or ch == 41:  # } ] )
			depth = maxi(depth - 1, 0)
	return false


## str_to_var that refuses `Object(...)` / `Resource(...)` (outside
## quoted text), pathologically nested text, and huge files.
## `Resource("res://...")` is a real str_to_var constructor
## that LOADS the named resource during parsing — a forged var_text
## save could load any script/scene in the project before the
## validator ever saw the data. Only Object was blocked before.
## the text cap is max_unpacked_bytes(), not max_bytes() —
## this text is already decompressed, so the stored-bytes cap does not apply
## to it; the unpacked cap is what bounds it (see max_unpacked_bytes()).
static func safe_parse(text: String) -> Variant:
	if text.length() > max_unpacked_bytes():
		return null
	if _parse_too_deep(text):
		return null
	# the strip below builds a second full-size
	# copy of the text (`bare`) that stays alive through str_to_var — at
	# 5k entities that copy is ~7 MiB of parse-peak memory (~28 MiB at
	# 20k, ~140 MiB at 100k). The only thing the strip can ever match
	# needs the literal substring "Object", so when the text does not
	# contain it at all, skip the regex (and the copy) and parse
	# directly. A text that DOES contain "Object" takes the old path
	# unchanged — including "Object(" inside a quoted string, which the
	# strip removes before the check — so the result is identical.
	if text.find("Object") < 0 and text.find("Resource") < 0:
		return str_to_var(text)
	var strip := RegEx.new()
	strip.compile('"[^"\\\\]*(?:\\\\.[^"\\\\]*)*"')
	var bare := strip.sub(text, '""', true)
	var obj := RegEx.new()
	obj.compile("\\b(?:Object|Resource)\\s*\\(")
	if obj.search(bare) != null:
		return null
	return str_to_var(text)


## a set encryption_passphrase derives BOTH keys in the manager
## and the stored encryption_password/integrity_key are ignored.
## Every helper below that creates, rotates, backs up or restores the
## STORED keys must refuse while a passphrase is set: ensure_keys()
## quarantined passphrase-written saves as "unverifiable" and created
## ignored keys, and rotate_keys() converted saves to stored keys the
## manager would never use again — stranding every save.
static func passphrase_set() -> bool:
	return str(Cfg.get_value("encryption_passphrase", "")).strip_edges() != ""


static func keys_ready() -> bool:
	return str(Cfg.get_value("encryption_password", "")) != "" \
		and str(Cfg.get_value("integrity_key", "")) != ""


## Two new random keys: [encryption_password, integrity_key].
static func new_keys() -> Array:
	var c := Crypto.new()
	return [c.generate_random_bytes(24).hex_encode(), c.generate_random_bytes(24).hex_encode()]


## Stores the keys. Returns false (and puts the previous values back in memory) if
## the project file could not be written, so callers never believe keys exist that
## were not persisted.
static func set_keys(pw: String, ik: String, persist := true) -> bool:
	# exactly one empty key is a half-configured pair the manager
	# blocks on; refuse to store it (clearing BOTH stays allowed).
	if (pw == "") != (ik == ""):
		push_warning("Savestead: refusing to store only one protection key; both keys or neither.")
		return false
	var old_pw: Variant = Cfg.get_value("encryption_password", "")
	var old_ik: Variant = Cfg.get_value("integrity_key", "")
	ProjectSettings.set_setting(Cfg.path("encryption_password"), pw)
	ProjectSettings.set_setting(Cfg.path("integrity_key"), ik)
	var err: int = ProjectSettings.save() if persist else OK
	if err != OK:
		ProjectSettings.set_setting(Cfg.path("encryption_password"), old_pw)
		ProjectSettings.set_setting(Cfg.path("integrity_key"), old_ik)
		push_warning("Savestead: could not save the protection keys to project.godot (error %d)" % err)
		return false
	return true


## Creates the protection keys the first time they are needed, so a new project works without
## any manual step. Editor only: a running game must never invent keys, because every copy of the
## game has to use the same ones. It runs once, never replaces keys that already exist, and leaves
## a half-configured pair alone. Existing developer test saves are converted safely first.
## `require_editor` and `persist` exist so tests can run it outside the editor without rewriting
## project.godot. Returns {"created": bool, "ok": bool, "reason": String}.
static func ensure_keys(require_editor := true, persist := true, quarantine_unverified := false) -> Dictionary:
	var out := {"created": false, "ok": true, "reason": ""}
	if require_editor and not Engine.is_editor_hint():
		out["reason"] = "not in the editor"
		return out
	if not bool(Cfg.get_value("encrypt_saves", true)) and not bool(Cfg.get_value("sign_saves", true)):
		out["reason"] = "protection is off"
		return out
	if passphrase_set():
		out["reason"] = "encryption_passphrase is set; it derives both keys, so no stored keys are created"
		return out
	var pw := str(Cfg.get_value("encryption_password", ""))
	var ik := str(Cfg.get_value("integrity_key", ""))
	if pw != "" and ik != "":
		out["reason"] = "keys already exist"
		return out
	if pw != "" or ik != "":
		out["ok"] = false
		out["reason"] = "only one of the two keys exists; it was left untouched"
		push_warning("Savestead: only one protection key is set, so it was left untouched. Reopen the project in the editor, or set 'encryption_password' and 'integrity_key' by hand.")
		return out
	var fresh: Array = new_keys()
	var new_pw := str(fresh[0])
	var new_ik := str(fresh[1])
	if new_pw.length() < 32 or new_ik.length() < 32:
		out["ok"] = false
		out["reason"] = "random key generation failed"
		return out
	var commit := func() -> bool:
		return set_keys(new_pw, new_ik, persist)
	var result := migrate_saves("", "", new_pw, new_ik, commit, [true, new_pw, new_ik])
	if not bool(result.get("ok", false)) and quarantine_unverified:
		# Old test saves that cannot be verified (damaged, or written with keys that no longer exist)
		# must not block a new project forever. They are moved aside, never deleted.
		var moved := _quarantine_unverified(result)
		if moved != "":
			push_warning("Savestead: some old test saves could not be verified, so they were moved to %s (nothing was deleted). Protection keys will be created now." % moved)
			result = migrate_saves("", "", new_pw, new_ik, commit, [true, new_pw, new_ik])
	if not bool(result.get("ok", false)):
		out["ok"] = false
		out["reason"] = describe_result(result)
		push_warning("Savestead: the protection keys could not be created automatically (%s). Reopen the project in the editor, or set 'encryption_password' and 'integrity_key' by hand." % str(out["reason"]))
		return out
	out["created"] = true
	return out


## Moves the files a refused conversion could not verify into a timestamped `_unverified_*` folder
## (with their checksum sidecars). Returns the folder, or "" when nothing was moved. A blocked
## entry reported as a binary-format save is left alone: the file is a valid binary save the
## converter would have converted, so it was blocked for another reason — moving it aside would
## strand a good save. (The converter converts binary saves; this guard only ever sees such an
## entry from a result built by older code or by hand.)
## Quarantine may move a candidate entry, or any safe relative
## ".sav" name a custom slot template produced (edtools_q_a.sav) —
## never traversal, absolute paths, or reserved bookkeeping files.
static func _is_quarantinable_entry(rel: String) -> bool:
	# Blocked entries from the CUSTOM root are labelled
	# "custom/…" and settings entries are named settings.save:
	# quarantine only ever moves files out of the main root, so
	# accepting those names moved an unrelated same-named file
	# from the main root and left the blocked file in place.
	if rel.begins_with("custom/") or rel in ["settings.save", "settings.save.bak"]:
		return false
	if _is_candidate_entry(rel) or _is_discovered_entry(rel):
		return true
	if rel == "" or rel.length() > 512 or rel.contains("\\") or rel.begins_with("/") or rel.contains("://"):
		return false
	var parts := rel.split("/")
	if parts.size() > 4:
		return false
	for part in parts:
		if part == "" or part == "." or part == ".." or part.begins_with("_unverified_"):
			return false
		for i in part.length():
			if part.unicode_at(i) < 32 or part.unicode_at(i) == 127:
				return false
	return parts[parts.size() - 1].contains(".sav")


static func _quarantine_unverified(result: Dictionary) -> String:
	var blocked: Array = result.get("blocked", [])
	if blocked.is_empty():
		return ""
	# Quarantine must work with any number of errors, not only when there
	# is exactly ONE (errors.size() == 1): with two or more unverifiable saves
	# the keys would never be created and there would be no path forward at all. Quarantine
	# every blocked file that is not reported as a binary-format save (a
	# binary save is valid by construction — the converter converts binary
	# saves — so such an entry names a file that must be left alone, never
	# quarantined or allowed to block key creation on its own).
	var quarantinable: Array = []
	for b in blocked:
		var reason: Variant = (b as Dictionary).get("reason", "") if typeof(b) == TYPE_DICTIONARY else null
		if typeof(b) == TYPE_DICTIONARY and not (typeof(reason) == TYPE_STRING and str(reason).begins_with("binary-format")):
			quarantinable.append(b)
	if quarantinable.is_empty():
		return ""
	var dir := DirAccess.open(_dir())
	if dir == null:
		return ""
	var folder := "_unverified_%d" % Time.get_unix_time_from_system()
	var suffix := 0
	while dir.dir_exists(folder) or dir.file_exists(folder):
		suffix += 1
		folder = "_unverified_%d_%d" % [Time.get_unix_time_from_system(), suffix]
	if dir.make_dir(folder) != OK:
		return ""
	var moved := 0
	for b in quarantinable:
		var raw_name: Variant = (b as Dictionary).get("name", "")
		if typeof(raw_name) != TYPE_STRING:
			continue
		var name := str(raw_name)
		# profile/trash candidates quarantine too, keeping their
		# relative folder; anything that is not a candidate entry
		# (traversal, foreign paths) is never moved.
		if not _is_quarantinable_entry(name):
			continue
		if name.get_base_dir() != "":
			DirAccess.make_dir_recursive_absolute(_dir() + folder + "/" + name.get_base_dir())
		for n in [name, name + SUM_SUFFIX]:
			if dir.file_exists(n) and dir.rename(n, folder.path_join(n)) == OK:
				moved += 1
	return _dir() + folder if moved > 0 else ""


## Reads a save file written with `pw` (empty = not encrypted). Returns a Dictionary or null.
## `ik` is the integrity key the file was signed with. A signed file is only accepted
## when its signature verifies; a signed file with no key, a bad signature, or an
## unsigned file when a key is given, all return null (nothing is silently skipped).
static func read_file(path: String, pw: String, ik: String = "") -> Variant:
	var r := _inspect(path, pw, ik)
	return r["data"] if r.get("status", "") == "ok" else null


## Writes a save file (encrypted if `pw` is set, signed if `ik` is set). Staged,
## verified, and the previous file is only dropped after the new one is in place.
static func write_file(path: String, data: Dictionary, pw: String, ik: String) -> bool:
	var dir := DirAccess.open(path.get_base_dir())
	if dir == null:
		return false
	var staged := _stage_file(path, data, pw, ik, false)
	if not bool(staged.get("ok", false)):
		return false
	var name := path.get_file()
	var pre := name + PRE_SUFFIX
	# A pre-existing .preconvert (FIFO occupant included) is an
	# original from an interrupted conversion; renaming over it
	# would destroy the only copy.
	if Util.existing_entry(path + PRE_SUFFIX):
		_discard_stage(dir, name)
		return false
	var had := dir.file_exists(name)
	if had and dir.rename(name, pre) != OK:
		_discard_stage(dir, name)
		return false
	if dir.rename(name + STAGE_SUFFIX, name) != OK:
		if had:
			dir.rename(pre, name)
		_discard_stage(dir, name)
		return false
	if had:
		dir.remove(pre)
	return true


# ====================== Conversion (staged + recoverable) ======================

## Describes why a migration result is not ok, for logs and the editor status line.
static func describe_result(result: Dictionary) -> String:
	var parts: PackedStringArray = []
	for e in result.get("errors", []) if typeof(result.get("errors", [])) == TYPE_ARRAY else []:
		parts.append(str(e).left(300) if typeof(e) == TYPE_STRING else "conversion error")
	for b in result.get("blocked", []) if typeof(result.get("blocked", [])) == TYPE_ARRAY else []:
		if typeof(b) == TYPE_DICTIONARY:
			var bname: Variant = (b as Dictionary).get("name", "?")
			var breason: Variant = (b as Dictionary).get("reason", "?")
			parts.append("%s: %s" % [(bname as String).left(120) if typeof(bname) == TYPE_STRING else "?", (breason as String).left(200) if typeof(breason) == TYPE_STRING else "?"])
	return "; ".join(parts) if not parts.is_empty() else "unknown error"


## Files the converter owns: slot/global saves, their delta files and rotated backups.
static func _is_candidate(f: String) -> bool:
	# A trailing newline matched the regex "$" before it
	# ("slot_1.sav\n" judged a candidate): control characters
	# are never part of a save entry name.
	for i in f.length():
		var c := f.unicode_at(i)
		if c < 32 or c == 127:
			return false
	var rx := RegEx.new()
	rx.compile("^(slot_\\d+|global)\\.sav(\\.delta)?(\\.bak\\d*)?$")
	return rx.search(f) != null


## a candidate may also live in a profile folder or a trash
## entry. Key rotation/creation only scanned the flat saves root, so
## every profile's saves (and trashed saves a restore would bring
## back) were stranded under the old keys while the stored keys
## changed. Entry names are relative to the work dir:
## "profiles/<id>/slot_1.sav" (the default profile included),
## "profiles/<id>/.trash/slot_1_<unix>_<n>/slot_1.sav", plus the
## legacy flat names ("slot_1.sav", ".trash/...") a tree that has
## not been migrated yet may still hold. Anything else (traversal,
## backslashes, deeper nesting, foreign folders) is refused, which
## is also what keeps a forged manifest inside the saves root.
static func _is_candidate_entry(rel: String) -> bool:
	for i in rel.length():
		var c := rel.unicode_at(i)
		if c < 32 or c == 127:
			return false
	if _is_candidate(rel):
		return true
	var parts := rel.split("/")
	if parts.size() == 3 and _is_candidate(parts[2]):
		if parts[0] == "profiles":
			var rx := RegEx.new()
			rx.compile("^[A-Za-z0-9_-]{1,64}$")
			# A reserved-device profile segment ("profiles/con/",
			# "profiles/com0/") aliases a Windows device folder;
			# a forged manifest aimed the conversion there while
			# the profile-id judge refuses those ids everywhere.
			return rx.search(parts[1]) != null \
					and not Util.is_windows_device_component(parts[1])
		if parts[0] == ".trash":
			var rx2 := RegEx.new()
			rx2.compile("^slot_\\d+_\\d+_\\d+$")
			return rx2.search(parts[1]) != null
		return false
	# A profile's trash lives INSIDE its folder
	# (profiles/<id>/.trash/<entry>/…): rotation never scanned
	# it, so those trashed saves stayed under the old keys
	# while conversion reported success — restoring one after
	# rotation found it unreadable.
	if parts.size() == 5 and parts[0] == "profiles" and parts[2] == ".trash" \
			and _is_candidate(parts[4]):
		var rx := RegEx.new()
		rx.compile("^[A-Za-z0-9_-]{1,64}$")
		if rx.search(parts[1]) == null \
				or Util.is_windows_device_component(parts[1]):
			return false
		var rx2 := RegEx.new()
		rx2.compile("^slot_\\d+_\\d+_\\d+$")
		return rx2.search(parts[3]) != null
	return false


## Relative folders that may hold candidates: "", one per profile,
## one per trash entry. Symlinked folders are never entered.
static func _candidate_dirs(root := "") -> Array:
	var base := root if root != "" else _dir()
	var out: Array = [""]
	var root_dir := DirAccess.open(base)
	if root_dir == null:
		return out
	for sub in ["profiles", ".trash"]:
		if root_dir.is_link(sub):
			continue
		var d := DirAccess.open(base + sub + "/")
		if d == null:
			continue
		d.include_hidden = true
		for child in d.get_directories():
			if d.is_link(child):
				continue
			var rel: String = sub + "/" + child + "/"
			if _is_candidate_entry(rel + "slot_1.sav"):
				out.append(rel)
				# …and that profile's own trash entries.
				if sub == "profiles" and not d.is_link(child + "/.trash"):
					var td := DirAccess.open(base + rel + ".trash/")
					if td != null:
						td.include_hidden = true
						for entry in td.get_directories():
							if td.is_link(entry):
								continue
							var trel: String = rel + ".trash/" + entry + "/"
							if _is_candidate_entry(trel + "slot_1.sav"):
								out.append(trel)
			if out.size() > 100000:
				return out
	return out


## Every candidate entry under one root, sorted. Capped: a real
## saves root never holds 100k save files, and the plan phase holds
## every decoded save in memory.
static func _collect_candidates_in(root: String) -> Array:
	var names: Array = []
	for prefix in _candidate_dirs(root):
		var d := DirAccess.open(root + str(prefix))
		if d == null:
			continue
		for f in d.get_files():
			var rel: String = str(prefix) + f
			if _is_candidate_entry(rel):
				names.append(rel)
				if names.size() > 100000:
					return names
	names.sort()
	return names


## saves under a CUSTOM slot-name template (SaveStorage.
## set_slot_name_template, e.g. "hero_%d.dat") or a custom global
## name never matched _is_candidate(), so key conversion reported
## success while stranding them under the old keys — unreadable
## from the next launch. The template is set in game code the
## editor converter cannot see, so discovery is by CONTENT: a
## plain-named file in a candidate folder whose bytes are a save
## format (encrypted GDEC, SSB1/SSB2 binary, SSGZ gzip, SIG:-signed
## text, Z1-packed text, or a plain text envelope/delta dictionary)
## is a save whatever its name, and converts in the same
## transaction. An unverifiable save-shaped file blocks the
## conversion (quarantine can move it aside) instead of being
## stranded silently. Foreign files — profiles.json, notes,
## thumbnails, the install secret — are not save-shaped and are
## ignored exactly as before. Device-bound saves still block
## safely: they do not verify under the plain keys in the editor.
static func _is_discovered_entry(rel: String) -> bool:
	var parts := rel.split("/")
	var fname := ""
	if parts.size() == 1:
		fname = parts[0]
	elif parts.size() == 3 and _is_candidate_entry(parts[0] + "/" + parts[1] + "/slot_1.sav"):
		fname = parts[2]
	elif parts.size() == 5 and _is_candidate_entry(parts[0] + "/" + parts[1] + "/" + parts[2] + "/" + parts[3] + "/slot_1.sav"):
		fname = parts[4]
	else:
		return false
	# Folded, not exact-case: "SETTINGS.SAVE" / "PROFILES.JSON"
	# and a companion suffix in another case ("hero.sav.TMP",
	# "hero.sav.SHA256") are the owned/companion files on
	# Windows/macOS, and discovery converted them under the new
	# keys while reporting a clean conversion.
	var folded_fname := Util.fold_case(Util.compatibility_fold(fname)).rstrip(". ")
	if fname == "" or fname == "." or fname == ".." \
			or fname.to_utf8_buffer().size() > 255 \
			or fname.contains("\\") or fname.contains(":") \
			or fname.ends_with(".") or fname.ends_with(" ") \
			or folded_fname in [MANIFEST_NAME, "profiles.json", ".install",
					"settings.save", "settings.save.bak"]:
		return false
	for suffix in [SUM_SUFFIX, STAGE_SUFFIX, PRE_SUFFIX, ".tmp", ".txn",
			".stage", ".old", ".restore", ".rotate.txn", ".rotate.copy"]:
		if folded_fname.ends_with(suffix):
			return false
	for i in fname.length():
		var c := fname.unicode_at(i)
		if c < 32 or c == 127:
			return false
	return not Util.is_windows_device_component(fname)


## Envelope or delta shape, the same presence test the manager
## uses: version + (scene or data), or a delta magic + fingerprint.
static func _is_save_dict(d: Dictionary) -> bool:
	if d.has("version") and (d.has("scene") or d.has("data")):
		return true
	return typeof(d.get("magic", "")) == TYPE_STRING \
			and str(d.get("magic", "")) in ["SSD1", "SSD2"] \
			and typeof(d.get("base_fingerprint", "")) == TYPE_STRING


## True when the file's bytes are a save format (see above).
## Plain "{" text must parse to an envelope/delta dictionary, so
## profiles.json and other JSON in the folder stay foreign.
static func _looks_like_save(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var length := f.get_length()
	if length <= 0:
		f.close()
		return false
	var head := f.get_buffer(mini(length, 8))
	var magic := head.get_string_from_ascii()
	if magic.begins_with("GDEC") or magic.begins_with("SSGZ") \
			or magic.begins_with("SSB1") or magic.begins_with("SSB2") \
			or magic.begins_with("SIG:") \
			or (head.size() >= 2 and head[0] == 0x5A and head[1] == 0x31):
		f.close()
		return true
	if not magic.begins_with("{"):
		f.close()
		return false
	if length > max_bytes() + 4096:
		f.close()
		return true  # envelope-sized text past the cap: block, don't strand
	f.seek(0)
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = _parse_json_native(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		parsed = safe_parse(text)
	return typeof(parsed) == TYPE_DICTIONARY and _is_save_dict(parsed)


## Save-shaped files under one root that the name-based candidate
## scan missed (custom templates / global names), sorted.
static func _collect_discovered_in(root: String) -> Array:
	var names: Array = []
	for prefix in _candidate_dirs(root):
		var d := DirAccess.open(root + str(prefix))
		if d == null:
			continue
		for fname in d.get_files():
			var rel: String = str(prefix) + fname
			if _is_candidate_entry(rel) or not _is_discovered_entry(rel):
				continue
			if _looks_like_save(root + rel):
				names.append(rel)
				if names.size() > 100000:
					return names
	names.sort()
	return names


## Every candidate the converter owns: the default saves root
## plus the player's custom folder when settings point at one
## (— rotation counting only the default root understated
## the migration and then stranded the custom saves), plus the
## content-discovered custom-named saves in both roots.
static func _collect_candidates() -> Array:
	var names := _collect_candidates_in(_dir())
	names.append_array(_collect_discovered_in(_dir()))
	var custom := _custom_root(_unverified_settings_pointer())
	if custom != "":
		for rel in _collect_candidates_in(custom):
			names.append(rel)
		names.append_array(_collect_discovered_in(custom))
	return names


## The manager's save-folder path rule (set_save_folder): a
## user:// or absolute path, bounded, no control characters.
static func _valid_custom_folder(path: String) -> bool:
	var clean := path.strip_edges()
	if clean == "" or clean.length() > 1024 or clean.begins_with("res://") \
			or not (clean.begins_with("user://") or clean.is_absolute_path()) or Util.has_bad_scheme(path):
		return false
	for i in clean.length():
		if clean.unicode_at(i) < 32:
			return false
	return true


## Normalised custom root (trailing slash) for a settings
## pointer, or "" when the pointer is invalid, missing, or the
## default root itself.
static func _custom_root(pointer: String) -> String:
	if not _valid_custom_folder(pointer):
		return ""
	var root := pointer.strip_edges()
	if not root.ends_with("/"):
		root += "/"
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(root)):
		return ""
	if ProjectSettings.globalize_path(root).trim_suffix("/") \
			== ProjectSettings.globalize_path(_dir()).trim_suffix("/"):
		return ""
	return root


## The _save_folder pointer inside a settings body, or "".
## Body shape is the manager's: encoded {key: {"v": value}}.
static func _settings_pointer(body: String) -> String:
	var parsed: Variant = safe_parse(body)
	if typeof(parsed) != TYPE_DICTIONARY:
		return ""
	var serializer: GDScript = load("res://addons/save_slots/serialization/save_serializer.gd")
	var raw: Variant = serializer.decode(parsed)
	if typeof(raw) != TYPE_DICTIONARY:
		return ""
	var entry: Variant = (raw as Dictionary).get("_save_folder", null)
	if typeof(entry) != TYPE_DICTIONARY:
		return ""
	var value: Variant = (entry as Dictionary).get("v", "")
	return str(value).strip_edges() if typeof(value) == TYPE_STRING else ""


## Pointer from the settings file WITHOUT verifying its
## signature — for counting and for matching a recovery
## manifest, never for deciding what may be converted (the
## migration itself verifies under the old key first). The
## folder still has to pass _valid_custom_folder + exist.
static func _unverified_settings_pointer() -> String:
	var path := _settings_path()
	if path == "" or not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() > 16777216:
		if f != null:
			f.close()
		return ""
	var text := f.get_as_text()
	f.close()
	var body := text
	if text.begins_with("SIG:"):
		var nl := text.find("\n")
		if nl < 0:
			return ""
		body = text.substr(nl + 1)
	return _settings_pointer(body)


## Verify one settings file under the old integrity key, the
## manager's rules: signed files must verify when a key is set;
## unsigned files are refused while a key is set (SIG-strip);
## with no old key the body is taken as-is (and re-signed to
## the new key by the conversion). Returns {status, body, reason}.
static func _inspect_settings(path: String, ik: String) -> Dictionary:
	var out := {"status": "block", "body": "", "reason": ""}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		out["reason"] = "settings file cannot be opened"
		return out
	if f.get_length() <= 0 or f.get_length() > 16777216:
		f.close()
		out["reason"] = "settings file is empty or too large"
		return out
	var text := f.get_as_text()
	f.close()
	var body := text
	if text.begins_with("SIG:"):
		var nl := text.find("\n")
		if nl < 0:
			out["reason"] = "settings signature is malformed"
			return out
		var sig := text.substr(4, nl - 4).strip_edges()
		body = text.substr(nl + 1)
		if ik != "" and not sig_equal(sig, make_sig(body, ik, "settings.save")):
			out["reason"] = "settings signature does not verify with the old key"
			return out
	elif ik != "":
		out["reason"] = "settings file is unsigned while an integrity key is set"
		return out
	if typeof(safe_parse(body)) != TYPE_DICTIONARY:
		out["reason"] = "settings body does not decode to a dictionary"
		return out
	out["status"] = "ok"
	out["body"] = body
	return out


## Stage a re-signed settings copy next to the original and
## verify it under the new key before reporting success.
static func _stage_settings(path: String, body: String, new_ik: String) -> Dictionary:
	var out := {"ok": false, "error": ""}
	var stage := path + STAGE_SUFFIX
	_unlink_if_link(stage)
	var text := body
	if new_ik != "":
		text = "SIG:" + make_sig(body, new_ik, "settings.save") + "\n" + body
	var f := FileAccess.open(stage, FileAccess.WRITE)
	if f == null:
		out["error"] = "cannot create " + stage.get_file()
		return out
	f.store_string(text)
	f.flush()
	f.close()
	var chk := _inspect_settings(stage, new_ik)
	if chk.get("status", "") != "ok" or str(chk.get("body", "")) != body:
		out["error"] = "verification failed for " + stage.get_file()
		return out
	out["ok"] = true
	return out


static func _sha(bytes: PackedByteArray) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(bytes)
	return h.finish().hex_encode()


static func _settings_fp(protect: bool, pw: String, ik: String) -> String:
	return _sha(("%s|%s|%s" % [protect, pw, ik]).to_utf8_buffer())


static func _current_settings_fp() -> String:
	return _settings_fp(bool(Cfg.get_value("encrypt_saves", true)) or bool(Cfg.get_value("sign_saves", true)),
		str(Cfg.get_value("encryption_password", "")),
		str(Cfg.get_value("integrity_key", "")))


## Opens `path` with the given keys and decides what may be done with it.
## Both formats are understood: text (the var_text / json wire format) and
## binary (SSB1/SSB2, verified through BinaryProvider — binary is the
## default provider, so key rotation must convert binary saves, not refuse
## them). status: "ok" (decrypted, HMAC verified when a key is set, parsed:
## `data` + `payload_hash` set, `format` is "text" or "binary") or "block"
## (anything else: the file cannot be fully verified with the old keys, so
## the whole migration must stop). A candidate save is never "skippable":
## an invalid signature, unreadable contents or failed decryption may be a
## valid save under a key the developer still has.
static func _inspect(path: String, pw: String, ik: String) -> Dictionary:
	var out := {"status": "block", "reason": "", "data": null, "format": "text"}
	if not FileAccess.file_exists(path):
		out["reason"] = "missing"
		return out
	var f: FileAccess
	if pw != "":
		# peek at the encrypted-format magic first (like storage):
		# open_encrypted_with_pass on a plain/corrupt file prints an
		# engine ERR_FILE_UNRECOGNIZED on every conversion attempt.
		if not _has_encrypted_magic(path):
			out["reason"] = "cannot be opened with the current password"
			return out
		f = FileAccess.open_encrypted_with_pass(path, FileAccess.READ, pw)
	else:
		f = FileAccess.open(path, FileAccess.READ)
	if f == null:
		out["reason"] = "cannot be opened with the current password"
		return out
	var length := f.get_length()
	if length <= 0 or length > max_bytes() + 4096:
		f.close()
		out["reason"] = "empty or too large"
		return out
	var bytes := f.get_buffer(length)
	f.close()
	# SaveStorage hashes the payload returned by its configured reader. For an
	# encrypted file this is the decrypted payload, not the ciphertext on disk.
	# Keep the old sidecar optional for backward compatibility, but never migrate
	# a file whose existing sidecar cannot be read or exactly verified.
	var sidecar := path + SUM_SUFFIX
	if FileAccess.file_exists(sidecar):
		var sf := FileAccess.open(sidecar, FileAccess.READ)
		if sf == null:
			out["reason"] = "checksum sidecar cannot be read"
			return out
		# a sidecar is 64 hex chars; read it unbounded and a
		# planted multi-GB .sha256 is loaded whole before the length
		# check below can refuse it (storage caps this at 4096).
		if sf.get_length() > 4096:
			sf.close()
			out["reason"] = "malformed checksum sidecar"
			return out
		var expected := sf.get_as_text().strip_edges()
		sf.close()
		if expected.length() != 64:
			out["reason"] = "malformed checksum sidecar"
			return out
		for c in expected:
			if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "f") or (c >= "A" and c <= "F")):
				out["reason"] = "malformed checksum sidecar"
				return out
		if not sig_equal(expected.to_lower(), _sha(bytes)):
			out["reason"] = "checksum mismatch"
			return out
	# whole-file GZIP (SSGZ) saves blocked every key conversion
	# as "unreadable", and JSON-provider saves were parsed as var_text
	# (their typed tags survived as plain dictionaries — silent data
	# corruption on re-stage). Unwrap/detect both, and remember the
	# form so _stage_file() writes the same format back.
	var inner := bytes
	var compressed := false
	if bytes.size() >= 8 and bytes[0] == 0x53 and bytes[1] == 0x53 and bytes[2] == 0x47 and bytes[3] == 0x5A:
		inner = _gunzip_bounded(bytes)
		if inner.is_empty():
			out["reason"] = "compressed save failed to decompress"
			return out
		compressed = true
	out["compressed"] = compressed
	if inner.size() >= 4 and inner[0] == 0x53 and inner[1] == 0x53 and inner[2] == 0x42 and (inner[3] == 0x31 or inner[3] == 0x32):
		var bin := _inspect_binary(inner, path, ik)
		bin["compressed"] = compressed
		bin["payload_hash"] = _sha(bytes)
		return bin
	var text := unpack(inner)
	if text == "":
		out["reason"] = "unreadable"
		return out
	var body := text
	if text.begins_with("SIG:"):
		var nl := text.find("\n")
		if nl < 0:
			out["reason"] = "malformed signature header"
			return out
		if ik == "":
			# Readable today without verification, but we cannot prove it is authentic.
			out["reason"] = "signed save but the old integrity key is empty, signature cannot be verified"
			return out
		body = text.substr(nl + 1)
		if not sig_equal(make_sig(body, ik, path), text.substr(4, nl - 4)):
			out["reason"] = "signature mismatch (tampered, or signed with another key)"
			return out
	elif ik != "":
		out["reason"] = "unsigned while protection is on (the framework already rejects it)"
		return out
	var parsed: Variant = _parse_json_native(body)
	if typeof(parsed) == TYPE_DICTIONARY:
		out["format"] = "json"
	else:
		parsed = safe_parse(body)
	if typeof(parsed) != TYPE_DICTIONARY:
		out["reason"] = "not a save dictionary"
		return out
	out["status"] = "ok"
	out["data"] = parsed
	out["payload_hash"] = _sha(bytes)
	return out


## True when the file starts with the Godot encrypted-file magic
## ("GDEC" on disk; see io/save_storage.gd _has_encrypted_magic).
static func _has_encrypted_magic(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var head := f.get_buffer(4)
	f.close()
	return head.size() == 4 and head[0] == 0x47 and head[1] == 0x44 and head[2] == 0x45 and head[3] == 0x43


## SSGZ whole-file gzip unwrap (io/save_compression.gd format),
## bounded by the unpacked cap. Empty on any mismatch. Inlined here:
## save_compression.gd preloads this file, so it cannot be preloaded.
static func _gunzip_bounded(stored: PackedByteArray) -> PackedByteArray:
	if stored.size() < 8:
		return PackedByteArray()
	var original_size := stored.decode_u32(4)
	if original_size <= 0 or original_size > max_unpacked_bytes():
		return PackedByteArray()
	var payload := stored.slice(8)
	if payload.size() < 10 or payload.decode_u32(payload.size() - 4) != original_size:
		return PackedByteArray()
	var decoded := payload.decompress_dynamic(original_size, FileAccess.COMPRESSION_GZIP)
	return decoded if decoded.size() == int(original_size) else PackedByteArray()




## A JSON-provider body (JSON.from_native of a Dictionary is exactly
## {"args": ["s:key", value, ...], "type": "Dictionary"}) decoded
## back to native types, or null when the body is not that shape —
## var_text bodies then take the safe_parse path as before. A save
## envelope always carries version/scene/data keys, so it can never
## be mistaken for this two-key shape from the var_text side.
static func _parse_json_native(body: String) -> Variant:
	var trimmed := body.strip_edges()
	if not trimmed.begins_with("{"):
		return null
	var parsed: Variant = JSON.parse_string(trimmed)
	if typeof(parsed) != TYPE_DICTIONARY:
		return null
	var d := parsed as Dictionary
	if d.size() != 2 or str(d.get("type", "")) != "Dictionary" or typeof(d.get("args", null)) != TYPE_ARRAY:
		return null
	var args := d["args"] as Array
	if args.size() % 2 != 0:
		return null
	for i in range(0, args.size(), 2):
		if typeof(args[i]) != TYPE_STRING or not str(args[i]).begins_with("s:"):
			return null
	var native: Variant = JSON.to_native(parsed, false)
	return native if typeof(native) == TYPE_DICTIONARY else null



## Verify a binary-format save (SSB1 legacy / SSB2) with the given keys and
## decode it through the binary provider — the same verification the
## storage layer applies on load (HMAC over the compressed payload, bound
## to sig_name(path); a signature failure is tampering, not a format
## problem). Returns the same shape as _inspect(): status "ok" with `data`,
## `payload_hash` (sha of the decrypted file bytes, so the checksum sidecar
## above already covers it) and `format` "binary", or "block" with a reason.
## A binary save the provider cannot decode (bad payload, bad signature)
## blocks the migration exactly like an unreadable text save does.
static func _inspect_binary(bytes: PackedByteArray, path: String, ik: String) -> Dictionary:
	var out := {"status": "block", "reason": "", "data": null, "format": "binary"}
	# Loaded through load(), not a preload: binary_provider.gd preloads
	# this file, so a top-level preload here would be cyclic.
	var script: GDScript = load("res://addons/save_slots/serialization/binary_provider.gd")
	var provider = script.new()
	provider.set_max_bytes(max_bytes())
	var ctx := {"path": path, "ikey": ik}
	var parsed: Variant = provider.deserialize(bytes, ctx)
	if typeof(parsed) == TYPE_DICTIONARY and not ctx.has("error"):
		out["status"] = "ok"
		out["data"] = parsed
		out["payload_hash"] = _sha(bytes)
		return out
	if bool(ctx.get("tampered", false)):
		out["reason"] = "signature mismatch (tampered, or signed with another key)"
	elif int(ctx.get("error", ERR_FILE_CORRUPT)) == ERR_PARSE_ERROR:
		out["reason"] = "binary save does not decode to a save dictionary"
	else:
		out["reason"] = "unreadable binary save"
	return out

## unlink a planted symlink at a predictable staging/write
## path instead of writing THROUGH it (which truncated the link
## target outside the saves folder, then installed the link itself
## as the save). Only the final component is judged, matching the
## runtime-path rule; a symlinked parent folder is the
## developer's own setup and is left alone.
static func _unlink_if_link(path: String) -> void:
	# A hard link aliases its target exactly like a symlink
	# for a truncating WRITE, but is_link() cannot see it and
	# canonical paths differ — so whatever plain file sits at
	# this staging path is unlinked, never written through.
	var probe := DirAccess.open("user://")
	if probe != null and (probe.is_link(path) or (FileAccess.file_exists(path) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)))):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## True when `name` in `dir` is a FIFO/socket/directory occupant:
## migration cleanup/rename must never delete or rename over it
## while reporting success.
static func _nonfile_in(dir: DirAccess, name: String) -> bool:
	return Util.existing_nonfile_entry(dir.get_current_dir().path_join(name))


static func _discard_stage(dir: DirAccess, name: String) -> void:
	for n in [name + STAGE_SUFFIX, name + SUM_SUFFIX + STAGE_SUFFIX]:
		if dir.file_exists(n) and not _nonfile_in(dir, n):
			dir.remove(n)


## Writes the converted copy next to the original (`name.convert`, plus
## `name.sha256.convert` when `with_sum`) and re-reads it with the NEW keys,
## including the new signature, before reporting success. Never touches the original.
## The copy keeps the original's format (`format` "binary" stays binary —
## same SSB wire format, same sig_name binding — so rotation never silently
## converts a user's binary saves to text); `format` defaults to "text".
static func _stage_file(path: String, data: Dictionary, pw: String, ik: String, with_sum: bool, format := "text", compressed := false) -> Dictionary:
	var out := {"ok": false, "error": ""}
	var stage := path + STAGE_SUFFIX
	var packed: PackedByteArray
	if format == "json":
		var jbody := JSON.stringify(JSON.from_native(data, false))
		if ik != "":
			jbody = "SIG:" + make_sig(jbody, ik, path) + "\n" + jbody
		packed = pack(jbody)
	elif format == "binary":
		# Same wire format the provider writes (SSB2 magic + HMAC over the
		# compressed payload, bound to sig_name(path) — the stage name
		# strips to the same name, so the staged copy verifies exactly
		# like the installed file will). Loaded through load(), not a
		# preload: binary_provider.gd preloads this file (see _inspect_binary).
		var bin_script: GDScript = load("res://addons/save_slots/serialization/binary_provider.gd")
		var bin_provider = bin_script.new()
		packed = bin_provider.serialize(data, {"path": path, "ikey": ik})
	else:
		var body := var_to_str(data)
		if ik != "":
			body = "SIG:" + make_sig(body, ik, path) + "\n" + body
		packed = pack(body)
	# Lite: re-staged saves are stored plain (GZIP writing is Full-only);
	# a compressed input was already decoded above and stays readable.
	_unlink_if_link(stage)
	var f: FileAccess
	if pw != "":
		f = FileAccess.open_encrypted_with_pass(stage, FileAccess.WRITE, pw)
	else:
		f = FileAccess.open(stage, FileAccess.WRITE)
	if f == null:
		out["error"] = "cannot create " + stage.get_file()
		return out
	f.store_buffer(packed)
	f.flush()
	f.close()
	# Verify the staged file exactly as the framework will read it.
	var check := _inspect(stage, pw, ik)
	if check.get("status", "") != "ok":
		# The signature is bound to sig_name(), so "slot_1.sav.convert" is checked
		# against the same name as "slot_1.sav": a failure here is a genuine failure.
		out["error"] = "verification failed for %s (%s)" % [stage.get_file(), check.get("reason", "")]
		return out
	if _sha(var_to_str(check["data"]).to_utf8_buffer()) != _sha(var_to_str(data).to_utf8_buffer()):
		out["error"] = "content mismatch after conversion of " + stage.get_file()
		return out
	if check.get("payload_hash", "") != _sha(packed):
		out["error"] = "payload mismatch after conversion of " + stage.get_file()
		return out
	out["payload_hash"] = check["payload_hash"]
	if with_sum:
		var sum_stage := path + SUM_SUFFIX + STAGE_SUFFIX
		_unlink_if_link(sum_stage)
		var sf := FileAccess.open(sum_stage, FileAccess.WRITE)
		if sf == null:
			out["error"] = "cannot create " + sum_stage.get_file()
			return out
		sf.store_string(str(check["payload_hash"]))
		sf.flush()
		sf.close()
		var back := FileAccess.open(sum_stage, FileAccess.READ)
		var back_text := back.get_as_text().strip_edges() if back != null else ""
		if back != null:
			back.close()
		if back_text != str(check["payload_hash"]):
			out["error"] = "checksum copy verification failed for " + sum_stage.get_file()
			return out
	out["ok"] = true
	return out


static func _write_manifest(meta: Dictionary) -> bool:
	var tmp := _manifest() + ".tmp"
	# A FIFO/socket on the manifest, its stage or its .old aside
	# was renamed over and deleted while the migration reported
	# success. Refuse before touching anything.
	if Util.existing_nonfile_entry(_manifest()) \
			or Util.existing_nonfile_entry(tmp) \
			or Util.existing_nonfile_entry(_manifest() + ".old"):
		return false
	_unlink_if_link(tmp)
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	var text := JSON.stringify(meta)
	f.store_string(text)
	f.flush()
	f.close()
	var back := FileAccess.open(tmp, FileAccess.READ)
	if back == null:
		return false
	var ok := back.get_as_text() == text
	back.close()
	if not ok:
		DirAccess.remove_absolute(tmp)
		return false
	var dir := DirAccess.open(_dir())
	if dir == null:
		return false
	var name := MANIFEST_NAME
	if dir.file_exists(name):
		# Replace through an aside so an interrupted rewrite never leaves no manifest.
		if dir.rename(name, name + ".old") != OK:
			return false
		if dir.rename(tmp.get_file(), name) != OK:
			dir.rename(name + ".old", name)
			return false
		dir.remove(name + ".old")
		return true
	return dir.rename(tmp.get_file(), name) == OK


static func _read_manifest() -> Variant:
	var dir := DirAccess.open(_dir())
	if dir != null and not dir.file_exists(MANIFEST_NAME) and dir.file_exists(MANIFEST_NAME + ".old"):
		dir.rename(MANIFEST_NAME + ".old", MANIFEST_NAME)
	if not FileAccess.file_exists(_manifest()):
		return null
	var f := FileAccess.open(_manifest(), FileAccess.READ)
	if f == null:
		return false
	if f.get_length() > 1048576:
		f.close()
		return false
	var meta: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	return meta if typeof(meta) == TYPE_DICTIONARY else false


## Which folder a manifest/plan entry lives in. Plan entries
## (internal, built by migrate_saves) carry their root directly;
## manifest entries carry only a root_kind — main resolves to
## the work dir, settings to the settings file's folder, and
## custom to the manifest's custom_dir, which must ALSO match
## the pointer in the current settings file (either signature
## state: the body never changes). A forged manifest therefore
## cannot aim rollback/finalize at an arbitrary folder: it would
## need a settings file pointing there too. "" = unresolvable.
static func _entry_root(e: Dictionary, meta: Dictionary) -> String:
	if typeof(e.get("root", null)) == TYPE_STRING and str(e["root"]) != "":
		return str(e["root"])
	match str(e.get("root_kind", "main")):
		"main":
			return _dir()
		"settings":
			var sp := _settings_path()
			return sp.get_base_dir() + "/" if sp != "" else ""
		"custom":
			var custom_dir := str(meta.get("custom_dir", ""))
			if custom_dir == "" or _custom_root(custom_dir) == "":
				return ""
			var pointer_root := _custom_root(_unverified_settings_pointer())
			if pointer_root == "" or ProjectSettings.globalize_path(pointer_root).trim_suffix("/") \
					!= ProjectSettings.globalize_path(custom_dir).trim_suffix("/"):
				return ""
			return _custom_root(custom_dir)
	return ""


static func _entry_name_ok(e: Dictionary, meta: Dictionary = {}) -> bool:
	if typeof(e.get("name", null)) != TYPE_STRING:
		return false
	var name := str(e["name"])
	if str(e.get("root_kind", "main")) == "settings":
		return name in ["settings.save", "settings.save.bak"]
	if _is_candidate_entry(name):
		return true
	# a discovered (custom-named) entry is accepted only as a
	# plain name inside a candidate folder AND only while the file
	# (or its .preconvert/.convert companion, mid-transaction) is
	# actually save-shaped — a forged manifest cannot aim rollback
	# or finalize at a foreign file in the saves folder.
	if not bool(e.get("discovered", false)) or not _is_discovered_entry(name):
		return false
	var root := _entry_root(e, meta)
	if root == "":
		return false
	for companion in [name, name + PRE_SUFFIX, name + STAGE_SUFFIX]:
		if FileAccess.file_exists(root + companion) \
				and _looks_like_save(root + companion):
			return true
	return false


## Puts every converted file back the way it was (original restored from
## `.preconvert`, new copies discarded). Returns true only if everything is restored.
static func _rollback(entries: Array, meta: Dictionary = {}) -> bool:
	var all_ok := true
	for e in entries:
		if typeof(e) != TYPE_DICTIONARY or not _entry_name_ok(e, meta):
			all_ok = false
			continue
		var root := _entry_root(e, meta)
		var dir := DirAccess.open(root) if root != "" else null
		if dir == null:
			all_ok = false
			continue
		var name := str(e["name"])
		var files: Array = [name]
		if bool(e.get("sum", false)):
			files.append(name + SUM_SUFFIX)
		for n in files:
			var pre: String = n + PRE_SUFFIX
			if _nonfile_in(dir, pre) or _nonfile_in(dir, n + STAGE_SUFFIX):
				all_ok = false
				continue
			if dir.file_exists(pre):
				if dir.file_exists(n):
					# The new-key copy: set it aside, restore the original, then drop the copy.
					if dir.rename(n, n + STAGE_SUFFIX) != OK:
						all_ok = false
						continue
				if dir.rename(pre, n) != OK:
					if dir.file_exists(n + STAGE_SUFFIX) and not dir.file_exists(n):
						dir.rename(n + STAGE_SUFFIX, n)
					all_ok = false
					continue
			if dir.file_exists(n + STAGE_SUFFIX):
				dir.remove(n + STAGE_SUFFIX)
	return all_ok


static func _finalize(entries: Array, meta: Dictionary = {}) -> bool:
	var all_ok := true
	for e in entries:
		if typeof(e) != TYPE_DICTIONARY or not _entry_name_ok(e, meta):
			all_ok = false
			continue
		var root := _entry_root(e, meta)
		var dir := DirAccess.open(root) if root != "" else null
		if dir == null:
			all_ok = false
			continue
		var name := str(e["name"])
		for n in [name, name + SUM_SUFFIX]:
			for suffix in [PRE_SUFFIX, STAGE_SUFFIX]:
				if _nonfile_in(dir, n + suffix):
					all_ok = false
				elif dir.file_exists(n + suffix) and dir.remove(n + suffix) != OK:
					all_ok = false
	return all_ok


## Called at editor start (and before every migration). Decides from the manifest
## and the CURRENT ProjectSettings whether an interrupted conversion was committed:
## committed -> keep the converted files and drop the originals; otherwise ->
## restore the originals. Returns {"state": "none"|"rolled_back"|"completed"|"unresolved"}.
static func recover_interrupted_conversion() -> Dictionary:
	var meta: Variant = _read_manifest()
	if meta == null:
		# No migration record: only staged copies (*.convert) can exist - nothing has
		# been installed yet, the originals were never touched. Drop the copies
		# (in the custom folder and beside settings.save too).
		var roots := [_dir()]
		var custom := _custom_root(_unverified_settings_pointer())
		if custom != "":
			roots.append(custom)
		for root in roots:
			for prefix in _candidate_dirs(root):
				var scan := DirAccess.open(root + str(prefix))
				if scan == null:
					continue
				for f in scan.get_files():
					var rel: String = str(prefix) + f
					var base_rel := rel.trim_suffix(STAGE_SUFFIX).trim_suffix(SUM_SUFFIX)
					if f.ends_with(STAGE_SUFFIX) and (_is_candidate_entry(base_rel)
							or _is_discovered_entry(base_rel)) \
							and not _nonfile_in(scan, f):
						scan.remove(f)
		var sp := _settings_path()
		if sp != "":
			for suffix_path in [sp + STAGE_SUFFIX, sp + ".bak" + STAGE_SUFFIX]:
				if FileAccess.file_exists(suffix_path):
					DirAccess.remove_absolute(ProjectSettings.globalize_path(suffix_path))
		return {"state": "none"}
	if typeof(meta) != TYPE_DICTIONARY:
		push_warning("Savestead: key migration record is unreadable; leaving all *.preconvert / *.convert files untouched.")
		return {"state": "unresolved"}
	# the manifest is a file on disk, not trusted input. A
	# forged entry name ("../../x") walked rollback/finalize renames
	# and deletes OUTSIDE the saves folder, and a non-Array entries /
	# non-bool committed / non-Dictionary entry aborted recovery
	# with a SCRIPT ERROR. Anything malformed is "unresolved":
	# originals stay untouched for a human to sort out.
	var raw_entries: Variant = meta.get("entries", [])
	var raw_committed: Variant = meta.get("committed", false)
	if typeof(raw_entries) != TYPE_ARRAY or typeof(raw_committed) != TYPE_BOOL \
			or typeof(meta.get("after_fp", "")) != TYPE_STRING \
			or typeof(meta.get("before_fp", "")) != TYPE_STRING:
		push_warning("Savestead: key migration record is malformed; leaving all *.preconvert / *.convert files untouched.")
		return {"state": "unresolved"}
	var entries: Array = raw_entries
	if typeof(meta.get("custom_dir", "")) != TYPE_STRING:
		push_warning("Savestead: key migration record is malformed; leaving all *.preconvert / *.convert files untouched.")
		return {"state": "unresolved"}
	for e in entries:
		# root_kind is an enum, never a path; a manifest entry
		# carrying its own "root" is forged (plan entries are
		# internal and never reach recovery).
		if typeof(e) != TYPE_DICTIONARY or not _entry_name_ok(e, meta) \
				or typeof((e as Dictionary).get("sum", false)) != TYPE_BOOL \
				or (e as Dictionary).has("root") \
				or str((e as Dictionary).get("root_kind", "main")) not in ["main", "custom", "settings"] \
				or _entry_root(e, meta) == "":
			push_warning("Savestead: key migration record is malformed; leaving all *.preconvert / *.convert files untouched.")
			return {"state": "unresolved"}
	var committed := bool(raw_committed)
	if not committed:
		var after_fp := str(meta.get("after_fp", ""))
		committed = after_fp != "" and after_fp != str(meta.get("before_fp", "")) and _current_settings_fp() == after_fp
	var done := _finalize(entries, meta) if committed else _rollback(entries, meta)
	if not done:
		push_warning("Savestead: could not finish recovering an interrupted key migration; originals are kept as *.preconvert.")
		return {"state": "unresolved"}
	var dir := DirAccess.open(_dir())
	if dir != null and dir.file_exists(MANIFEST_NAME) and not _nonfile_in(dir, MANIFEST_NAME):
		dir.remove(MANIFEST_NAME)
	return {"state": "completed" if committed else "rolled_back"}


## Converts every save to the new keys as ONE recoverable migration:
## 1. verify EVERY candidate under the OLD keys (HMAC checked); one failure aborts, nothing changed
## 2. stage + re-verify every converted copy under the NEW keys (originals untouched)
## 3. write a manifest, move originals aside (.preconvert), install the copies
## 4. re-verify the installed files, then call `commit` (the caller stores the new
## keys / flags in ProjectSettings and returns true on success)
## 5. only then delete the originals and the manifest
## Any failure before step 5 restores the originals; after a crash,
## recover_interrupted_conversion() finishes or undoes the work.
## "every save" means every root the game actually uses —
## the default saves root, the player's custom folder (from the
## verified settings pointer, incl. its profile/trash subfolders),
## and settings.save(+.bak) itself, re-signed to the new integrity
## key in the same transaction. Rotation used to convert only the
## default root, stranding custom-folder saves under the old keys
## and leaving settings.save unverifiable (silently ignored).
## `after` = [protection_on, password, integrity_key] the settings will have once
## `commit` succeeded (used only to recognise a committed migration after a crash).
## Returns {ok, converted (save files), settings_converted, skipped
## (always empty, kept for compatibility), blocked, errors, committed}.
## Every candidate save must verify under the old keys; otherwise nothing is changed.
static func migrate_saves(old_pw: String, old_ik: String, new_pw: String, new_ik: String, commit: Callable = Callable(), after: Array = []) -> Dictionary:
	var result := {"ok": false, "converted": 0, "settings_converted": 0, "skipped": [], "blocked": [], "errors": [], "committed": false}
	var recovered := recover_interrupted_conversion()
	if recovered.get("state", "") == "unresolved":
		result["errors"].append("a previous conversion could not be recovered; resolve it before converting again")
		return result
	var dir := DirAccess.open(_dir())
	var absolute_dir := ProjectSettings.globalize_path(_dir()).trim_suffix("/")
	if dir == null and (DirAccess.dir_exists_absolute(absolute_dir) or FileAccess.file_exists(absolute_dir)):
		result["errors"].append("the save directory exists but could not be opened; key conversion was not committed")
		return result
	var before_fp := _current_settings_fp()
	var after_fp := _settings_fp(bool(after[0]), str(after[1]), str(after[2])) if after.size() == 3 else ""
	var keys_change := not (old_pw == new_pw and old_ik == new_ik)
	# Settings first: verify under the old key, learn the custom
	# folder pointer from a VERIFIED body, and plan the re-sign.
	# An unverifiable settings file blocks a key change exactly
	# like an unverifiable save — converting past it would strand
	# the settings (and possibly a whole custom folder).
	var settings_plan: Array = []
	var custom_root := ""
	if keys_change and _settings_path() != "":
		var pointer := ""
		for sp in [_settings_path(), _settings_path() + ".bak"]:
			if not FileAccess.file_exists(sp):
				continue
			var info := _inspect_settings(sp, old_ik)
			if str(info.get("status", "")) != "ok":
				result["blocked"].append({"name": sp.get_file(), "reason": info.get("reason", "unverifiable")})
				continue
			if pointer == "":
				pointer = _settings_pointer(str(info["body"]))
			if old_ik != new_ik:
				settings_plan.append({"name": sp.get_file(), "kind": "settings",
						"root": sp.get_base_dir() + "/", "root_kind": "settings",
						"body": str(info["body"]), "sum": false})
		if not result["blocked"].is_empty():
			result["errors"].append("conversion refused: the settings file could not be verified with the old key; no file or setting was changed")
			return result
		custom_root = _custom_root(pointer)
	# 1. verify everything under the old keys; stop before touching anything if unsafe
	var plan: Array = []
	if keys_change:
		var roots := [{"root": _dir(), "root_kind": "main", "label": ""}]
		if custom_root != "":
			roots.append({"root": custom_root, "root_kind": "custom", "label": "custom/"})
		var total := 0
		for r in roots:
			var names := _collect_candidates_in(str(r["root"]))
			# custom-named saves discovered by content convert
			# (or block) in the same transaction — never stranded.
			names.append_array(_collect_discovered_in(str(r["root"])))
			total += names.size()
			if total > 100000:
				result["errors"].append("too many save files to convert safely; no file or setting was changed")
				return result
			for f in names:
				var info := _inspect(str(r["root"]) + f, old_pw, old_ik)
				if str(info.get("status", "")) == "ok":
					plan.append({"name": f, "kind": "save", "root": str(r["root"]),
							"root_kind": str(r["root_kind"]),
							"discovered": not _is_candidate_entry(f),
							"data": info["data"],
							"sum": FileAccess.file_exists(str(r["root"]) + f + SUM_SUFFIX),
							"format": str(info.get("format", "text")),
							"compressed": bool(info.get("compressed", false))})
				else:
					result["blocked"].append({"name": str(r["label"]) + f,
							"reason": info.get("reason", "unverifiable")})
		plan.append_array(settings_plan)
	if not result["blocked"].is_empty():
		result["errors"].append("conversion refused: some saves could not be verified with the old keys; no file or setting was changed")
		return result
	# 2. stage + verify copies
	for item in plan:
		var path := str(item["root"]) + str(item["name"])
		var st: Dictionary
		if str(item.get("kind", "save")) == "settings":
			st = _stage_settings(path, str(item["body"]), new_ik)
		else:
			st = _stage_file(path, item["data"], new_pw, new_ik, bool(item["sum"]), str(item.get("format", "text")), bool(item.get("compressed", false)))
		if not bool(st.get("ok", false)):
			result["errors"].append(str(st.get("error", "staging failed")))
			_discard_all(plan)
			return result
	# 3. manifest, then install
	if not plan.is_empty():
		if dir == null:
			DirAccess.make_dir_recursive_absolute(absolute_dir)
			dir = DirAccess.open(_dir())
		var entries: Array = []
		for item in plan:
			entries.append({"name": item["name"], "sum": item["sum"], "root_kind": item["root_kind"],
					"discovered": bool(item.get("discovered", false))})
		var meta := {"entries": entries, "before_fp": before_fp, "after_fp": after_fp,
				"committed": false, "custom_dir": custom_root}
		if dir == null or not _write_manifest(meta):
			result["errors"].append("could not write the migration record")
			_discard_all(plan)
			return result
		var installed: Array = []
		for item in plan:
			var name := str(item["name"])
			var root_dir := DirAccess.open(str(item["root"]))
			if root_dir == null:
				result["errors"].append("could not open the folder holding " + name)
				_abort_install(dir, plan, installed, result)
				return result
			var files: Array = [name]
			if bool(item["sum"]):
				files.append(name + SUM_SUFFIX)
			# a pre-existing .preconvert is an original from an
			# interrupted conversion recovery could not resolve;
			# renaming over it would destroy the only copy.
			for n in files:
				if root_dir.file_exists(n + PRE_SUFFIX) or root_dir.dir_exists(n + PRE_SUFFIX):
					result["errors"].append("a previous conversion left %s behind; resolve it before converting again" % (n + PRE_SUFFIX))
					_abort_install(dir, plan, installed, result)
					return result
			installed.append(item)
			var step_ok := true
			for n in files:
				if root_dir.rename(n, n + PRE_SUFFIX) != OK or root_dir.rename(n + STAGE_SUFFIX, n) != OK:
					step_ok = false
					break
			if not step_ok:
				result["errors"].append("could not install the converted copy of " + name)
				_abort_install(dir, plan, installed, result)
				return result
		# 4. verify installed files under the NEW keys
		for item in plan:
			var path := str(item["root"]) + str(item["name"])
			var same := false
			if str(item.get("kind", "save")) == "settings":
				var schk := _inspect_settings(path, new_ik)
				same = str(schk.get("status", "")) == "ok" and str(schk.get("body", "")) == str(item["body"])
			else:
				var chk := _inspect(path, new_pw, new_ik)
				same = chk.get("status", "") == "ok" \
					and _sha(var_to_str(chk["data"]).to_utf8_buffer()) == _sha(var_to_str(item["data"]).to_utf8_buffer())
				if same and bool(item["sum"]):
					var sf := FileAccess.open(path + SUM_SUFFIX, FileAccess.READ)
					same = sf != null and sf.get_length() <= 4096 \
							and sf.get_as_text().strip_edges() == str(chk["payload_hash"])
			if not same:
				result["errors"].append("verification of the installed file failed: " + str(item["name"]))
				_abort_install(dir, plan, installed, result)
				return result
	# commit the settings (the caller's job), then mark and clean up
	var keys_before := ""
	var ik_before := ""
	if commit.is_valid():
		keys_before = str(Cfg.get_value("encryption_password", ""))
		ik_before = str(Cfg.get_value("integrity_key", ""))
		var committed: bool = commit.call()
		if not committed:
			result["errors"].append("the new settings could not be saved; the conversion was undone")
			_abort_install(dir, plan, plan, result)
			return result
	result["committed"] = true
	if not plan.is_empty():
		var entries2: Array = []
		for item in plan:
			entries2.append({"name": item["name"], "sum": item["sum"], "root_kind": item["root_kind"],
					"discovered": bool(item.get("discovered", false))})
		var meta2 := {"entries": entries2, "before_fp": before_fp, "after_fp": after_fp,
				"committed": true, "custom_dir": custom_root}
		_write_manifest(meta2)
		if not _finalize(plan):
			push_warning("Savestead: some *.preconvert files could not be removed; they are cleaned up on the next editor start.")
		elif dir != null and dir.file_exists(MANIFEST_NAME) and not _nonfile_in(dir, MANIFEST_NAME):
			dir.remove(MANIFEST_NAME)
	# refresh live managers ONLY if the commit really changed
	# the stored keys. migrate_saves() is also called with commits that
	# never touch the keys (test stubs that return true) and by ensure_keys()
	# during setup, where the keys change only temporarily; refreshing every
	# live manager on any migrate would strand a running manager on keys the
	# settings no longer hold. Only a real key change refreshes —
	# rotate_keys(), or a direct migrate back to the old keys — so the
	# a manager in THIS process keeps saving with the new keys right
	# away. A game running from the editor is another process and
	# cannot be refreshed — the Tools menu refuses key changes while
	# a scene is playing for exactly that reason.
	if commit.is_valid() and (str(Cfg.get_value("encryption_password", "")) != keys_before or str(Cfg.get_value("integrity_key", "")) != ik_before):
		_refresh_live_managers()
	var saves_converted := 0
	var settings_converted := 0
	for item in plan:
		if str(item.get("kind", "save")) == "settings":
			settings_converted += 1
		else:
			saves_converted += 1
	result["converted"] = saves_converted
	result["settings_converted"] = settings_converted
	result["ok"] = true
	return result


static func _discard_all(plan: Array) -> void:
	for item in plan:
		var root_dir := DirAccess.open(str(item.get("root", _dir())))
		if root_dir != null:
			_discard_stage(root_dir, str(item["name"]))


## Undo an install in progress: restore originals, drop staged copies and the manifest.
static func _abort_install(dir: DirAccess, plan: Array, installed: Array, result: Dictionary) -> void:
	if _rollback(installed):
		_discard_all(plan)
		if dir != null and dir.file_exists(MANIFEST_NAME) and not _nonfile_in(dir, MANIFEST_NAME):
			dir.remove(MANIFEST_NAME)
	else:
		# Keep the manifest + .preconvert files: recover_interrupted_conversion() retries.
		result["errors"].append("rollback incomplete; originals are kept as *.preconvert and are restored on the next start")


## Backward-compatible wrapper (no settings commit). Returns how many files were
## converted, or -1 if the migration failed and was undone.
static func convert_saves(old_pw: String, old_ik: String, new_pw: String, new_ik: String) -> int:
	var r := migrate_saves(old_pw, old_ik, new_pw, new_ik)
	return int(r["converted"]) if bool(r["ok"]) else -1


# ====================== Key backup / export / rotation ======================
## Losing the protection keys invalidates every existing player save, so
## backing them up, exporting them or rotating them is what
## these helpers are for: Keys.migrate_saves() does the work, and
## the helpers wire it to a menu item (Project > Tools > Savestead
## in editor/save_tools.gd); all of them are static and headless-testable.
##
## Recovery path, documented so a developer who loses keys is not stuck:
## 1. If a backup file exists (backup_keys below): restore_keys() puts
## the backed-up keys back, and every save written under them opens
## again — no migration, no data loss.
## 2. If there is no backup but the OLD keys are still in project.godot:
## rotate_keys() generates fresh keys and migrates every save to
## them (staged + verified, originals restored on any failure).
## 3. If the keys are gone entirely (new machine, fresh clone without
## project.godot, no backup): the old saves CANNOT be opened — the
## keys are random bytes with no other copy. ensure_keys() creates
## fresh keys for new saves, and the unverifiable old saves are
## quarantined to saves/_unverified_* (never deleted) so the
## developer can restore them later if the keys turn up.
## The backup file itself holds the keys in plaintext (like project.godot
## does today): keep it somewhere safe — a password manager, an encrypted
## drive — never in the shipped game and never in a public repo.

const KEY_BACKUP_VERSION := 1
const DEFAULT_KEY_BACKUP_PATH := "user://savestead_key_backup.json"
const DEFAULT_KEY_EXPORT_PATH := "user://savestead_keys_export.txt"


## One fingerprint for a key pair, so a backup can be checked for
## corruption without opening a save. It is a hash OF the keys, never a
## substitute for them.
static func _keys_fingerprint(pw: String, ik: String) -> String:
	return _sha((pw + "|" + ik).to_utf8_buffer())


## tell every LIVE SaveManager in this process to drop its
## cached protection keys and re-read them from Project Settings.
## rotate_keys() / migrate_saves() / restore_keys() change the keys AND
## the files, but a running manager kept its pre-rotation keys, so every
## save/load after a rotation failed with an MD5 mismatch until restart —
## and new saves were written with the OLD keys while project.godot held
## the NEW ones. Managers register in the "savestead_live_manager" group
## in _ready and leave it on exit; in the editor (no running game) the
## group is empty and this is a no-op. It is called ONLY from
## migrate_saves(), and only when the commit really changed the stored
## keys (see there): restore_keys() and plain set_keys() are also used for
## test setup and key creation, where refreshing a live manager would
## strand it on keys the settings no longer hold.
static func _refresh_live_managers() -> void:
	var loop := Engine.get_main_loop()
	if loop == null or not (loop is SceneTree):
		return
	var tree := loop as SceneTree
	for node in tree.get_nodes_in_group("savestead_live_manager"):
		if is_instance_valid(node) and node.has_method("refresh_keys"):
			node.call("refresh_keys")


## How many saves the converter owns in the work dir (slot/global saves,
## incl. delta sidecars, rotated backups, and custom-named saves
## discovered by content). 0 means rotation is free.
static func count_migratable_saves() -> int:
	return _collect_candidates().size()


## State for the Tools-menu dialogs: are keys set, how many saves would a
## rotation have to migrate, does a backup file exist already.
static func describe_key_state(backup_path := DEFAULT_KEY_BACKUP_PATH) -> Dictionary:
	return {"keys_ready": keys_ready(),
		"saves": count_migratable_saves(),
		"backup_exists": FileAccess.file_exists(backup_path),
		"backup_path": backup_path}


## Write the current keys to a JSON backup file (machine-readable, for
## restore_keys). The file is re-read and its fingerprint checked before
## reporting success. Returns {"ok", "path", "error"}.
## A key backup/export written onto a save file, the settings
## file or a project file destroyed it and reported success (the
## file dialog lets the developer pick any of them, and a
## symlinked folder into the saves data bypassed a lexical
## check). Refuse Savestead's own data and res://, canonical.
static func _key_file_target_is_internal(path: String, allowed: String = "") -> bool:
	var clean := path.strip_edges()
	# A relative target resolves against the working directory
	# (the project folder), bypassing every root check below —
	# and this file holds the protection keys in plaintext.
	if clean == "" or clean.begins_with("res://") \
			or not (clean.begins_with("user://") or clean.is_absolute_path()) or Util.has_bad_scheme(path):
		return true
	# Share scratch too: a key file parked there as
	# slot_<n>.ssave / import.ssave is deleted by the next
	# share export/import while the backup reported success.
	var roots: Array = [SAVE_DIR, _dir(), "res://",
			"user://savestead_share_tmp"]
	var custom := _custom_root(_unverified_settings_pointer())
	if custom != "":
		roots.append(custom)
	if Util.path_is_inside(clean, roots):
		return true
	if Util.is_regenerable_export_file(clean):
		return true
	if Util.is_owned_user_file(clean, [allowed] if allowed != "" else []):
		return true
	var settings := _settings_path()
	if settings != "":
		var canon := Util.canonical_path(clean).to_lower()
		var settings_abs := Util.canonical_path(settings).to_lower()
		return canon == settings_abs or canon == settings_abs + ".bak" or canon == settings_abs + ".tmp"
	return false


static func backup_keys(path := DEFAULT_KEY_BACKUP_PATH) -> Dictionary:
	var out := {"ok": false, "path": path, "error": ""}
	if _key_file_target_is_internal(path, DEFAULT_KEY_BACKUP_PATH):
		out["error"] = "That file is inside the saves data itself; choose a file outside the saves folder."
		return out
	if passphrase_set():
		out["error"] = "An encryption_passphrase is set and derives both keys; the stored keys are ignored, so backing them up would not protect your saves. Back up the passphrase instead."
		return out
	if not keys_ready():
		out["error"] = "No protection keys exist yet — create them first (Project > Tools > Savestead > Create protection keys)."
		return out
	var pw := str(Cfg.get_value("encryption_password", ""))
	var ik := str(Cfg.get_value("integrity_key", ""))
	var data := {"version": KEY_BACKUP_VERSION,
		"created_unix": Time.get_unix_time_from_system(),
		"encryption_password": pw, "integrity_key": ik,
		"fingerprint": _keys_fingerprint(pw, ik)}
	var text := JSON.stringify(data)
	_unlink_if_link(path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		out["error"] = "Could not write " + path
		return out
	f.store_string(text)
	f.flush()
	f.close()
	var back := FileAccess.open(path, FileAccess.READ)
	if back == null:
		out["error"] = "Backup was written but could not be read back."
		return out
	var parsed: Variant = JSON.parse_string(back.get_as_text())
	back.close()
	if not (parsed is Dictionary) or str((parsed as Dictionary).get("fingerprint", "")) != data["fingerprint"]:
		out["error"] = "Backup verification failed — the file does not match the keys."
		return out
	out["ok"] = true
	return out


## Write the current keys to a human-readable text file (for a password
## manager or a printed copy): both keys, the fingerprint, the date and
## the recovery instructions. Returns {"ok", "path", "error"}.
static func export_keys(path := DEFAULT_KEY_EXPORT_PATH) -> Dictionary:
	var out := {"ok": false, "path": path, "error": ""}
	if _key_file_target_is_internal(path, DEFAULT_KEY_EXPORT_PATH):
		out["error"] = "That file is inside the saves data itself; choose a file outside the saves folder."
		return out
	if passphrase_set():
		out["error"] = "An encryption_passphrase is set and derives both keys; the stored keys are ignored, so exporting them would not protect your saves. Back up the passphrase instead."
		return out
	if not keys_ready():
		out["error"] = "No protection keys exist yet — create them first (Project > Tools > Savestead > Create protection keys)."
		return out
	var pw := str(Cfg.get_value("encryption_password", ""))
	var ik := str(Cfg.get_value("integrity_key", ""))
	var lines := PackedStringArray()
	lines.append("Savestead protection keys — KEEP THIS FILE SAFE.")
	lines.append("These keys open every save your game has written. Anyone with")
	lines.append("them can forge saves; losing them makes every old save unreadable.")
	lines.append("Store this file in a password manager or encrypted drive — never")
	lines.append("in the shipped game and never in a public repo.")
	lines.append("")
	lines.append("Exported: " + Time.get_datetime_string_from_unix_time(Time.get_unix_time_from_system(), true) + " UTC")
	lines.append("Fingerprint: " + _keys_fingerprint(pw, ik))
	lines.append("")
	lines.append("encryption_password=" + pw)
	lines.append("integrity_key=" + ik)
	lines.append("")
	lines.append("To restore: Project > Tools > Savestead > Back up protection keys")
	lines.append("writes a JSON backup instead; restore it with Restore protection")
	lines.append("keys (or paste these two values back into Project Settings >")
	lines.append("General > Savestead > Protection And Recovery).")
	_unlink_if_link(path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		out["error"] = "Could not write " + path
		return out
	f.store_string("\n".join(lines) + "\n")
	f.flush()
	f.close()
	out["ok"] = true
	return out


## Restore keys from a backup_keys() JSON file. Validates the version,
## the fingerprint and that both keys are non-empty before touching
## Project Settings, so a corrupt or hand-edited backup cannot strand
## the project on half-restored keys. Restoring keys does NOT migrate
## saves — saves written under the restored keys simply open again.
## Returns {"ok", "error"}.
static func restore_keys(path: String, persist := true) -> Dictionary:
	var out := {"ok": false, "error": ""}
	# A relative source resolved against the working directory
	# (the project folder): restoring keys from a file planted
	# there bypassed the same plain-path rule backup/export make.
	var clean_source := path.strip_edges()
	if clean_source == "" or clean_source.begins_with("res://") \
			or not (clean_source.begins_with("user://") or clean_source.is_absolute_path()) or Util.has_bad_scheme(path):
		out["error"] = "The backup path must be a user:// or absolute path."
		return out
	if passphrase_set():
		out["error"] = "An encryption_passphrase is set and derives both keys; restoring stored keys would change nothing. Clear the passphrase first if you really mean to go back to stored keys."
		return out
	if not FileAccess.file_exists(path):
		out["error"] = "No backup file at " + path
		return out
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		out["error"] = "Could not read " + path
		return out
	# bounded + type-checked. A backup is a few hundred bytes;
	# reading it unbounded, int({}) on a forged version, and str()
	# on container keys each aborted or ballooned this path.
	if f.get_length() > 1048576:
		f.close()
		out["error"] = "The backup file is too large to be a key backup."
		return out
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		out["error"] = "The backup file is not valid JSON."
		return out
	var data: Dictionary = parsed
	var raw_version: Variant = data.get("version", 0)
	# bound before int() — int(1e30) wrapped (and errored) first.
	if not ((typeof(raw_version) == TYPE_INT or (typeof(raw_version) == TYPE_FLOAT and is_finite(float(raw_version)) and float(raw_version) == floorf(float(raw_version)))) \
			and float(raw_version) == float(KEY_BACKUP_VERSION)):
		out["error"] = "Unknown backup version (expected %d)." % KEY_BACKUP_VERSION
		return out
	var pw: Variant = data.get("encryption_password", "")
	var ik: Variant = data.get("integrity_key", "")
	if typeof(pw) != TYPE_STRING or typeof(ik) != TYPE_STRING \
			or pw == "" or ik == "" or pw.length() > 4096 or ik.length() > 4096:
		out["error"] = "The backup has an empty or malformed key — it cannot be restored."
		return out
	if typeof(data.get("fingerprint", "")) != TYPE_STRING \
			or str(data["fingerprint"]) != _keys_fingerprint(pw, ik):
		out["error"] = "The backup's fingerprint does not match its keys — the file is corrupt or was edited."
		return out
	if not set_keys(pw, ik, persist):
		out["error"] = "The keys could not be saved to project.godot."
		return out
	# no live-manager refresh here — restoring keys is an
	# editor maintenance action with no running game to keep in sync; the
	# live refresh belongs to rotate_keys() only (see migrate_saves()).
	out["ok"] = true
	return out


## Rotate the protection keys: generate fresh keys and migrate EVERY
## save to them through migrate_saves() (staged + verified; any failure
## restores the originals and leaves the old keys in place). The new
## keys are committed only after every installed file verifies under
## them, so a failed rotation never strands the project between keys.
## a successful rotation refreshes every LIVE manager's
## cached keys immediately — migrate_saves() refreshes them when its commit
## changes the stored keys (see _refresh_live_managers) — so a manager
## in this process keeps saving with the new keys right away. A game
## running from the editor is another process and keeps the old keys,
## so the Tools menu refuses rotation while a scene is playing.
## Returns {"ok", "converted", "error"} — converted is the number of
## saves migrated (0 when there were no saves to migrate).
static func rotate_keys(persist := true) -> Dictionary:
	var out := {"ok": false, "converted": 0, "error": ""}
	if passphrase_set():
		out["error"] = "An encryption_passphrase is set and derives both keys; rotating the stored keys would convert saves to keys the game never uses. Change the passphrase instead (old saves then need the old passphrase)."
		return out
	if not keys_ready():
		out["error"] = "No protection keys exist yet — there is nothing to rotate. Create them first (Project > Tools > Savestead > Create protection keys)."
		return out
	var old_pw := str(Cfg.get_value("encryption_password", ""))
	var old_ik := str(Cfg.get_value("integrity_key", ""))
	var fresh: Array = new_keys()
	var new_pw := str(fresh[0])
	var new_ik := str(fresh[1])
	if new_pw.length() < 32 or new_ik.length() < 32:
		out["error"] = "Random key generation failed; nothing was changed."
		return out
	var commit := func() -> bool:
		return set_keys(new_pw, new_ik, persist)
	var result := migrate_saves(old_pw, old_ik, new_pw, new_ik, commit, [true, new_pw, new_ik])
	if not bool(result.get("ok", false)):
		out["error"] = describe_result(result)
		return out
	out["ok"] = true
	out["converted"] = int(result.get("converted", 0))
	return out
