@tool
extends RefCounted
## Bounded performance samples for saves, loads and loading phases.

const MAX_SAMPLES := 128
var _active: Dictionary = {}
var _samples: Array = []
## Per-operation stage timings: op -> stage -> {count, total_ms, max_ms,
## last_ms}. Stages are the named slices of a save/load (snapshot, encode,
## validate, worker serialise, disk write, decode, restore, ...), recorded
## by SaveManager/storage at stage boundaries only — a handful of
## Time.get_ticks_usec() calls per save, never per entity. This is the
## profiling surface behind SaveManager.get_stage_report(): it answers
## "which stage ate the frame?" without a profiler attached.
var _stages: Dictionary = {}
## Per-operation frame/slice observations (adaptive budgets):
## op -> {frames, frame_total_ms, longest_frame_ms, last_frame_ms,
## slices, slice_total_ms, slice_max_ms, budget_last_usec,
## budget_min_usec, budget_max_usec, defers}. Recorded once per
## staged-save / async-load slice, never per entity.
var _frames: Dictionary = {}

## Frame target the adaptive budget steers toward. It is a
## steering target, not a promise: gameplay cost outside the save
## slice counts against it, and a single user callback
## (_save_data/_load_data/custom rule) can still exceed a slice.
const TARGET_FRAME_MS := 16.67


## the frame target for a display refresh rate / fps cap.
## The target NEVER goes below the default frame period: on a
## high-refresh display an unfloored target would be smaller than
## a manual staged slice plus frame overhead, so nearly every
## frame would land over target — adapt_budget_usec() then drops
## the budget to its floor every frame, and growth (which requires
## a frame at or under target) can never happen. A high-refresh
## display does not make the save slice cheaper, so the default
## period is the shortest cadence the budgets steer toward. A
## slower display / fps cap still raises the target, so on-time
## frames on such a display never shrink the budget.
static func adaptive_target_ms(refresh_rate: float, max_fps: int) -> float:
	var target := TARGET_FRAME_MS
	if is_finite(refresh_rate) and refresh_rate >= 30.0 and refresh_rate <= 480.0:
		target = 1000.0 / refresh_rate
	if max_fps > 0:
		target = maxf(target, 1000.0 / float(max_fps))
	return clampf(target, TARGET_FRAME_MS, 1000.0 / 30.0)


## Adaptive slice budget (microseconds) for the next frame.
## `frame_ms` is the last observed frame interval (it includes the
## previous slice), `slice_ms` that slice's own cost, so
## frame-slice approximates the game's own frame cost and the budget
## is steered into the remaining headroom under the target:
## - frame over target: shrink (halve past 1.5x target, straight to
##   the floor past 2x), so autosave yields to gameplay;
## - frame at or under target: NEVER shrink. under vsync the
##   frame interval is pinned at the refresh period, so
##   frame-slice attributes the idle vsync wait to "gameplay" and
##   the headroom estimate decays the budget to its floor frame
##   after frame even though the frame met its target with time
##   to spare (vsync decay). A met target is not evidence the
##   budget is too big — only an over-target frame is.
## - frame comfortably under target and the slice used its budget
##   (work-bound): grow by up to 25%/frame toward the ceiling, so a
##   light scene finishes the save in fewer frames; work-bound at
##   a vsync-pinned frame grows slowly (+12.5%) until a frame
##   actually goes over target and the shrink rule answers, which
##   damps oscillation around the largest feasible slice;
## - not work-bound (the slice finished inside its budget): hold.
##   There is no signal the budget is wrong in either direction.
## The result is always inside [min_usec, max_usec], so progress is
## guaranteed and the ceiling bounds the worst planned slice.
static func adapt_budget_usec(current_usec: int, min_usec: int, max_usec: int,
		frame_ms: float, slice_ms: float, target_ms := TARGET_FRAME_MS) -> int:
	var lo := maxi(1, min_usec)
	var hi := maxi(lo, max_usec)
	var current := clampi(current_usec, lo, hi)
	# NaN target/slice slipped past every comparison below
	# (NaN <= 0 is false) and int(NaN) wrapped to INT64_MIN.
	if not is_finite(frame_ms) or not is_finite(slice_ms) or not is_finite(target_ms) \
			or frame_ms <= 0.0 or target_ms <= 0.0:
		return current
	if frame_ms > target_ms * 2.0:
		return lo
	var work_bound := slice_ms * 1000.0 >= float(current) * 0.8
	# pinned-frame tolerance. With max_fps/vsync pinning the
	# frame interval at the refresh period, tick-measured frame_ms
	# lands just OVER the target almost every frame; the shrink
	# branch then counted the idle wait as gameplay cost
	# (frame - slice) and collapsed the budget to its floor every
	# other frame, making staged/async totals frame-count bound.
	# A frame within tolerance of the
	# target cannot be a missed vsync (that quantizes to the
	# NEXT period), so it is a met target: never shrink.
	if frame_ms <= target_ms + maxf(1.0, target_ms * 0.06):
		if not work_bound:
			return current
		var growth := 1.25 if frame_ms < target_ms * 0.8 else 1.125
		return clampi(int(float(current) * growth) + 1, lo, hi)
	var gameplay_ms := maxf(0.0, frame_ms - maxf(0.0, slice_ms))
	var headroom_usec := int(maxf(0.0, target_ms - gameplay_ms) * 850.0)
	var desired := clampi(headroom_usec, lo, hi)
	if frame_ms > target_ms * 1.5:
		desired = mini(desired, int(current * 0.5))
	else:
		desired = mini(desired, int(current * 0.75))
	var smoothed := clampi(desired, int(current * 0.5), int(current * 1.25) + 1)
	return clampi(smoothed, lo, hi)


