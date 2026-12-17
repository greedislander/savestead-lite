@tool
extends "res://addons/save_slots/serialization/save_provider.gd"
## VarTextProvider - the default text format: textual var_to_str + signature + zstd compression for large files.
## Older text-format saves keep loading with no changes.

const Keys = preload("res://addons/save_slots/editor/save_keys.gd")


func get_id() -> String:
	return "var_text"


func get_name() -> String:
	return "Text (var_to_str)"


func serialize(data: Dictionary, context: Dictionary) -> PackedByteArray:
	var body := var_to_str(data)
	if (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else "") != "":
		body = Keys.sign_text(body, (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else ""), (str(context["path"]) if typeof(context.get("path", null)) == TYPE_STRING else ""))
	return Keys.pack(body)


func deserialize(bytes: PackedByteArray, context: Dictionary) -> Dictionary:
	var text := Keys.unpack(bytes)
	var body := _verified_body(text, (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else ""), (str(context["path"]) if typeof(context.get("path", null)) == TYPE_STRING else ""), context)
	if body == "":
		context["error"] = ERR_PARSE_ERROR
		return {}
	# `text` is the whole signed file as a
	# String (~4 bytes per character in memory) and `body` is a second
	# copy of it minus the SIG line. Holding both through str_to_var
	# costs a full extra copy of the save at parse peak. The
	# signature is already
	# verified, so release `text` before parsing; only `body` stays
	# alive during str_to_var. A body is never legitimately empty (a
	# save is at least "{}"), so "" here means "refused", exactly as
	# the old null from _parse_signed.
	text = ""
	var parsed: Variant = Keys.safe_parse(body)
	body = ""
	if typeof(parsed) != TYPE_DICTIONARY:
		context["error"] = ERR_PARSE_ERROR
		return {}
	return parsed


## Verify the signature and return the unsigned body, or "" when the file
## must be refused. Sets context["tampered"] exactly as _parse_signed did:
## unsigned-while-protected and bad/missing-key signatures are tampering;
## a malformed SIG line is a parse failure, not tampering.
func _verified_body(text: String, key: String, path: String, context: Dictionary) -> String:
	var verdict: Dictionary = Keys.verify_signed_text(text, key, path)
	match str(verdict.get("status", "")):
		"ok":
			return str(verdict.get("body", ""))
		"unsigned":
			if key == "":
				return str(verdict.get("body", ""))
			context["tampered"] = true
			return ""
		"malformed":
			return ""
		_:
			context["tampered"] = true
			return ""


## Same logic as before, now via the shared Keys.verify_signed_text():
## "SIG:..." first, constant-time check, then safe_parse. A verification
## failure is reported as tampered + null (the caller sets ERR_PARSE_ERROR);
## a malformed SIG line (no newline) is a parse failure, not tampering.
## Kept for callers that parse a signed text they still hold; deserialize()
## above uses _verified_body() + an early text release instead .
func _parse_signed(text: String, key: String, path: String, context: Dictionary) -> Variant:
	var body := _verified_body(text, key, path, context)
	if body == "":
		return null
	return Keys.safe_parse(body)
