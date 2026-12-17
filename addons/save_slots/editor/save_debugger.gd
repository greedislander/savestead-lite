@tool
extends Control
## Savestead Lite: the debugger bridge (live log/flag streaming from the
## running game) is a Full-edition feature and its implementation is not
## part of this build. This stub only keeps the panel's Logs tab present
## with an honest notice; it installs no debugger plugin and receives
## nothing from the running game.

signal issues_changed(errors: int, warnings: int)


func set_capture(_capture: Object) -> void:
	pass


func set_log_limit(_limit: int) -> void:
	pass


func get_performance_report() -> Dictionary:
	return {}


func get_world_report() -> Dictionary:
	return {}


func _ready() -> void:
	var label := Label.new()
	label.text = "Live logs from the running game are a Full-edition feature.\nSavestead Lite keeps local saves, the Save Inspector and Project Check."
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(label)


func adopt_into(host: TabContainer) -> Control:
	if host == null:
		return null
	var page := MarginContainer.new()
	page.name = "Logs"
	var label := Label.new()
	label.text = "Live logs from the running game are a Full-edition feature.\nSavestead Lite keeps local saves, the Save Inspector and Project Check."
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(label)
	host.add_child(page)
	host.set_tab_title(host.get_tab_idx_from_control(page), "Logs")
	return null


func show_page_controls(_page: String) -> void:
	pass


func refresh_views() -> void:
	issues_changed.emit(0, 0)


func _request_snapshot() -> void:
	pass
