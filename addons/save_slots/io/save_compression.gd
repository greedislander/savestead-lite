extends RefCounted
## SaveCompression — whole-file GZIP for save files .
##
## Whole-file gzip: Savestead's binary provider already ZSTD-compresses its own
## payload, but the text/JSON providers write their bytes raw. This helper
## compresses the STORED bytes of any provider, at the storage layer, so it
## works with var_text, binary and json alike — and with delta sidecars, which
## go through the same storage calls.
##
## Format: `SSGZ` + original size (u32, little-endian) + gzip payload.
## The 4-byte magic makes detection unambiguous: no provider ever emits bytes
## starting with `SSGZ`, so an old uncompressed save is recognised as such and
## loads unchanged (backward compatible — see the tests). The size in the
## header is what `PackedByteArray.decompress()` needs (Godot cannot infer a
## gzip stream's output size).
##
## This file never touches disk: SaveStorage calls encode_if() on write and
## decode_if() on read. Checksums, transaction records and backup rotation all
## keep working on the STORED (compressed) bytes, exactly like the encrypted
## bytes they already handle.
##
## Opt-in only: the `compression` Project Setting defaults to "none", and the
## manager only turns it on when the developer picks "gzip". Lite: GZIP is a
## Full-edition feature — compression_for_edition(false) is the Full answer,
## compression_for_edition(true) always returns "none" (see README-LITE).

const Keys = preload("res://addons/save_slots/editor/save_keys.gd")

const MAGIC := "SSGZ"
const MODE_NONE := "none"
const MODES := [MODE_NONE]  # Lite writes plain saves only; gzip is decode-only here





## True when these stored bytes are a compressed save (magic header present).
## raw byte comparison, not get_string_from_utf8() — the
## old conversion printed a "Unicode parsing error" on EVERY save read,
## because the first 4 bytes of a non-gzip payload are usually not valid
## UTF-8. Same result (false), without the noise. MAGIC is kept as a String
## for encode_if(), which still needs its UTF-8 bytes.
static func is_compressed(stored: PackedByteArray) -> bool:
	if stored.size() < 8:
		return false
	return stored[0] == 0x53 and stored[1] == 0x53 and stored[2] == 0x47 and stored[3] == 0x5A




## Decode stored bytes: compressed -> original, anything else -> unchanged.
## A corrupt gzip header or a size that does not match returns an EMPTY array
## (never a half-decoded buffer): callers treat that as a corrupt file, the
## same as any other unreadable save, and fall back to backups.
static func decode_if(stored: PackedByteArray) -> PackedByteArray:
	if not is_compressed(stored):
		return stored
	if stored.size() < 8:
		return PackedByteArray()
	var original_size := stored.decode_u32(4)
	# the fixed 64 MB ceiling is the same stored-vs-unpacked confusion
	# as Keys.unpack() — the gzip output is provider bytes, legitimately
	# larger than the stored file. Judge it
	# against the shared unpacked cap instead (see Keys.max_unpacked_bytes()).
	if original_size <= 0 or original_size > Keys.max_unpacked_bytes():
		return PackedByteArray()
	var payload := stored.slice(8)
	# Cross-check the gzip trailer (ISIZE, the last 4 bytes of the stream):
	# a header whose size disagrees with the stream itself is tampered, even
	# when decompress() would happily pad the output to the claimed size.
	if payload.size() < 10 or payload.decode_u32(payload.size() - 4) != original_size:
		return PackedByteArray()
	# decompress_dynamic (gzip supports it; ZSTD does not) grows
	# its output as it goes, capped at original_size. decompress(size)
	# allocated the header-declared size up front, so a forged SSGZ
	# header + ISIZE trailer over a tiny payload reserved up to the
	# 512 MB unpacked cap before the size check could refuse it.
	var decoded := payload.decompress_dynamic(original_size, FileAccess.COMPRESSION_GZIP)
	if decoded.size() != int(original_size):
		return PackedByteArray()
	return decoded


## How much smaller the stored form is (0.0 = same size, 0.8 = 80% smaller).
## Pure reporting for the editor / tests; never used to decide anything.
static func saved_fraction(raw: PackedByteArray, stored: PackedByteArray) -> float:
	if raw.is_empty():
		return 0.0
	return clampf(1.0 - float(stored.size()) / float(raw.size()), -1.0, 1.0)
