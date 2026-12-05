extends InteractionComponent
class_name KeycardUnlockInteraction
## Unlocks a locked CogitoDoor when the player carries a matching KeyItemPD in pockets or backpack.

signal keycard_accepted

@export var door: CogitoDoor
@export var required_keycard: KeyItemPD
@export var lamp_locked: Node3D
@export var lamp_unlocked: Node3D
@export var swipe_sound: AudioStream
@export var denied_hint: String = "Access Denied — Command Vault Keycard Required"


func _ready() -> void:
	if door == null:
		door = get_parent() as CogitoDoor
	_refresh_lamps()


func set_disabled(_player: CogitoPlayer) -> bool:
	return is_disabled or not is_instance_valid(door) or not door.is_locked


func has_keycard(player: CogitoPlayer) -> bool:
	if player == null or required_keycard == null:
		return false
	var backpack: CogitoInventory = player.equipment.get_backpack_contents() if player.equipment != null else null
	for inv: CogitoInventory in [player.inventory_data, backpack]:
		if inv == null:
			continue
		for slot in inv.inventory_slots:
			if slot != null and slot.inventory_item == required_keycard and slot.quantity > 0:
				return true
	return false


func interact(interactor: PlayerInteractionComponent) -> void:
	if interactor == null or interactor.player == null:
		return
	var player := interactor.player
	if set_disabled(player) or player.is_showing_ui or player.is_movement_paused or player.is_dead:
		return
	if unlock_with_player(player, interactor):
		was_interacted_with.emit(interaction_text, input_map_action)


func unlock_with_player(player: CogitoPlayer, interactor: PlayerInteractionComponent = null) -> bool:
	if not is_instance_valid(door) or not door.is_locked:
		return false
	if not has_keycard(player):
		if interactor != null:
			interactor.send_hint(null, denied_hint)
		return false

	door.player_interaction_component = interactor
	door.key = required_keycard
	door.unlock_door(true)
	_refresh_lamps()

	if swipe_sound != null:
		var sfx := Audio.play_sound_3d(swipe_sound)
		if sfx != null:
			sfx.global_position = door.global_position

	if interactor != null:
		interactor.send_hint(required_keycard.icon, "Keycard Accepted — " + door.display_name + " Unlocked")
		interactor._rebuild_interaction_prompts()

	keycard_accepted.emit()
	return true


func _refresh_lamps() -> void:
	var locked_state := is_instance_valid(door) and door.is_locked
	if is_instance_valid(lamp_locked):
		lamp_locked.visible = locked_state
	if is_instance_valid(lamp_unlocked):
		lamp_unlocked.visible = not locked_state
