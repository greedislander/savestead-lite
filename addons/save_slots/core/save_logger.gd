@tool
extends RefCounted
## SaveLogger - every message from the addon goes through here (no scattered push_warning calls).
## - Levels: DEBUG < INFO < WARNING < ERROR.
## - The last 200 messages are kept in a ring buffer you can attach to a bug report:
## SaveManager.logger.get_recent(SaveLogger.Level.ERROR)
## - Any ERROR is emitted as a signal (error_logged) if you want to show it in a UI.
##
## To change the logging policy: edit this file only.

signal error_logged(category: String, message: String)
signal message_logged(level: int, category: String, message: String)

enum Level { DEBUG, INFO, WARNING, ERROR }

const MAX_RECENT := 200
const Cfg = preload("res://addons/save_slots/core/save_settings.gd")

var _recent: Array = []  # [{t: unix_time, level: int, category: String, message: String}]
var _min_level: int


func _init() -> void:
	# Setting: 0 = Auto (DEBUG in the editor, WARNING in exported builds), 1..4 = fixed level.
	var lvl := int(Cfg.get_value("log_level", 0))
	if lvl <= 0:
		_min_level = Level.DEBUG if OS.has_feature("editor") else Level.WARNING
	else:
		_min_level = clampi(lvl - 1, Level.DEBUG, Level.ERROR)


func set_min_level(level: int) -> void:
	_min_level = clampi(level, Level.DEBUG, Level.ERROR)


func get_min_level() -> int:
	return _min_level


func debug(category: String, message: String) -> void:
	self.log(Level.DEBUG, category, message)


func info(category: String, message: String) -> void:
	self.log(Level.INFO, category, message)


func warn(category: String, message: String) -> void:
	self.log(Level.WARNING, category, message)


func error(category: String, message: String) -> void:
	self.log(Level.ERROR, category, message)


## Main gate: store in the buffer + print according to level + emit.
## messages can carry forged save content (a scene path, a
## profile name); storing 200 unbounded copies in the ring buffer —
## and printing them — turned one corrupt file into megabytes of
## log. Category/message are truncated once, at the gate.
const MAX_MESSAGE_LEN := 2048
const MAX_CATEGORY_LEN := 64


func log(level: int, category: String, message: String) -> void:
	if category.length() > MAX_CATEGORY_LEN:
		category = category.left(MAX_CATEGORY_LEN) + "…"
	if message.length() > MAX_MESSAGE_LEN:
		message = message.left(MAX_MESSAGE_LEN) + "…"
	var entry := {
		"t": Time.get_unix_time_from_system(),
		"level": clampi(level, Level.DEBUG, Level.ERROR),
		"category": category,
		"message": message,
	}
	_recent.append(entry)
	if _recent.size() > MAX_RECENT:
		_recent.pop_front()
	message_logged.emit(entry["level"], category, message)
	if EngineDebugger.is_active():
		EngineDebugger.send_message("savestead_save:entry", [entry])
	if entry["level"] < _min_level:
		return
	match entry["level"]:
		Level.ERROR:
			push_error("Savestead[%s]: %s" % [category, message])
			error_logged.emit(category, message)
		Level.WARNING:
			push_warning("Savestead[%s]: %s" % [category, message])
		_:
			print("Savestead[%s]: %s" % [category, message])


## Latest messages. level = -1 means all levels.
func get_recent(level: int = -1) -> Array:
	# copies, not the live entries — a caller mutating a
	# returned entry rewrote the ring buffer itself.
	var out := []
	for e in _recent:
		if level < 0 or int(e["level"]) == level:
			out.append((e as Dictionary).duplicate())
	return out


## Ready-made text for a report file: [TIME] LEVEL (category) message
func format_report() -> String:
	var lines := PackedStringArray()
	for e in _recent:
		lines.append("[%s] %s (%s) %s" % [
			Time.get_datetime_string_from_unix_time(int(e["t"]), true),
			Level.keys()[int(e["level"])],
			e["category"],
			e["message"],
		])
	return "\n".join(lines)


func clear() -> void:
	_recent.clear()
