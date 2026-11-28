extends Node3D
## Headless regression suite for EquipmentRules.cs and CogitoQuickslots.cs (Ticket 06c).

const AK_PATH := "res://Scene/Weapons/Firearms/AR/AK47/Ak-47_Wieldable.tres"
const HOLSTER_PISTOL_PATH := "res://Scene/Weapons/Firearms/Pistol/USP/usp_w.tres"
const BODY_ARMOR_PATH := "res://Scene/Items/Gear/body_armor_placeholder.tres"
const HELMET_PATH := "res://Scene/Items/Gear/helmet_placeholder.tres"
const BACKPACK_PATH := "res://Scene/Items/Gear/Backpack_Field.tres"
const RED_DOT_PATH := "res://Scene/Items/Attachments/red_dot_item.tres"
const AK_MAG_PATH := "res://Scene/Items/Attachments/ak_mag_30.tres"
const PLAYER_SCENE_PATH := "res://Scene/Player/cogito_player.tscn"

var _checks: int = 0
var _failures: Array[String] = []
var _changed_slots: Array[StringName] = []
var _inventory_updates: int = 0


func _ready() -> void:
	_check_script_ownership()
	_check_cogito_equipment_rules()
	_check_attachment_equipment_rules()
	await _check_live_quickslots_and_pocket_use()

	var result := {
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
	}
	print("Equipment/quickslots check: %s" % JSON.stringify(result))
	get_tree().quit(0 if _failures.is_empty() else 1)


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(label)
		push_error("Equipment/quickslots check failed: " + label)


func _slot(item_path: String, quantity: int = 1) -> InventorySlotPD:
	var slot := InventorySlotPD.new()
	slot.inventory_item = InventorySlotPD.clone_item_for_snapshot(load(item_path) as InventoryItemPD)
	slot.quantity = quantity
	return slot


func _on_changed_slot(slot_id: StringName) -> void:
	_changed_slots.append(slot_id)


func _on_inventory_updated(_inv: CogitoInventory) -> void:
	_inventory_updates += 1


func _check_script_ownership() -> void:
	var rules: RefCounted = CogitoEquipment._get_equipment_rules()
	var rules_script: Script = rules.get_script() as Script if rules != null else null
	_check(rules_script != null and rules_script.resource_path == "res://Scripts/Inventory/EquipmentRules.cs",
		"CogitoEquipment delegates to EquipmentRules.cs")


func _check_cogito_equipment_rules() -> void:
	var equip := CogitoEquipment.new()
	_changed_slots.clear()
	equip.changed_slot.connect(_on_changed_slot)

	var ak := _slot(AK_PATH)
	var ak2 := _slot(AK_PATH)
	var pistol := _slot(HOLSTER_PISTOL_PATH)
	var armor := _slot(BODY_ARMOR_PATH)
	var helmet := _slot(HELMET_PATH)
	var bag := _slot(BACKPACK_PATH)

	_check(equip.equip(&"primary_1", ak) == null and ak.origin_index == -10, "primary_1 sets origin -10")
	_check(equip.equip(&"primary_2", ak2) == null and ak2.origin_index == -11, "primary_2 sets origin -11")
	_check(equip.equip(&"holster", pistol) == null and pistol.origin_index == -12, "holster sets origin -12")
	_check(equip.equip(&"body_armor", armor) == null and armor.origin_index == -1, "gear equip sets origin -1")
	_check(not equip.can_equip(&"helmet", armor), "Incompatible armor rejected for helmet slot")
	_check(equip.equip(&"helmet", armor) == armor and equip.get_equipped(&"helmet") == null,
		"Incompatible equip returns slot unchanged and leaves helmet empty")

	# Wielded item blocks replacement in equip slot.
	ak.inventory_item.is_being_wielded = true
	_check(not equip.can_equip(&"primary_1", _slot(AK_PATH)), "Wielded item blocks slot replacement")
	ak.inventory_item.is_being_wielded = false

	# Ambiguous container (quantity != 1) rejected for backpack.
	var ambiguous_bag := _slot(BACKPACK_PATH, 2)
	_check(not equip.can_equip(&"backpack", ambiguous_bag), "Ambiguous container quantity != 1 rejected")

	_check(equip.equip(&"backpack", bag) == null and bag.contents != null, "Equipping backpack ensures contents grid")
	var host := Node.new()
	add_child(host)
	var contents: CogitoInventory = equip.get_backpack_contents(host)
	_check(contents != null and contents == bag.contents and contents.owner == host,
		"get_backpack_contents binds bag contents to passed host")

	_check(equip.unequip(&"primary_1") == ak and ak.origin_index == -1 and equip.get_equipped(&"primary_1") == null,
		"unequip clears slot and resets origin_index to -1")
	_check(_changed_slots.has(&"primary_1") and _changed_slots.has(&"backpack"),
		"equip and unequip emit changed_slot signals")
	_check(equip.can_equip(&"helmet", helmet), "Valid helmet accepted")
	host.queue_free()


