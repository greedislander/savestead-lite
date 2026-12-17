extends Node2D
## One collectible gem. Set `flag` per instance in level_1.tscn
## (lantern_1..5 — internal names kept so older saves still work;
## players only ever see "gems"). The two SaveFlagWatcher children
## in gem.tscn hide the bright gem and show the grey ghost when the
## flag is set; this script only copies the flag onto them before
## they evaluate, so no editable-child overrides are needed.

@export var flag := "lantern_1"


func _enter_tree() -> void:
	$BrightGem/HideWhenCollected.flag = flag
	$CollectedGhost/ShowGhostWhenCollected.flag = flag
