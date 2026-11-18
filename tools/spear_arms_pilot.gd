extends "res://Scene/Weapons/Firearms/AR/MCX-SPEAR/spear.gd"


func interrupt_reload() -> void:
	super.interrupt_reload()
	$FirstPersonArms.reset_grips()


func unequip() -> void:
	super.unequip()
	$FirstPersonArms.reset_grips()
