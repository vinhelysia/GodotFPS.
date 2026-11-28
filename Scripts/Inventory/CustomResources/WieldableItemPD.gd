extends InventoryItemPD
class_name WieldableItemPD

# Signal that gets sent when the wiedlable charge changes. Currently used to update Slot UI
signal charge_changed()

enum WeaponSlot { PRIMARY, HOLSTER, MELEE }
@export var weapon_slot: WeaponSlot = WeaponSlot.PRIMARY

@export_group("Wieldable settings")
@export var wieldable_scene : PackedScene
## Icon that is displayed on the HUD when item is wielded. If NULL, the item icon will be used instead.
@export var wieldable_data_icon : Texture2D
## Square (1:1) icon used in the quickslot bar. If NULL, falls back to the default item icon.
@export var quickslot_icon : Texture2D
@export var wieldable_crosshair : Texture2D
## Check this if your wieldable doesn't use reload (for example melee weapons)
@export var no_reload : bool = false
## Message to display when wieldable is empty (no ammo in clip/no charge). Leave empty if you don't want to show any message.
@export var hint_on_empty: String
## The maximum charge of the item (this equals fully charged battery in a flashlight or magazine size in guns)
@export var charge_max : float
## Name of the item this item uses as Ammo. Needs to match exactly.
@export var ammo_item_name : String
## Current charge of item (aka how much is in the magazine).
@export var charge_current : float
## Used for weapons
@export var wieldable_range : float
## Used for weapons
@export var wieldable_damage : float
## Third-person model for whoever is holding this weapon — NPCs today. Distinct
## from wieldable_scene (the first-person rig, hidden until equipped) and from
## drop_scene (the pickup RigidBody3D, which carries collision + interaction and
## must never be parented to a character). Null = holder shows no weapon.
@export var world_model : PackedScene
@export var firearm_mechanical_state : Dictionary = {}
## Per-instance weapon attachments: int(AttachmentItemPD.AttachmentSlot) -> item resource path (String).
@export var attachments : Dictionary = {}
## Empty preserves legacy flat attachments. Pilot definitions are project design.
@export var part_slots: Array[PartSlotPD] = []
const PARTS_VERSION: int = 1
const MAX_PART_DEPTH: int = 4
const MAX_PART_COUNT: int = 32

var wieldable_data_text : String

func use(target) -> bool:
	if target.is_in_group("external_inventory"):
		CogitoGlobals.debug_log(true,"WieldableItemPD.gd", "Can't use wieldable that is not in your inventory." )
		return false
		
	# Target should always be player? Null check to override using the CogitoSceneManager, which stores a reference to current player node
	if target == null:
		CogitoGlobals.debug_log(true,"WieldableItemPD.gd", "Bad target pass. Setting target to " + CogitoSceneManager._current_player_node.name )
		target = CogitoSceneManager._current_player_node

		
	player_interaction_component = target.player_interaction_component
	if player_interaction_component.is_consumable_action_active():
		return false
	if player_interaction_component.carried_object != null:
		player_interaction_component.send_hint(null,"Can't equip item while carrying.")
		return false
	if is_being_wielded:
		CogitoGlobals.debug_log(true,"WieldableItemPD.gd", player_interaction_component.name + " is putting away wieldable " + name )
		put_away()
		return true
	else:
		CogitoGlobals.debug_log(true,"WieldableItemPD.gd", player_interaction_component.name + " is taking out wieldable " + name )
		take_out()
		return true


# Functions for WIELDABLES
func take_out():
	if player_interaction_component.is_changing_wieldables or player_interaction_component.is_consumable_action_active():
		return
	
	is_being_wielded = true
	update_wieldable_data(player_interaction_component)
	player_interaction_component.change_wieldable_to(self)


func put_away():
	if player_interaction_component.is_changing_wieldables or player_interaction_component.is_consumable_action_active():
		return
	
	is_being_wielded = false
	update_wieldable_data(player_interaction_component)
	player_interaction_component.change_wieldable_to(null)


func update_wieldable_data(_player_interaction_component : PlayerInteractionComponent):
	if _player_interaction_component: #Only update if something get's passed
		if is_being_wielded:
			if !no_reload:
				_player_interaction_component.updated_wieldable_data.emit(self,get_item_amount_in_inventory(ammo_item_name),get_ammo_item(ammo_item_name))
			else:
				_player_interaction_component.updated_wieldable_data.emit(self,0,null)
		else:
			_player_interaction_component.updated_wieldable_data.emit(null, 0, null)


