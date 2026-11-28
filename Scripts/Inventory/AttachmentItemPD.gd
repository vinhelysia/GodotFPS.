extends InventoryItemPD
class_name AttachmentItemPD

# Append-only: the int values are the keys of WieldableItemPD.attachments and
# ride save files. Never reorder or insert.
enum AttachmentSlot { OPTIC, MUZZLE, GRIP, STOCK, MAGAZINE, MOUNT }

@export var part_slots: Array[PartSlotPD] = []
## Runtime subtree; only per-instance parts may be edited.
@export var child_parts: Dictionary = {}
var installed_owner: WeakRef

@export var attachment_slot: AttachmentSlot

@export_group("Stat Modifiers")
@export var recoil_multiplier: float = 1.0
## Signed percentage points added to the weapon's muzzle velocity modifier.
@export var velocity_modifier_percent: float = 0.0
@export var ads_time_multiplier: float = 1.0
## Scales the gunshot loudness heard by NPC perception (suppressor < 1).
@export var loudness_multiplier: float = 1.0
@export var damage_multiplier: float = 1.0
@export var range_multiplier: float = 1.0

@export_group("Optic")
## Camera FOV while ADS. -1 = keep the weapon's own ads_fov.
@export var ads_fov_override: float = -1.0
## Added to the weapon's ads_position to line the eye up with this optic.
@export var ads_position_offset: Vector3 = Vector3.ZERO

@export_group("Muzzle")
@export var suppresses_muzzle_flash: bool = false

@export_group("Magazine")
## Rounds this magazine feeds, NOT counting the chamber (AK 30-rnd mag = 30).
## A weapon with no magazine attached can only be hand-loaded one round.
@export var magazine_capacity: int = 0
## The ammo this magazine is chambered for. Must match the weapon's
## ammo_item_name or the magazine won't seat. Also used to return loose rounds
## to the pockets when the magazine is stripped.
@export var magazine_ammo_item: AmmoItemPD
## Rounds sitting in THIS magazine while it is off a weapon. -1 = no recorded
## contents (a freshly authored .tres, a world spawn, an NPC loadout roll), which
## fits onto a weapon without injecting or removing any ammo. A magazine that has
## been detached always carries a real count >= 0, so its rounds ride with it.
## Only meaningful on a per-instance copy — see duplicate_instance().
@export var loaded_rounds: int = -1
## Where this instance was duplicated from. A duplicated Resource has an empty
## resource_path, and WieldableItemPD.attachments stores paths, so without this a
## fitted magazine would be stored as "" and vanish. See get_source_path().
@export var origin_path: String = ""
## Swapped onto the weapon's built-in magazine MeshInstance3D nodes (see
## cogito_weapon.magazine_mesh_nodes). Null = keep the weapon's own mesh, which
## is what the default magazine wants.
## ponytail: assumes the replacement shares the original's pivot and rough
## silhouette. A 75-round drum will need its own reload animation pass.
@export var magazine_mesh: Mesh
## LIFO cartridge runs (`[{"ammo_path": String, "count": int}]`) from bottom to top.
@export var cartridge_stack: Array = []
## True for integral/internal magazines that top-load loose cartridges directly.
@export var is_internal_magazine: bool = false

@export_group("Mounting")
## Scene spawned on the weapon when attached. Null = data-only stat mod (grip/stock v1).
@export var mount_scene: PackedScene
## WieldableItemPD.name entries this fits ("AK-47", "M700"...). Empty = fits every weapon.
@export var compatible_weapons: Array[String] = []

@export_group("Preview Visual")
## Clean 3D visual scene used by dynamic item icon rendering and world_model assembly.
@export var preview_scene: PackedScene
## Optional empty-magazine visual scene shown when this magazine has 0 loaded rounds.
@export var empty_preview_scene: PackedScene
## Surface indices on preview_scene representing visible top cartridge(s) hidden when empty.
@export var empty_cartridge_surfaces: PackedInt32Array = PackedInt32Array()
## Optional alternate mount marker name on world_model (defaults to Magazine_Mount for magazines).
@export var preview_mount_name: StringName = &""
## Optional visual scale override for preview_scene (e.g. extended practice magazine).
@export var preview_scale: Vector3 = Vector3.ONE
## Optional surface tint override for preview_scene (-1 = no tint).
@export var preview_tint_surface: int = -1
@export var preview_tint_color: Color = Color.WHITE


## The .tres this item is (or was copied from). Duplicates lose resource_path,
## and WieldableItemPD.attachments keys off the path, so always store this.
##
## origin_path wins on purpose: saving the inventory serializes a duplicate
## INLINE and Godot then stamps it with a sub-resource path into the save file
## ("user://save.tres::Resource_0knfi"). Trusting resource_path there would make
## every magazine unattachable after a load — the path guard rejects it.
func get_source_path() -> String:
	return origin_path if not origin_path.is_empty() else resource_path


