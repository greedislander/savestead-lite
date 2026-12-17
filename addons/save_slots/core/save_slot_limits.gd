extends RefCounted
## Savestead Lite: only slot 1 exists. This is a statement of what
## this build contains, not a gate over multi-slot code — the
## manager, storage and menus in Lite have no other slot to offer,
## and editing this file does not create one (SaveManager enforces
## slot == 1 itself as well).

static func is_valid_slot(slot: int) -> bool:
	return slot == 1