func subtract(amount):
	charge_current -= amount
	if charge_current < 0:
		charge_current = 0

	_sync_wielded_weapon()
	if is_being_wielded:
		update_wieldable_data(player_interaction_component)

	charge_changed.emit()


## For a firearm, charge_current is only a mirror of firearm_mechanical_state —
## but add()/subtract() (charging loose rounds into a gun from the inventory, or
## picking ammo up while wielding it) mutate it on its own. If the weapon is in
## hand, its live mechanics must re-read the item right now: otherwise the next
## shot commits the stale round count straight back over what was just loaded.
## Loose loading also reconciles holstered state before a magazine can be detached.
func _sync_wielded_weapon() -> void:
	if not is_being_wielded or player_interaction_component == null:
		return
	var weapon_node = player_interaction_component.equipped_wieldable_node
	if weapon_node != null and weapon_node.has_method("sync_mechanics_from_item"):
		weapon_node.sync_mechanics_from_item()

func send_empty_hint():
	if hint_on_empty:
		player_interaction_component.send_hint(null, tr(name) + ": "+ tr(hint_on_empty) )


func add(amount):
	charge_current += amount
	var cap := get_effective_charge_max()
	if charge_current > cap:
		charge_current = cap

	_sync_stored_firearm_charge()
	_sync_wielded_weapon()
	if is_being_wielded:
		update_wieldable_data(player_interaction_component)
	charge_changed.emit()


## Use the existing re-equip rule only when a stored firearm's total was changed.
## Coherent chamber/bolt state is left alone; live firearms use their own configuration.
func _sync_stored_firearm_charge() -> void:
	if is_being_wielded and player_interaction_component != null:
		return
	if not has_firearm_mechanical_state():
		return
	var state := get_firearm_mechanical_state()
	var total := int(charge_current)
	var saved_total := int(state.get("magazine_rounds", 0)) + int(state.get("chamber_rounds", 0))
	if saved_total == total:
		return
	var chamber := mini(total, chamber_capacity())
	state["chamber_rounds"] = chamber
	state["magazine_rounds"] = total - chamber
	if state.has("magazine_stack") and state["magazine_stack"] is Array:
		var stack_helper := RustCartridgeStack.new()
		var mag := get_magazine()
		var cap := mag.magazine_capacity if mag != null else maxi(total - chamber, 0)
		stack_helper.configure(cap)
		stack_helper.from_array(state["magazine_stack"], cap)
		stack_helper.sync_to_count(total - chamber, _get_default_ammo_path())
		state["magazine_stack"] = stack_helper.to_array()
	if total > 0:
		state["bolt_locked_open"] = false
	set_firearm_mechanical_state(state)


func has_firearm_mechanical_state() -> bool:
	return int(firearm_mechanical_state.get("version", 0)) == FirearmMechanicalState.SAVE_VERSION


func get_firearm_mechanical_state() -> Dictionary:
	return firearm_mechanical_state.duplicate(true)


func set_firearm_mechanical_state(state: Dictionary) -> void:
	if state.is_empty():
		clear_firearm_mechanical_state()
		return
	firearm_mechanical_state = state.duplicate(true)


func clear_firearm_mechanical_state() -> void:
	firearm_mechanical_state = {}


# Functions for ATTACHMENTS (mirror of the mechanical-state accessors above)
func get_attachments() -> Dictionary:
	if not part_slots.is_empty():
		return _serialize_parts()
	return attachments.duplicate(true)


## Safe project AttachmentItemPD resources are accepted, including legacy content roots.
func _is_allowed_attachment_path(path: String) -> bool:
	var cleaned := path.strip_edges()
	if cleaned.is_empty() or not cleaned.begins_with("res://") or cleaned.contains(".."):
		return false
	var simplified := cleaned.simplify_path()
	if not simplified.begins_with("res://"):
		return false
	if not (simplified.ends_with(".tres") or simplified.ends_with(".res")):
		return false
	if not ResourceLoader.exists(simplified):
		return false
	var attachment_resource = load(simplified)
	if not (attachment_resource is AttachmentItemPD):
		return false
	# The guards above already established a safe res:// path and resource type.
	return true


var _attachment_cache: Dictionary = {}
var _parts_invalid: bool = false


