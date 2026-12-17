@tool
extends Control
## Savestead Lite: live editing of the running game (the debugger bridge)
## is a Full-edition feature and its implementation is not part of this
## build. This stub only keeps the panel's Live tab present with an
## honest notice; it sends no commands and receives no game state.

var _page: Control = null
var _flags_only := false


func set_lite(_value: bool) -> void:
	pass


func set_capture(_capture: Object) -> void:
	pass


func _ensure_page() -> void:
	if _page != null:
		return
	_page = MarginContainer.new()
	_page.name = "live"
	var label := Label.new()
	label.text = "Live editing of the running game is a Full-edition feature.\nSavestead Lite keeps local saves, the Save Inspector and Project Check."
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_page.add_child(label)
	add_child(_page)


func adopt_into(host: TabContainer) -> void:
	_ensure_page()
	if _page == null or host == null:
		return
	_page.get_parent().remove_child(_page)
	host.add_child(_page)
	host.set_tab_title(host.get_tab_idx_from_control(_page), "Live")


func move_page_to(host: Control) -> void:
	_ensure_page()
	if _page == null or host == null:
		return
	_page.get_parent().remove_child(_page)
	host.add_child(_page)


func is_flags_only() -> bool:
	return _flags_only


func set_flags_only(value: bool) -> void:
	_flags_only = value


func _refresh_views() -> void:
	pass
