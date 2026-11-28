extends Weapon_Resource
class_name SemiAutoCarbine_Resource
## Weapon resource for semi-automatic carbines supporting both internal and detachable magazines.

@export_group("Semi-Auto Carbine")
## Minimum seconds between trigger pulls.
@export var trigger_reset_time: float = 0.11


func _init() -> void:
	magazine_capacity = 10
	chamber_capacity = 1
	locks_open_on_empty = true
	auto_chambers_on_empty_reload = true
	manual_cycle_required = false


func get_fire_mode() -> FireMode:
	return FireMode.SEMI


func get_fire_cooldown() -> float:
	return trigger_reset_time


func start_reload(weapon: Node) -> bool:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._mechanics == null or firearm._item_ref == null:
		return false
	var current_mag := firearm._item_ref.get_magazine()
	if current_mag == null or current_mag.is_internal_magazine:
		if firearm.has_method(&"start_eft_internal_reload"):
			return bool(firearm.start_eft_internal_reload(current_mag != null))
		return false
	return false


func play_post_fire_visual(weapon: Node) -> void:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._shoot_motion == null:
		return
	firearm._shoot_motion.fire_part_locked = locks_open_on_empty \
		and firearm._mechanics != null and firearm._mechanics.bolt_locked_open


func on_reload_chamber_feed(weapon: Node) -> void:
	var firearm := weapon as CogitoFirearm
	if firearm == null or firearm._shoot_motion == null:
		return
	var locked := locks_open_on_empty \
		and firearm._mechanics != null and firearm._mechanics.bolt_locked_open
	if not locked and firearm._shoot_motion.fire_part_locked:
		firearm._shoot_motion.release_fire_part_lock()
	firearm._shoot_motion.fire_part_locked = locked
