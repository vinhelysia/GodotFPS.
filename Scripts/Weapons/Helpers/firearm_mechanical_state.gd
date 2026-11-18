class_name FirearmMechanicalState
extends RefCounted

const SAVE_VERSION: int = 1

const PHASE_IDLE: int = 0
const PHASE_RELOAD_MAG_OUT: int = 1
const PHASE_RELOAD_MAG_IN: int = 2
const PHASE_RELOAD_CHAMBER_FEED: int = 3
const PHASE_CHAMBER_HAND_LOAD: int = 4
const PHASE_BOLT_CYCLING: int = 5
const PHASE_INTERNAL_LOAD: int = 6

const RELOAD_MODE_EXTERNAL_MAG: int = 0
const RELOAD_MODE_INTERNAL_MAG: int = 1

var _rust_core: RustFirearmMechanics = RustFirearmMechanics.new()

# Configuration parameters (forwarded to RustFirearmMechanics)
var magazine_capacity: int:
	get:
		return _rust_core.get_magazine_capacity()
	set(value):
		_rust_core.set_magazine_capacity(value)

var chamber_capacity: int:
	get:
		return _rust_core.get_chamber_capacity()
	set(value):
		_rust_core.set_chamber_capacity(value)

var auto_chambers_on_empty_reload: bool:
	get:
		return _rust_core.get_auto_chambers_on_empty_reload()
	set(value):
		_rust_core.set_auto_chambers_on_empty_reload(value)

var locks_open_on_empty: bool:
	get:
		return _rust_core.get_locks_open_on_empty()
	set(value):
		_rust_core.set_locks_open_on_empty(value)

var bolt_action: bool:
	get:
		return _rust_core.get_bolt_action()
	set(value):
		_rust_core.set_bolt_action(value)

var reload_mode: int:
	get:
		return _rust_core.get_reload_mode()
	set(value):
		_rust_core.set_reload_mode(value)

var default_ammo_path: String:
	get:
		return _rust_core.get_default_ammo_path()
	set(value):
		_rust_core.set_default_ammo_path(value)

# Current dynamic state (forwarded to RustFirearmMechanics)
var magazine_rounds: int:
	get:
		return _rust_core.get_magazine_rounds()
	set(value):
		_rust_core.set_magazine_rounds(value)

var chamber_rounds: int:
	get:
		return _rust_core.get_chamber_rounds()
	set(value):
		_rust_core.set_chamber_rounds(value)

var bolt_locked_open: bool:
	get:
		return _rust_core.get_bolt_locked_open()
	set(value):
		_rust_core.set_bolt_locked_open(value)

var bolt_open: bool:
	get:
		return _rust_core.is_bolt_open()
	set(value):
		_rust_core.set_bolt_open(value)

var operation_phase: int:
	get:
		return _rust_core.get_operation_phase()
	set(value):
		_rust_core.set_operation_phase(value)


func configure(config: Dictionary) -> void:
	_rust_core.configure(config)


func reconstruct_from_total(total: int) -> void:
	_rust_core.reconstruct_from_total(total)


func to_save_dict() -> Dictionary:
	return _rust_core.to_save_dict()


func restore_from_save_dict(state: Dictionary) -> bool:
	return _rust_core.restore_from_save_dict(state)


func can_fire() -> bool:
	return _rust_core.can_fire()


func is_bolt_open() -> bool:
	return _rust_core.is_bolt_open()


func has_spent_case() -> bool:
	return _rust_core.has_spent_case()


## No magazine (capacity 0) means the weapon can only be hand-loaded one round
## into the chamber — the magazine attachment is what makes it feed.
func has_no_magazine() -> bool:
	return _rust_core.has_no_magazine()


func has_reload_room() -> bool:
	return _rust_core.has_reload_room()


func peek_chamber_ammo_path() -> String:
	return _rust_core.peek_chamber_ammo_path()


func fire_round() -> String:
	return _rust_core.fire_round()


func cycle_action() -> String:
	return _rust_core.cycle_action()


func get_magazine_stack_array() -> Array:
	return _rust_core.get_magazine_stack_array()


func set_magazine_stack_array(stack: Array, capacity: int = -1) -> bool:
	var cap := magazine_capacity if capacity < 0 else capacity
	return _rust_core.set_magazine_stack_array(stack, cap)


func push_magazine_rounds(ammo_path: String, count: int) -> int:
	return _rust_core.push_magazine_rounds(ammo_path, count)


func get_magazine_bullet_at_position(index: int) -> String:
	return _rust_core.get_magazine_bullet_at_position(index)


func begin_reload_operation(is_mag_swap: bool) -> int:
	return _rust_core.begin_reload_operation(is_mag_swap)


func step_mag_out() -> Dictionary:
	return _rust_core.step_mag_out()


func step_mag_in(new_capacity: int, new_stack: Array, fallback_ammo_path: String = "", fallback_rounds: int = 0) -> Dictionary:
	return _rust_core.step_mag_in(new_capacity, new_stack, fallback_ammo_path, fallback_rounds)


func step_chamber_feed() -> String:
	return _rust_core.step_chamber_feed()


func step_hand_load_chamber(ammo_path: String, reserve_rounds: int) -> int:
	return _rust_core.step_hand_load_chamber(ammo_path, reserve_rounds)


func begin_bolt_cycle() -> int:
	return _rust_core.begin_bolt_cycle()


func step_bolt_open() -> Dictionary:
	return _rust_core.step_bolt_open()


func step_bolt_close() -> String:
	return _rust_core.step_bolt_close()


func begin_internal_load() -> int:
	return _rust_core.begin_internal_load()


func step_insert_round(ammo_path: String) -> bool:
	return _rust_core.step_insert_round(ammo_path)


func finish_internal_load() -> void:
	_rust_core.finish_internal_load()


func abort_operation() -> int:
	return _rust_core.abort_operation()


func finish_reload_tactical(reserve_rounds: int, ammo_path: String = "") -> int:
	if ammo_path.is_empty():
		return _rust_core.finish_reload_tactical(reserve_rounds)
	return _rust_core.finish_reload_tactical_typed(reserve_rounds, ammo_path)


func finish_reload_empty(reserve_rounds: int, ammo_path: String = "") -> int:
	if ammo_path.is_empty():
		return _rust_core.finish_reload_empty(reserve_rounds)
	return _rust_core.finish_reload_empty_typed(reserve_rounds, ammo_path)


func get_loaded_total() -> int:
	return _rust_core.get_loaded_total()


func is_empty() -> bool:
	return _rust_core.is_empty()