func set_attachments(new_attachments: Dictionary) -> void:
	if not part_slots.is_empty():
		_validate_and_restore_parts(new_attachments)
		return
	if new_attachments.has("version"):
		return
	_attachment_cache.clear()
	# Restrict restored paths to project res:// AttachmentItemPD resources.
	var cleaned: Dictionary = {}
	for slot in new_attachments.keys():
		var path := str(new_attachments[slot]).strip_edges()
		if path.is_empty():
			continue
		if not _is_allowed_attachment_path(path):
			push_warning("WieldableItemPD: rejected attachment path: " + path)
			continue
		cleaned[slot] = path.simplify_path()
	attachments = cleaned


func get_attachment_item(slot: int) -> AttachmentItemPD:
	if not part_slots.is_empty():
		if slot == AttachmentItemPD.AttachmentSlot.OPTIC:
			for item in get_attached_items():
				if item.attachment_slot == slot:
					return item
		return _get_or_prepare_root_part(slot)
	if _attachment_cache.has(slot):
		return _attachment_cache[slot]
	var path: String = str(attachments.get(slot, ""))
	if path.is_empty() or not _is_allowed_attachment_path(path):
		return null
	var item := load(path) as AttachmentItemPD
	if item:
		_attachment_cache[slot] = item
	return item


func get_attached_items() -> Array[AttachmentItemPD]:
	var items: Array[AttachmentItemPD] = []
	if not part_slots.is_empty():
		_collect_parts(attachments, items, {})
		return items
	for slot in attachments.keys():
		var item := get_attachment_item(int(slot))
		if item != null:
			items.append(item)
	return items


## Product of the given multiplier property across all attached items.
func attachment_multiplier(prop: StringName) -> float:
	var result := 1.0
	for item in get_attached_items():
		result *= float(item.get(prop))
	return result


## EFT sums recoil deltas. Existing attachment resources store each delta as 1 + delta.
func get_recoil_multiplier() -> float:
	var multipliers := PackedFloat32Array()
	for item in get_attached_items():
		multipliers.append(item.recoil_multiplier)
	var solver := RustEftRecoilSolver.new()
	if solver != null:
		return solver.aggregate_recoil_multiplier(multipliers)
	var recoil_delta := 0.0
	for m in multipliers:
		recoil_delta += m - 1.0
	return 1.0 + recoil_delta


func get_attachment_velocity_percent() -> float:
	var velocity_percent := 0.0
	for item in get_attached_items():
		velocity_percent += item.velocity_modifier_percent
	return velocity_percent


func get_effective_damage() -> float:
	return wieldable_damage * attachment_multiplier(&"damage_multiplier")


func get_effective_range() -> float:
	return wieldable_range * attachment_multiplier(&"range_multiplier")


## Removes whatever is in `slot` and hands it back. THE single exit for every
## attachment: the modding panel, the X hotkey and an attach-over-a-swap all
## route here, so the magazine rule lives in one place.
##
## Rounds live in the magazine. A magazine therefore comes back as a per-instance
## copy carrying the rounds the weapon was feeding, and the weapon is left empty
## — no spilling loose rounds into the pockets, and nothing to clamp away when a
## smaller magazine takes its place.
func _take_attachment(slot: int) -> AttachmentItemPD:
	var item := _get_or_prepare_root_part(slot) if not part_slots.is_empty() else get_attachment_item(slot)
	if item != null and not part_slots.is_empty():
		item.installed_owner = null
	attachments.erase(slot)
	_attachment_cache.erase(slot)
	if item == null or slot != AttachmentItemPD.AttachmentSlot.MAGAZINE:
		return item
	var magazine := item.duplicate_instance()
	var current_rounds := get_magazine_rounds()
	var current_stack := get_magazine_cartridge_stack()
	if not current_stack.is_empty():
		magazine.set_cartridge_stack(current_stack)
	else:
		magazine.cartridge_stack = []
	magazine.loaded_rounds = current_rounds
	set_magazine_rounds(0)
	return magazine


func _get_default_ammo_path() -> String:
	var mag := get_magazine()
	if mag != null and mag.magazine_ammo_item != null and not mag.magazine_ammo_item.resource_path.is_empty():
		return mag.magazine_ammo_item.resource_path
	return "res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres"


