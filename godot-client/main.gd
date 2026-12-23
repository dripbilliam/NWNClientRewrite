extends Node

# Public starts enter native_session_world.gd through the ticketed launcher.
func _ready() -> void:
	push_error("Start NWNAnalog with godot-client/join-native.ps1. Opening the project directly cannot start an Alloy session.")
	get_tree().quit(2)
