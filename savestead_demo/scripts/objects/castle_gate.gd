extends Node2D
## Castle gate visuals. The portcullis animation is driven by the
## SaveFlagWatcher child (flag "gate_open") through its
## condition_changed signal, wired in castle_gate.tscn — so loading a
## save, or editing the flag in the editor Live tab, opens/closes the
## gate with no polling code anywhere.

@onready var anim: AnimationPlayer = $AnimationPlayer
var _settled := false


func _on_gate_flag_changed(met: bool) -> void:
	anim.play("open" if met else "close")
	if not _settled:
		# First evaluation (scene start / load): jump straight to the
		# saved state instead of animating from the wrong one.
		anim.seek(anim.current_animation_length, true)
		_settled = true