func _apply_attached_magazine_contents(attachment: AttachmentItemPD) -> void:
	if attachment == null or attachment.attachment_slot != AttachmentItemPD.AttachmentSlot.MAGAZINE:
		return
	if attachment.loaded_rounds < 0 and attachment.cartridge_stack.is_empty():
		return
	var rounds := mini(maxi(attachment.loaded_rounds, 0), attachment.magazine_capacity)
	var mag_stack := attachment.get_cartridge_stack()
	if not mag_stack.is_empty() or has_firearm_mechanical_state():
		var state := get_firearm_mechanical_state()
		var chamber := int(state.get("chamber_rounds", mini(int(charge_current), chamber_capacity())))
		if state.is_empty():
			var chambers_arr: Array = []
			var def_ammo := attachment.get_default_ammo_path()
			if def_ammo.is_empty():
				def_ammo = _get_default_ammo_path()
			for _i in chamber:
				if not def_ammo.is_empty():
					chambers_arr.append(def_ammo)
			state = {
				"version": FirearmMechanicalState.SAVE_VERSION,
				"f2_version": 2,
				"magazine_rounds": rounds,
				"chamber_rounds": chamber,
				"bolt_locked_open": false,
				"chambers": chambers_arr,
				"magazine_stack": mag_stack,
			}
		else:
			state["magazine_rounds"] = rounds
			state["magazine_stack"] = mag_stack
		set_firearm_mechanical_state(state)
		charge_current = float(rounds + chamber)
		charge_changed.emit()
	else:
		set_magazine_rounds(rounds)


## Detaches the currently fitted magazine during an active reload phase even while wielded.
func detach_magazine_for_reload() -> AttachmentItemPD:
	return _take_attachment(AttachmentItemPD.AttachmentSlot.MAGAZINE)


## Seats a replacement magazine during an active reload phase even while wielded.
func seat_magazine_for_reload(attachment: AttachmentItemPD) -> bool:
	if attachment == null or attachment.attachment_slot != AttachmentItemPD.AttachmentSlot.MAGAZINE or not attachment.fits(self):
		return false
	var slot := AttachmentItemPD.AttachmentSlot.MAGAZINE
	if not part_slots.is_empty():
		var installed := attachment.duplicate_instance() if attachment.resource_path.begins_with("res://") else attachment
		attachments[slot] = installed
		installed.installed_owner = weakref(self)
		_attachment_cache.clear()
		_apply_attached_magazine_contents(installed)
		return true
	attachments[slot] = attachment.get_source_path()
	_attachment_cache[slot] = attachment
	_apply_attached_magazine_contents(attachment)
	return true


## Attaches the item if compatible and not wielded. Returns the previous
## occupant of that slot (AttachmentItemPD) or null. Returns the passed item
## itself if the attach was rejected — caller keeps it.
func try_attach(attachment: AttachmentItemPD) -> AttachmentItemPD:
	if attachment == null:
		return null
	if not part_slots.is_empty():
		for definition in part_slots:
			if definition.attachment_slot == attachment.attachment_slot:
				return attach_part(String(definition.slot_id), attachment)
		for address in part_addresses():
			if can_attach_part(String(address), attachment):
				return attach_part(String(address), attachment)
		return attachment
	if attachment == null or is_being_wielded or not attachment.fits(self):
		return attachment
	var slot := int(attachment.attachment_slot)
	var previous := _take_attachment(slot)
	attachments[slot] = attachment.get_source_path()
	_attachment_cache[slot] = attachment
	# A magazine with recorded contents pours them in. loaded_rounds < 0 means
	# "unknown" (world spawn / NPC roll / authored default) — leave the weapon's
	# own count alone, which is what this did before magazines held rounds.
	if slot == AttachmentItemPD.AttachmentSlot.MAGAZINE and (attachment.loaded_rounds >= 0 or not attachment.cartridge_stack.is_empty()):
		_apply_attached_magazine_contents(attachment)
	return previous


func get_magazine() -> AttachmentItemPD:
	return get_attachment_item(AttachmentItemPD.AttachmentSlot.MAGAZINE)


## Chamber size. Mirrored onto the item as meta by CogitoFirearm.equip(); every
## firearm in this project chambers 1, so that's the pre-equip fallback.
func chamber_capacity() -> int:
	return int(get_meta("chamber_capacity", 1))


## Total rounds the weapon can hold RIGHT NOW = magazine + chamber.
## No magazine attached = chamber only (the weapon can't feed).
func get_effective_charge_max() -> float:
	var mag := get_magazine()
	var mag_rounds := mag.magazine_capacity if mag else 0
	return float(mag_rounds + chamber_capacity())


