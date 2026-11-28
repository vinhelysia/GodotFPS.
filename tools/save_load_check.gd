extends Node

const HUB := "res://Scene/Hideout/stash_hub.tscn"
const RAID_FIXTURE := "res://tools/save_load_raid_fixture.tscn"
const LOADING_SCREEN := "res://Scene/SceneManagement/LoadingScene.tscn"
const MISSING_HUB := "res://tools/__save_load_check_missing_hub__.tscn"
const SLOT := "Roundtrip"
const PILOT := preload("res://Scene/Items/Attachments/PartsPilot/ak47_parts_pilot.tres")
const RAIL := preload("res://Scene/Items/Attachments/PartsPilot/optic_rail.tres")
const OPTIC := preload("res://Scene/Items/Attachments/elcan_specter_item.tres")
const MAGAZINE := preload("res://Scene/Items/Attachments/ak_mag_30.tres")
const BACKPACK := preload("res://Scene/Items/Gear/Backpack_Field.tres")
const FOOD := preload("res://Scene/Items/Consumables/canned_food_item.tres")

var check_result: Dictionary
var _checks := 0
var _failures: Array[String] = []
var _loads := 0
var _manager := CogitoSceneManager


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	reparent(get_tree().root)
	var directory := "save_load_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	if _check(DirAccess.open("user://").make_dir(directory) == OK, "Create unused save root"):
		var save_root := "user://" + directory
		_manager.cogito_state_dir = save_root
		_manager.switch_active_slot_to(SLOT)
		await _exercise_save_flow()
		# Leave the manager on the test root through shutdown, including its temp cleanup.
		_check(_remove_test_tree(save_root) == OK, "Remove disposable save root")
	check_result = {"checks": _checks, "passed": _failures.is_empty(), "failures": _failures}
	print("Save/load check: " + JSON.stringify(check_result))
	if DisplayServer.get_name() == "headless":
		get_tree().quit(0 if _failures.is_empty() else 1)


func _exercise_save_flow() -> void:
	if not _check(get_tree().change_scene_to_file(HUB) == OK, "Launch Hub"):
		return
	if not _check(await _wait_for(func(): return _in_scene(HUB)), "Hub has a live player"):
		return
	var hub = get_tree().current_scene
	var player := _manager._current_player_node as CogitoPlayer
	player.set_physics_process(false)
	var stash := hub.get_node("StashCrate_A") as CogitoContainer
	var weapon := InventorySlotPD.clone_wieldable_item(PILOT)
	_check(weapon.attach_part("mount", RAIL.duplicate_instance()) == null, "Install mount")
	_check(weapon.attach_part("mount/optic", OPTIC.duplicate_instance()) == null, "Install nested optic")
	weapon.set_magazine_rounds(17)
	var weapon_slot := _slot(weapon)
	_check(player.equipment.equip(&"primary_1", weapon_slot) == null, "Equip rifle")
	var hud := player.get_node(player.player_hud) as CogitoPlayerHudManager
	var quickslots := hud.inventory_interface.quick_slots as CogitoQuickslots
	_check_quickslot_owner(quickslots, player)
	var primary_quickslot: CogitoQuickslotContainer = quickslots.quickslot_containers[0]
	_check(player.equipment.unequip(&"primary_1") == weapon_slot and player.inventory_data.assigned_quickslots[0] == null
		and primary_quickslot.inventory_slot_reference == null, "Unequipping clears the primary quickslot in data and HUD")
	_check(player.equipment.equip(&"primary_1", weapon_slot) == null
		and player.inventory_data.assigned_quickslots[0] == weapon_slot and primary_quickslot.inventory_slot_reference == weapon_slot,
		"Equipping binds the primary quickslot in data and HUD")
	var bag := _slot(BACKPACK)
	_check(player.equipment.equip(&"backpack", bag) == null, "Equip backpack")
	var magazine: AttachmentItemPD = MAGAZINE.duplicate_instance()
	magazine.loaded_rounds = 12
	bag.contents.inventory_slots[0] = _slot(magazine)
	stash.inventory_data.inventory_slots[0] = _slot(FOOD, 2)
	var quest := CogitoQuest.new()
	quest.quest_name = "Roundtrip quest"
	quest.quest_counter_goal = 7
	quest.quest_counter_current = 3
	CogitoQuestManager.active.add_quest(quest)
	var saved_position := player.global_position
	_manager._current_world_dict["save_load_check"] = {"visited": true}
	if not _check(hub.commit_save(SLOT), "Stage and commit full Hub slot"):
		return
	_check(FileAccess.file_exists(_manager.scene_state_path(SLOT, str(hub.name))), "Published scene resource exists")
	_check_rejected_saves(player, weapon_slot)

	var outgoing_inventory := player.inventory_data
	player.equipment = CogitoEquipment.new()
	player.global_position += Vector3.UP * 2.0
	stash.inventory_data.inventory_slots[0] = null
	CogitoQuestManager.active.clear_group()
	_manager._current_world_dict.clear()
	_manager.loading_saved_game(SLOT)
	_check(outgoing_inventory != player.inventory_data and outgoing_inventory.assigned_quickslots[0] == weapon_slot,
		"Restoring equipment leaves the outgoing inventory quickslot intact")
	_check(_loads == 1, "Full load emits player_state_loaded once")
	_check(player.global_position.is_equal_approx(saved_position), "Restore player position")
	_check(_manager._current_world_dict.get("save_load_check") == {"visited": true}, "Restore world dictionary")
	_check(CogitoQuestManager.active.quests.size() == 1 and CogitoQuestManager.active.quests[0].quest_counter_current == 3,
		"Restore active quest progression")
	_check_carried_gear(player)

	await get_tree().process_frame
	_check(_stash_quantity(hub) == 2, "Restore stash scene contents")
	player.set_physics_process(true)
	await _exercise_raid(hub)


