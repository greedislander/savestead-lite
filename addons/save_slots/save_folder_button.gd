@icon("res://addons/save_slots/icons/save_folder_button.svg")
class_name SaveFolderButton
extends Button
const Util = preload("res://addons/save_slots/save_util.gd")
## NO CODE: lets the PLAYER choose where saves are kept. Put it in your Options menu.
## If they pick a folder that OneDrive / Dropbox / iCloud Drive / Google Drive keeps in sync, their saves
## follow them to every computer. No storage-mode setting is needed: the folder choice works
## in any storage mode (it no longer requires "Player's own cloud folder").
## Not available on web and phones (the button hides itself there).

## Press = go back to the normal folder instead of choosing one.
@export var reset_instead := false
@export var dialog_title := "Choose the folder for your saves"
## Copy the saves that exist now into the new folder (nothing in it is ever overwritten).
@export var copy_existing_saves := true
## Show the current folder under the button as a tooltip.
@export var show_folder_in_tooltip := true


var _dialog: FileDialog


func _ready() -> void:
	if OS.has_feature("web") or OS.has_feature("mobile"):
		visible = false
		return
	var sm := Util.manager(self)
	if sm != null:
		sm.save_folder_changed.connect(_on_folder_changed)
	_on_folder_changed("")


func _on_folder_changed(_path: String) -> void:
	var sm := Util.manager(self)
	if sm != null and show_folder_in_tooltip:
		tooltip_text = str(sm.get_save_folder())


func _pressed() -> void:
	var sm := Util.manager(self)
	if sm == null:
		return
	if reset_instead:
		if sm.reset_save_folder() != OK:
			push_warning("SaveFolderButton: could not go back to the normal save folder (the current folder is still in use).")
		return
	if _dialog == null:
		_dialog = FileDialog.new()
		_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_dialog.dir_selected.connect(_on_dir_selected)
		add_child(_dialog)
	_dialog.title = dialog_title
	_dialog.popup_centered(Vector2i(760, 480))


func _on_dir_selected(dir: String) -> void:
	var sm := Util.manager(self)
	if sm == null:
		return
	var err: int = sm.set_save_folder(dir, copy_existing_saves)
	if err != OK:
		push_warning("SaveFolderButton: could not use that folder (pick a folder you can write to).")
