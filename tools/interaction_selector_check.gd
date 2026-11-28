extends Node3D

const SELECTOR := preload("res://Scene/Components/interaction_raycast.tscn")
const FEATURE_LAB := preload("res://Scene/Range/feature_lab.tscn")
const SELECTOR_PATH := "res://Scripts/Interaction/InteractionRayCast.cs"

var _events: Array[String] = []
var _failures: Array[String] = []
var _checks := 0


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var collisions_completed := await _check_collisions()
	var lab_completed := await _check_feature_lab()
	_check(collisions_completed and lab_completed, "Both test scenarios reached their final assertions")
	print("Interaction selector check: " + JSON.stringify({
		"checks": _checks,
		"failures": _failures,
		"passed": _failures.is_empty(),
		"user_directory": OS.get_user_data_dir(),
	}))
	if DisplayServer.get_name() == "headless":
		get_tree().quit(0 if _failures.is_empty() else 1)


func _check_collisions() -> bool:
	var selector := SELECTOR.instantiate() as RayCast3D
	var script := selector.get_script() as Script
	var is_managed := script != null and script.resource_path == SELECTOR_PATH
	_check(is_managed, "The authored selector scene loads its C# script")
	if not is_managed:
		selector.free()
		return false

	var fixture := Node3D.new()
	add_child(fixture)
	selector.set(&"ShowDebugShapes", true)
	fixture.add_child(selector)
	selector.connect(&"InteractableSeen", func(target: Node): _events.append(str(target.name)))
	selector.connect(&"InteractableUnseen", func(): _events.append("unseen"))
	var shape_cast := selector.get_node("InteractionShapecast") as ShapeCast3D
	var hotspot := selector.get_node("ShapecastHotspot") as Node3D
	var ray_highlight := selector.get_node("RaycastHighlighter") as MeshInstance3D
	var target_highlight := selector.get_node("TargetHighlighter") as MeshInstance3D

	var direct := _add_box(fixture, "Direct", Vector3(0, 0, -1.6), Vector3(0.08, 0.18, 0.08))
	var left := _add_box(fixture, "Left", Vector3(-0.08, 0, -0.985), Vector3(0.06, 0.18, 0.10))
	var right := _add_box(fixture, "Right", Vector3(0.082, 0, -1.087), Vector3(0.06, 0.18, 0.08))
	await _settle_physics()
	_check(selector.get_collider() == direct and _shape_contacts(shape_cast).has(left),
		"Real physics exposes the direct ray and a nearer shape contact")
	_expect_events(["Direct"], "A direct hit wins over nearer shape candidates without repeat signals")
	_check(target_highlight.visible and not ray_highlight.visible
		and target_highlight.global_position.is_equal_approx(selector.get_collision_point()),
		"Direct-hit debug marker identifies the selected contact")

	direct.position.x = 4
	# An overlapping shape samples both contacts together, independent of which
	# surface a swept cast happens to reach first.
	shape_cast.position.z = -1.06
	shape_cast.target_position = Vector3.ZERO
	await _settle_physics()
	var contacts := _shape_contacts(shape_cast)
	_check(not selector.is_colliding() and contacts.has(left) and contacts.has(right),
		"With the ray clear, both off-axis targets still overlap the shape cast")
	_expect_events(["Left"], "Fallback chooses the contact nearest to the ray origin")
	_check(hotspot.position.is_equal_approx(Vector3(0, 0, -1.5)) and not ray_highlight.visible,
		"A ray miss leaves the debug hotspot at its authored position")

	var blocker := _add_box(fixture, "Blocker", Vector3(0, 0, -1.136), Vector3(0.02, 0.18, 0.04), false)
	await _settle_physics()
	_check(selector.get_collider() == blocker and ray_highlight.visible
		and hotspot.global_position.is_equal_approx(selector.get_collision_point()),
		"A non-interactable ray hit shifts the reference to the contact point")
	_expect_events(["Right"], "Fallback chooses the nearest contact to the blocked ray and ignores the blocker")

	left.queue_free()
	right.queue_free()
	blocker.queue_free()
	await _settle_physics()
	_expect_events(["unseen"], "Freeing the selected target clears it exactly once")

	direct.position.x = 0
	await _settle_physics()
	_expect_events(["Direct"], "A target is selected again after returning to the beam")
	fixture.remove_child(direct)
	await _settle_physics()
	_check(is_instance_valid(direct), "The detached target is still alive")
	_expect_events(["unseen"], "A live target leaving the tree also clears the selection exactly once")
	direct.free()
	fixture.queue_free()
	await get_tree().process_frame
	return true


