@tool
extends RefCounted
## ProviderRegistry - registry of serialization providers and the choice of the active one.
## The default is binary. You can change it from code:
## SaveManager.serialization.set_active("binary")
## or add your own provider:
## SaveManager.register_serialization_provider(MyProvider.new())
##
## a built-in provider CAN now be replaced explicitly —
## register(provider, true) — and a missing active id is a loud error, not
## a silent fallback to var_text: get_active() still returns var_text so the
## game keeps running, but it push_errors every time, and SaveManager logs
## the unknown id at startup. SaveManager._read_save_file() also tries
## EVERY registered provider when the active one cannot read a file, so
## old saves survive a format switch.

const VarTextProvider = preload("res://addons/save_slots/serialization/var_text_provider.gd")
const BinaryProvider = preload("res://addons/save_slots/serialization/binary_provider.gd")
const JsonProvider = preload("res://addons/save_slots/serialization/json_provider.gd")

var _providers := {}  # id -> provider instance
var _active_id := "binary"


func _init() -> void:
	# Lite: the three built-in providers only. Custom registration is
	# refused in register() below; built-ins are inserted directly.
	for provider in [VarTextProvider.new(), BinaryProvider.new(), JsonProvider.new()]:
		_providers[str(provider.get_id())] = provider


## Register a provider. Returns false if the id is already taken.
## Pass allow_replace=true to EXPLICITLY replace an existing provider with
## the same id (including a built-in, e.g. your own "binary").
## Replacing the currently active provider takes effect immediately.
func register(provider, allow_replace := false) -> bool:
	push_error("Savestead Lite: custom serialization providers are a Full-edition feature.")
	return false


func unregister(id: String) -> bool:
	push_error("Savestead Lite: custom serialization providers are a Full-edition feature.")
	return false


func has(id: String) -> bool:
	return _providers.has(id)


func get_provider(id: String):
	return _providers.get(id, null)


## The active provider. If the selected id does not exist, that is a LOUD
## error (push_error on every call) and var_text is returned so the game
## keeps running — never a silent fallback. Fix the id in Project Settings
## > Savestead > serialization_provider, or register the provider.
func get_active():
	var p: Variant = _providers.get(_active_id, null)
	if p == null or not (p is Object) or not is_instance_valid(p):
		push_error("Savestead: active serialization provider '%s' is not registered; falling back to var_text. Register the provider or fix the serialization_provider setting." % _active_id)
		# var_text itself can be unregistered while another
		# provider is active; indexing it then aborted the read.
		p = _providers.get("var_text", null)
		if p == null or not (p is Object) or not is_instance_valid(p):
			p = VarTextProvider.new()
			_providers["var_text"] = p
	return p


func get_active_id() -> String:
	return _active_id


func set_active(id: String) -> bool:
	if not _providers.has(id):
		return false
	_active_id = id
	return true


## [{id, name}] for all providers - for lists in settings.
func list_providers() -> Array:
	var out := []
	for id in _providers:
		var p = _providers[id]
		var display := str(id)
		if p is Object and is_instance_valid(p) and p.has_method("get_name"):
			var raw_name: Variant = p.get_name()
			if typeof(raw_name) == TYPE_STRING and (raw_name as String) != "":
				display = (raw_name as String).left(128)
		out.append({"id": id, "name": display})
	return out
