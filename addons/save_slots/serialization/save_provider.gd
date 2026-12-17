@tool
extends RefCounted
## SaveProvider - the serialization provider interface.
## Any new provider extends this file and implements just four functions:
##
## extends "res://addons/save_slots/serialization/save_provider.gd"
## func get_id() -> String: return "my_format"
## func get_name() -> String: return "My format"
## func serialize(data, context) -> PackedByteArray: ...
## func deserialize(bytes, context) -> Dictionary: ...
##
## then register it: SaveManager.register_serialization_provider(MyProvider.new())
##
## context (Dictionary) contains:
## "path": the file path (for the signature bound to the name)
## "ikey": the signature key (empty = protection off)
## deserialize reports a failure by setting context["error"] (an ERR_* code).


## Unique id used to pick it in settings. lowercase + underscores.
func get_id() -> String:
	return "base"


## A display name for people.
func get_name() -> String:
	return "Base (abstract)"


## Dictionary (already encoded) -> bytes written to the file.
func serialize(_data: Dictionary, _context: Dictionary) -> PackedByteArray:
	return PackedByteArray()


## Bytes from a file -> raw Dictionary. {} + context["error"] on failure.
func deserialize(_bytes: PackedByteArray, context: Dictionary) -> Dictionary:
	context["error"] = ERR_UNAVAILABLE
	return {}
