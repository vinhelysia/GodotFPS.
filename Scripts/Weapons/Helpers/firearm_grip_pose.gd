@tool
class_name FirearmGripPose
extends Resource
## Palm, then thumb/index/middle/ring/little with three joints each.

@export var rotations: Array[Quaternion] = []


func is_valid() -> bool:
	return rotations.size() == 16 and rotations.all(
		func(rotation: Quaternion) -> bool:
			return rotation.is_finite() and rotation.length_squared() > 0.000001)