## Backpressure verdict for deferrable work (timer/level autosave):
## skip this frame's slice entirely when the frame already blew
## twice the target, but never more than `max_consecutive` frames in
## a row — after that a floor-budget slice runs, so a permanently
## overloaded game still gets its autosave, just slowly. Manual
## staged saves and async loads never defer (the player is waiting);
## they only shrink to their floor budget.
static func should_defer(frame_ms: float, consecutive_defers: int,
		max_consecutive := 6, target_ms := TARGET_FRAME_MS) -> bool:
	return is_finite(frame_ms) and frame_ms > target_ms * 2.0 \
		and consecutive_defers < max_consecutive

func begin(label: String) -> void:
	# bound the active-label set; a begin() without end() per
	# unique label grew _active without limit.
	if not _active.has(label) and _active.size() >= 256:
		return
	if not _active.has(label):
		_active[label] = []
	if (_active[label] as Array).size() < 1024:
		(_active[label] as Array).append(Time.get_ticks_usec())

func end(label: String, bytes := 0, extra := {}) -> Dictionary:
	if not _active.has(label):
		return {}
	var starts: Array = _active[label]
	if starts.is_empty():
		_active.erase(label)
		return {}
	var elapsed := float(Time.get_ticks_usec() - int(starts.pop_front())) / 1000.0
	if starts.is_empty():
		_active.erase(label)
	var sample := {"label": label, "ms": elapsed, "bytes": maxi(bytes, 0), "at": Time.get_unix_time_from_system()}
	for key in extra:
		if typeof(key) == TYPE_STRING and not sample.has(key):
			sample[key] = extra[key]
	_samples.append(sample)
	if _samples.size() > MAX_SAMPLES:
		_samples.pop_front()
	return sample

func record(label: String, milliseconds: float, bytes := 0, extra := {}) -> Dictionary:
	# NaN/INF ms poisoned report() totals forever (maxf keeps
	# NaN), and extra keys could overwrite label/ms/bytes/at.
	var ms := maxf(milliseconds, 0.0) if is_finite(milliseconds) else 0.0
	var sample := {"label": label, "ms": ms, "bytes": maxi(bytes, 0), "at": Time.get_unix_time_from_system()}
	for key in extra:
		if typeof(key) == TYPE_STRING and not sample.has(key):
			sample[key] = extra[key]
	_samples.append(sample)
	if _samples.size() > MAX_SAMPLES:
		_samples.pop_front()
	return sample

func get_samples() -> Array:
	return _samples.duplicate(true)

## Record one stage slice of an operation ("save"/"load"/"autosave"/
## "staged_save"). Negative/NaN durations are clamped to 0.
func record_stage(op: String, stage: String, milliseconds: float) -> void:
	var ms := maxf(milliseconds, 0.0) if is_finite(milliseconds) else 0.0
	if not _stages.has(op):
		_stages[op] = {}
	var op_stages: Dictionary = _stages[op]
	var entry: Dictionary
	if op_stages.has(stage):
		entry = op_stages[stage]
	else:
		entry = {"count": 0, "total_ms": 0.0, "max_ms": 0.0, "last_ms": 0.0}
	entry["count"] = int(entry["count"]) + 1
	entry["total_ms"] = float(entry["total_ms"]) + ms
	entry["max_ms"] = maxf(float(entry["max_ms"]), ms)
	entry["last_ms"] = ms
	op_stages[stage] = entry


