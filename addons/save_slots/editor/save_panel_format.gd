extends RefCounted
## SavePanelFormat - the pure formatting helpers of the editor bottom panel
## (editor/save_panel.gd), extracted verbatim so the panel file stays
## about UI wiring. Every function here is stateless: no member variables,
## no scene tree, no file access. The panel keeps thin methods with the
## same names that delegate here, so no call site changed.
## This is the only mechanical, behaviour-preserving split the two big
## files admit.

const SaveDiff = preload("res://addons/save_slots/editor/save_data_diff.gd")


static func fmt_bytes(size: int) -> String:
	size = maxi(size, 0)
	if size < 1024:
		return "%d B" % size
	if size < 1024 * 1024:
		return "%.1f KB" % (float(size) / 1024.0)
	return "%.2f MB" % (float(size) / (1024.0 * 1024.0))


static func fmt_time(seconds: float) -> String:
	# int(NaN/INF/1e30) wrapped to a negative absurd clock.
	var s := int(clampf(seconds, 0.0, 3153600000.0)) if is_finite(seconds) else 0
	return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]


static func cell_value(value: Variant, max_chars := 120) -> String:
	return SaveDiff.format_value(value, max_chars)


## Strings first in alphabetical order, then any other key type in its own order.
static func sorted_keys(d: Dictionary) -> Array:
	var strings: Array = []
	var others: Array = []
	for key in d.keys():
		if strings.size() + others.size() >= 100000:
			break
		if typeof(key) == TYPE_STRING or typeof(key) == TYPE_STRING_NAME:
			strings.append(key)
		else:
			others.append(key)
	strings.sort_custom(func(a, b): return String(a).left(512) < String(b).left(512))
	var out: Array = []
	out.append_array(strings)
	out.append_array(others)
	return out


static func local_time_dict(unix: int) -> Dictionary:
	# huge unix + bias overflowed into an absurd date.
	var raw_bias: Variant = Time.get_time_zone_from_system().get("bias", 0)
	var bias := clampi(int(raw_bias), -1440, 1440) if typeof(raw_bias) == TYPE_INT else 0
	return Time.get_datetime_dict_from_unix_time(clampi(unix, 0, 253402300799) + bias * 60)


static func compact_time(unix: int) -> String:
	var t := local_time_dict(unix)
	return "%d/%d %02d:%02d" % [int(t.get("day", 1)), int(t.get("month", 1)), int(t.get("hour", 0)), int(t.get("minute", 0))]


static func full_time(unix: int) -> String:
	var t := local_time_dict(unix)
	return "%d/%d/%d %02d:%02d:%02d" % [int(t.get("day", 1)), int(t.get("month", 1)), int(t.get("year", 1970)), int(t.get("hour", 0)), int(t.get("minute", 0)), int(t.get("second", 0))]
