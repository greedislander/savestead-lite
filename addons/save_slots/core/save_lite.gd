class_name SaveLite
extends RefCounted
## Savestead Lite — free edition marker.
##
## Lite is a physically separate build: the Full-only modules (world
## persistence, cloud backends, Steam bridge, delta codec, sync
## clocks, .ssave transfer, live debugger editing) are NOT present
## in this tree, and the manager/panel/storage code that drove them
## was removed with them. The limits below are therefore not gates
## over hidden code — there is nothing behind them to unlock, and
## editing these constants changes nothing. They exist so game code
## can ask which edition it is running.
##
## Lite keeps one slot, one profile and one backup, with the full
## save engine underneath (SavePoint2D/3D, autosave, flags,
## thumbnails, AES-256 + HMAC, atomic writes, crash recovery,
## validation, editor panel). See README-LITE.md for the exact table.

const MAX_SLOTS := 1
const MAX_PROFILES := 1
const MAX_BACKUPS := 1
const REFUSAL := "Savestead Lite: this is a Full-edition feature — upgrade to Savestead Full to use it."


static func refuse(reason: String) -> void:
	push_error("Savestead Lite: %s (%s)" % [reason, REFUSAL])
