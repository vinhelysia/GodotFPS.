@tool
extends EditorPlugin


func _enter_tree():
	if not ProjectSettings.has_setting("autoload/InputHelper"):
		add_autoload_singleton("InputHelper", "res://addons/input_helper/input_helper.gd")

	# Configure settings
	InputHelperSettings.prepare()


func _exit_tree():
	# The project owns this runtime singleton, including editor-free test runs.
	pass
