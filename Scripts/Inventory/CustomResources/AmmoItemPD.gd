extends InventoryItemPD
class_name AmmoItemPD

@export_group("Ammo settings")
## The amount one item addes to the target item charge. For bullets this should be 1.
@export var reload_amount : int = 1
## Caliber family identifier (e.g. "7.62x39mm"). When empty, `name` is used as the caliber.
@export var caliber : String = ""
## Damage multiplier applied when this specific cartridge is fired from the chamber.
@export var damage_multiplier : float = 1.0
## Muzzle velocity multiplier applied when this specific cartridge is fired from the chamber.
@export var velocity_multiplier : float = 1.0
## Armor penetration rating for this cartridge variant.
@export var penetration_power : float = 20.0
## Recoil multiplier applied when this specific cartridge is fired.
@export var recoil_multiplier : float = 1.0
## Number of pellets fired per cartridge (> 1 for buckshot/multi-projectile loads).
@export var pellet_count : int = 1
## Spread cone half-angle in degrees for this cartridge (0.0 uses the weapon default).
@export var spread_deg : float = 0.0


func get_effective_caliber() -> String:
	var cleaned := caliber.strip_edges()
	return cleaned if not cleaned.is_empty() else name.strip_edges()


func matches_caliber(expected_caliber_or_name: String) -> bool:
	var expected := expected_caliber_or_name.strip_edges()
	if expected.is_empty():
		return false
	return name.strip_edges() == expected or get_effective_caliber() == expected


# Using method to enable other scripts to check if this is an ammo item. Used in cogito_inventory.gd.
func is_ammo_item():
	pass

func use(target) -> bool:
	# Target should always be player? Null check to override using the CogitoSceneManager, which stores a reference to current player node
	if target == null or target.is_in_group("external_inventory"):
		CogitoGlobals.debug_log(true, "AmmoItemPD", "Bad target pass. Setting target to" + str(CogitoSceneManager._current_player_node) )
		target = CogitoSceneManager._current_player_node
		
	if hint_text_on_use != "":
		target.player_interaction_component.send_hint(hint_icon_on_use,hint_text_on_use)
	return true
