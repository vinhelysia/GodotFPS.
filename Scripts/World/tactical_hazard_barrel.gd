extends StaticBody3D
class_name TacticalHazardBarrel
## Shootable pressurized fuel drum that detonates once cumulative projectile damage reaches max_hp.
## Deals wall-occluded radial blast damage, chain-triggers adjacent drums, and alerts nearby AI via SoundEvents.

signal damage_received(damage_value: float, bullet_direction: Vector3, bullet_position: Vector3)
signal detonated(blast_origin: Vector3)

@export_range(10.0, 200.0, 5.0) var max_hp: float = 35.0
@export_range(2.0, 15.0, 0.5) var blast_radius: float = 6.5
@export_range(20.0, 200.0, 5.0) var blast_max_damage: float = 95.0
@export_range(60.0, 250.0, 5.0) var blast_loudness: float = 190.0
@export var intact_visual: Node3D
@export var charred_visual: Node3D
@export var flash_light: OmniLight3D
@export var explosion_sound: AudioStream

var cogito_properties: CogitoProperties = null
var hp: float = 35.0
var is_detonated: bool = false
var _last_attacker: Node = null


func _ready() -> void:
	hp = max_hp
	add_to_group("tactical_hazard_barrel")
	if not damage_received.is_connected(_on_damage_received):
		damage_received.connect(_on_damage_received)
	if is_instance_valid(intact_visual):
		intact_visual.visible = true
	if is_instance_valid(charred_visual):
		charred_visual.visible = false
	if is_instance_valid(flash_light):
		flash_light.visible = false


func receive_projectile_damage(dmg: float, direction: Vector3, hit_position: Vector3, attacker: Node = null) -> void:
	_last_attacker = attacker
	_on_damage_received(dmg, direction, hit_position)


func _on_damage_received(damage_value: float, _bullet_direction: Vector3, _bullet_position: Vector3) -> void:
	if is_detonated or damage_value <= 0.0:
		return
	hp -= damage_value
	if hp <= 0.0:
		detonate(_last_attacker)


func detonate(attacker: Node = null) -> void:
	if is_detonated:
		return
	is_detonated = true
	hp = 0.0

	if is_instance_valid(intact_visual):
		intact_visual.visible = false
	if is_instance_valid(charred_visual):
		charred_visual.visible = true

	var origin := global_position + Vector3(0.0, 0.55, 0.0)

	if is_instance_valid(flash_light):
		flash_light.visible = true
		flash_light.light_energy = 8.0
		var tw := create_tween()
		tw.tween_property(flash_light, "light_energy", 0.0, 0.42)
		tw.tween_callback(flash_light.hide)

	var asp := get_node_or_null("AudioStreamPlayer3D") as AudioStreamPlayer3D
	if asp != null and explosion_sound != null:
		asp.stream = explosion_sound
		asp.play()

	var se := get_node_or_null("/root/SoundEvents")
	if se != null:
		var actor: Node = attacker if is_instance_valid(attacker) else CogitoSceneManager._current_player_node
		if not is_instance_valid(actor):
			actor = self
		se.sound_emitted.emit(Vector3(global_position.x, global_position.y + 0.2, global_position.z), blast_loudness, &"explosion", actor)

	_apply_radial_blast(origin, attacker)
	detonated.emit(origin)


func _apply_radial_blast(origin: Vector3, attacker: Node) -> void:
	var w3d := get_world_3d()
	if w3d == null:
		return
	var space := w3d.direct_space_state
	var self_rid := get_rid()

	# 1. Damage HostileNPCs within blast_radius if not occluded by static walls
	for n in get_tree().get_nodes_in_group("hostile_npc"):
		if not is_instance_valid(n) or not (n is Node3D):
			continue
		var npc := n as Node3D
		var target_pt := npc.global_position + Vector3(0.0, 0.95, 0.0)
		var dist := origin.distance_to(target_pt)
		if dist > blast_radius:
			continue
		var excl: Array[RID] = [self_rid]
		if npc is CollisionObject3D:
			excl.append((npc as CollisionObject3D).get_rid())
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, target_pt, 1, excl))
		if not hit.is_empty():
			continue
		var falloff := 1.0 - clampf(dist / blast_radius, 0.0, 0.85)
		var dmg := blast_max_damage * falloff
		var dir := (target_pt - origin).normalized()
		if npc.has_method("receive_projectile_damage"):
			npc.receive_projectile_damage(dmg, dir, target_pt, attacker)
		elif npc.has_signal("damage_received"):
			npc.emit_signal("damage_received", dmg, dir, target_pt)

	# 2. Damage Player within blast_radius if not occluded by static walls
	# CogitoPlayer's origin sits at waist height (+0.80m above feet), so +0.25m probes chest center (~1.05m above floor).
	var player := CogitoSceneManager._current_player_node as CogitoPlayer
	if is_instance_valid(player) and not player.is_dead:
		var p_pt := player.global_position + Vector3(0.0, 0.25, 0.0)
		var p_dist := origin.distance_to(p_pt)
		if p_dist <= blast_radius:
			var p_excl: Array[RID] = [self_rid, player.get_rid()]
			var p_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, p_pt, 1, p_excl))
			if p_hit.is_empty():
				var p_falloff := 1.0 - clampf(p_dist / blast_radius, 0.0, 0.85)
				player.decrease_attribute("health", blast_max_damage * p_falloff)

	# 3. Sympathetic chain-detonation on nearby fuel drums within 4.2m
	for other in get_tree().get_nodes_in_group("tactical_hazard_barrel"):
		if other == self or not is_instance_valid(other) or not (other is TacticalHazardBarrel):
			continue
		var ob := other as TacticalHazardBarrel
		if ob.is_detonated:
			continue
		if origin.distance_to(ob.global_position + Vector3(0.0, 0.55, 0.0)) <= 4.2:
			var o_hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(origin, ob.global_position + Vector3(0.0, 0.55, 0.0), 1, [self_rid, ob.get_rid()]))
			if o_hit.is_empty():
				get_tree().create_timer(0.12).timeout.connect(func():
					if is_instance_valid(ob) and not ob.is_detonated:
						ob.detonate(attacker)
				)
