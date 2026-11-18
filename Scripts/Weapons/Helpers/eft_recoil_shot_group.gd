class_name EftRecoilShotGroup
extends Resource
## Inclusive shot-index ranges; overlapping groups add their ranges in EFT.

@export_range(0, 100) var start_shot: int = 0
@export_range(0, 100) var end_shot: int = 0
@export var rotation_strength := Vector2.ZERO
@export var position_strength := Vector2.ZERO
@export var angle_degrees := Vector2.ZERO
