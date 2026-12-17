@tool
extends RefCounted
## SaveEvents - event hub: cancellable callbacks and one-shots that are safe during emit.
signal event(name: StringName, args: Array)
var _callbacks := {}
var _next_id := 1
## a callback that emits its own event recursed until the stack
## overflowed, and registration was unbounded (a leak loop grew the
## lists forever). Depth and totals are capped; excess is dropped.
const MAX_EMIT_DEPTH := 32
const MAX_CALLBACKS := 4096
var _emit_depth := 0
var _callback_total := 0

func _add(name: StringName, fn: Callable, one_shot: bool) -> void:
		if name == &"" or String(name).length() > 256 or not fn.is_valid():
			return
		if _callback_total >= MAX_CALLBACKS:
			return
		if not _callbacks.has(name):
			_callbacks[name] = []
		(_callbacks[name] as Array).append({"id": _next_id, "fn": fn, "once": one_shot})
		_next_id += 1
		_callback_total += 1

func on(name: StringName, fn: Callable) -> Callable:
		_add(name, fn, false)
		return func() -> void: off(name, fn)

func off(name: StringName, fn: Callable) -> void:
		if not _callbacks.has(name): return
		var list: Array = _callbacks[name]
		for i in range(list.size() - 1, -1, -1):
			if typeof(list[i]) == TYPE_DICTIONARY and list[i].get("fn", Callable()) == fn:
				list.remove_at(i)
				_callback_total = maxi(_callback_total - 1, 0)

func once(name: StringName, fn: Callable) -> void: _add(name, fn, true)

func _remove_id(name: StringName, id: int) -> void:
		if not _callbacks.has(name): return
		var list: Array = _callbacks[name]
		for i in range(list.size() - 1, -1, -1):
			if typeof(list[i]) == TYPE_DICTIONARY and typeof(list[i].get("id", -1)) == TYPE_INT \
					and int(list[i].get("id", -1)) == id:
				list.remove_at(i)
				_callback_total = maxi(_callback_total - 1, 0)
				return

func emit(name: StringName, args: Array = []) -> void:
		if _emit_depth >= MAX_EMIT_DEPTH:
			return
		_emit_depth += 1
		event.emit(name, args)
		if _callbacks.has(name):
			var snapshot: Array = (_callbacks[name] as Array).duplicate()
			for record in snapshot:
				if typeof(record) != TYPE_DICTIONARY:
					continue
				if typeof(record.get("once", false)) == TYPE_BOOL and bool(record.get("once", false)):
					_remove_id(name, int(record.get("id", -1)) if typeof(record.get("id", -1)) == TYPE_INT else -1)
				var raw_fn: Variant = record.get("fn", Callable())
				if typeof(raw_fn) == TYPE_CALLABLE and (raw_fn as Callable).is_valid():
					(raw_fn as Callable).callv(args)
		_emit_depth -= 1

func has_listeners(name: StringName) -> bool:
		return _callbacks.has(name) and not (_callbacks[name] as Array).is_empty()

func clear() -> void:
		_callbacks.clear()
		_callback_total = 0
