extends PanelContainer

@onready var wieldable_icon: TextureRect = $MarginContainer/VBoxContainer/WieldableData/WieldableIcon
@onready var wieldable_charge_label: Label = $MarginContainer/VBoxContainer/WieldableData/WieldableChargeLabel
@onready var ammo_icon: TextureRect = $MarginContainer/VBoxContainer/AmmoData/AmmoIcon
@onready var ammo_label: Label = $MarginContainer/VBoxContainer/AmmoData/AmmoLabel

@onready var ammo_data: HBoxContainer = $MarginContainer/VBoxContainer/AmmoData

var _pending_icon_hash: String = ""
var _tracked_wieldable: WieldableItemPD


# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	pass # Replace with function body.


# Function to update the displayed numbers and icons
func update_wieldable_data(wieldable_item: WieldableItemPD, _carried_ammo:int, _ammo_item: AmmoItemPD):
	_tracked_wieldable = wieldable_item
	_pending_icon_hash = ""
	var fallback := wieldable_item.wieldable_data_icon if wieldable_item.wieldable_data_icon else wieldable_item.icon
	var icon_svc := ItemIconService.get_for(self)
	if icon_svc != null:
		var req := icon_svc.request_icon(wieldable_item, &"quickslot")
		var tex := req.get("texture") as Texture2D
		wieldable_icon.texture = tex if tex != null else fallback
		if bool(req.get("pending", false)):
			_pending_icon_hash = String(req.get("hash", ""))
			if not icon_svc.icon_ready.is_connected(_on_dynamic_icon_ready):
				icon_svc.icon_ready.connect(_on_dynamic_icon_ready)
	else:
		wieldable_icon.texture = fallback
		
	if wieldable_item.no_reload:
		wieldable_charge_label.text = ""
	else:
		var display_text : String = str(int(wieldable_item.charge_current))
		# Read metadata if firearm mechanics are configured
		if wieldable_item.has_meta("magazine_capacity") and wieldable_item.has_meta("chamber_capacity"):
			var mag_cap : int = wieldable_item.get_meta("magazine_capacity")
			var cham_cap : int = wieldable_item.get_meta("chamber_capacity")
			var current : int = int(wieldable_item.charge_current)
			# Only display as mag+chamber when weapon is fully loaded (mag full + chamber loaded)
			if current == mag_cap + cham_cap and cham_cap > 0:
				display_text = str(mag_cap) + "+" + str(cham_cap)
		wieldable_charge_label.text = display_text
	
	# Hides ammo data ui elements if player doesn't have any ammo in their inventory (or if wieldable doesn't use ammo)
	if _ammo_item:
		ammo_data.show()
		ammo_icon.texture = _ammo_item.icon
		ammo_label.text = str(_carried_ammo)
	else:
		ammo_data.hide()


func _on_dynamic_icon_ready(icon_hash: String, texture: Texture2D) -> void:
	if icon_hash == _pending_icon_hash and _tracked_wieldable != null and texture != null:
		_pending_icon_hash = ""
		wieldable_icon.texture = texture
	
