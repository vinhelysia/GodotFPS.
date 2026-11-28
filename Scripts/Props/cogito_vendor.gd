extends CogitoButton

@export_range(0, 999) var starting_amount: int = 3
@export_range(0, 999999) var price: int = 10
@export var currency_name: String = "credits"
@export var object_to_spawn: PackedScene
@export var spawn_point: Marker3D

var amount_remaining: int
var _selling := false


func _ready() -> void:
	super._ready()
	amount_remaining = starting_amount
	set_state()


func interact(interactor: PlayerInteractionComponent) -> void:
	if _selling or not is_instance_valid(interactor):
		return
	if amount_remaining <= 0:
		interactor.send_hint(null, "Sold out.")
		return
	if object_to_spawn == null or not is_instance_valid(spawn_point):
		interactor.send_hint(null, "Vendor unavailable.")
		return
	var currency: CogitoCurrency
	for child in interactor.player.find_children("", "CogitoCurrency", false):
		if child.currency_name == currency_name:
			currency = child
			break
	if price > 0 and (currency == null or currency.is_locked or currency.value_current < price):
		interactor.send_hint(null, "Not enough currency.")
		return
	var product := object_to_spawn.instantiate()
	if not product is Node3D:
		if product != null:
			product.free()
		interactor.send_hint(null, "Vendor unavailable.")
		return
	var world := get_tree().current_scene
	if not is_instance_valid(world) or world.is_queued_for_deletion():
		product.free()
		return
	_selling = true
	amount_remaining -= 1
	if price > 0:
		currency.subtract(price)
	product.position = world.to_local(spawn_point.global_position) if world is Node3D else spawn_point.global_position
	world.add_child(product)
	set_state()
	pressed.emit()
	pressed_ref.emit(self)
	_selling = false


func set_state() -> void:
	if amount_remaining > 0:
		interaction_text = "Buy (%d %s) · %d left" % [price, currency_name, amount_remaining]
	else:
		interaction_text = "Sold out"
	object_state_updated.emit(interaction_text)


func save() -> Dictionary:
	var state := super.save() as Dictionary
	state.erase("has_been_used")
	state["amount_remaining"] = amount_remaining
	return state
