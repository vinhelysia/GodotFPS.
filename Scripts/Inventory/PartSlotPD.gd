extends Resource
class_name PartSlotPD
## Project-designed slot definition. Installed state belongs to the item, not this resource.
@export var slot_id: StringName
@export var label: String
@export var attachment_slot: int
@export var allowed_paths: Array[String] = []
@export var required: bool = false

func accepts(item: AttachmentItemPD, weapon: WieldableItemPD) -> bool:
	return item != null and item.attachment_slot == attachment_slot and item.fits(weapon) \
		and (allowed_paths.is_empty() or item.get_source_path() in allowed_paths)
