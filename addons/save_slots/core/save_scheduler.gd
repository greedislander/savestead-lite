@tool
extends RefCounted
## Small deterministic save scheduler. It coalesces requests per slot
## and class (manual vs timer autosave) and keeps the highest priority.
## A request runs only when its own due time arrives: a far-future
## schedule_save() is never pulled forward by the autosave interval,
## and it never blocks timer autosaves either — the two classes hold
## separate entries for the same slot, so a far-future manual job
## cannot switch autosave off and set_autosave() cannot cancel
## manual jobs.

var interval_seconds := 0.0
var cooldown_seconds := 0.25
var max_saves_per_tick := 1
var _elapsed := 0.0
var _next_id := 1
var _pending: Dictionary = {}
var _last_run := -INF
## Idle-frame indexes: pop_due()/has_pending_reason() run every
## frame, and scanning _pending made that O(pending) per frame.
## _next_due is the minimum due time (INF when empty) and
## _reason_counts counts entries per reason label; both are
## maintained on request/cancel/clear/pop (removals recompute the
## minimum, which is rare and never per-frame).
var _next_due := INF
var _reason_counts: Dictionary = {}
## a finite-but-absurd delay (1e308) made due INF (parked
## forever, looking scheduled), a huge tick made _elapsed INF and
## then INF-INF=NaN in the cooldown check, and distinct slots were
## unbounded. Delays/clock are capped at a year; pending at 4096.
const MAX_DELAY_SECONDS := 31536000.0
const MAX_PENDING := 4096

func configure(interval: float) -> void:
	# maxf(NaN, 0) is 0 but maxf(INF, 0) is INF — an infinite
	# interval scheduled the autosave at due=INF, i.e. never, while
	# looking configured. Non-finite means off.
	interval_seconds = maxf(interval, 0.0) if is_finite(interval) else 0.0
	# The clock is NOT reset: resetting it pushed every pending
	# manual job's due time out by however long the scheduler had
	# been running, so set_autosave() silently deferred explicit
	# schedule_save() jobs.

func _key(slot: int, reason: String) -> String:
	return str(slot) + ":autosave" if reason == "autosave" else str(slot) + ":manual"


func request(slot: int, delay: float = 0.0, priority: int = 0, reason := "manual", epoch := -1) -> int:
	if slot < 1:
		return -1
	var key := _key(slot, reason)
	if not _pending.has(key) and _pending.size() >= MAX_PENDING:
		return -1
	if reason.length() > 64:
		reason = reason.left(64)
	var id := _next_id
	_next_id += 1
	# a NaN delay made due NaN (never due, and minf() in the
	# coalesce below then poisoned every later request for the slot);
	# an INF delay parked the save forever. Both read as "now".
	var due := _elapsed + (clampf(delay, 0.0, MAX_DELAY_SECONDS) if is_finite(delay) else 0.0)
	var old: Dictionary = _pending.get(key, {})
	if not old.is_empty():
		due = minf(float(old.get("due", due)), due)
		# coalescing kept the earliest due and highest priority
		# but took the NEWEST reason — so a pending explicit
		# schedule_save() merged with a later autosave request came
		# out labelled "autosave" and the manager dropped it when the
		# session ended (or rerouted it to a rotating slot). An
		# autosave must never downgrade an explicit request; a higher
		# priority request still wins the label outright.
		var old_reason := str(old.get("reason", reason))
		if int(old.get("priority", priority)) > priority \
				or (old_reason != "autosave" and reason == "autosave"):
			reason = old_reason
		priority = maxi(int(old.get("priority", priority)), priority)
	# epoch: the session generation the job was queued under.
	# The manager drops a job whose epoch is no longer live, so a
	# manual schedule_save() can never write a later session's data
	# into the slot the earlier session chose.
	if not old.is_empty():
		_count_reason(str(old.get("reason", "")), -1)
	_pending[key] = {"id": id, "slot": slot, "due": due, "priority": priority, "reason": reason, "key": key, "epoch": epoch}
	_count_reason(reason, 1)
	_next_due = minf(_next_due, due)
	return id


