extends Control
class_name CogitoQuickslotContainer

signal quickslot_pressed(quickslot_container: CogitoQuickslotContainer)
signal quickslot_cleared(quickslot_container: CogitoQuickslotContainer)

var item_reference : InventoryItemPD
var inventory_slot_reference : InventorySlotPD
var _pending_icon_hash: String = ""
var _applied_icon_hash: String = ""

@export var input_action : String = "quickslot_1"

## AudioStream that plays when slot gets highlighted.
@export var sound_highlight : AudioStream

@onready var selection_panel = $Selected
@onready var item_texture: TextureRect = $MarginContainer/ItemTexture
@onready var label_stack_amount: Label = $MarginContainer/LabelStackAmount
@onready var dynamic_input_icon: DynamicInputIcon = $MarginContainerInputIcon/DynamicInputIcon


func _ready() -> void:
	item_texture.hide()
	label_stack_amount.hide()
	dynamic_input_icon.action_name = input_action
	dynamic_input_icon.update_input_icon()
	set_empty_visual_state()


func set_empty_visual_state() -> void:
	self.modulate = Color(1.0, 1.0, 1.0, 0.45)


func _on_gui_input(event):
	# LEFT CLICK ON QUICKSLOT CONTAINER
	if event is InputEventMouseButton \
			and event.button_index == MOUSE_BUTTON_LEFT \
			and event.is_pressed():
				quickslot_pressed.emit(self)
	
	# RIGHT CLICK ON QUICKSLOT CONTAINER
	if event is InputEventMouseButton \
			and event.button_index == MOUSE_BUTTON_RIGHT \
			and event.is_pressed():
				clear_this_quickslot()
	
	# GAMEPAD ASSIGN HANDLING
	if event is InputEventJoypadButton and event.is_action_pressed("inventory_use_item"):
		quickslot_pressed.emit(self)
	
	# GAMEPAD ASSIGN HANDLING
	if event is InputEventJoypadButton and event.is_action_pressed("inventory_move_item"):
		clear_this_quickslot()


func clear_this_quickslot():
	_disconnect_stack_signal()
	inventory_slot_reference = null
	item_reference = null
	_pending_icon_hash = ""
	_applied_icon_hash = ""
	item_texture.hide()
	label_stack_amount.hide()
	set_empty_visual_state()
	quickslot_cleared.emit(self)


func update_quickslot_stack():
	if !inventory_slot_reference:
		return
	
	if inventory_slot_reference.quantity > 1:
		label_stack_amount.show()
		label_stack_amount.text = str(inventory_slot_reference.quantity)
	elif inventory_slot_reference.quantity == 1:
		label_stack_amount.hide()
	else:
		CogitoGlobals.debug_log(true,"COgitoQuickslotContainer", "quickslot stack cleared." )
		clear_this_quickslot()
	

func update_quickslot_data(slot_data: InventorySlotPD) -> void:
	_disconnect_stack_signal()
	if slot_data == null:
		CogitoGlobals.debug_log(true,"COgitoQuickslotContainer", "update_quickslot_data(): passed slot_data was null!" )
		inventory_slot_reference = null
		item_reference = null
		_pending_icon_hash = ""
		_applied_icon_hash = ""
		item_texture.hide()
		label_stack_amount.hide()
	else:
		CogitoGlobals.debug_log(true,"COgitoQuickslotContainer", "update_quickslot_data(): passed slot_data was " + str(slot_data) )
		var prev_item := item_reference
		inventory_slot_reference = slot_data
		item_reference = inventory_slot_reference.inventory_item
		if item_reference != prev_item:
			_applied_icon_hash = ""

		self.modulate = Color(1.0, 1.0, 1.0, 1.0)
		item_texture.show()
		_refresh_quickslot_icon()
		if item_reference != null and item_reference.has_signal("charge_changed") \
				and not item_reference.charge_changed.is_connected(_on_item_charge_changed):
			item_reference.charge_changed.connect(_on_item_charge_changed)
		
		#Setting stack once here.
		if inventory_slot_reference.quantity > 1:
			label_stack_amount.show()
			label_stack_amount.text = str(inventory_slot_reference.quantity)
		if !inventory_slot_reference.stack_has_changed.is_connected(update_quickslot_stack):
			inventory_slot_reference.stack_has_changed.connect(update_quickslot_stack)


func _disconnect_stack_signal() -> void:
	if inventory_slot_reference and inventory_slot_reference.stack_has_changed.is_connected(update_quickslot_stack):
		inventory_slot_reference.stack_has_changed.disconnect(update_quickslot_stack)
	if item_reference and item_reference.has_signal("charge_changed") \
			and item_reference.charge_changed.is_connected(_on_item_charge_changed):
		item_reference.charge_changed.disconnect(_on_item_charge_changed)


func _on_item_charge_changed() -> void:
	_refresh_quickslot_icon()


func _refresh_quickslot_icon() -> void:
	if item_reference == null:
		_pending_icon_hash = ""
		_applied_icon_hash = ""
		return
	var fallback := ItemIconService.get_fallback_texture(item_reference, &"quickslot")
	var icon_svc := ItemIconService.get_for(self)
	if icon_svc == null:
		item_texture.texture = fallback
		return
	var req := icon_svc.request_icon(item_reference, &"quickslot")
	var icon_hash := String(req.get("hash", ""))
	var pending := bool(req.get("pending", false))
	var tex := req.get("texture") as Texture2D
	if icon_hash.is_empty():
		_pending_icon_hash = ""
		_applied_icon_hash = ""
		item_texture.texture = tex if tex != null else fallback
		return
	if not pending:
		_pending_icon_hash = ""
		if icon_hash != _applied_icon_hash:
			_applied_icon_hash = icon_hash
			item_texture.texture = tex
		return
	if _applied_icon_hash.is_empty():
		item_texture.texture = tex if tex != null else fallback
	_pending_icon_hash = icon_hash
	if not icon_svc.icon_ready.is_connected(_on_dynamic_icon_ready):
		icon_svc.icon_ready.connect(_on_dynamic_icon_ready)


func _on_dynamic_icon_ready(icon_hash: String, texture: Texture2D) -> void:
	if icon_hash == _pending_icon_hash and item_reference != null and texture != null:
		_pending_icon_hash = ""
		_applied_icon_hash = icon_hash
		item_texture.texture = texture


func set_slot_data() -> void:
	# Adding this method so the control node focus management of inventory_interface.gd
	# will treat this like a regular inventory slot.
	pass

func _on_focus_entered() -> void:
	Audio.play_sound(sound_highlight)
	selection_panel.show()

func _on_focus_exited() -> void:
	selection_panel.hide()
