class_name SaveCloudBackend
extends Node
## Savestead Lite stub: cloud backends are a Full-edition feature.
## This file contains no sync, upload or download implementation;
## every entry point refuses. Upgrade to Savestead Full for cloud sync.

var cloud_available := false


func _init(_logger = null) -> void:
	push_error("Savestead Lite: cloud backends are a Full-edition feature.")


func sync_file(_path: String) -> Error:
	push_error("Savestead Lite: cloud sync is a Full-edition feature.")
	return ERR_UNAUTHORIZED
