extends Node

## Mantle a static ledge using the standing collider for the clearance probe.
@export var clearance_cast: ShapeCast3D
@export var standing_shape: CollisionShape3D
@export var minimum_height: float = 0.45
@export var maximum_height: float = 1.35
@export var reach: float = 0.85
@export var climb_speed: float = 3.6

const LANDING_CLEARANCE := 0.04

var _route: Array[Vector3] = []
@onready var _player := get_parent() as CharacterBody3D


func _ready() -> void:
	clearance_cast.add_exception(_player)


func is_active() -> bool:
	return not _route.is_empty()


func cancel() -> void:
	_route.clear()


func try_start(forward: Vector3) -> bool:
	if climb_speed <= 0.0 or maximum_height <= minimum_height:
		return false
	var box := standing_shape.shape as BoxShape3D
	var shape_center := standing_shape.global_position - _player.global_position
	var foot_offset := shape_center.y - box.size.y * 0.5
	var start := _player.global_position
	var face_start := start + Vector3.UP * (foot_offset + minimum_height)
	var query := PhysicsRayQueryParameters3D.create(face_start, face_start + forward * reach,
			_player.collision_mask, [_player.get_rid()])
	var face := _player.get_world_3d().direct_space_state.intersect_ray(query)
	if face.is_empty() or not face.collider is StaticBody3D:
		return false
	var face_normal: Vector3 = face.normal
	if absf(face_normal.y) > 0.2 or face_normal.dot(forward) > -0.65:
		return false

	var lifted := start + Vector3.UP * (maximum_height + LANDING_CLEARANCE)
	var depth := absf(forward.x) * box.size.x * 0.5 + absf(forward.z) * box.size.z * 0.5
	var across := lifted + forward * (face_start.distance_to(face.position) + depth + 0.08)
	clearance_cast.collision_mask = _player.collision_mask
	clearance_cast.global_transform = Transform3D(Basis.IDENTITY, across + shape_center)
	var descent := maximum_height - minimum_height + LANDING_CLEARANCE
	clearance_cast.target_position = Vector3.DOWN * descent
	clearance_cast.force_shapecast_update()
	if not clearance_cast.is_colliding():
		return false
	if not clearance_cast.get_collider(0) is StaticBody3D:
		return false
	if clearance_cast.get_collision_normal(0).dot(Vector3.UP) < cos(_player.floor_max_angle):
		return false
	var drop := descent * clearance_cast.get_closest_collision_safe_fraction()
	var landing := across + Vector3.DOWN * maxf(0.0, drop - LANDING_CLEARANCE)
	if _path_blocked(start, lifted) or _path_blocked(lifted, across) or _path_blocked(across, landing):
		return false
	_route.assign([lifted, across, landing])
	return true


func advance(delta: float) -> void:
	var budget := climb_speed * delta
	while is_active() and budget > 0.0:
		var offset: Vector3 = _route.front() - _player.global_position
		var distance := offset.length()
		if _player.move_and_collide(offset.limit_length(budget)) != null:
			cancel()
			return
		if distance > budget:
			return
		budget -= distance
		_route.pop_front()


func _path_blocked(from: Vector3, to: Vector3) -> bool:
	var pose := _player.global_transform
	pose.origin = from
	return _player.test_move(pose, to - from)