## Per-instance copy. Magazines need one because their round count is instance
## state, while load() hands out one shared resource per .tres.
func duplicate_instance() -> AttachmentItemPD:
	return _duplicate_tree({}, 1)


func _duplicate_tree(seen: Dictionary, depth: int) -> AttachmentItemPD:
	if depth > 4 or seen.size() >= 32 or seen.has(get_instance_id()):
		return null
	seen[get_instance_id()] = true
	var copy := duplicate(false) as AttachmentItemPD
	copy.origin_path = get_source_path()
	copy.cartridge_stack = cartridge_stack.duplicate(true)
	copy.child_parts = {}
	copy.installed_owner = null
	for key in child_parts:
		var source := child_parts[key] as AttachmentItemPD
		if source == null:
			return null
		var child := source._duplicate_tree(seen, depth + 1)
		if child == null:
			return null
		child.installed_owner = weakref(copy)
		copy.child_parts[key] = child
	return copy


func fits(weapon_item: WieldableItemPD) -> bool:
	if weapon_item == null:
		return false
	# Compound pilot parts must not flatten into a legacy path-only save.
	if weapon_item.part_slots.is_empty() and (attachment_slot == AttachmentSlot.MOUNT or not child_parts.is_empty()):
		return false
	if not compatible_weapons.is_empty() and not weapon_item.name in compatible_weapons:
		return false
	# Magazines are caliber-specific on top of the platform check.
	if attachment_slot == AttachmentSlot.MAGAZINE and magazine_ammo_item != null:
		return magazine_ammo_item.matches_caliber(weapon_item.ammo_item_name)
	return true


func get_default_ammo_path() -> String:
	if magazine_ammo_item != null and not magazine_ammo_item.resource_path.is_empty():
		return magazine_ammo_item.resource_path
	return ""


func fits_ammo(ammo: InventoryItemPD) -> bool:
	if attachment_slot != AttachmentSlot.MAGAZINE or magazine_ammo_item == null:
		return false
	var ammo_pd := ammo as AmmoItemPD
	if ammo_pd == null:
		return false
	return ammo_pd.matches_caliber(magazine_ammo_item.get_effective_caliber())


func _build_rust_stack() -> RustCartridgeStack:
	var stack := RustCartridgeStack.new()
	stack.configure(maxi(magazine_capacity, 0))
	if not cartridge_stack.is_empty():
		stack.from_array(cartridge_stack, maxi(magazine_capacity, 0))
	if loaded_rounds >= 0:
		stack.sync_to_count(loaded_rounds, get_default_ammo_path())
	return stack


func get_cartridge_stack() -> Array:
	if attachment_slot != AttachmentSlot.MAGAZINE or magazine_capacity <= 0:
		return []
	if loaded_rounds < 0 and cartridge_stack.is_empty():
		return []
	var stack := _build_rust_stack()
	return stack.to_array()


func set_cartridge_stack(new_stack: Array) -> void:
	if attachment_slot != AttachmentSlot.MAGAZINE:
		return
	var stack := RustCartridgeStack.new()
	var cap := maxi(magazine_capacity, 0)
	stack.configure(cap)
	if not new_stack.is_empty() and stack.from_array(new_stack, cap):
		cartridge_stack = stack.to_array()
		loaded_rounds = stack.get_count()
	elif new_stack.is_empty():
		cartridge_stack = []
		if loaded_rounds > 0:
			loaded_rounds = 0


func push_cartridges(ammo: AmmoItemPD, count: int) -> int:
	if not fits_ammo(ammo) or count <= 0:
		return 0
	if loaded_rounds < 0:
		loaded_rounds = 0
	var stack := _build_rust_stack()
	var ammo_path := ammo.resource_path if not ammo.resource_path.is_empty() else get_default_ammo_path()
	var added := stack.push_rounds(ammo_path, count)
	cartridge_stack = stack.to_array()
	loaded_rounds = stack.get_count()
	return added


func pop_top_cartridge() -> String:
	if loaded_rounds == 0 and cartridge_stack.is_empty():
		return ""
	var stack := _build_rust_stack()
	var popped := stack.pop_top_round()
	cartridge_stack = stack.to_array()
	loaded_rounds = stack.get_count()
	return popped


func peek_top_cartridge() -> String:
	var stack := _build_rust_stack()
	return stack.peek_top_round()


func get_bullet_at_position(index: int) -> String:
	var stack := _build_rust_stack()
	return stack.get_bullet_at_position(index)