## Rounds currently in the magazine. A weapon that has never been equipped has
## no mechanical state yet — there, charge_current is the only record of what's
## loaded, so derive the magazine count from it (chamber holds the rest).
func get_magazine_rounds() -> int:
	if has_firearm_mechanical_state():
		return int(firearm_mechanical_state.get("magazine_rounds", 0))
	return maxi(int(charge_current) - chamber_capacity(), 0)


## Writes the magazine round count back into the persisted mechanical state and
## keeps charge_current (what the HUD reads) in sync.
func set_magazine_rounds(rounds: int) -> void:
	rounds = maxi(rounds, 0)
	if has_firearm_mechanical_state():
		var state := get_firearm_mechanical_state()
		state["magazine_rounds"] = rounds
		if rounds == 0:
			state["magazine_stack"] = []
		elif state.has("magazine_stack") and state["magazine_stack"] is Array:
			var stack_helper := RustCartridgeStack.new()
			var mag := get_magazine()
			var cap := mag.magazine_capacity if mag != null else rounds
			stack_helper.configure(cap)
			stack_helper.from_array(state["magazine_stack"], cap)
			stack_helper.sync_to_count(rounds, _get_default_ammo_path())
			state["magazine_stack"] = stack_helper.to_array()
		set_firearm_mechanical_state(state)
		charge_current = float(rounds + int(state.get("chamber_rounds", 0)))
	else:
		var chamber := mini(int(charge_current), chamber_capacity())
		charge_current = float(rounds + chamber)
	charge_changed.emit()


func get_magazine_cartridge_stack() -> Array:
	if has_firearm_mechanical_state():
		var stack_var: Variant = firearm_mechanical_state.get("magazine_stack", [])
		if stack_var is Array and not stack_var.is_empty():
			return stack_var.duplicate(true)
	var mag := get_magazine()
	if mag != null and not mag.cartridge_stack.is_empty():
		return mag.get_cartridge_stack()
	return []


func get_chamber_ammo_path() -> String:
	if has_firearm_mechanical_state():
		var chambers_var: Variant = firearm_mechanical_state.get("chambers", [])
		if chambers_var is Array and not chambers_var.is_empty():
			return str(chambers_var[0])
	return _get_default_ammo_path()


## What detach_next() would remove, without removing it.
func peek_next_attachment() -> AttachmentItemPD:
	var slots := attachments.keys()
	slots.sort()
	for slot in slots:
		var item := _get_or_prepare_root_part(int(slot)) if not part_slots.is_empty() else get_attachment_item(int(slot))
		if item != null:
			return item
	return null


## Removes and returns the attachment in a specific slot (the modding panel
## detaches by slot; detach_next() is the blind quick-detach hotkey).
func detach(slot: int) -> AttachmentItemPD:
	if is_being_wielded:
		return null
	return _take_attachment(slot)


## Removes and returns the first attached item in AttachmentSlot enum order.
func detach_next() -> AttachmentItemPD:
	if is_being_wielded:
		return null
	var slots := attachments.keys()
	slots.sort()
	for slot in slots:
		var item := _take_attachment(int(slot))
		if item != null:
			return item
	return null


func _get_player_inventory():
	if player_interaction_component == null:
		return null
	var owner_node = player_interaction_component.get_parent()
	if owner_node == null:
		return null
	return owner_node.get("inventory_data")


# Function to get the AmmoItemPD
func get_ammo_item(item_name_to_check_for: String) -> InventoryItemPD:
	var ammo_item : InventoryItemPD
	var inventory_to_check = _get_player_inventory()
	if inventory_to_check != null:
		for slot in inventory_to_check.inventory_slots:
			if slot == null or slot.inventory_item == null:
				continue
			if slot.inventory_item.name == item_name_to_check_for:
				return slot.inventory_item
			if ammo_item == null and slot.inventory_item is AmmoItemPD:
				if (slot.inventory_item as AmmoItemPD).matches_caliber(item_name_to_check_for):
					ammo_item = slot.inventory_item
	return ammo_item


# Function to get the amount of ammo in the player inventory
func get_item_amount_in_inventory(item_name_to_check_for: String) -> int:
	var item_count : int = 0
	var inventory_to_check = _get_player_inventory()
	if inventory_to_check != null:
		var seen: Array[InventorySlotPD] = []
		for slot in inventory_to_check.inventory_slots:
			if slot == null or slot.inventory_item == null or seen.has(slot):
				continue
			seen.append(slot)
			var matches: bool = slot.inventory_item.name == item_name_to_check_for
			if not matches and slot.inventory_item is AmmoItemPD:
				matches = (slot.inventory_item as AmmoItemPD).matches_caliber(item_name_to_check_for)
			if matches:
				item_count += slot.quantity
	return item_count