func _check_quickslot_owner(quickslots: CogitoQuickslots, player: CogitoPlayer) -> void:
	var alternate := CogitoPlayer.new()
	var interaction := PlayerInteractionComponent.new()
	alternate.add_child(interaction)
	alternate.player_interaction_component = interaction
	var alternate_inventory := CogitoInventory.new()
	alternate_inventory.owner = alternate
	quickslots.inventory_reference = alternate_inventory
	_check(quickslots.player_interaction_component == interaction, "Quickslot cycling follows the bound inventory owner")
	quickslots.inventory_reference = null
	_check(quickslots.player_interaction_component == null, "Clearing inventory also clears the quickslot input context")
	quickslots.inventory_reference = player.inventory_data
	_check(quickslots.player_interaction_component == player.player_interaction_component, "Rebinding restores the original player quickslot context")
	alternate.free()


func _check_rejected_saves(player: CogitoPlayer, weapon_slot: InventorySlotPD) -> void:
	player.player_state_loaded.connect(func(): _loads += 1)
	_manager.load_player_state(player, "Missing")
	_manager.load_player_state(player, "../invalid")
	_check(_loads == 0 and player.equipment.get_equipped(&"primary_1") == weapon_slot, "Missing and invalid slots leave the live player untouched")
	var invalid_path: String = _manager.player_state_path("WrongType")
	if _check(DirAccess.make_dir_absolute(invalid_path.get_base_dir()) == OK, "Create wrong-type slot"):
		_check(ResourceSaver.save(Resource.new(), invalid_path) == OK, "Write invalid player resource type")
		_manager.load_player_state(player, "WrongType")
		_check(_loads == 0 and player.equipment.get_equipped(&"primary_1") == weapon_slot, "Wrong resource type is rejected before restore")
	var player_path: String = _manager.player_state_path(SLOT)
	var original_hash := FileAccess.get_sha256(player_path)
	var inactive_path: String = _manager.slot_dir_path(SLOT).path_join("commit_0")
	if _check(player_path.get_base_dir().get_file() == "commit_1", "First commit is generation one"):
		var blocker := FileAccess.open(inactive_path, FileAccess.WRITE)
		if _check(blocker != null, "Block the next generation with a file"):
			blocker.close()
			_check(not _manager.commit_staged_save(SLOT), "Staged commit failure is reported")
			_check(_manager.player_state_path(SLOT) == player_path and FileAccess.get_sha256(player_path) == original_hash,
				"Failed commit preserves the published generation")
			_check(DirAccess.remove_absolute(inactive_path) == OK, "Remove commit blocker")


