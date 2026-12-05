extends CogitoObject
class_name HideoutIntelFence
## Interactive Hideout Intelligence Fence & Coin Exchange station.
## Cashes in extracted Encrypted Raid Intel Drives (+120 credits each) and loose Cogito_Coins stacks
## directly into the player's persistent CogitoCurrency ("credits") wallet.

@export var intel_payout_credits: int = 120
@export var currency_name: String = "credits"
@export var payout_sound: AudioStream


func _ready() -> void:
	add_to_group("interactable")
	interaction_nodes = find_children("", "InteractionComponent", true)
	for ic in interaction_nodes:
		if ic.has_signal("was_interacted_with") and not ic.was_interacted_with.is_connected(_on_interacted):
			ic.was_interacted_with.connect(_on_interacted)


func _on_interacted(_interaction_text: String, _input_map_action: String) -> void:
	var player := CogitoSceneManager._current_player_node as CogitoPlayer
	if player == null:
		return
	var pic := player.player_interaction_component as PlayerInteractionComponent
	var result := cash_in_for_player(player)
	var earned: int = int(result.get("credits_added", 0))
	var intel_cnt: int = int(result.get("intel_sold", 0))
	var coins_cnt: int = int(result.get("coins_deposited", 0))
	if pic != null:
		if earned > 0:
			pic.send_hint(null, "Intel Fence: +%d credits (%d Intel, %d Coins)" % [earned, intel_cnt, coins_cnt])
		else:
			pic.send_hint(null, "Intel Fence: No Encrypted Raid Intel or Coins in pockets/backpack")


func cash_in_for_player(player: CogitoPlayer) -> Dictionary:
	var out := {"credits_added": 0, "intel_sold": 0, "coins_deposited": 0}
	if player == null:
		return out

	var wallet: CogitoCurrency = null
	for child in player.find_children("", "CogitoCurrency", false):
		if child.currency_name == currency_name:
			wallet = child as CogitoCurrency
			break
	if wallet == null:
		return out

	var grids: Array[CogitoInventory] = []
	if player.inventory_data is CogitoInventory:
		grids.append(player.inventory_data as CogitoInventory)
	if player.equipment != null and player.equipment.has_method("get_equipped"):
		var bag_slot: InventorySlotPD = player.equipment.get_equipped(&"backpack")
		if bag_slot != null and bag_slot.contents is CogitoInventory:
			grids.append(bag_slot.contents as CogitoInventory)

	var total_credits := 0
	var total_intel := 0
	var total_coins := 0

	for inv in grids:
		var seen_slots: Dictionary = {}
		var changed := false
		for i in inv.inventory_slots.size():
			var slot: InventorySlotPD = inv.inventory_slots[i]
			if slot == null or slot.inventory_item == null or slot.quantity <= 0:
				continue
			var sid := slot.get_instance_id()
			if seen_slots.has(sid):
				# Multi-cell grid items alias the same InventorySlotPD across occupied cells
				inv.inventory_slots[i] = null
				continue
			var item := slot.inventory_item
			if item.name == "Encrypted Raid Intel Drive":
				seen_slots[sid] = true
				total_intel += slot.quantity
				total_credits += slot.quantity * intel_payout_credits
				inv.inventory_slots[i] = null
				changed = true
			elif item is CurrencyItemPD and (item as CurrencyItemPD).currency_name == currency_name:
				seen_slots[sid] = true
				var per_coin := maxi(1, int(round((item as CurrencyItemPD).currency_change_amount)))
				total_coins += slot.quantity
				total_credits += slot.quantity * per_coin
				inv.inventory_slots[i] = null
				changed = true
		if changed:
			inv.first_slot = inv.inventory_slots[0] if inv.inventory_slots.size() > 0 else null
			inv.inventory_updated.emit(inv)

	if total_credits > 0:
		var cur_max := float(wallet.value_max)
		if wallet.value_current + float(total_credits) > cur_max:
			wallet.value_max = wallet.value_current + float(total_credits) + 5000.0
		wallet.add(float(total_credits))
		var asp := get_node_or_null("AudioStreamPlayer3D") as AudioStreamPlayer3D
		if asp != null and payout_sound != null:
			asp.stream = payout_sound
			asp.play()

	out["credits_added"] = total_credits
	out["intel_sold"] = total_intel
	out["coins_deposited"] = total_coins
	return out