func save():
	var saved_item_data = {
		"resource" : self,
		"charge_current" : charge_current,
		"firearm_mechanical_state" : get_firearm_mechanical_state(),
		"attachments" : get_attachments(),
	}
	return saved_item_data


func build_wieldable_scene():
	var scene = wieldable_scene.instantiate()
	scene.item_reference = self
	return scene

## Root-only lookup with lazy setup: validate/rebind restored Resources, or clone/cache
## an authored path and promote it on runtime copies. These side effects stay here.
## Unlike get_attachment_item(OPTIC), this never resolves a descendant for root detach.
func _get_or_prepare_root_part(slot: int) -> AttachmentItemPD:
	var stored_part: Variant = attachments.get(slot)
	if stored_part is AttachmentItemPD:
		if stored_part.installed_owner != null and is_instance_valid(stored_part.installed_owner.get_ref()) and stored_part.installed_owner.get_ref() != self:
			_parts_invalid = true
			return null
		if stored_part.installed_owner == null:
			var slot_definition: PartSlotPD
			for candidate in part_slots:
				if candidate.attachment_slot == slot:
					slot_definition = candidate
			var encoded_part := _encode_part(stored_part, {}, 1)
			if slot_definition == null or encoded_part.is_empty() or _validate_and_decode_part(encoded_part, slot_definition, {"count": 0}, 1) == null:
				_parts_invalid = true
				return null
			_bind_part_owners(stored_part, self, 1)
		return stored_part
	if stored_part is String and _is_allowed_attachment_path(stored_part):
		if not _attachment_cache.has(slot):
			_attachment_cache[slot] = (load(stored_part) as AttachmentItemPD).duplicate_instance()
		var prepared_part := _attachment_cache[slot] as AttachmentItemPD
		prepared_part.installed_owner = weakref(self)
		if not resource_path.begins_with("res://"):
			attachments[slot] = prepared_part
		return prepared_part
	return null


func _collect_parts(part_storage: Dictionary, collected_parts: Array[AttachmentItemPD], visited_parts: Dictionary, is_root_storage: bool = true) -> void:
	if collected_parts.size() >= MAX_PART_COUNT:
		return
	for key in part_storage:
		var installed_part: AttachmentItemPD = _get_or_prepare_root_part(int(key)) if is_root_storage else part_storage[key] as AttachmentItemPD
		if installed_part == null or visited_parts.has(installed_part.get_instance_id()):
			continue
		visited_parts[installed_part.get_instance_id()] = true
		collected_parts.append(installed_part)
		_collect_parts(installed_part.child_parts, collected_parts, visited_parts, false)


## Returns the backing storage/key/definition/parent, not the installed part.
## Walking through a root intentionally performs its existing lazy setup.
func _resolve_part_storage_location(address: String) -> Dictionary:
	var slot_definitions := part_slots
	var source := attachments
	var parent: Resource = self
	var address_segments := address.split("/", false)
	if address_segments.is_empty() or address_segments.size() > MAX_PART_DEPTH:
		return {}
	for index in address_segments.size():
		var definition: PartSlotPD
		for candidate in slot_definitions:
			if candidate.slot_id == StringName(address_segments[index]):
				definition = candidate
				break
		if definition == null:
			return {}
		var key: Variant = definition.attachment_slot if index == 0 else definition.slot_id
		if index == address_segments.size() - 1:
			return {"source": source, "key": key, "definition": definition, "parent": parent}
		var parent_part: AttachmentItemPD = _get_or_prepare_root_part(int(key)) if index == 0 else source.get(key) as AttachmentItemPD
		if parent_part == null:
			return {}
		slot_definitions = parent_part.part_slots
		source = parent_part.child_parts
		parent = parent_part
	return {}


func get_part(address: String) -> AttachmentItemPD:
	var location := _resolve_part_storage_location(address)
	if location.is_empty():
		return null
	if location.parent == self:
		return _get_or_prepare_root_part(int(location.key))
	var part := location.source.get(location.key) as AttachmentItemPD
	if part != null and part.installed_owner == null:
		part.installed_owner = weakref(location.parent)
	return part