func _exercise_raid(hub) -> void:
	hub.raid_scene_path = RAID_FIXTURE
	var connector: String = hub.raid_connector
	var saved_path: String = _manager.player_state_path(SLOT)
	var saved_hash := FileAccess.get_sha256(saved_path)
	var backpack: InventorySlotPD = (_manager._current_player_node as CogitoPlayer).equipment.get_equipped(&"backpack")
	hub.raid_connector = "MissingRaidConnector"
	hub.start_raid()
	hub.raid_connector = connector
	if not _check(_in_scene(HUB) and not hub.departing and _manager.raid_departure == null
		and backpack != null and _manager._current_player_node.equipment.get_equipped(&"backpack") == backpack
		and _manager.player_state_path(SLOT) == saved_path and FileAccess.get_sha256(saved_path) == saved_hash,
		"Rejected deploy keeps Hub, backpack and published save"):
		return

	var hub_name := str(hub.name)
	hub.deployment_seconds = 0.0
	hub.start_raid()
	var departure := _manager.raid_departure
	_check(departure != null and departure.slot == SLOT and departure.player_state != null
		and departure.player_state.player_current_scene_path == HUB
		and departure.display_name == hub.raid_display_name and departure.deployment_seconds == 0.0,
		"Hub hands the raid the prepared snapshot and deployment settings")
	var prepared_hub_hash := FileAccess.get_sha256(_manager.scene_state_path(SLOT, hub_name))
	if not _check(await _wait_for(_raid_is_ready), "Deploy Hub to the live raid fixture"):
		return
	_check(_manager.raid_departure == null, "Raid clears the handoff after committing the fallback")
	var raid = get_tree().current_scene
	_check_carried_gear(_manager._current_player_node)
	_check(not raid.commit_save(SLOT), "Deployed raid blocks manual commit")
	var abandon := _manager.get_existing_player_state(SLOT)
	_check(abandon != null and abandon.player_current_scene_path == HUB
		and abandon.player_equipment.get_equipped(&"backpack") == null, "Departure publishes a stripped Hub fallback")
	_check(not prepared_hub_hash.is_empty()
		and FileAccess.get_sha256(_manager.scene_state_path(SLOT, hub_name)) == prepared_hub_hash,
		"Abandon fallback leaves the published Hub scene and stash intact")
	if not _check(await _fail_hub_transition(raid.extract), "Failed extract load leaves the live raid in place"):
		return
	_check(raid.active_raid and raid.process_mode == Node.PROCESS_MODE_INHERIT
		and _manager.raid_return == null and _manager.fade_panel.modulate.a == 0.0,
		"Failed extract clears the handoff and restores play for another extract attempt")
	if not await _extract_and_retry_save(raid):
		return
	hub = get_tree().current_scene
	_check_carried_gear(_manager._current_player_node)
	_check(_stash_quantity(hub) == 2, "Extraction preserves stash")
	hub._close_result()
	hub.raid_scene_path = RAID_FIXTURE
	hub.deployment_seconds = 0.0
	hub.start_raid()
	if not _check(await _wait_for(_raid_is_ready), "Redeploy after extraction"):
		return
	raid = get_tree().current_scene
	var player := _manager._current_player_node as CogitoPlayer
	if not _check(await _fail_hub_transition(func(): player.player_attributes["health"].subtract(10000.0)),
		"Failed death load leaves the raid in place"):
		return
	var outcome := _manager.raid_return
	var error_panel = raid.return_error
	if not _check(raid.process_mode == Node.PROCESS_MODE_DISABLED and is_instance_valid(error_panel)
		and error_panel.visible and outcome != null and not outcome.extracted and outcome.slot == SLOT,
		"Failed death keeps the raid frozen and exposes Retry for the staged outcome"):
		return
	var staged_path: String = _manager.player_state_path("temp")
	var staged_hash := FileAccess.get_sha256(staged_path)
	error_panel.retry_requested.emit()
	_check(_manager.is_currently_loading and _manager.raid_return == outcome
		and not staged_hash.is_empty() and FileAccess.get_sha256(staged_path) == staged_hash,
		"Death Retry starts a new load with the original staged snapshot")
	if not _check(await _wait_for(_hub_returned), "Player death retries the Hub load and commits"):
		return
	player = _manager._current_player_node
	_check(player.equipment.get_equipped(&"backpack") == null and player.equipment.get_equipped(&"primary_1") == null
		and player.inventory_data.assigned_quickslots[0] == null, "Death clears carried equipment and quickslot")
	_check(_stash_quantity(get_tree().current_scene) == 2, "Death preserves stash")
	_check(_manager.raid_return == null, "Successful death return clears the handoff")


func _fail_hub_transition(finish: Callable) -> bool:
	get_tree().node_added.connect(_break_next_hub_load)
	finish.call()
	var failed := await _wait_for(func():
		return (_in_scene(RAID_FIXTURE) and not get_tree().node_added.is_connected(_break_next_hub_load)
			and not get_tree().current_scene.ending_raid))
	if get_tree().node_added.is_connected(_break_next_hub_load):
		get_tree().node_added.disconnect(_break_next_hub_load)
	return failed


