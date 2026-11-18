extends InventoryItemPD
class_name GearItemPD

# New values are appended only: saved items store this enum as a number.
enum GearSlot { BODY_ARMOR, HELMET, EYEWEAR, FACE_COVER, EARPIECE, BACKPACK }

@export var gear_slot: GearSlot
## Size of the grid inside this gear item (backpack). (0, 0) means it holds nothing.
@export var container_size: Vector2i = Vector2i.ZERO
