@tool
extends EditorPlugin

var resource_parser: EditorTranslationParserPlugin

func _enter_tree() -> void:
	resource_parser = preload("res://Scripts/Localization/loc_resource_parser.gd").new()
	add_translation_parser_plugin(resource_parser)

func _exit_tree() -> void:
	remove_translation_parser_plugin(resource_parser)
