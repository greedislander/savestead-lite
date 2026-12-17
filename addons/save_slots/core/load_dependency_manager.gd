@tool
extends RefCounted
## Ordered loading pipeline: Prepare -> Build World -> Restore Data -> Resolve References -> Finalize.
##
## Step callbacks are synchronous by default: run_phase() runs in the middle
## of the (async) load transaction and cannot wait for a callback that awaits.
## A callback that returns a GDScriptFunctionState (i.e. it contains `await`)
## fails its phase with a clear error instead of silently counting as a
## success. Do the async work before the load (or in a signal handler after
## it) and keep the step itself a plain function returning OK / true / "" on
## success — OR register the step with add_async_step(): it is then
## run by run_phase_async(), which really awaits it, and the manager's load
## transaction uses run_phase_async() for every phase.

const PHASES := ["prepare", "build_world", "restore_data", "resolve_references", "finalize"]
## Phases registered at runtime with register_phase().
var _custom_phases: Array = []
var _steps: Dictionary = {}
var last_errors: Array = []
var last_phase := ""

func _init() -> void:
	for phase in PHASES:
		_steps[phase] = []


## Register a custom load phase (runs in registration order,
## after the five built-ins, when the manager reaches it via
## SaveManager.run_load_phase_async() / add_load_step()). Returns false for
## an empty name, a duplicate, or a name with characters outside [A-Za-z0-9_].
func register_phase(phase_name: String) -> bool:
	var clean := phase_name.strip_edges()
	if clean == "":
		return false
	if PHASES.has(clean) or _custom_phases.has(clean):
		return false
	var ok := true
	for c in clean:
		if not ((c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9") or c == "_"):
			ok = false
	if not ok:
		return false
	_custom_phases.append(clean)
	_steps[clean] = []
	return true


## All phases, built-ins first, then registered custom phases.
func list_phases() -> Array:
	var out: Array = PHASES.duplicate()
	out.append_array(_custom_phases)
	return out


func _phase_known(phase: String) -> bool:
	return PHASES.has(phase) or _custom_phases.has(phase)

func add_step(phase: String, id: String, callback: Callable, depends_on: Array = [], is_async := false) -> bool:
	if not _phase_known(phase) or id.strip_edges() == "" or not callback.is_valid():
		return false
	if not _steps.has(phase):
		_steps[phase] = []
	# IDs are the keys used by dependency resolution; duplicates in one phase
	# would silently replace one callback in the lookup table and skip a step.
	for existing in _steps[phase]:
		if str(existing.get("id", "")) == id:
			return false
	# dependencies are step ids (Strings). A container dep was
	# str()-ed whole during ordering; refuse it at registration.
	for dep in depends_on:
		if typeof(dep) != TYPE_STRING or str(dep).strip_edges() == "":
			return false
	_steps[phase].append({"id": id, "callback": callback, "depends_on": depends_on.duplicate(), "async": is_async})
	return true


## Add a step whose callback contains `await`. It is only run
## by run_phase_async() (and by the manager's load transaction, which awaits
## it); run_phase() rejects it with a clear error instead of silently
## counting it as a success.
func add_async_step(phase: String, id: String, callback: Callable, depends_on: Array = []) -> bool:
	return add_step(phase, id, callback, depends_on, true)

func remove_step(phase: String, id: String) -> bool:
	if not _steps.has(phase):
		return false
	for i in _steps[phase].size():
		if str(_steps[phase][i]["id"]) == id:
			_steps[phase].remove_at(i)
			return true
	return false

func run_phase(phase: String, context: Dictionary) -> bool:
	last_phase = phase
	last_errors.clear()
	if not _steps.has(phase):
		last_errors.append("unknown load phase: " + phase)
		return false
	var ordered: Array = _order(_steps[phase])
	if not last_errors.is_empty():
		return false
	for step in ordered:
		if bool(step.get("async", false)):
			last_errors.append("%s is an async step; run it with run_phase_async(), not run_phase()" % step["id"])
			return false
		# Call through a one-frame helper: Godot raises a runtime error
		# ("Trying to call an async function without await") when a callback
		# containing `await` is called synchronously, and that error aborts
		# the function that made the call. The helper absorbs that abort —
		# _invoke_finished stays false and run_phase itself keeps running —
		# so the phase can record a clear error instead of dying silently.
		# A callback that returns null normally still sets the flag, so a
		# plain null return is not mistaken for an async abort.
		_invoke_finished = false
		var result: Variant = _invoke_step(step["callback"], context)
		if not _invoke_finished:
			last_errors.append("%s is async (contains await); load callbacks must be synchronous" % step["id"])
		elif not _check_step_result(step["id"], result):
			return false
	return true


## Like run_phase(), but async steps (added with
## add_async_step()) are really awaited: the phase only continues once the
## step's awaits have finished, and its returned value is checked like any
## other step's. Synchronous steps run exactly as in run_phase().
func run_phase_async(phase: String, context: Dictionary) -> bool:
	last_phase = phase
	last_errors.clear()
	if not _steps.has(phase):
		last_errors.append("unknown load phase: " + phase)
		return false
	var ordered: Array = _order(_steps[phase])
	if not last_errors.is_empty():
		return false
	for step in ordered:
		# Awaiting the call itself is what makes this work: calling an async
		# callback with plain .call() raises "Trying to call an async
		# function without await" and aborts the caller (that is why
		# run_phase() needs the _invoke_step helper). `await call()` returns
		# a sync callback's value immediately and an async callback's value
		# once its awaits have finished.
		var result: Variant = await (step["callback"] as Callable).call(context)
		if not _check_step_result(str(step["id"]), result):
			return false
	return true


## Like run_phase_async(), but the phase is chunked across frames —
## after each step the progress callable is told
## (step id, 1-based done count, total steps) and the yield callable is
## awaited (except after the last step), so a loading screen can repaint
## between steps. Step ORDER is identical to run_phase_async(): the same
## _order() topological sort over depends_on, so a step that depends on
## another still runs after it. Sync steps behave exactly as before.
func run_phase_async_batched(phase: String, context: Dictionary, progress: Callable, yield_fn: Callable) -> bool:
	last_phase = phase
	last_errors.clear()
	if not _steps.has(phase):
		last_errors.append("unknown load phase: " + phase)
		return false
	var ordered: Array = _order(_steps[phase])
	if not last_errors.is_empty():
		return false
	var total := ordered.size()
	var done := 0
	for step in ordered:
		var result: Variant = await (step["callback"] as Callable).call(context)
		done += 1
		if progress.is_valid():
			progress.call(str(step["id"]), done, total)
		if not _check_step_result(str(step["id"]), result):
			return false
		if done < total and yield_fn.is_valid():
			await yield_fn.call()
	return true


## Shared outcome check for one step's return value. Appends to last_errors
## and returns false on failure.
func _check_step_result(id: String, result: Variant) -> bool:
	if result is Object and (result as Object).get_class() == "GDScriptFunctionState":
		# An async callback: the function returned before its awaits ran, so
		# its real outcome is unknown. Reject loudly instead of treating the
		# unfinished call as a success (load callbacks must be synchronous).
		last_errors.append("%s is async (contains await); load callbacks must be synchronous" % id)
		return false
	if typeof(result) == TYPE_INT and int(result) != OK:
		last_errors.append("%s returned error %d (%s)" % [id, int(result), error_string(int(result))])
		return false
	if typeof(result) == TYPE_STRING and str(result) != "":
		last_errors.append("%s: %s" % [id, result])
		return false
	if result is Array:
		# an EMPTY error array is success (no errors), not a
		# failure with no recorded reason. Entries are labelled by
		# type/length, never str()-ed whole.
		for error in result:
			var shown := str(error).left(200) if typeof(error) == TYPE_STRING else "<%s>" % type_string(typeof(error))
			last_errors.append("%s: %s" % [id, shown])
		return (result as Array).is_empty()
	if result is bool and not result:
		last_errors.append("%s returned false" % id)
		return false
	return true

func get_phase_steps(phase: String) -> Array:
	return _steps.get(phase, []).duplicate(true)


## Set by _invoke_step only after the callback returns. See run_phase().
var _invoke_finished := false


func _invoke_step(callback: Callable, context: Dictionary) -> Variant:
	var result: Variant = callback.call(context)
	_invoke_finished = true
	return result

func _order(source: Array) -> Array:
	var by_id := {}
	for step in source:
		by_id[step["id"]] = step
	var output: Array = []
	var visited := {}
	# iterative DFS with an explicit stack. The recursive
	# _visit() overflowed the GDScript stack on a long dependency
	# chain (a few thousand steps registered in reverse order),
	# aborting the load phase instead of ordering it. Visit order,
	# cycle/missing errors and output order are unchanged.
	for step in source:
		var root_id := str(step["id"])
		if visited.has(root_id):
			continue
		var stack: Array = [[root_id, 0]]  # [id, next dependency index]
		var visiting := {root_id: true}
		while not stack.is_empty():
			var frame: Array = stack[stack.size() - 1]
			var id := str(frame[0])
			if not by_id.has(id):
				last_errors.append("missing load dependency: " + id)
				return []
			var deps: Array = by_id[id]["depends_on"]
			if int(frame[1]) < deps.size():
				var dep: Variant = deps[int(frame[1])]
				frame[1] = int(frame[1]) + 1
				if typeof(dep) != TYPE_STRING:
					last_errors.append("missing load dependency: <%s>" % type_string(typeof(dep)))
					return []
				var dep_id := str(dep)
				if visited.has(dep_id):
					continue
				if visiting.has(dep_id):
					last_errors.append("cyclic load dependency at " + dep_id)
					return []
				visiting[dep_id] = true
				stack.append([dep_id, 0])
			else:
				stack.pop_back()
				visiting.erase(id)
				visited[id] = true
				output.append(by_id[id])
	return output