func can_attach_part(address: String, item: AttachmentItemPD) -> bool:
	if is_being_wielded or item == null or resource_path.begins_with("res://"):
		return false
	var location := _resolve_part_storage_location(address)
	if location.is_empty() or not (location.definition as PartSlotPD).accepts(item, self):
		return false
	if item.installed_owner != null and is_instance_valid(item.installed_owner.get_ref()):
		return false
	var incoming_parts: Dictionary = {}
	if _encode_part(item, incoming_parts, address.split("/").size()).is_empty():
		return false
	var installed_parts := get_attached_items()
	var replaced_part := get_part(address)
	var replaced_parts := {}
	if replaced_part != null:
		_encode_part(replaced_part, replaced_parts, 1)
	if installed_parts.size() - replaced_parts.size() + incoming_parts.size() > MAX_PART_COUNT:
		return false
	for installed in installed_parts:
		if incoming_parts.has(installed.get_instance_id()):
			return false
	# Reject incompatible descendants before touching either tree.
	var encoded_part := _encode_part(item, {}, 1)
	return _validate_and_decode_part(encoded_part, location.definition, {"count": 0}, 1) != null


## Returns the replaced subtree, null on empty success, input unchanged on rejection.
func attach_part(address: String, item: AttachmentItemPD) -> AttachmentItemPD:
	if not can_attach_part(address, item):
		return item
	var location := _resolve_part_storage_location(address)
	var previous := detach_part(address)
	# Never install a shared authored resource as mutable state.
	var installed := item.duplicate_instance() if item.resource_path.begins_with("res://") else item
	location.source[location.key] = installed
	installed.installed_owner = weakref(location.parent)
	if location.parent == self and installed.attachment_slot == AttachmentItemPD.AttachmentSlot.MAGAZINE and (installed.loaded_rounds >= 0 or not installed.cartridge_stack.is_empty()):
		_apply_attached_magazine_contents(installed)
	_attachment_cache.clear()
	return previous


func detach_part(address: String) -> AttachmentItemPD:
	if is_being_wielded:
		return null
	var location := _resolve_part_storage_location(address)
	if location.is_empty():
		return null
	if location.parent == self:
		return _take_attachment(int(location.key))
	var item := get_part(address)
	location.source.erase(location.key)
	if item != null:
		item.installed_owner = null
	return item


func missing_required_parts() -> PackedStringArray:
	var missing := PackedStringArray()
	_collect_missing_required_slots(part_slots, "", missing)
	return missing


func _collect_missing_required_slots(definitions: Array[PartSlotPD], prefix: String, missing: PackedStringArray) -> void:
	if prefix.count("/") >= MAX_PART_DEPTH:
		return
	for definition in definitions:
		var address := prefix + String(definition.slot_id)
		var item := get_part(address)
		if item == null:
			if definition.required:
				missing.append(definition.label)
		else:
			_collect_missing_required_slots(item.part_slots, address + "/", missing)


func parts_allow_fire() -> bool:
	if not part_slots.is_empty() and _serialize_parts().get("version", -1) != PARTS_VERSION:
		return false
	return missing_required_parts().is_empty()


func part_addresses() -> Dictionary:
	var result: Dictionary = {}
	_collect_part_addresses(part_slots, "", result)
	return result


func _collect_part_addresses(definitions: Array[PartSlotPD], prefix: String, result: Dictionary) -> void:
	if prefix.count("/") >= MAX_PART_DEPTH:
		return
	for definition in definitions:
		var address := prefix + String(definition.slot_id)
		result[StringName(address)] = definition.label
		var part := get_part(address)
		if part != null:
			_collect_part_addresses(part.part_slots, address + "/", result)


func _encode_part(item: AttachmentItemPD, seen: Dictionary, depth: int) -> Dictionary:
	if item == null or depth > MAX_PART_DEPTH or seen.size() >= MAX_PART_COUNT or seen.has(item.get_instance_id()):
		return {}
	seen[item.get_instance_id()] = true
	var children: Dictionary = {}
	for key in item.child_parts:
		var child_part := item.child_parts[key] as AttachmentItemPD
		if child_part == null or (child_part.installed_owner != null and is_instance_valid(child_part.installed_owner.get_ref()) and child_part.installed_owner.get_ref() != item):
			return {}
		var encoded_child := _encode_part(item.child_parts[key] as AttachmentItemPD, seen, depth + 1)
		if encoded_child.is_empty():
			return {}
		children[key] = encoded_child
	return {
		"path": item.get_source_path(),
		"children": children,
		"loaded_rounds": item.loaded_rounds,
		"cartridge_stack": item.cartridge_stack.duplicate(true),
	}