func _check_attachment_equipment_rules() -> void:
	var pockets := CogitoInventory.new()
	pockets.grid = true
	pockets.inventory_size = Vector2i(4, 2)
	pockets.inventory_slots.resize(8)
	var weapon := InventorySlotPD.clone_wieldable_item(load(AK_PATH) as WieldableItemPD)
	var att_equip := AttachmentEquipment.new()
	att_equip.bind(weapon, pockets)

	var optic_slot := _slot(RED_DOT_PATH)
	var mag_slot := _slot(AK_MAG_PATH)
	var optic_addr: StringName = att_equip.compatible_address(optic_slot.inventory_item as AttachmentItemPD)
	var mag_addr: StringName = att_equip.compatible_address(mag_slot.inventory_item as AttachmentItemPD)
	_check(optic_addr == &"optic", "Red dot maps to optic slot")
	_check(mag_addr == &"magazine", "AK mag maps to magazine slot")
	_check(att_equip.can_equip(optic_addr, optic_slot), "Compatible optic can attach")
	_check(not att_equip.can_equip(&"muzzle", optic_slot), "Optic rejected for muzzle slot")

	_changed_slots.clear()
	_inventory_updates = 0
	att_equip.changed_slot.connect(_on_changed_slot)
	pockets.inventory_updated.connect(_on_inventory_updated)

	_check(att_equip.equip(optic_addr, optic_slot) == null and att_equip.get_equipped(optic_addr) != null,
		"AttachmentEquipment.equip installs optic and refreshes wrapped view")
	_check(_changed_slots.has(optic_addr) and _inventory_updates == 1,
		"Attachment equip emits changed_slot and mirrored inventory_updated")

	weapon.is_being_wielded = true
	_check(not att_equip.can_equip(mag_addr, mag_slot), "Wielded weapon blocks modding")
	_check(att_equip.unequip(optic_addr) == null, "Wielded weapon blocks detach")
	weapon.is_being_wielded = false

	var detached := att_equip.unequip(optic_addr)
	_check(detached != null and detached.inventory_item == optic_slot.inventory_item and att_equip.get_equipped(optic_addr) == null,
		"AttachmentEquipment.unequip detaches optic cleanly")


func _check_live_quickslots_and_pocket_use() -> void:
	var player := load(PLAYER_SCENE_PATH).instantiate() as CogitoPlayer
	add_child(player)
	await get_tree().process_frame
	await get_tree().process_frame

	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	var quickslots := hud.inventory_interface.quick_slots as CogitoQuickslots
	var qs_script: Script = quickslots.get_script() as Script if quickslots != null else null
	_check(qs_script != null and qs_script.resource_path == "res://Scripts/Inventory/CogitoQuickslots.cs",
		"Player_HUD QuickSlots uses CogitoQuickslots.cs")
	_check(quickslots.quickslot_containers.size() == 4, "QuickSlots binds all 4 container nodes")

	var pistol_slot := _slot(HOLSTER_PISTOL_PATH)
	player.equipment.equip(&"holster", pistol_slot)
	_check(player.inventory_data.assigned_quickslots[2] == pistol_slot
		and quickslots.quickslot_containers[2].inventory_slot_reference == pistol_slot,
		"Equipping holster auto-binds quickslot 3 in data and HUD")

	var wrong_bind := _slot(AK_PATH)
	wrong_bind.origin_index = -10
	quickslots.bind_to_quickslot(wrong_bind, quickslots.quickslot_containers[2])
	_check(player.inventory_data.assigned_quickslots[2] == pistol_slot,
		"bind_to_quickslot rejects mismatched origin_index")

	quickslots.update_inventory_status(true)
	_check(quickslots.inventory_is_open and not quickslots.is_processing_unhandled_input()
		and quickslots.quickslot_containers[0].focus_mode == Control.FOCUS_ALL,
		"update_inventory_status(true) disables unhandled input and enables quickslot focus")
	quickslots.update_inventory_status(false)
	_check(not quickslots.inventory_is_open and quickslots.is_processing_unhandled_input()
		and quickslots.quickslot_containers[0].focus_mode == Control.FOCUS_NONE,
		"update_inventory_status(false) re-enables unhandled input and clears focus")

	# Direct _unhandled_input() invocation (used by firearm range checks) equips pistol from quickslot 3.
	var holster_ev := InputEventAction.new()
	holster_ev.action = &"quickslot_3"
	holster_ev.pressed = false
	quickslots._unhandled_input(holster_ev)
	await get_tree().process_frame
	_check(player.player_interaction_component.equipped_wieldable_item == pistol_slot.inventory_item,
		"Direct _unhandled_input(quickslot_3) uses PocketInventory.use_slot_data(-12) to wield pistol")

	player.equipment.unequip(&"holster")
	_check(player.inventory_data.assigned_quickslots[2] == null
		and quickslots.quickslot_containers[2].inventory_slot_reference == null,
		"Unequipping holster clears quickslot 3 binding")

	player.queue_free()
