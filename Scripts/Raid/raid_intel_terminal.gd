extends StaticBody3D
class_name RaidIntelTerminal
## Ruggedized field reconnaissance terminal with HoldInteraction download that awards an extractable
## encrypted drive + bonus coins into the player's inventory and updates RaidTacticalHud.

signal object_state_updated(interaction_text: String)
signal intel_downloaded(terminal_id: StringName)

@export var display_name: String = "Field Intel Terminal"
@export var prompt_pos_mode: int = 0
@export var prompt_marker: Marker3D
@export var terminal_id: StringName = &"command_comms"
@export var reward_intel_item: InventoryItemPD
@export var reward_coins_item: InventoryItemPD
@export_range(0, 100, 5) var reward_coins_qty: int = 25
@export var screen_standby: Node3D
@export var screen_complete: Node3D
@export var complete_sound: AudioStream

var is_downloaded: bool = false
var interaction_text: String = "Download Encrypted Intel"
var interaction_nodes: Array[Node] = []
var cogito_properties: CogitoProperties = null


func _ready() -> void:
	add_to_group("interactable")
	interaction_nodes = find_children("", "InteractionComponent", true)
	_refresh_screens()
	object_state_updated.emit(interaction_text)


func interact(interactor: PlayerInteractionComponent) -> void:
	var player: CogitoPlayer = interactor.player if interactor != null else null
	download_for_player(player, interactor)


func download_for_player(player: CogitoPlayer, interactor: PlayerInteractionComponent = null) -> bool:
	if is_downloaded:
		if interactor != null:
			interactor.send_hint(null, "Intel drive already extracted from this terminal.")
		return false

	is_downloaded = true
	interaction_text = "Intel Downloaded"
	for ic in interaction_nodes:
		if "is_disabled" in ic:
			ic.is_disabled = true
	_refresh_screens()
	object_state_updated.emit(interaction_text)

	var asp := get_node_or_null("AudioStreamPlayer3D") as AudioStreamPlayer3D
	if asp != null and complete_sound != null:
		asp.stream = complete_sound
		asp.play()

	if player != null:
		_grant_reward(player, reward_intel_item, 1)
		if reward_coins_qty > 0:
			_grant_reward(player, reward_coins_item, reward_coins_qty)

	if interactor != null:
		interactor.send_hint(reward_intel_item.icon if reward_intel_item != null else null, "Encrypted Intel Downloaded (+%d Coins)" % reward_coins_qty)
		interactor._rebuild_interaction_prompts()

	intel_downloaded.emit(terminal_id)
	return true


func _grant_reward(player: CogitoPlayer, item: InventoryItemPD, qty: int) -> void:
	if item == null or qty <= 0:
		return
	var slot := InventorySlotPD.new()
	slot.resource_local_to_scene = true
	slot.inventory_item = item if item.is_stackable else (item.duplicate(true) as InventoryItemPD)
	slot.quantity = mini(qty, item.stack_size) if (item.is_stackable and item.stack_size > 0) else 1

	var backpack: CogitoInventory = player.equipment.get_backpack_contents() if player.equipment != null else null
	for inv: CogitoInventory in [player.inventory_data, backpack]:
		if inv != null and inv.pick_up_slot_data(slot):
			return


func _refresh_screens() -> void:
	if is_instance_valid(screen_standby):
		screen_standby.visible = not is_downloaded
	if is_instance_valid(screen_complete):
		screen_complete.visible = is_downloaded