func _count_reason(reason: String, delta: int) -> void:
	var n := int(_reason_counts.get(reason, 0)) + delta
	if n <= 0:
		_reason_counts.erase(reason)
	else:
		_reason_counts[reason] = n


func _recompute_next_due() -> void:
	_next_due = INF
	for key in _pending:
		_next_due = minf(_next_due, float(_pending[key].get("due", INF)))

func cancel(slot: int) -> void:
	var removed := false
	for key in [_key(slot, "manual"), _key(slot, "autosave")]:
		if _pending.has(key):
			_count_reason(str(_pending[key].get("reason", "")), -1)
			_pending.erase(key)
			removed = true
	if removed:
		_recompute_next_due()


## Is an entry of this class pending? The manager queues a timer
## autosave only when no autosave entry exists — a pending manual
## job must not suppress it .
func has_pending_reason(reason: String) -> bool:
	return int(_reason_counts.get(reason, 0)) > 0


## Drop only one class of entries (set_autosave drops autosave
## entries; explicit schedule_save() jobs survive,).
func clear_reason(reason: String) -> void:
	var removed := false
	for key in _pending.keys():
		if str(_pending[key].get("reason", "")) == reason:
			_pending.erase(key)
			removed = true
	if removed:
		_reason_counts.erase(reason)
		_recompute_next_due()

func tick(delta: float) -> void:
	# Only the clock advances here. Due times are honoured exactly as requested:
	# Clamping every pending due to at most `interval_seconds` ahead
	# would silently turn schedule_save(slot, 3600) into a save ~60s
	# later whenever autosave was on. Nothing depends on that pull-forward: the
	# manager queues an autosave when no autosave entry is pending, with its own due.
	# one NaN delta made _elapsed NaN and the scheduler never
	# fired again; INF made everything due at once.
	_elapsed = minf(_elapsed + (clampf(delta, 0.0, MAX_DELAY_SECONDS) if is_finite(delta) else 0.0), MAX_DELAY_SECONDS * 1024.0)

func pop_due() -> Array:
	# called every frame from SaveManager._process — the empty
	# queue (the idle common case) must not allocate the ready list
	# or sort it.
	var cooldown := cooldown_seconds if is_finite(cooldown_seconds) and cooldown_seconds > 0.0 else 0.0
	if _pending.is_empty() or _elapsed < _next_due or _elapsed - _last_run < cooldown:
		return []
	var ready: Array = []
	for key in _pending:
		if float(_pending[key]["due"]) <= _elapsed:
			ready.append(_pending[key])
	if ready.is_empty():
		return []
	if ready.size() > 1:
		ready.sort_custom(func(a, b): return int(a["priority"]) > int(b["priority"]))
	# slice(0, -1) is "all but the last", so a max_saves_per_tick
	# of 0/-1 (a settings typo) ran nearly the whole queue in one
	# frame — the exact hitch the cap exists to prevent.
	var out := ready.slice(0, mini(ready.size(), maxi(max_saves_per_tick, 1)))
	for item in out:
		_count_reason(str(item.get("reason", "")), -1)
		_pending.erase(str(item.get("key", _key(int(item["slot"]), str(item.get("reason", "manual"))))))
	_recompute_next_due()
	if not out.is_empty():
		_last_run = _elapsed
	return out

func pending_count() -> int:
	return _pending.size()

func clear() -> void:
	_pending.clear()
	_reason_counts.clear()
	_next_due = INF


## Snapshot every pending entry (a load transaction parks the queue:
## jobs must not fire mid-load, but a FAILED load restores the old
## session, so its scheduled saves must come back with it instead of
## being destroyed by a load that changed nothing).
func snapshot_pending() -> Dictionary:
	return _pending.duplicate(true)


## Put a snapshot_pending() queue back, re-stamped to the live
## session epoch (the load bumped it; the restored session is the
## same one the jobs were queued under). Entries queued meanwhile
## under the same key win — they are newer.
func restore_pending(snapshot: Dictionary, epoch: int) -> void:
	for key in snapshot:
		if _pending.has(key):
			continue
		var entry: Dictionary = (snapshot[key] as Dictionary).duplicate(true)
		entry["epoch"] = epoch
		_pending[key] = entry
		_count_reason(str(entry.get("reason", "")), 1)
	_recompute_next_due()
