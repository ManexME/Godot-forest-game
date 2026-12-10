extends Node

signal scene_changed

var flags: Dictionary = {}

func set_flag(key: String, value = true) -> void:
	flags[key] = value

func get_flag(key: String, default_value = false):
	return flags.get(key, default_value)

func change_scene_with_fade(scene_path: String) -> void:
	get_tree().change_scene_to_file(scene_path)
