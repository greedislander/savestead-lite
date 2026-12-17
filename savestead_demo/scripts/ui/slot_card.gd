extends PanelContainer
## One save-slot card (slot_card.tscn). The SaveSlotList in the
## slots screen instances this design once per slot; the SaveSlot
## child inside reads the real save file and fills the Title and
## thumbnail by itself, and the SaveAction child under DeleteButton
## performs the delete (asking first, through the signals below).
## game.gd only fills what is demo-specific: the composite info
## line, backup count, selected badge and the Lite lock overlay.

signal select_pressed(slot: int)
signal continue_pressed(slot: int)
signal restore_pressed(slot: int)
## The card's SaveDeleteAction wants its confirmation window shown.
signal delete_confirm_requested(slot: int, action: Node)
## The delete ran (ok=false carries the Godot Error code).
signal delete_finished(slot: int, ok: bool, error: int)

@onready var save_slot: Node = $SaveSlot
@onready var delete_action: Node = $VBox/DeleteButton/SaveDeleteAction
@onready var selected_badge: Label = $VBox/Header/SelectedBadge
@onready var thumb: TextureRect = $VBox/ThumbFrame/Thumb
@onready var thumb_placeholder: Label = $VBox/ThumbFrame/Placeholder
@onready var info_label: Label = $VBox/InfoLabel
@onready var select_btn: Button = $VBox/SelectButton
@onready var continue_btn: Button = $VBox/ContinueButton
@onready var restore_btn: Button = $VBox/RestoreButton
@onready var delete_btn: Button = $VBox/DeleteButton
@onready var lock_overlay: PanelContainer = $LockOverlay

## Which slot this card shows — owned by the SaveSlot child, which
## the SaveSlotList sets before the card enters the tree.
var slot: int:
	get:
		return save_slot.slot_number if save_slot != null else 1


func _ready() -> void:
	select_btn.pressed.connect(func() -> void: select_pressed.emit(slot))
	continue_btn.pressed.connect(func() -> void: continue_pressed.emit(slot))
	restore_btn.pressed.connect(func() -> void: restore_pressed.emit(slot))
	# DeleteButton itself is run by its SaveDeleteAction child
	# (ask_before_doing_it): it asks, game.gd shows the confirm
	# screen, and Yes calls confirm() on that same node.
	delete_action.confirm_requested.connect(
		func() -> void: delete_confirm_requested.emit(slot, delete_action))
	delete_action.succeeded.connect(
		func() -> void: delete_finished.emit(slot, true, OK))
	delete_action.failed.connect(
		func(error: int) -> void: delete_finished.emit(slot, false, error))


## state: "empty" | "saved" | "corrupted" | "locked" (Lite slots 2-3).
## Title and thumbnail texture are already filled by the SaveSlot
## child; this only arranges the demo-specific parts around them.
func fill(state: String, selected: bool, info_text: String,
		backups: int) -> void:
	selected_badge.visible = selected
	lock_overlay.visible = state == "locked"
	thumb.visible = state != "locked" and thumb.texture != null
	thumb_placeholder.visible = not thumb.visible
	thumb_placeholder.text = {
		"empty": "Empty slot", "corrupted": "Damaged save",
		"locked": "Full edition", "saved": "",
	}.get(state, "")
	info_label.text = info_text
	info_label.visible = state != "locked"
	select_btn.disabled = selected or state == "locked"
	select_btn.text = "Selected" if selected else "Select slot"
	continue_btn.disabled = state != "saved"
	restore_btn.disabled = backups == 0 or state == "locked"
	restore_btn.text = "Restore backup (%d kept)" % backups
	delete_btn.disabled = state in ["empty", "locked"]
	modulate = Color(1, 1, 1, 0.82) if state == "locked" else Color.WHITE
