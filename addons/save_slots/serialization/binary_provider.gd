@tool
extends "res://addons/save_slots/serialization/save_provider.gd"
## BinaryProvider - compressed binary format with legacy SSB1 read support.

const Keys = preload("res://addons/save_slots/editor/save_keys.gd")
var MAGIC: PackedByteArray = PackedByteArray([0x53, 0x53, 0x42, 0x32])  # SSB2
var LEGACY_MAGIC: PackedByteArray = PackedByteArray([0x53, 0x53, 0x42, 0x31])  # SSB1
const MAX_BYTES := 64 * 1024 * 1024
## the effective payload cap. It follows the
## `max_save_bytes` Project Setting (registered range 1-256 MB, default
## 64 MB): SaveManager pushes the setting here on every
## _refresh_storage_setup() (guarded by has_method, so a developer-supplied
## replacement binary provider without the setter keeps working). The
## compressed-payload check reads it — a binary save the storage layer
## accepted can never be refused here for stored size.
## the decompress-output cap is DIFFERENT: it reads
## Keys.max_unpacked_bytes() (8x the stored cap, 256 MB-1 GB), because the
## decompressed var_to_bytes output is legitimately several times larger
## than the stored payload — the same stored-vs-unpacked confusion that
## broke 100k-entity text saves. A decompression bomb is still refused,
## at the unpacked cap, before any allocation beyond it. The 64 MB const
## stays as the default.
var max_bytes := MAX_BYTES


## Set the effective payload cap from the `max_save_bytes` Project Setting.
## Clamped to the setting's registered range (1-256 MB).
func set_max_bytes(value: int) -> void:
	max_bytes = clampi(value, 1048576, 268435456)
const SIG_HEX_LEN := 64

func get_id() -> String:
	return "binary"

func get_name() -> String:
	return "Binary (compressed var_to_bytes)"

func serialize(data: Dictionary, context: Dictionary) -> PackedByteArray:
	var raw := var_to_bytes(data)
	var payload := raw.compress(FileAccess.COMPRESSION_ZSTD)
	if payload.is_empty() or payload.size() >= raw.size():
		payload = raw
	var out := MAGIC.duplicate()
	var sig := "0".repeat(SIG_HEX_LEN)
	if (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else "") != "":
		var msg := Keys.sig_name((str(context["path"]) if typeof(context.get("path", null)) == TYPE_STRING else "")).to_utf8_buffer()
		msg.append_array(payload)
		sig = Crypto.new().hmac_digest(HashingContext.HASH_SHA256, (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else "").to_utf8_buffer(), msg).hex_encode()
	out.append_array(sig.to_utf8_buffer())
	out.append_array(payload)
	return out

func deserialize(bytes: PackedByteArray, context: Dictionary) -> Dictionary:
	if bytes.size() < MAGIC.size() + SIG_HEX_LEN:
		context["error"] = ERR_FILE_CORRUPT
		return {}
	var compressed := true
	if not _has_magic(bytes, MAGIC):
		compressed = false
		if not _has_magic(bytes, LEGACY_MAGIC):
			context["error"] = ERR_FILE_UNRECOGNIZED
			return {}
	var sig := bytes.slice(4, 4 + SIG_HEX_LEN).get_string_from_utf8()
	var payload := bytes.slice(4 + SIG_HEX_LEN)
	if payload.size() > max_bytes:
		context["error"] = ERR_FILE_CORRUPT
		return {}
	var key := (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else "")
	if key != "":
		var msg := Keys.sig_name((str(context["path"]) if typeof(context.get("path", null)) == TYPE_STRING else "")).to_utf8_buffer()
		msg.append_array(payload)
		var expect := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, key.to_utf8_buffer(), msg).hex_encode()
		if not Keys.sig_equal(expect, sig):
			context["tampered"] = true
			context["error"] = ERR_UNAUTHORIZED
			return {}
	elif sig != "0".repeat(SIG_HEX_LEN):
		context["tampered"] = true
		context["error"] = ERR_UNAUTHORIZED
		return {}
	var raw := payload
	if compressed:
		# decompress with a growing buffer, never the cap itself.
		# PackedByteArray.decompress(buffer_size) ALLOCATES buffer_size
		# up front, so decompress(max_unpacked_bytes()) reserved the
		# full cap on EVERY binary read, however small the save. The output is
		# still judged against the unpacked cap (see
		# Keys.max_unpacked_bytes()); only the allocation is bounded
		# by the real output (<2x it, geometric retries).
		raw = _decompress_bounded(payload, Keys.max_unpacked_bytes())
		if raw.is_empty():
			# SSB2 can contain an uncompressed fallback when compression was larger.
			raw = payload
	var parsed: Variant = bytes_to_var(raw)
	if typeof(parsed) != TYPE_DICTIONARY:
		context["error"] = ERR_PARSE_ERROR
		return {}
	return parsed

## ZSTD-decompress `payload` without allocating the cap: start at
## twice the stored size (64 KiB floor) and double until it fits or
## the cap is reached. A too-small buffer returns empty silently
## (probed on Godot 4.8), and each failed attempt's work is bounded
## by its buffer, so total work stays under ~2x the final pass.
## Returns empty for a non-ZSTD payload (the uncompressed SSB2
## fallback — recognised by the ZSTD frame magic 28 B5 2F FD, so it
## never pays doubling attempts up to the cap), a corrupt stream, or
## output past `cap` (a decompression bomb is still refused).
static func _decompress_bounded(payload: PackedByteArray, cap: int) -> PackedByteArray:
	if payload.size() < 4 or payload[0] != 0x28 or payload[1] != 0xB5 \
			or payload[2] != 0x2F or payload[3] != 0xFD:
		return PackedByteArray()
	var size := clampi(maxi(65536, payload.size() * 2), 1, maxi(cap, 1))
	while size <= cap:
		var out := payload.decompress(size, FileAccess.COMPRESSION_ZSTD)
		if not out.is_empty():
			return out
		if size >= cap:
			break
		size = mini(size * 2, cap)
	return PackedByteArray()


func _has_magic(bytes: PackedByteArray, magic: PackedByteArray) -> bool:
	if bytes.size() < magic.size():
		return false
	for i in magic.size():
		if bytes[i] != magic[i]:
			return false
	return true
