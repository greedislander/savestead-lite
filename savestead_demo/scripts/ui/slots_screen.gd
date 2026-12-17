extends "res://savestead_demo/scripts/ui/screen_base.gd"
## Save-slots screen. The SaveSlotList node (slots_screen.tscn)
## builds one slot card per slot into the Cards row and rebuilds
## them whenever saves change; this script wires each fresh set of
## cards and tells game.gd to fill the demo-specific parts.

signal back_pressed
signal card_select(slot: int)
signal card_continue(slot: int)
signal card_restore(slot: int)
signal card_delete_confirm_requested(slot: int, action: Node)
signal card_delete_finished(slot: int, ok: bool, error: int)
## Fresh cards are in the tree (first build, and after every
## rebuild when a save file changed) — game.gd fills them.
signal cards_rebuilt

@onready var subtitle: Label = $Center/Panel/VBox/Subtitle
@onready var cards_container: HBoxContainer = $Center/Panel/VBox/Cards
@onready var slot_list: Node = $SaveSlotList

var cards: Array = []


func _ready() -> void:
	super()  # screen_base: register as a covering menu for thumbnails
	slot_list.rebuilt.connect(_on_cards_rebuilt)


func _on_cards_rebuilt(_slot_numbers: Array) -> void:
	cards = cards_container.get_children()
	for card in cards:
		card.select_pressed.connect(func(s: int) -> void: card_select.emit(s))
		card.continue_pressed.connect(func(s: int) -> void: card_continue.emit(s))
		card.restore_pressed.connect(func(s: int) -> void: card_restore.emit(s))
		card.delete_confirm_requested.connect(
			func(s: int, a: Node) -> void: card_delete_confirm_requested.emit(s, a))
		card.delete_finished.connect(
			func(s: int, ok: bool, e: int) -> void: card_delete_finished.emit(s, ok, e))
	cards_rebuilt.emit()