func _check_feature_lab() -> bool:
	var lab := FEATURE_LAB.instantiate() as Node3D
	add_child(lab)
	var player := lab.get_node("Player") as CogitoPlayer
	var interactor: PlayerInteractionComponent = player.player_interaction_component
	var selector: RayCast3D = interactor.interaction_raycast
	var door := lab.get_node("LockedDoor") as CogitoDoor
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	player.global_position = door.global_position + Vector3(0.75, 0.82, 1.4)
	player.body.rotation = Vector3.ZERO
	player.neck.rotation = Vector3.ZERO
	player.head.rotation = Vector3.ZERO
	await _settle_physics()
	var script := selector.get_script() as Script if is_instance_valid(selector) else null
	_check(script != null and script.resource_path == SELECTOR_PATH and selector.get_collider() == door
		and interactor.interactable == door and hud.prompt_area.get_child_count() > 0,
		"The production player detector sends the visible door to the interaction component and HUD")
	if script == null:
		lab.queue_free()
		return false

	selector.call(&"ClearTarget")
	var cleared := hud.prompt_area.get_children().all(func(prompt): return prompt.is_queued_for_deletion())
	_check(interactor.interactable == null and cleared,
		"The pickup clear method synchronously clears the player target and HUD prompts")
	await _settle_physics()

	var lockpick := door.get_node("LockpickInteraction")
	_press_key_for(&"interact2")
	_check(door.is_locked and player.is_showing_ui and is_instance_valid(lockpick._modal),
		"The configured interaction key opens the actual Feature Lab lockpick through input routing")
	_press_key_for(&"menu")
	_check(not player.is_showing_ui and door.is_locked and not get_tree().paused,
		"The configured menu key returns control without opening pause or unlocking the door")

	door.queue_free()
	await _settle_physics()
	_check(interactor.interactable == null and hud.prompt_area.get_child_count() == 0,
		"A disappearing target clears the production prompt")
	lab.queue_free()
	await get_tree().process_frame
	return true


func _press_key_for(action: StringName) -> void:
	for binding in InputMap.action_get_events(action):
		if binding is InputEventKey:
			var event := binding.duplicate() as InputEventKey
			event.pressed = true
			get_viewport().push_input(event)
			return
	_check(false, "A keyboard binding is present for " + str(action))


func _shape_contacts(shape_cast: ShapeCast3D) -> Array[Node3D]:
	var contacts: Array[Node3D] = []
	for index in shape_cast.get_collision_count():
		var collider := shape_cast.get_collider(index) as Node3D
		if collider != null:
			contacts.append(collider)
	return contacts


func _settle_physics() -> void:
	for frame in 4:
		await get_tree().physics_frame
	# SceneTree.process_frame fires before node _Process callbacks run, so wait
	# one extra idle frame for InteractionRayCast._Process to publish its state.
	await get_tree().process_frame
	await get_tree().process_frame


func _add_box(parent: Node3D, body_name: String, center: Vector3, size: Vector3,
		interactable := true) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = body_name
	body.position = center
	var box := BoxShape3D.new()
	box.size = size
	var shape := CollisionShape3D.new()
	shape.shape = box
	body.add_child(shape)
	parent.add_child(body)
	if interactable:
		body.add_to_group(&"interactable")
	return body


func _expect_events(expected: Array[String], description: String) -> void:
	_check(_events == expected, "%s (got %s)" % [description, str(_events)])
	_events.clear()


func _check(passed: bool, description: String) -> void:
	_checks += 1
	if not passed:
		_failures.append(description)
