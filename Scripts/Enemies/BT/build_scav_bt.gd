extends SceneTree

## Dev tool — regenerates Scene/Enemies/BT/scav_brain.tres programmatically.
## Run via `godot --headless --path . --script res://Scripts/Enemies/BT/build_scav_bt.gd`.

func _init():
	var runner := Node.new()
	get_root().call_deferred("add_child", runner)
	runner.ready.connect(func():
		_rebuild_bt()
		runner.queue_free()
		quit()
	)


func _rebuild_bt() -> void:
	var bt := BehaviorTree.new()
	var root := BTDynamicSelector.new()
	bt.root_task = root

	# --- Combat branch (guard: alert >= COMBAT=2) ---
	var combat_seq := BTDynamicSequence.new()
	combat_seq.custom_name = "CombatSequence"

	var cond_combat: BTCondition = (load("res://Scripts/Enemies/BT/Tasks/btc_alert_at_least.gd") as GDScript).new()
	cond_combat.min_level = 2  # Alert.COMBAT
	cond_combat.custom_name = "IsCombatAlert"

	var face: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_face_target.gd") as GDScript).new()
	face.custom_name = "FaceTarget"

	var combat_actions := BTDynamicSelector.new()
	combat_actions.custom_name = "CombatActions"

	var disengage: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_disengage.gd") as GDScript).new()
	disengage.custom_name = "DisengageNoAmmo"

	var reload: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_reload.gd") as GDScript).new()
	reload.custom_name = "ReloadWeapon"
	if ResourceLoader.exists("res://Assets/SFX/Firearm/AKM/akm_magout_metal.wav"):
		reload.reload_sound = load("res://Assets/SFX/Firearm/AKM/akm_magout_metal.wav")

	var take_cover: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_take_cover.gd") as GDScript).new()
	take_cover.custom_name = "TakeCover"

	var should_strafe: BTCondition = (load("res://Scripts/Enemies/BT/Tasks/btc_should_strafe.gd") as GDScript).new()
	should_strafe.custom_name = "ShouldStrafe"

	var strafe: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_strafe.gd") as GDScript).new()
	strafe.custom_name = "Strafe"

	var strafe_seq := BTDynamicSequence.new()
	strafe_seq.custom_name = "StrafeSequence"
	strafe_seq.add_child(should_strafe)
	strafe_seq.add_child(strafe)

	var shoot: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_shoot.gd") as GDScript).new()
	shoot.custom_name = "ShootTarget"
	if ResourceLoader.exists("res://Assets/SFX/Firearm/AKM/akm_close_outdoor_01.wav"):
		shoot.shoot_sound = load("res://Assets/SFX/Firearm/AKM/akm_close_outdoor_01.wav")

	var suppress: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_suppress.gd") as GDScript).new()
	suppress.custom_name = "SuppressTarget"
	if ResourceLoader.exists("res://Assets/SFX/Firearm/AKM/akm_close_outdoor_01.wav"):
		suppress.shoot_sound = load("res://Assets/SFX/Firearm/AKM/akm_close_outdoor_01.wav")

	var move_to_target: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_move_to.gd") as GDScript).new()
	move_to_target.custom_name = "MoveToTarget"
	move_to_target.position_var = &"last_known_pos"

	combat_actions.add_child(disengage)      # 1st: retreat to cover if mag+reserve empty
	combat_actions.add_child(reload)         # 2nd: cover reload if mag empty & reserve available
	combat_actions.add_child(take_cover)     # 3rd: sprint to cover if under fire & exposed
	combat_actions.add_child(strafe_seq)     # 4th: tactical flank / cover-to-cover
	combat_actions.add_child(shoot)          # 5th: shoot if LOS+range (with cover peek)
	combat_actions.add_child(suppress)       # 6th: suppress fresh last_known_pos on brief LOS loss
	combat_actions.add_child(move_to_target) # 7th: push / pursue

	combat_seq.add_child(cond_combat)
	combat_seq.add_child(face)
	combat_seq.add_child(combat_actions)
	root.add_child(combat_seq)

	# --- Investigate branch (guard: has_last_known) ---
	var invest_seq := BTDynamicSequence.new()
	invest_seq.custom_name = "InvestigateSequence"

	var cond_invest: BTCondition = (load("res://Scripts/Enemies/BT/Tasks/btc_has_last_known.gd") as GDScript).new()
	cond_invest.custom_name = "HasInvestigationTarget"

	var move_to_invest: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_move_to.gd") as GDScript).new()
	move_to_invest.custom_name = "MoveToInvestigation"
	move_to_invest.position_var = &"last_known_pos"

	var look_around: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_look_around.gd") as GDScript).new()
	look_around.custom_name = "LookAround"

	invest_seq.add_child(cond_invest)
	invest_seq.add_child(move_to_invest)
	invest_seq.add_child(look_around)
	root.add_child(invest_seq)

	# --- Patrol branch (default) ---
	var patrol: BTAction = (load("res://Scripts/Enemies/BT/Tasks/bt_patrol.gd") as GDScript).new()
	patrol.custom_name = "PatrolPath"
	root.add_child(patrol)

	DirAccess.make_dir_recursive_absolute("res://Scene/Enemies/BT")
	var target_path := "res://Scene/Enemies/BT/scav_brain.tres"
	var err := ResourceSaver.save(bt, target_path)
	var uid := ResourceUID.text_to_id("uid://dootm3wprrons")
	if uid != ResourceUID.INVALID_ID:
		ResourceSaver.set_uid(target_path, uid)
	print("Saved scav_brain.tres: ", err)
