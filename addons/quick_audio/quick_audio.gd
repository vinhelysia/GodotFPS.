@tool
extends EditorPlugin

func _enter_tree():
  if not ProjectSettings.has_setting("autoload/Audio"):
    add_autoload_singleton("Audio", "res://addons/quick_audio/Audio.gd")

func _exit_tree():
  # Keep the project-owned runtime singleton when the editor plugin unloads.
  pass
