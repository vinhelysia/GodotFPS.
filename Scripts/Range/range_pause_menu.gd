extends CogitoPauseMenu
## The practice scene must never save/load a campaign kit or delete temporary saves.


func open_pause_menu() -> void:
	super.open_pause_menu()
	save_button.disabled = true
	load_button.disabled = true
	label_active_slot.text = "PRACTICE — HOME TO RESET"
	label_active_slot.show()
	$Content/GameMenu/VBoxContainer/BackToMenuButton.text = "Reset range"


func load_current_slot_data() -> bool:
	return false


func _on_save_button_pressed() -> void:
	pass


func _on_load_button_pressed() -> void:
	pass


func _on_back_to_menu_button_pressed() -> void:
	get_tree().paused = false
	get_tree().reload_current_scene()


func _on_quit_button_pressed() -> void:
	get_tree().quit()
