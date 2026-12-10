extends Node

var discovered_lore: Array[String] = []

func add_entry(entry_id: String) -> void:
    if entry_id not in discovered_lore:
        discovered_lore.append(entry_id)