## Record one frame/slice observation for an operation. `deferred`
## marks a backpressure skip (frame observed, no slice ran).
func record_frame(op: String, frame_ms: float, slice_ms: float,
		budget_usec: int, deferred := false) -> void:
	var entry: Dictionary
	if _frames.has(op):
		entry = _frames[op]
	else:
		entry = {"frames": 0, "frame_total_ms": 0.0, "longest_frame_ms": 0.0,
			"last_frame_ms": 0.0, "slices": 0, "slice_total_ms": 0.0,
			"slice_max_ms": 0.0, "budget_last_usec": 0,
			"budget_min_usec": 0, "budget_max_usec": 0, "defers": 0}
		_frames[op] = entry
	if is_finite(frame_ms) and frame_ms > 0.0:
		entry["frames"] = int(entry["frames"]) + 1
		entry["frame_total_ms"] = float(entry["frame_total_ms"]) + frame_ms
		entry["longest_frame_ms"] = maxf(float(entry["longest_frame_ms"]), frame_ms)
		entry["last_frame_ms"] = frame_ms
	if deferred:
		entry["defers"] = int(entry["defers"]) + 1
	elif slice_ms >= 0.0:
		# slice_ms < 0 = frame-only observation (profiler accuracy):
		# the frame interval counts toward longest/avg frame, but no
		# slice ran, so slice stats must not move. This is how frames
		# carrying completion work (worker-done, thumbnail, write
		# completion, freeing) are attributed to their operation.
		entry["slices"] = int(entry["slices"]) + 1
		var ms := maxf(slice_ms, 0.0) if is_finite(slice_ms) else 0.0
		entry["slice_total_ms"] = float(entry["slice_total_ms"]) + ms
		entry["slice_max_ms"] = maxf(float(entry["slice_max_ms"]), ms)
	if budget_usec > 0:
		entry["budget_last_usec"] = budget_usec
		var bmin := int(entry["budget_min_usec"])
		entry["budget_min_usec"] = budget_usec if bmin == 0 else mini(bmin, budget_usec)
		entry["budget_max_usec"] = maxi(int(entry["budget_max_usec"]), budget_usec)


## Record one slice's own cost without a frame observation (frame
## intervals are recorded separately from real frame boundaries, so a
## slice never double-counts as a frame and completion frames are not
## invisible). Budget range tracking matches record_frame().
func record_slice(op: String, slice_ms: float, budget_usec: int) -> void:
	record_frame(op, 0.0, slice_ms, budget_usec)


## Stage timings as {op: {stage: {count, total_ms, max_ms, last_ms,
## avg_ms}, "_summary": {...}}}. The per-op "_summary" answers
## the frame question directly: total_stage_ms (sum of stage totals;
## stages may overlap in wall time, e.g. worker vs capture, so read
## it as work, not elapsed), longest_frame_ms / frame_avg_ms over
## observed slice frames, slice_max_ms / slice_avg_ms, the adaptive
## budget range actually used, and backpressure defers. A deep copy:
## callers may keep or mutate it freely.
func stage_report() -> Dictionary:
	var out := {}
	for op in _stages:
		out[op] = {}
	for op in _frames:
		if not out.has(op):
			out[op] = {}
	for op in out:
		var op_out: Dictionary = out[op]
		var total_stage_ms := 0.0
		if _stages.has(op):
			for stage in _stages[op]:
				var entry: Dictionary = (_stages[op][stage] as Dictionary).duplicate()
				entry["avg_ms"] = float(entry["total_ms"]) / maxi(1, int(entry["count"]))
				total_stage_ms += float(entry["total_ms"])
				op_out[stage] = entry
		var summary := {"total_stage_ms": total_stage_ms,
			"target_frame_ms": TARGET_FRAME_MS}
		if _frames.has(op):
			var f: Dictionary = _frames[op]
			summary["frames"] = int(f["frames"])
			summary["longest_frame_ms"] = float(f["longest_frame_ms"])
			summary["frame_avg_ms"] = float(f["frame_total_ms"]) / maxi(1, int(f["frames"]))
			summary["last_frame_ms"] = float(f["last_frame_ms"])
			summary["slices"] = int(f["slices"])
			summary["slice_max_ms"] = float(f["slice_max_ms"])
			summary["slice_avg_ms"] = float(f["slice_total_ms"]) / maxi(1, int(f["slices"]))
			summary["slice_total_ms"] = float(f["slice_total_ms"])
			summary["budget_last_usec"] = int(f["budget_last_usec"])
			summary["budget_min_usec"] = int(f["budget_min_usec"])
			summary["budget_max_usec"] = int(f["budget_max_usec"])
			summary["defers"] = int(f["defers"])
		op_out["_summary"] = summary
	return out


func report() -> Dictionary:
	var report := {"samples": _samples.duplicate(true), "count": _samples.size(), "total_ms": 0.0, "total_bytes": 0,
		"stages": stage_report()}
	for sample in _samples:
		report["total_ms"] += float(sample.get("ms", 0.0))
		report["total_bytes"] += int(sample.get("bytes", 0))
	return report

func clear() -> void:
	_active.clear()
	_samples.clear()
	_stages.clear()
	_frames.clear()
