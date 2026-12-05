extends Area3D

signal extraction_completed
signal fare_paid_changed(is_paid: bool)

@export_range(0.1, 60.0) var countdown_seconds: float = 5.0
@export var status_label: Label
@export var active_for_raid: bool = true:
	set(value):
		active_for_raid = value
		_refresh_visual_state()
@export var power_switch: CogitoSwitch
@export var unpowered_text: String = "Extract Locked — Activate Substation Power Switch"
@export var external_ready_gate: bool = false
@export_range(0, 1000, 5) var required_credits: int = 0
@export var currency_name: String = "credits"

var player: CogitoPlayer
var time_left: float = 0.0
var counting_down: bool = false
var fare_paid: bool = false
var external_ready: bool = true
var _pad_mat: StandardMaterial3D


func _ready() -> void:
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)
	status_label.hide()
	var marker := get_node_or_null("Marker") as MeshInstance3D
	if marker != null and marker.material_override is StandardMaterial3D:
		_pad_mat = (marker.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
		marker.material_override = _pad_mat
	if power_switch != null and not power_switch.switched.is_connected(_on_power_switched):
		power_switch.switched.connect(_on_power_switched)
	_refresh_visual_state()


func is_power_met() -> bool:
	return power_switch == null or power_switch.is_on


func is_fare_met() -> bool:
	return required_credits <= 0 or fare_paid


func is_external_ready() -> bool:
	return not external_ready_gate or external_ready


func set_external_ready(ready: bool, locked_prompt: String = "") -> void:
	external_ready = ready
	if locked_prompt != "":
		unpowered_text = locked_prompt
	if not is_external_ready():
		cancel_extraction()
	_refresh_visual_state()


func is_requirement_met() -> bool:
	return is_power_met() and is_fare_met() and is_external_ready()


func get_available_credits(p: CogitoPlayer) -> int:
	if p == null:
		return 0
	var total := 0
	for child in p.find_children("", "CogitoCurrency", false):
		if child.currency_name == currency_name and not child.is_locked:
			total += int(floor(child.value_current))
			break
	var backpack: CogitoInventory = p.equipment.get_backpack_contents() if p.equipment != null else null
	for inv: CogitoInventory in [p.inventory_data, backpack]:
		if inv == null:
			continue
		for slot in inv.inventory_slots:
			if slot != null and slot.inventory_item is CurrencyItemPD and slot.quantity > 0:
				var ci := slot.inventory_item as CurrencyItemPD
				if ci.currency_name == currency_name and ci.currency_change_amount > 0.0:
					total += int(round(ci.currency_change_amount)) * slot.quantity
	return total


func can_afford_fare(p: CogitoPlayer) -> bool:
	return required_credits <= 0 or fare_paid or get_available_credits(p) >= required_credits


func pay_fare(p: CogitoPlayer) -> bool:
	if fare_paid or required_credits <= 0:
		fare_paid = true
		return true
	if not can_afford_fare(p):
		if p != null and p.player_interaction_component != null:
			p.player_interaction_component.send_hint(null, "Need %d %s for Convoy V-Ex (have %d)." % [
				required_credits, currency_name, get_available_credits(p)
			])
		return false

	var remaining := required_credits
	var wallet: CogitoCurrency = null
	for child in p.find_children("", "CogitoCurrency", false):
		if child.currency_name == currency_name and not child.is_locked:
			wallet = child
			break

	if wallet != null and wallet.value_current > 0.0:
		var from_wallet := mini(remaining, int(floor(wallet.value_current)))
		if from_wallet > 0:
			wallet.subtract(from_wallet)
			remaining -= from_wallet

	if remaining > 0:
		var backpack: CogitoInventory = p.equipment.get_backpack_contents() if p.equipment != null else null
		for inv: CogitoInventory in [p.inventory_data, backpack]:
			if inv == null or remaining <= 0:
				continue
			for slot in inv.inventory_slots:
				if remaining <= 0:
					break
				if slot != null and slot.inventory_item is CurrencyItemPD and slot.quantity > 0:
					var ci := slot.inventory_item as CurrencyItemPD
					var unit_val := int(round(ci.currency_change_amount))
					if ci.currency_name != currency_name or unit_val <= 0:
						continue
					while slot.quantity > 0 and remaining > 0:
						inv.remove_item_from_stack(slot)
						remaining -= unit_val
					if remaining < 0 and wallet != null:
						wallet.add(absi(remaining))
						remaining = 0

	fare_paid = true
	_refresh_visual_state()
	fare_paid_changed.emit(true)
	if p.player_interaction_component != null:
		p.player_interaction_component.send_hint(null, "Paid %d %s — Convoy V-Ex departing!" % [required_credits, currency_name])
	return true


func reset_fare() -> void:
	fare_paid = false
	cancel_extraction()
	_refresh_visual_state()
	fare_paid_changed.emit(false)


func _on_power_switched(_is_on: bool) -> void:
	if not is_power_met():
		cancel_extraction()
	_refresh_visual_state()


func _refresh_visual_state() -> void:
	visible = active_for_raid
	set_physics_process(active_for_raid)
	if not active_for_raid:
		cancel_extraction()
		if is_instance_valid(status_label):
			status_label.hide()
		return
	if _pad_mat != null:
		if not is_power_met() or not is_external_ready():
			_pad_mat.albedo_color = Color(0.92, 0.24, 0.14, 0.38)
			_pad_mat.emission = Color(0.78, 0.16, 0.08, 1.0)
		elif not is_fare_met():
			_pad_mat.albedo_color = Color(0.95, 0.72, 0.16, 0.38)
			_pad_mat.emission = Color(0.85, 0.58, 0.10, 1.0)
		else:
			_pad_mat.albedo_color = Color(0.12, 0.85, 0.55, 0.38)
			_pad_mat.emission = Color(0.08, 0.65, 0.42, 1.0)


func _on_body_entered(body: Node3D) -> void:
	if body is CogitoPlayer:
		player = body


func _on_body_exited(body: Node3D) -> void:
	if body == player:
		cancel_extraction()
		player = null
		status_label.hide()


func _physics_process(delta: float) -> void:
	if not active_for_raid or not _can_show_prompt():
		cancel_extraction()
		status_label.hide()
		return
	status_label.show()
	if not is_power_met() or not is_external_ready():
		cancel_extraction()
		status_label.text = unpowered_text
		return
	if not is_fare_met():
		var binding_pay := InputHelper.get_keyboard_or_joypad_input_for_action("interact")
		var key_lbl := InputHelper.get_label_for_input(binding_pay)
		var have := get_available_credits(player)
		status_label.text = "[%s] Pay %d %s for Convoy V-Ex (have %d)" % [key_lbl, required_credits, currency_name, have]
		if Input.is_action_just_pressed("interact") and pay_fare(player):
			start_extraction()
		return
	if counting_down:
		time_left = maxf(0.0, time_left - delta)
		status_label.text = "Extracting: %.1f s — stay in the zone" % time_left
		if time_left == 0.0:
			cancel_extraction()
			extraction_completed.emit()
	else:
		var binding := InputHelper.get_keyboard_or_joypad_input_for_action("interact")
		status_label.text = "[%s] Extract — %.0f s" % [InputHelper.get_label_for_input(binding), countdown_seconds]
		if Input.is_action_just_pressed("interact"):
			start_extraction()


func _can_show_prompt() -> bool:
	return is_instance_valid(player) and overlaps_body(player) \
		and not player.is_dead and player.player_attributes["health"].value_current > 0.0 \
		and not player.is_showing_ui and not player.is_movement_paused \
		and not CogitoSceneManager.is_currently_loading


func _can_extract() -> bool:
	return active_for_raid and is_requirement_met() and _can_show_prompt()


func start_extraction() -> void:
	if _can_extract() and not counting_down:
		time_left = countdown_seconds
		counting_down = true


func cancel_extraction() -> void:
	counting_down = false
	time_left = 0.0