func _break_next_hub_load(node: Node) -> void:
	if node.scene_file_path == LOADING_SCREEN and node.get("next_scene_path") == HUB:
		get_tree().node_added.disconnect(_break_next_hub_load)
		# Fail after the raid has staged the outcome and the real loader enters the tree.
		node.set("next_scene_path", MISSING_HUB)


func _extract_and_retry_save(raid: Node) -> bool:
	var published_path: String = _manager.player_state_path(SLOT)
	var published_hash := FileAccess.get_sha256(published_path)
	var inactive := "commit_0" if published_path.get_base_dir().get_file() == "commit_1" else "commit_1"
	var manifest: String = _manager.slot_dir_path(SLOT).path_join(inactive).path_join("manifest.json")
	if not _check(DirAccess.rename_absolute(manifest, manifest + ".bak") == OK, "Move aside the inactive test manifest"):
		return false
	if not _check(DirAccess.make_dir_absolute(manifest) == OK, "Block the next return commit with a directory"):
		return false

	raid.extract()
	var showed_result := await _wait_for(func():
		return _in_scene(HUB) and is_instance_valid(get_tree().current_scene.result_panel))
	var unblocked := _check(DirAccess.remove_absolute(manifest) == OK, "Unblock the return commit")
	if not _check(showed_result, "Show the raid result even when the return save fails") or not unblocked:
		return false

	var hub := get_tree().current_scene
	var outcome := _manager.raid_return
	_check(not hub.return_saved and outcome != null and outcome.slot == SLOT and outcome.extracted,
		"Failed return commit retains the extracted handoff")
	_check(not published_hash.is_empty() and _manager.player_state_path(SLOT) == published_path
		and FileAccess.get_sha256(published_path) == published_hash,
		"Failed return commit preserves the published fallback")
	hub.result_panel.retry_save_requested.emit()
	return _check(_hub_returned() and _manager.raid_return == null and _manager.player_state_path(SLOT) != published_path,
		"Retry publishes the return save and clears the handoff")


func _check_carried_gear(player: CogitoPlayer) -> void:
	var equipped: InventorySlotPD = player.equipment.get_equipped(&"primary_1")
	if _check(equipped != null and equipped == player.inventory_data.assigned_quickslots[0], "Quickslot aliases equipped rifle"):
		var weapon := equipped.inventory_item as WieldableItemPD
		_check(weapon != null and weapon.get_part("mount/optic") != null
			and weapon.get_part("mount/optic").get_source_path() == OPTIC.resource_path, "Restore nested optic")
		_check(weapon != null and weapon.get_magazine_rounds() == 17, "Restore installed magazine rounds")
	var bag: InventorySlotPD = player.equipment.get_equipped(&"backpack")
	if _check(bag != null and bag.contents != null and bag.contents.owner == player, "Restore bag grid and bind it to live player"):
		var slot: InventorySlotPD = bag.contents.inventory_slots[0]
		_check(slot != null and slot.inventory_item is AttachmentItemPD
			and slot.inventory_item.loaded_rounds == 12, "Restore spare magazine inside backpack")


func _slot(item: InventoryItemPD, quantity: int = 1) -> InventorySlotPD:
	var slot := InventorySlotPD.new()
	slot.inventory_item = item
	slot.quantity = quantity
	return slot


func _stash_quantity(hub: Node) -> int:
	var stash := hub.get_node("StashCrate_A") as CogitoContainer
	var slot := stash.inventory_data.inventory_slots[0]
	return slot.quantity if slot != null else 0


func _in_scene(path: String) -> bool:
	var scene := get_tree().current_scene
	return scene != null and scene.scene_file_path == path and not _manager.is_currently_loading \
		and is_instance_valid(_manager._current_player_node)


func _raid_is_ready() -> bool:
	return _in_scene(RAID_FIXTURE) and get_tree().current_scene.active_raid and not get_tree().current_scene.deploying


func _hub_returned() -> bool:
	return _in_scene(HUB) and get_tree().current_scene.return_saved and is_instance_valid(get_tree().current_scene.result_panel)


func _wait_for(condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + 15000
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return condition.call()


func _remove_test_tree(path: String) -> Error:
	for directory in DirAccess.get_directories_at(path):
		var error := _remove_test_tree(path.path_join(directory))
		if error != OK:
			return error
	for file in DirAccess.get_files_at(path):
		var error := DirAccess.remove_absolute(path.path_join(file))
		if error != OK:
			return error
	return DirAccess.remove_absolute(path)


func _check(condition: bool, description: String) -> bool:
	_checks += 1
	if not condition:
		_failures.append(description)
	return condition
