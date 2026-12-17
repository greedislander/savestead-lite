extends RefCounted
## SaveVersion - the single source of truth for the Savestead addon version.
##
## plugin.cfg is the only place the version is written by hand. Everything
## that reports a version (the diagnostic JSON, the manager's startup log)
## reads it from here, so the three can never drift apart.
## The value is cached after the first read; callers that need a
## fresh read (tests) use addon_version_uncached().
##
## If plugin.cfg cannot be read (for example an export that did not include
## it), the fallback is the current release version. That fallback is the only
## hard-coded version string left in the addon; bumping the version means
## editing plugin.cfg and this fallback together, and the suite pins the
## two to each other.

const PLUGIN_CFG := "res://addons/save_slots/plugin.cfg"
const FALLBACK_VERSION := "1.0"

static var _cached := ""


## The addon version from plugin.cfg (cached).
static func addon_version() -> String:
	if _cached == "":
		_cached = addon_version_uncached()
	return _cached


## The addon version from plugin.cfg, read fresh every time.
static func addon_version_uncached() -> String:
	var cfg := ConfigFile.new()
	if cfg.load(PLUGIN_CFG) != OK:
		return FALLBACK_VERSION
	# a hand-edited plugin.cfg can hold a container here; str()
	# stringified it whole into every version report.
	var raw: Variant = cfg.get_value("plugin", "version", "")
	var v := ""
	if typeof(raw) == TYPE_STRING:
		v = (raw as String).strip_edges()
	elif typeof(raw) == TYPE_STRING_NAME:
		v = String(raw).strip_edges()
	return v if v != "" and v.length() <= 64 else FALLBACK_VERSION
