@tool
extends "res://addons/save_slots/serialization/save_provider.gd"
## JsonProvider - a readable JSON format (still signed, and compressed when large).
## Godot types (Vector2, Color, typed arrays...) keep their type: they are written with Godot's own
## JSON.from_native() tagging, so they come back exactly as they were saved.
## Select it with Project Settings > Savestead > Serialization Provider = json.

const Keys = preload("res://addons/save_slots/editor/save_keys.gd")


func get_id() -> String:
	return "json"


func get_name() -> String:
	return "JSON (typed, readable)"


func serialize(data: Dictionary, context: Dictionary) -> PackedByteArray:
	var body := JSON.stringify(JSON.from_native(data, false))
	if (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else "") != "":
		body = Keys.sign_text(body, (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else ""), (str(context["path"]) if typeof(context.get("path", null)) == TYPE_STRING else ""))
	return Keys.pack(body)


func deserialize(bytes: PackedByteArray, context: Dictionary) -> Dictionary:
	var text := Keys.unpack(bytes)
	var key := (str(context["ikey"]) if typeof(context.get("ikey", null)) == TYPE_STRING else "")
	# Verification is shared with var_text (Keys.verify_signed_text); only
	# the error code differs by design: json reports a verification failure
	# as ERR_UNAUTHORIZED, while var_text reports ERR_PARSE_ERROR.
	var verdict: Dictionary = Keys.verify_signed_text(text, key, (str(context["path"]) if typeof(context.get("path", null)) == TYPE_STRING else ""))
	var body := ""
	match str(verdict.get("status", "")):
		"ok", "unsigned":
			body = str(verdict.get("body", ""))
			if str(verdict.get("status", "")) == "unsigned" and key != "":
				context["tampered"] = true
				context["error"] = ERR_UNAUTHORIZED
				return {}
		"malformed":
			context["error"] = ERR_PARSE_ERROR
			return {}
		_:
			context["tampered"] = true
			context["error"] = ERR_UNAUTHORIZED
			return {}
	# `body` is DECOMPRESSED text, so it is judged against
	# the unpacked cap, not the stored-bytes cap — a compressed save whose
	# text is larger than max_save_bytes is legitimate (see
	# Keys.max_unpacked_bytes()).
	# same release as the var_text provider —
	# `text` is the whole signed file as a String (~4 bytes per
	# character); holding it through JSON.parse_string costs a full
	# extra copy of the save at parse peak. The signature is already
	# verified, so release `text` before parsing; only `body` stays
	# alive. `body` is likewise released before to_native(): the parsed
	# tree is self-contained, so the text is not needed for conversion.
	text = ""
	if body.length() > Keys.max_unpacked_bytes():
		context["error"] = ERR_FILE_CORRUPT
		return {}
	var parsed: Variant = JSON.parse_string(body)
	body = ""
	if parsed == null:
		context["error"] = ERR_PARSE_ERROR
		return {}
	# allow_objects = false: a save can never create an Object.
	var native: Variant = JSON.to_native(parsed, false)
	if typeof(native) != TYPE_DICTIONARY:
		context["error"] = ERR_PARSE_ERROR
		return {}
	return native