func _serialize_parts() -> Dictionary:
	var encoded_slots: Dictionary = {}
	var visited_parts: Dictionary = {}
	for slot_definition in part_slots:
		var installed_part := _get_or_prepare_root_part(slot_definition.attachment_slot)
		if installed_part == null:
			continue
		var encoded_part := _encode_part(installed_part, visited_parts, 1)
		if encoded_part.is_empty():
			return {"version": -1}
		encoded_slots[slot_definition.slot_id] = encoded_part
	return {"version": -1} if _parts_invalid else {"version": PARTS_VERSION, "slots": encoded_slots}


## Validates in traversal order and builds a detached subtree; child ownership is rebound.
func _validate_and_decode_part(encoded_part: Variant, slot_definition: PartSlotPD, decoded_part_budget: Dictionary, depth: int) -> AttachmentItemPD:
	if not encoded_part is Dictionary or depth > MAX_PART_DEPTH or decoded_part_budget.count >= MAX_PART_COUNT:
		return null
	decoded_part_budget.count += 1
	var path: Variant = encoded_part.get("path", "")
	if not path is String or not _is_allowed_attachment_path(path):
		return null
	var decoded_part := (load(path) as AttachmentItemPD).duplicate_instance()
	if decoded_part == null or not slot_definition.accepts(decoded_part, self):
		return null
	var encoded_children: Variant = encoded_part.get("children", {})
	if not encoded_children is Dictionary or encoded_children.size() > MAX_PART_COUNT:
		return null
	decoded_part.child_parts = {}
	var loaded_rounds: Variant = encoded_part.get("loaded_rounds", -1)
	if not loaded_rounds is int or loaded_rounds < -1:
		return null
	decoded_part.loaded_rounds = loaded_rounds
	if encoded_part.has("cartridge_stack"):
		var encoded_stack: Variant = encoded_part.get("cartridge_stack", [])
		if not encoded_stack is Array:
			return null
		if not encoded_stack.is_empty():
			var probe := RustCartridgeStack.new()
			if not probe.from_array(encoded_stack, maxi(decoded_part.magazine_capacity, 0)):
				return null
			decoded_part.cartridge_stack = probe.to_array()
			decoded_part.loaded_rounds = probe.get_count()
	for id in encoded_children:
		var child_definition: PartSlotPD
		for candidate in decoded_part.part_slots:
			if candidate.slot_id == StringName(str(id)):
				child_definition = candidate
		if child_definition == null:
			return null
		var child := _validate_and_decode_part(encoded_children[id], child_definition, decoded_part_budget, depth + 1)
		if child == null:
			return null
		child.installed_owner = weakref(decoded_part)
		decoded_part.child_parts[child_definition.slot_id] = child
	return decoded_part


## Invalid nested saves are rejected atomically; legacy enum/path data stays readable.
func _validate_and_restore_parts(data: Dictionary) -> bool:
	var encoded_slots: Dictionary = {}
	if data.has("version"):
		if data.version != PARTS_VERSION or not data.get("slots") is Dictionary:
			return false
		encoded_slots = data.slots
	else:
		for slot_definition in part_slots:
			if data.has(slot_definition.attachment_slot):
				encoded_slots[slot_definition.slot_id] = {"path": data[slot_definition.attachment_slot], "children": {}}
	if encoded_slots.size() > part_slots.size():
		return false
	var restored_parts: Dictionary = {}
	var decoded_part_budget := {"count": 0}
	for id in encoded_slots:
		var slot_definition: PartSlotPD
		for candidate in part_slots:
			if candidate.slot_id == StringName(str(id)):
				slot_definition = candidate
		if slot_definition == null:
			return false
		var restored_part := _validate_and_decode_part(encoded_slots[id], slot_definition, decoded_part_budget, 1)
		if restored_part == null:
			return false
		restored_part.installed_owner = weakref(self)
		restored_parts[slot_definition.attachment_slot] = restored_part
	# Commit only after every slot has decoded successfully.
	attachments = restored_parts
	_parts_invalid = false
	_attachment_cache.clear()
	return true


func _bind_part_owners(item: AttachmentItemPD, parent: Resource, depth: int) -> void:
	if depth > MAX_PART_DEPTH:
		return
	item.installed_owner = weakref(parent)
	for child: AttachmentItemPD in item.child_parts.values():
		_bind_part_owners(child, item, depth + 1)
