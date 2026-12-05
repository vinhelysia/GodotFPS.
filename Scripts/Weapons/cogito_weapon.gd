extends CogitoWieldable
class_name CogitoFirearm
## Thin orchestrator bridging Weapon_Resource types into Cogito's wieldable system.
## Delegates fire logic, post-fire visuals, anim transitions, and reset to
## weapon_data virtuals; motion to helper RefCounted objects.
##
## Usage:
## 1. Create a wieldable scene (Node3D root with AnimationPlayer + AudioStreamPlayer3D + mesh).
## 2. Attach this script to the root.
## 3. Assign a Weapon_Resource (or subclass) to weapon_data.
## 4. Create a WieldableItemPD inventory item:
##    - charge_max = magazine size
##    - charge_current = starting ammo in magazine
##    - wieldable_damage = damage per hit/pellet
##    - wieldable_range = hitscan/camera ray distance
##    - wieldable_scene = this weapon scene
##    - ammo_item_name = name of the AmmoItemPD in inventory
## 5. Add a Marker3D named "Bullet_Point" (unique name) as the muzzle origin.

enum ShootMotionMode { ANIMATION, TWEEN }
enum ShellEjectTiming { ON_FIRE, ON_CYCLE }
## Mutually-exclusive action states. CYCLING is bolt-action cycle-between-shots.
enum WeaponState { IDLE, CYCLING, RELOADING }
# ── EXPORTS (names preserved for .tscn compatibility) ────────────────────────

@export_group("Weapon Configuration")
## The Weapon_Resource that defines fire mode, recoil, and type-specific data.
@export var weapon_data: Weapon_Resource
@export_group("Shell Ejection")
@export var shell_casing_scene: PackedScene
@export var shell_ejection_profile: ShellEjectionProfile
@export_enum("On Fire", "On Cycle") var shell_eject_timing: int = ShellEjectTiming.ON_FIRE
@export var max_shell_casings: int = 10
@onready var shell_eject_point: Marker3D = get_node_or_null("%shell_eject_point") as Marker3D
@export_group("Muzzle")
## Marker3D where bullets/projectiles spawn. Set via unique name %Bullet_Point.
@onready var bullet_point: Marker3D = get_node_or_null("%Bullet_Point") as Marker3D
## Strong-hand grip / pistol-grip pivot for obstruction roll/yaw. Unique name %Grip_Point.
@onready var grip_point: Marker3D = get_node_or_null("%Grip_Point") as Marker3D
## Muzzle flash scene to spawn on each shot (first-person view).
## Use any muzzle_flash_0N.tscn or short_flash_0N.tscn from Scene/VFX/MuzzleFlash.
@export var muzzle_flash_scene: PackedScene
@export var muzzle_flash_scale: float = 1.0

@export_group("Audio")
@export var sound_shoot: AudioStream
@export var sound_shoot_suppressed: AudioStream
@export var sound_reload: AudioStream

@export_group("ADS Settings")
## Camera FOV when aiming down sights.
@export var ads_fov: float = 65.0
## Default local position of the weapon (hip-fire). Used to tween back from ADS.
@export var default_position: Vector3
## Manual ADS position for sights without an AimCamera marker. X is centered.
@export var ads_position: Vector3 = Vector3(0, 0, 0)
## Recoil vector while aiming. If zero, uses hip recoil scaled by 0.4.
@export var aim_recoil_values: Vector3 = Vector3.ZERO
## Time used when sprint interrupts ADS. Keeps sprint responsive without snapping.
@export_range(0.0, 0.5, 0.01) var ads_to_sprint_time: float = 0.12

@export_group("Shoot Motion")
@export_enum("Animation", "Procedural") var shoot_motion_mode: int = ShootMotionMode.TWEEN
@export var hip_shot_position_offset: Vector3 = Vector3.ZERO
@export var hip_shot_rotation_deg: Vector3 = Vector3.ZERO
@export var ads_shot_position_offset: Vector3 = Vector3.ZERO
@export var ads_shot_rotation_deg: Vector3 = Vector3.ZERO
## Optional native-equation pilot; null preserves the existing procedural model.
@export var native_recoil_profile: EftRecoilProfile
@export var shoot_kick_out_time: float = 0.03
@export var shoot_return_time: float = 0.06
## Legacy scene property; procedural recoil now composes with ADS instead of blocking it.
@export var block_ads_during_shot_tween: bool = true

@export_group("Fire Part Motion")
@export var fire_part_node: NodePath
@export var fire_part_position_offset: Vector3 = Vector3.ZERO
@export var fire_part_out_time: float = 0.03
@export var fire_part_return_time: float = 0.06

@export_group("Extra Animations")
## Shoot animation while ADS (leave empty to reuse primary).
@export var anim_shoot_ads: String = "action_primary_ads"
## Reload animation when magazine is completely empty.
@export var anim_reload_empty: String = "reload_empty"
## Reload animation when magazine is completely empty while ADSing.
@export var anim_reload_empty_ads: String = "reload_empty_ads"
## Reload animation while ADSing.
@export var anim_reload_ads: String = "reload_ads"
## Bolt-cycle animation while ADS (leave empty to fall back to boltCycleAnimation).
@export var bolt_cycle_animation_ads: String = "bolt_cycle_ads"

@export_group("Bolt Tween")
## Assign the bolt handle mesh node (e.g. Cylinder_001). When set, bolt cycle uses tweens.
## Tween parameters (positions, rotations, durations) live in BoltAction_Resource.
@export var bolt_part_node: NodePath

@export_group("Pistol Parts")
## Node mesh của hammer. Khi set + weapon_data là Pistol_Resource → chạy hammer tween khi bắn.
@export var hammer_part_node: NodePath

@export_group("Trigger Animation")
## Rotation component of the trigger node relative to its parent.
@export_enum("X", "Y", "Z") var trigger_rotation_axis: int = 2
## Signed rotation in degrees from the trigger's authored rest pose.
@export var trigger_pull_rotation: float = -20.0
## Minimum time (seconds) the trigger stays pulled.
@export var trigger_min_hold_time: float = 0.1

@export_group("Equip Motion")
@export var holster_position_offset := Vector3(-0.949, -0.942, -0.365)
@export var holster_rotation_offset_deg := Vector3(-0.709, 88.913, -33.123)
@export_range(0.01, 2.0, 0.01) var equip_time: float = 0.5
@export_range(0.01, 2.0, 0.01) var unequip_time: float = 0.5

@export_group("Obstruction")
## When the gun's collision box hits a wall, rotate it around %Grip_Point (handle stays fixed).
@export var enable_obstruction: bool = true
## Cross-section of the gun's obstruction box: x = width, y = height. Length is not set here —
## it is measured every frame from %Grip_Point to %Bullet_Point, so it always matches the model.
## Height is kept small on purpose: a tall box false-triggers on floors when aiming down.
@export var obstruction_box_size: Vector2 = Vector2(0.14, 0.10)
## Pull toward body at full obstruction.
@export_range(0.0, 0.8, 0.01) var obstruction_pull_back: float = 0.28
## Yaw around grip at full obstruction; muzzle swings screen-left.
@export_range(0.0, 90.0, 0.5) var obstruction_yaw_deg: float = 55.0
## Roll around grip at full obstruction.
@export_range(0.0, 90.0, 0.5) var obstruction_roll_deg: float = 35.0
## Extra lateral slide toward screen-left at full obstruction.
@export_range(0.0, 0.5, 0.01) var obstruction_side: float = 0.18
## Optional pitch around grip (usually 0).
@export_range(0.0, 90.0, 0.5) var obstruction_pitch_deg: float = 0.0
## Exp smoothing speed (slower = less spray/lean flicker snap).
@export_range(1.0, 40.0, 0.5) var obstruction_smooth_speed: float = 12.0
## Auto-exit ADS when jammed. Set ≥1.0 to disable.
@export_range(0.0, 1.0, 0.01) var obstruction_ads_break_threshold: float = 0.85
## Tarkov EFTHardSettings.STOP_AIMING_AT overlap depth in meters (~0.10 m).
@export_range(0.01, 0.5, 0.01) var obstruction_stop_aiming_depth: float = 0.10

@export_group("Attachments")
## MeshInstance3D nodes holding the built-in magazine. A fitted magazine that
## carries a magazine_mesh swaps their mesh IN PLACE — the reload animation
## drives these nodes' position/rotation/visible, so a magazine parented to a
## static marker instead would sit still while the animation pulls the mag out.
@export var magazine_mesh_nodes: Array[NodePath] = []
## Hidden while a muzzle attachment with a mount_scene is fitted, so the built-in
## muzzle device doesn't clip through the suppressor spawned at %Bullet_Point.
@export var muzzle_hide_nodes: Array[NodePath] = []
## When true, reloading a detachable magazine requires a loaded spare AttachmentItemPD
## magazine in pockets/backpack and refuses loose-round teleportation.
@export var strict_magazine_swap: bool = false
## Normalized reload animation progress where MagOut commits (0..1).
@export_range(0.05, 0.95, 0.01) var reload_mag_out_ratio: float = 0.30
## Normalized reload animation progress where MagIn commits (0..1).
@export_range(0.05, 0.95, 0.01) var reload_mag_in_ratio: float = 0.68
## Normalized reload animation progress where ChamberFeed commits on empty reload (0..1).
@export_range(0.05, 0.99, 0.01) var reload_chamber_feed_ratio: float = 0.90


## Grip pivot in this firearm's local space (fallback: origin / approximate handle).
func get_grip_local_position() -> Vector3:
	if grip_point != null and is_instance_valid(grip_point):
		return to_local(grip_point.global_position)
	return Vector3(0.0, -0.06, 0.05)

# ── Constants ────────────────────────────────────────────────────────────────

const _TurnAwayPose = preload("res://Scripts/Weapons/Helpers/eft_turn_away_pose.gd")
const ADS_RECOIL_SCALE: float = 0.4
const RECOIL_THRESHOLD: float = 0.001
const DATA_ONLY_SUPPRESSOR_EXTENSION_M: float = 0.18
const OBSTRUCTED_BARREL_FULL_LOCK_OVERLAP: float = 0.15

# ── HELPERS (instantiated in _ready, not scene nodes) ────────────────────────

var _shoot_motion: ShootMotionController
var _trigger: TriggerAnimator
var _wield_tween: Tween
var _ads: ADSController
var _ammo: AmmoManager

# ── INTERNAL STATE ───────────────────────────────────────────────────────────

var _state: WeaponState = WeaponState.IDLE
var _mechanics: FirearmMechanicalState = null
var _trigger_held: bool = false
var _fire_cooldown: float = 0.0
var _sprint_blocked_press: bool = false
var _item_ref: WieldableItemPD
var _rest_rotation_degrees: Vector3 = Vector3.ZERO
var _post_fire_cycle_tween: Tween = null
var _bolt_part: Node3D = null
var _bolt_cycle_tween: Tween = null
var _bolt_root_tween: Tween = null
var _bolt_pre_cycle_rest_rot: Vector3 = Vector3.ZERO
var _hammer_part: Node3D = null
var _hammer_tween: Tween = null
var _audio_reload: AudioStreamPlayer3D
var _reload_mechanics_snapshot: Dictionary = {}
var _reload_is_mag_swap: bool = false
var _reload_is_chamber_rack_only: bool = false
var _reload_phase_committed: bool = false
var _reload_spare_candidate: Dictionary = {}
var _reload_detached_mag: AttachmentItemPD = null
var _setup_valid: bool = false
var _obstruction_blocked: bool = false
var _ads_input_held: bool = false
var _aiming_interrupted_by_overlap: bool = false
var _obstruction_overlap_depth: float = 0.0
var _obstruction_overlap_value: float = 0.0
var _obstruction_weapon_ln: float = 0.0
var _cached_muzzle_obstruction_ext: float = 0.0

# Effective ADS values combine exports, attachments and the selected sight.
@onready var _eff_ads_fov: float = ads_fov
@onready var _eff_ads_time: float = ads_time
@onready var _eff_ads_position: Vector3 = ads_position
var _flash_suppressed: bool = false
var _optic_aim_camera: Marker3D
# NodePath -> Mesh authored in the scene, cached before the first magazine swap.
var _builtin_magazine_meshes: Dictionary = {}
var _reload_magazine_rest: Dictionary = {}
@onready var _reload_hand := get_node_or_null("Hands/LeftHandGrip/ReloadMotion") as Node3D
@onready var _bolt_hand := get_node_or_null("Hands/RightHandGrip/BoltMotion") as Node3D


# ── Lifecycle ────────────────────────────────────────────────────────────────

func _ready() -> void:
	if wieldable_mesh:
		wieldable_mesh.hide()
	if animation_player:
		animation_player.animation_finished.connect(_on_anim_finished)
	_audio_reload = AudioStreamPlayer3D.new()
	_audio_reload.bus = audio_stream_player_3d.bus if audio_stream_player_3d else "Master"
	add_child(_audio_reload)

	_trigger = TriggerAnimator.new(self, trigger_rotation_axis)
	_shoot_motion = ShootMotionController.new(self)
	if native_recoil_profile != null:
		if native_recoil_profile.is_valid():
			_shoot_motion.native_model = EftRecoilModel.new(native_recoil_profile)
		else:
			push_error("Invalid native recoil profile on " + name)
	_ads = ADSController.new(self, _shoot_motion)
	_ammo = AmmoManager.new(null)
	_setup_valid = _validate_required_setup()
	if not _setup_valid:
		set_physics_process(false)
		return
	_sync_shoot_motion_config()
	_capture_rest_state()
	for path in magazine_mesh_nodes:
		var magazine := get_node_or_null(path) as Node3D
		if magazine != null:
			_reload_magazine_rest[magazine] = [magazine.transform, magazine.visible]
	if bolt_part_node != NodePath(""):
		_bolt_part = get_node_or_null(bolt_part_node) as Node3D
	if hammer_part_node != NodePath(""):
		_hammer_part = get_node_or_null(hammer_part_node) as Node3D


func _process(delta: float) -> void:
	if _setup_valid:
		if _state == WeaponState.RELOADING:
			_advance_reload_keyframes()
		var native_model := _shoot_motion.native_model
		if native_model != null:
			native_model.advance(delta, _trigger_held)
			var recoil_node := _get_recoil_node()
			if recoil_node:
				var intended := native_model.get_camera_rotation(true)
				var applied: Vector3 = recoil_node.set_native_recoil(intended)
				if not is_equal_approx(applied.x, intended.x):
					native_model.accept_camera_pitch(applied.x)
				if not recoil_node.set_camera_shake_rotation(native_model.get_camera_shake_rotation()):
					native_model.reset_camera_shake()
		_shoot_motion.advance(delta)


func _notification(what: int) -> void:
	if what == NOTIFICATION_DISABLED:
		reset_camera_shake()


func reset_camera_shake() -> void:
	if _shoot_motion != null and _shoot_motion.native_model != null:
		_shoot_motion.native_model.reset_camera_shake()


func _physics_process(delta: float) -> void:
	if not _setup_valid or weapon_data == null:
		return

	if _state == WeaponState.RELOADING:
		_advance_reload_keyframes()

	var cooldown_overrun := minf(0.0, _fire_cooldown - delta) if _fire_cooldown > 0.0 else 0.0
	_fire_cooldown = maxf(0.0, _fire_cooldown - delta)
	# Movement pauses do not pause the world (inventory/dialogue), so stop held
	# fire ourselves. Clearing the latch also prevents firing again when UI closes.
	if _trigger_held and _is_player_input_blocked():
		action_primary(_item_ref, true)

	# Auto-fire loop — only when state is IDLE (not reloading/cycling).
	if _trigger_held and _state == WeaponState.IDLE and _fire_cooldown <= 0.0:
		if _is_player_sprinting():
			_trigger_held = false
		elif _item_ref and _mechanics != null and _mechanics.can_fire():
			_try_fire()
			# Carry the fraction of a tick so auto fire does not round every interval up.
			_fire_cooldown = maxf(0.0, _fire_cooldown + cooldown_overrun)
		else:
			_trigger_held = false


# ── CogitoWieldable interface ────────────────────────────────────────────────

func equip(_player_interaction_component: PlayerInteractionComponent) -> void:
	player_interaction_component = _player_interaction_component
	_item_ref = item_reference
	if _ammo:
		_ammo.set_pic(player_interaction_component)
	if not _setup_valid:
		_trigger_held = false
		return
	_apply_attachment_visuals()
	_shoot_motion.cancel(false)
	animation_player.stop()
	position = default_position
	rotation_degrees = _rest_rotation_degrees
	_reset_state()
	_compute_effective_ads()
	
	_initialize_equipped_mechanics()

	_play_wield_transition(true)
	_configure_recoil()


## Rebuild the live working state from this item before equip presentation continues.
func _initialize_equipped_mechanics() -> void:
	_mechanics = FirearmMechanicalState.new()
	if weapon_data and _item_ref:
		# The fitted magazine — not the Weapon_Resource — decides how much the
		# weapon feeds. No magazine = chamber only (see FirearmMechanicalState).
		var config := weapon_data.get_mechanics_config()
		var magazine := _item_ref.get_magazine()
		config["magazine_capacity"] = magazine.magazine_capacity if magazine else 0
		config["reload_mode"] = FirearmMechanicalState.RELOAD_MODE_INTERNAL_MAG \
			if (magazine != null and magazine.is_internal_magazine) \
			else FirearmMechanicalState.RELOAD_MODE_EXTERNAL_MAG
		config["default_ammo_path"] = _resolve_default_ammo_path()
		_mechanics.configure(config)
		_restore_mechanics_from_item()
		if magazine != null and not magazine.cartridge_stack.is_empty():
			var item_state := _item_ref.get_firearm_mechanical_state()
			if not item_state.has("magazine_stack") or (item_state["magazine_stack"] as Array).is_empty():
				_mechanics.set_magazine_stack_array(magazine.get_cartridge_stack(), magazine.magazine_capacity)
		# Set metadata for HUD displays
		_item_ref.set_meta("magazine_capacity", _mechanics.magazine_capacity)
		_item_ref.set_meta("chamber_capacity", _mechanics.chamber_capacity)
		_apply_mechanics_visual_state()
		_commit_mechanics_to_item()


func _resolve_default_ammo_path() -> String:
	if _item_ref != null:
		var mag := _item_ref.get_magazine()
		if mag != null and not mag.get_default_ammo_path().is_empty():
			return mag.get_default_ammo_path()
		if _ammo != null:
			var first_ammo := _ammo.peek_first_compatible_ammo(_item_ref)
			if first_ammo != null and not first_ammo.resource_path.is_empty():
				return first_ammo.resource_path
		match _item_ref.ammo_item_name.strip_edges():
			".45 ACP", "45. ACP", "45.ACP":
				return "res://Scene/Items/Bullets/45. ACP/45.ACP_Item.tres"
			"7.62x51mm":
				return "res://Scene/Items/Bullets/76251/7_62x51mm_item.tres"
			"7.62x39mm":
				return "res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres"
			"9x39mm":
				return "res://Scene/Weapons/Firearms/AR/AS-VAL/val_9x39_sp5_ammo.tres"
			"12x70mm", "12/70", "12ga":
				return "res://Scene/Weapons/Firearms/Shotgun/MP-153/mp153_12x70_buckshot_ammo.tres"
	return "res://Scene/Items/Bullets/76239/7.62x39mm_Item.tres"


func unequip() -> void:
	if not _setup_valid or _shoot_motion == null or _ads == null:
		_trigger_held = false
		_state = WeaponState.IDLE
		return

	_preserve_mechanics_on_unequip()

	_cancel_mechanical_tweens()
	_shoot_motion.cancel(true)
	var recoil_node := _get_recoil_node()
	if recoil_node:
		recoil_node.reset_recoil()
	_apply_mechanics_visual_state()
	_apply_rest_pose()
	_trigger_held = false
	_ads_input_held = false
	_aiming_interrupted_by_overlap = false
	_state = WeaponState.IDLE
	_sprint_blocked_press = false
	if _ads.is_aiming:
		_ads.exit(weapon_data, _eff_ads_fov, _eff_ads_time, default_position,
				block_ads_during_shot_tween, _shoot_motion.is_active, true,
				player_interaction_component)
	else:
		_ads.cancel_tweens_and_snap(weapon_data, _eff_ads_fov, default_position, _eff_ads_position)
	animation_player.stop(true)
	_reset_reload_pose()
	_play_wield_transition(false)


func wait_for_wield_transition() -> void:
	if _wield_tween != null and _wield_tween.is_running():
		await _wield_tween.finished


func _play_wield_transition(equipping: bool) -> void:
	if _wield_tween != null:
		_wield_tween.kill()
	var lowered_position := default_position + holster_position_offset
	var lowered_rotation := _rest_rotation_degrees + holster_rotation_offset_deg
	if equipping:
		position = lowered_position
		rotation_degrees = lowered_rotation
		if wieldable_mesh:
			wieldable_mesh.show()

	_wield_tween = create_tween().set_parallel()
	var duration := equip_time if equipping else unequip_time
	if equipping:
		_wield_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_wield_tween.tween_property(self, "position", default_position if equipping else lowered_position, duration)
	_wield_tween.tween_property(self, "rotation_degrees", _rest_rotation_degrees if equipping else lowered_rotation, duration)
	if not equipping and wieldable_mesh:
		_wield_tween.chain().tween_callback(wieldable_mesh.hide)


## Restore an interrupted reload if no phase committed yet; otherwise preserve the
## committed phase state (e.g. MagOut mag-less state or MagIn unchambered state).
func _preserve_mechanics_on_unequip() -> void:
	if _state == WeaponState.RELOADING:
		_advance_reload_keyframes()
		if _reload_phase_committed and _mechanics:
			_mechanics.abort_operation()
			if _reload_detached_mag != null and _ammo != null:
				_ammo.store_detached_magazine(_reload_detached_mag)
				_reload_detached_mag = null
		elif not _reload_mechanics_snapshot.is_empty() and _mechanics:
			_mechanics.restore_from_save_dict(_reload_mechanics_snapshot)
			if _mechanics.operation_phase != FirearmMechanicalState.PHASE_IDLE:
				_mechanics.abort_operation()
	_clear_reload_tracking()
	_commit_mechanics_to_item()


func _clear_reload_tracking() -> void:
	_reload_mechanics_snapshot.clear()
	_reload_is_mag_swap = false
	_reload_is_chamber_rack_only = false
	_reload_phase_committed = false
	_reload_spare_candidate.clear()
	_reload_detached_mag = null


## Interrupts an active reload in-place (e.g. sprint / UI / cancel), preserving any
## already-committed keyframe (MagOut or MagIn) and rolling back if still pre-MagOut.
func interrupt_reload() -> void:
	if _state != WeaponState.RELOADING:
		return
	_preserve_mechanics_on_unequip()
	_cancel_mechanical_tweens()
	if animation_player and animation_player.is_playing() and _is_reload_animation(animation_player.current_animation):
		animation_player.stop()
	_reset_reload_pose()
	_state = WeaponState.IDLE
	_apply_mechanics_visual_state()
	_apply_rest_pose()


## These mechanical tweens are stopped before recoil/rest/ADS cleanup below.
func _cancel_mechanical_tweens() -> void:
	if _bolt_hand != null:
		_bolt_hand.transform = Transform3D.IDENTITY
	if _bolt_cycle_tween:
		_bolt_cycle_tween.kill()
		_bolt_cycle_tween = null
	if _bolt_root_tween:
		_bolt_root_tween.kill()
		_bolt_root_tween = null
	if _hammer_tween:
		_hammer_tween.kill()
		_hammer_tween = null
	if _post_fire_cycle_tween:
		_post_fire_cycle_tween.kill()
		_post_fire_cycle_tween = null


func action_primary(_passed_item_reference: InventoryItemPD, _is_released: bool) -> void:
	_item_ref = _passed_item_reference as WieldableItemPD
	if not _setup_valid or weapon_data == null:
		_trigger_held = false
		return

	if _is_released:
		_trigger_held = false
		if not _sprint_blocked_press:
			var elapsed: float = Time.get_ticks_msec() / 1000.0 - _trigger.press_time
			var delay: float = maxf(0.0, trigger_min_hold_time - elapsed)
			_trigger.release_delayed(delay)
		_sprint_blocked_press = false
		return

	if _is_player_sprinting() or _is_player_input_blocked():
		_sprint_blocked_press = true
		return

	_sprint_blocked_press = false
	_trigger.press_time = Time.get_ticks_msec() / 1000.0
	_trigger.pull(trigger_pull_rotation)

	var mode := weapon_data.get_fire_mode()

	# AUTO weapons: flag continuous fire, attempt first shot immediately
	if mode == Weapon_Resource.FireMode.AUTO:
		if _item_ref and (_mechanics == null or not _mechanics.can_fire()):
			_item_ref.send_empty_hint()
			return
		_trigger_held = true
		_try_fire()
		return

	# All other modes: single shot on press
	_try_fire()


func action_secondary(_is_released: bool) -> void:
	if not _setup_valid or weapon_data == null or _ads == null:
		return
	if _is_released:
		_ads_input_held = false
		_aiming_interrupted_by_overlap = false
		if _bolt_root_tween:
			_bolt_root_tween.kill()
			_bolt_root_tween = null
			rotation_degrees = _bolt_pre_cycle_rest_rot
		_ads.exit(weapon_data, _eff_ads_fov, _eff_ads_time, default_position,
				false, _shoot_motion.is_active, false,
				player_interaction_component)
	else:
		_ads_input_held = true
		if player_interaction_component != null and player_interaction_component.is_consumable_action_active():
			return
		if _obstruction_blocked or _obstruction_overlap_value > _TurnAwayPose.READY_TO_AIM_OVERLAP:
			_aiming_interrupted_by_overlap = true
			return
		if _ads.is_aiming or _is_player_sprinting() or _ads.is_view_blocked():
			return
		_aiming_interrupted_by_overlap = false
		if _bolt_root_tween:
			_bolt_root_tween.kill()
			_bolt_root_tween = null
			rotation_degrees = _bolt_pre_cycle_rest_rot
		_compute_effective_ads()
		_ads.enter(weapon_data, _eff_ads_fov, _eff_ads_time, _eff_ads_position, default_position,
				false, _shoot_motion.is_active,
				animation_player, player_interaction_component)


func reload() -> void:
	if player_interaction_component != null and player_interaction_component.is_consumable_action_active():
		return
	if not _setup_valid or weapon_data == null or animation_player == null or _state != WeaponState.IDLE or animation_player.is_playing():
		return
	if _item_ref == null or _mechanics == null:
		return

	_clear_reload_tracking()
	if weapon_data.start_reload(self):
		return
	var current_mag := _item_ref.get_magazine()
	var is_detachable_mag := current_mag != null and not current_mag.is_internal_magazine
	var spare_candidate: Dictionary = {}
	if current_mag == null or is_detachable_mag:
		spare_candidate = _ammo.find_best_spare_magazine(_item_ref)

	var use_mag_swap := false
	var use_chamber_rack_only := false

	if not spare_candidate.is_empty():
		var spare_rounds := int(spare_candidate.get("rounds", 0))
		if current_mag == null or _mechanics.has_reload_room() or spare_rounds > _mechanics.magazine_rounds or not _mechanics.can_fire():
			use_mag_swap = true
		else:
			return
	elif is_detachable_mag:
		if not _mechanics.can_fire() and _mechanics.magazine_rounds > 0:
			use_chamber_rack_only = true
		elif strict_magazine_swap or _ammo.has_any_compatible_magazine(_item_ref):
			if player_interaction_component:
				player_interaction_component.send_hint(null, "No loaded magazines for " + _item_ref.name)
			return
		else:
			if not _mechanics.has_reload_room() or _ammo.get_available_ammo(_item_ref) <= 0:
				return
	else:
		# No magazine attached (chamber hand-load) or internal magazine top-load
		if not _mechanics.has_reload_room() or _ammo.get_available_ammo(_item_ref) <= 0:
			return

	var reload_anim := _get_reload_animation_name()
	_reload_mechanics_snapshot = _mechanics.to_save_dict()
	_reload_is_mag_swap = use_mag_swap
	_reload_is_chamber_rack_only = use_chamber_rack_only
	_reload_spare_candidate = spare_candidate

	if use_mag_swap:
		if current_mag != null:
			_mechanics.begin_reload_operation(true)
		else:
			_mechanics.operation_phase = FirearmMechanicalState.PHASE_RELOAD_MAG_IN
	elif use_chamber_rack_only:
		_mechanics.operation_phase = FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED
	elif _mechanics.has_no_magazine():
		_mechanics.begin_reload_operation(false)

	_state = WeaponState.RELOADING
	_shoot_motion.cancel(true)
	_apply_rest_pose()
	if not _play_anim(reload_anim):
		_mechanics.restore_from_save_dict(_reload_mechanics_snapshot)
		_clear_reload_tracking()
		_state = WeaponState.IDLE
		return

	_play_reload_sound()


func cancel_ads_for_sprint() -> void:
	_cancel_ads_with_duration(ads_to_sprint_time)


## A collision exit must not wait for a shot tween to finish.
func cancel_ads_for_obstruction() -> void:
	_cancel_ads_with_duration(ads_to_sprint_time, true)


func set_obstruction_blocked(blocked: bool) -> void:
	_obstruction_blocked = blocked
	if blocked:
		if _ads != null and _ads.is_aiming and _ads_input_held:
			_aiming_interrupted_by_overlap = true
		cancel_ads_for_obstruction()


## Tarkov WeaponOverlapView (0x1807a7000) + IsHandsReadyToAim (0x1807aa620):
## Interrupts ADS when obstructed, gates ADS while OverlapValue > 0.25, and auto-resumes
## ADS once overlap clears below STOP_AIMING_AT and OverlapValue < 0.20 while RMB is held.
func update_obstruction_state(
		blocked: bool,
		overlap_depth: float,
		overlap_value: float,
		weapon_ln: float
) -> void:
	_obstruction_overlap_depth = maxf(0.0, overlap_depth)
	_obstruction_overlap_value = maxf(0.0, overlap_value)
	_obstruction_weapon_ln = maxf(0.0, weapon_ln)
	set_obstruction_blocked(blocked)

	if not blocked and _aiming_interrupted_by_overlap:
		if not _ads_input_held or _is_player_input_blocked():
			_aiming_interrupted_by_overlap = false
			return
		if _obstruction_overlap_depth < obstruction_stop_aiming_depth \
				and _obstruction_overlap_value < _TurnAwayPose.RESUME_AIM_OVERLAP \
				and _ads != null and not _ads.is_aiming \
				and _state == WeaponState.IDLE \
				and not _is_player_sprinting() \
				and not _ads.is_view_blocked():
			_aiming_interrupted_by_overlap = false
			_compute_effective_ads()
			_ads.enter(weapon_data, _eff_ads_fov, _eff_ads_time, _eff_ads_position, default_position,
					false, _shoot_motion.is_active,
					animation_player, player_interaction_component)


## World-space forward bore direction of the firearm container (including TurnAwayEffector fold).
func get_physical_barrel_direction() -> Vector3:
	var parent_3d := get_parent_node_3d()
	if parent_3d != null:
		var dir := -parent_3d.global_transform.basis.z
		if dir.length_squared() > Weapon_Resource.MIN_SHOT_DIR_LEN_SQ:
			return dir.normalized()
	var fallback := -global_transform.basis.z
	if fallback.length_squared() > Weapon_Resource.MIN_SHOT_DIR_LEN_SQ:
		return fallback.normalized()
	return Vector3.FORWARD


## Returns forward barrel overhang (meters) added by fitted muzzle devices / suppressors.
func get_obstruction_muzzle_extension() -> float:
	if _cached_muzzle_obstruction_ext > 0.0:
		return _cached_muzzle_obstruction_ext
	var item := _item_ref if _item_ref != null else item_reference
	if item != null:
		var muz := item.get_attachment_item(AttachmentItemPD.AttachmentSlot.MUZZLE)
		if muz != null and muz.suppresses_muzzle_flash and muz.mount_scene == null:
			return DATA_ONLY_SUPPRESSOR_EXTENSION_M
	return 0.0


func _cancel_ads_with_duration(duration: float, _force: bool = false) -> void:
	if _ads == null or weapon_data == null:
		return
	if _ads.is_aiming:
		if _bolt_root_tween:
			_bolt_root_tween.kill()
			_bolt_root_tween = null
			rotation_degrees = _bolt_pre_cycle_rest_rot
		_ads.exit(weapon_data, _eff_ads_fov, _eff_ads_time, default_position,
				false, _shoot_motion.is_active, false,
				player_interaction_component, duration)


func is_ads_active() -> bool:
	return _ads != null and _ads.is_aiming


func should_suspend_container_motion() -> bool:
	return (animation_player != null and animation_player.is_playing()) \
		or (_wield_tween != null and _wield_tween.is_running()) \
		or _state != WeaponState.IDLE \
		or _trigger_held \
		or (_shoot_motion != null and _shoot_motion.is_active)


# ── Fire logic ───────────────────────────────────────────────────────────────

func _try_fire() -> void:
	if not _setup_valid or bullet_point == null or player_interaction_component == null:
		_trigger_held = false
		return
	if _is_player_sprinting() or _is_player_input_blocked():
		_trigger_held = false
		return
	# State gate replaces the old _is_reloading + _bolt_is_cycled + _pump_ready
	# guard chain: any non-IDLE state blocks fire.
	if weapon_data == null or _state != WeaponState.IDLE or _fire_cooldown > 0.0:
		return
	if _item_ref == null or _mechanics == null or not _mechanics.can_fire():
		if weapon_data != null and weapon_data.handle_fire_when_cannot_fire(self):
			_trigger_held = false
			return
		if _item_ref:
			_item_ref.send_empty_hint()
		_trigger_held = false
		return

	if not _item_ref.parts_allow_fire():
		player_interaction_component.send_hint(null, "Missing: " + ", ".join(_item_ref.missing_required_parts()))
		_trigger_held = false
		return
	var mode := weapon_data.get_fire_mode()

	if _uses_animation_shoot_motion() and mode != Weapon_Resource.FireMode.AUTO and _is_shoot_animation_playing():
		return

	# Snapshot the shot before mechanics/animation callbacks can move the muzzle.
	var ctx := _build_fire_context()
	if ctx.is_empty():
		_trigger_held = false
		return

	# ── Execute shot ─────────────────────────────────────────────────────────

	_consume_and_commit_shot()

	# Sound
	var shot_sound := sound_shoot_suppressed if _flash_suppressed and sound_shoot_suppressed != null else sound_shoot
	if shot_sound != null:
		audio_stream_player_3d.stream = shot_sound
		audio_stream_player_3d.play()

	var sound_events = get_node_or_null("/root/SoundEvents")
	if sound_events:
		var emitter: Node = null
		if player_interaction_component:
			emitter = player_interaction_component.get_parent()
		var loudness: float = weapon_data.gunshot_loudness \
				* (_item_ref.attachment_multiplier(&"loudness_multiplier") if _item_ref else 1.0)
		sound_events.sound_emitted.emit(bullet_point.global_position, loudness, &"gunshot", emitter)

	# Muzzle flash (first-person view)
	_spawn_muzzle_flash_fpv(ctx.shot_direction)

	# Delegate fire to resource (polymorphic dispatch)
	weapon_data.fire(ctx)
	if shell_eject_timing == ShellEjectTiming.ON_FIRE and not weapon_data.handles_own_shell_eject(self):
		if shell_ejection_profile != null and fire_part_out_time > 0.0:
			# The fired case clears the port as the fire part reaches its rear keyframe.
			get_tree().create_timer(fire_part_out_time, false, true).timeout.connect(_spawn_shell_casing)
		else:
			_spawn_shell_casing()

	# Recoil
	_apply_recoil()
	# Mechanics must be updated first, so a last-round slide stays locked open.
	_play_shoot_visual()

	# Cooldown (polymorphic)
	_fire_cooldown = weapon_data.get_fire_cooldown()

	# Type-specific post-fire visuals + state (bolt cycle, hammer, slide-lock).
	weapon_data.play_post_fire_visual(self)


## Called after the aim snapshot and before any sound, effects or projectile dispatch.
func _consume_and_commit_shot() -> void:
	# Consume ammo from mechanical chamber
	_mechanics.fire_round()
	# If weapon does not require manual cycling (semi-auto / auto), cycle immediately
	if weapon_data and not weapon_data.manual_cycle_required:
		_mechanics.cycle_action()
		# Slide-lock / bolt-lock on last round empty
		if _mechanics.is_empty() and weapon_data.locks_open_on_empty:
			_mechanics.bolt_locked_open = true
			_shoot_motion.fire_part_locked = true
	_commit_mechanics_to_item()


func _build_fire_context() -> Dictionary:
	if not _setup_valid or bullet_point == null or player_interaction_component == null:
		return {}
	var aim_point := _resolve_aim_point()
	var muzzle_origin := bullet_point.global_position
	var direction := aim_point - muzzle_origin
	if direction.length_squared() <= Weapon_Resource.MIN_SHOT_DIR_LEN_SQ:
		direction = get_physical_barrel_direction()
	if not _uses_animation_shoot_motion():
		direction = _shoot_motion.get_world_recoil_basis() * direction
	direction = direction.normalized()

	var shot_range := 1000.0
	if _item_ref and _item_ref.wieldable_range > 0.0:
		shot_range = _item_ref.get_effective_range()

	# Tarkov InitiateShot + AdjustShotVectors (0x1807af0c0): when obstructed, shots follow the
	# physical folded barrel axis and step back by WeaponLn / 5.0 so bullets never tunnel walls.
	if _obstruction_overlap_value > 0.001 or _obstruction_overlap_depth > _TurnAwayPose.OVERLAP_DEADZONE_M:
		var barrel_dir := get_physical_barrel_direction()
		if not _uses_animation_shoot_motion():
			barrel_dir = (_shoot_motion.get_world_recoil_basis() * barrel_dir).normalized()
		var turn_weight := clampf(_obstruction_overlap_value / OBSTRUCTED_BARREL_FULL_LOCK_OVERLAP, 0.0, 1.0)
		direction = direction.slerp(barrel_dir, turn_weight).normalized()

		var eff_ln := maxf(_obstruction_weapon_ln, _TurnAwayPose.MIN_WEAPON_LN)
		muzzle_origin = muzzle_origin - direction * (eff_ln / 5.0)

		var parent_3d := get_parent_node_3d()
		var head_node := parent_3d.get_parent_node_3d() if parent_3d != null else null
		if head_node != null and get_world_3d() != null:
			var guard_query := PhysicsRayQueryParameters3D.create(head_node.global_position, muzzle_origin)
			if player_interaction_component.player_rid:
				guard_query.exclude = [player_interaction_component.player_rid]
			guard_query.collision_mask = Weapon_Resource.COLLISION_MASK_DAMAGE
			var guard_hit := get_world_3d().direct_space_state.intersect_ray(guard_query)
			if not guard_hit.is_empty():
				var n: Vector3 = guard_hit.get("normal", -direction)
				muzzle_origin = (guard_hit["position"] as Vector3) + n * 0.01

		aim_point = muzzle_origin + direction * shot_range
		if get_world_3d() != null:
			var barrel_query := PhysicsRayQueryParameters3D.create(muzzle_origin, aim_point)
			if player_interaction_component.player_rid:
				barrel_query.exclude = [player_interaction_component.player_rid]
			barrel_query.collision_mask = Weapon_Resource.COLLISION_MASK_DAMAGE
			var barrel_hit := get_world_3d().direct_space_state.intersect_ray(barrel_query)
			if not barrel_hit.is_empty():
				aim_point = barrel_hit["position"]

	var chamber_ammo_path := _mechanics.peek_chamber_ammo_path() if _mechanics != null else ""
	var chambered_ammo: AmmoItemPD = null
	if not chamber_ammo_path.is_empty() and ResourceLoader.exists(chamber_ammo_path):
		chambered_ammo = load(chamber_ammo_path) as AmmoItemPD
	return {
		"bullet_point": bullet_point,
		"shot_origin": muzzle_origin,
		"shot_direction": direction.normalized(),
		# Legacy key kept for any resource that still reads camera_collision.
		"camera_collision": aim_point,
		"aim_point": aim_point,
		"shot_range": shot_range,
		"is_aiming": _ads.is_aiming,
		"item_ref": _item_ref,
		"chambered_ammo": chambered_ammo,
		"chambered_ammo_path": chamber_ammo_path,
		"player_interaction_component": player_interaction_component,
		"world_3d": get_world_3d(),
		"viewport": get_viewport(),
		"scene_tree": get_tree(),
	}


## Crosshair aim point in world space (camera ray). The bullet still leaves the
## barrel — fire code uses muzzle→aim_point so hip-fire has realistic offset.
func _resolve_aim_point() -> Vector3:
	var camera := get_viewport().get_camera_3d() if get_viewport() else null
	var shot_range := 1000.0
	if _item_ref and _item_ref.wieldable_range > 0.0:
		shot_range = _item_ref.get_effective_range()

	if camera == null:
		# Fallback to Cogito helper (no mask control).
		return player_interaction_component.Get_Camera_Collision()

	var aim_transform := camera.global_transform
	var recoil_node := _get_recoil_node()
	if recoil_node:
		aim_transform = recoil_node.get_aim_transform(camera)
	var ray_origin := aim_transform.origin
	var ray_dir := -aim_transform.basis.z.normalized()
	var ray_end := ray_origin + ray_dir * shot_range

	var params := PhysicsRayQueryParameters3D.create(ray_origin, ray_end)
	if player_interaction_component.player_rid:
		params.exclude = [player_interaction_component.player_rid]
	# Same mask as damage: Environment + Interactables (not corpse loot volumes).
	params.collision_mask = Weapon_Resource.COLLISION_MASK_DAMAGE
	var hit := get_world_3d().direct_space_state.intersect_ray(params)
	if not hit.is_empty():
		return hit["position"]
	return ray_end


# ── Shoot visual ─────────────────────────────────────────────────────────────

func _play_shoot_visual() -> bool:
	if _uses_animation_shoot_motion():
		animation_player.play(_get_shoot_animation_name())
		return true
	var rest_pos := _ads.get_rest_position(weapon_data, _eff_ads_position, default_position)
	_shoot_motion.play(rest_pos, _rest_rotation_degrees, _ads.is_aiming)
	return false


func _get_shoot_visual_duration() -> float:
	return _shoot_motion.get_duration()


# ── Post-fire cycling ────────────────────────────────────────────────────────
## Schedule a post-fire callback after a delay (e.g. shoot-tween duration).
## Resources call this to start their bolt/pump cycle when shoot motion finishes.
func _schedule_post_fire_cycle(delay: float, on_cycle: Callable) -> void:
	if _post_fire_cycle_tween:
		_post_fire_cycle_tween.kill()
	_post_fire_cycle_tween = create_tween()
	if delay > 0.0:
		_post_fire_cycle_tween.tween_interval(delay)
	_post_fire_cycle_tween.finished.connect(on_cycle)


## Wait `delay` seconds, then call `on_done`.  Used by resources whose cycle
## animation is missing (fallback to a timed completion).
func _complete_cycle_after_delay(delay: float, on_done: Callable) -> void:
	if delay <= 0.0:
		on_done.call()
		return
	_post_fire_cycle_tween = create_tween()
	_post_fire_cycle_tween.tween_interval(delay)
	_post_fire_cycle_tween.finished.connect(on_done)


# ── Animation callbacks ──────────────────────────────────────────────────────

func _on_anim_finished(anim_name: StringName) -> void:
	# Connected in _ready() before validation runs — stay fail-closed here too.
	if not _setup_valid:
		return

	# Reload finished — restock magazine and clear state.
	if _is_reload_animation(anim_name):
		_reset_reload_pose()
		_finish_reload_with_mechanics()
		_state = WeaponState.IDLE
		_capture_rest_state()

	# Per-type anim transitions (bolt cycle, slide-lock release, etc.).
	if weapon_data:
		weapon_data.on_anim_finished(self, anim_name)


func _reset_reload_pose() -> void:
	if _reload_hand != null:
		_reload_hand.transform = Transform3D.IDENTITY
	for magazine: Node3D in _reload_magazine_rest:
		var pose: Array = _reload_magazine_rest[magazine]
		magazine.transform = pose[0]
		magazine.visible = pose[1]


func _advance_reload_keyframes() -> void:
	if _state != WeaponState.RELOADING or _mechanics == null or animation_player == null:
		return
	if not animation_player.is_playing() or not _is_reload_animation(animation_player.current_animation):
		return
	var length := animation_player.current_animation_length
	if length <= 0.0:
		return
	var ratio := animation_player.current_animation_position / length
	if _reload_is_mag_swap:
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_OUT and ratio >= reload_mag_out_ratio:
			on_anim_mag_out()
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN and ratio >= reload_mag_in_ratio:
			on_anim_mag_in()
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED and ratio >= reload_chamber_feed_ratio:
			on_anim_chamber_feed()
	elif _reload_is_chamber_rack_only:
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED and ratio >= reload_chamber_feed_ratio:
			on_anim_chamber_feed()


## Keyframe 1 (`OnMagOut`): detaches the current magazine while preserving chambered rounds.
func on_anim_mag_out() -> void:
	if _state != WeaponState.RELOADING or _mechanics == null or _item_ref == null:
		return
	if _mechanics.operation_phase != FirearmMechanicalState.PHASE_RELOAD_MAG_OUT:
		return
	var mag_out_info := _mechanics.step_mag_out()
	_commit_mechanics_to_item()
	var detached := _item_ref.detach_magazine_for_reload()
	if detached != null:
		var stack_arr: Array = mag_out_info.get("detached_stack", [])
		if not stack_arr.is_empty():
			detached.set_cartridge_stack(stack_arr)
		detached.loaded_rounds = int(mag_out_info.get("detached_rounds", 0))
		_reload_detached_mag = detached
	_item_ref.set_meta("magazine_capacity", 0)
	_apply_magazine_mesh(null)
	_reload_phase_committed = true
	_commit_mechanics_to_item()


## Keyframe 2 (`OnMagIn`): seats the spare magazine from inventory into the weapon.
func on_anim_mag_in() -> void:
	if _state != WeaponState.RELOADING or _mechanics == null or _item_ref == null:
		return
	if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_OUT:
		on_anim_mag_out()
	if _mechanics.operation_phase != FirearmMechanicalState.PHASE_RELOAD_MAG_IN:
		return
	var pref_inv := _reload_spare_candidate.get("inventory") as CogitoInventory
	var pref_idx := int(_reload_spare_candidate.get("origin_index", -1))
	var pref_rot := bool(_reload_spare_candidate.get("is_rotated", false))
	var new_mag := _ammo.take_spare_magazine(_reload_spare_candidate)
	if _reload_detached_mag != null:
		_ammo.store_detached_magazine(_reload_detached_mag, pref_inv, pref_idx, pref_rot)
		_reload_detached_mag = null
	if new_mag == null:
		_mechanics.abort_operation()
		_reload_phase_committed = true
		_commit_mechanics_to_item()
		return
	_item_ref.seat_magazine_for_reload(new_mag)
	var new_stack := new_mag.get_cartridge_stack()
	var fallback_path := new_mag.get_default_ammo_path()
	if fallback_path.is_empty():
		fallback_path = _resolve_default_ammo_path()
	_mechanics.step_mag_in(new_mag.magazine_capacity, new_stack, fallback_path, maxi(new_mag.loaded_rounds, 0))
	_mechanics.reload_mode = FirearmMechanicalState.RELOAD_MODE_INTERNAL_MAG \
		if new_mag.is_internal_magazine \
		else FirearmMechanicalState.RELOAD_MODE_EXTERNAL_MAG
	_item_ref.set_meta("magazine_capacity", _mechanics.magazine_capacity)
	_apply_magazine_mesh(_item_ref.get_magazine())
	_reload_phase_committed = true
	_commit_mechanics_to_item()


## Keyframe 3 (`AddAmmoInChamber` / `OffBoltCatch`): feeds top round from seated magazine
## into the chamber (or hand-loads 1 loose round when no magazine is fitted) and releases bolt lock.
func on_anim_chamber_feed() -> void:
	if _state != WeaponState.RELOADING or _mechanics == null or _item_ref == null:
		return
	if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED:
		_mechanics.step_chamber_feed()
		_reload_phase_committed = true
		_commit_mechanics_to_item()
		if weapon_data != null:
			weapon_data.on_reload_chamber_feed(self)
		_apply_mechanics_visual_state()
	elif _mechanics.operation_phase == FirearmMechanicalState.PHASE_CHAMBER_HAND_LOAD and _mechanics.has_no_magazine():
		var rounds_needed := _mechanics.chamber_capacity - _mechanics.chamber_rounds
		if rounds_needed > 0:
			var first_ammo := _ammo.peek_first_compatible_ammo(_item_ref)
			var ammo_path := first_ammo.resource_path if (first_ammo != null and not first_ammo.resource_path.is_empty()) else _resolve_default_ammo_path()
			var consumed := _ammo.consume_ammo(_item_ref, rounds_needed)
			if consumed > 0:
				var actual := _mechanics.step_hand_load_chamber(ammo_path, consumed)
				if consumed > actual:
					_ammo.return_ammo(_item_ref, consumed - actual)
				_reload_phase_committed = true
				_commit_mechanics_to_item()
				_apply_mechanics_visual_state()


func _finish_reload_with_mechanics() -> void:
	if _item_ref == null or _mechanics == null:
		return

	if _reload_is_mag_swap:
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_OUT:
			on_anim_mag_out()
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_MAG_IN:
			on_anim_mag_in()
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED:
			on_anim_chamber_feed()
		_mechanics.operation_phase = FirearmMechanicalState.PHASE_IDLE
		_clear_reload_tracking()
		_commit_mechanics_to_item()
		_apply_mechanics_visual_state()
		return

	if _reload_is_chamber_rack_only:
		if _mechanics.operation_phase == FirearmMechanicalState.PHASE_RELOAD_CHAMBER_FEED:
			on_anim_chamber_feed()
		_mechanics.operation_phase = FirearmMechanicalState.PHASE_IDLE
		_clear_reload_tracking()
		_commit_mechanics_to_item()
		_apply_mechanics_visual_state()
		return

	if _mechanics.has_no_magazine() and _mechanics.operation_phase == FirearmMechanicalState.PHASE_CHAMBER_HAND_LOAD:
		on_anim_chamber_feed()
		_mechanics.operation_phase = FirearmMechanicalState.PHASE_IDLE
		_clear_reload_tracking()
		_commit_mechanics_to_item()
		_apply_mechanics_visual_state()
		return

	var is_empty_reload := _mechanics.is_empty()
	var rounds_needed: int
	if _mechanics.has_no_magazine():
		rounds_needed = _mechanics.chamber_capacity - _mechanics.chamber_rounds
	elif is_empty_reload:
		# Auto-chamber empty reload fills chamber + magazine (capacity + chamber).
		# Asking only for magazine_capacity left guns at 30/31 after a "full" reload.
		if _mechanics.auto_chambers_on_empty_reload:
			rounds_needed = _mechanics.magazine_capacity + _mechanics.chamber_capacity
		else:
			rounds_needed = _mechanics.magazine_capacity
	else:
		rounds_needed = _mechanics.magazine_capacity - _mechanics.magazine_rounds

	var first_ammo := _ammo.peek_first_compatible_ammo(_item_ref)
	var ammo_path := first_ammo.resource_path if (first_ammo != null and not first_ammo.resource_path.is_empty()) else _resolve_default_ammo_path()

	# Consume ammo from inventory
	var consumed := _ammo.consume_ammo(_item_ref, rounds_needed)
	if consumed > 0:
		var actual_loaded: int
		if is_empty_reload:
			actual_loaded = _mechanics.finish_reload_empty(consumed, ammo_path)
		else:
			actual_loaded = _mechanics.finish_reload_tactical(consumed, ammo_path)
		_mechanics.bolt_locked_open = false

		# Return unused ammo to inventory
		var unused := consumed - actual_loaded
		if unused > 0:
			_ammo.return_ammo(_item_ref, unused)

	_clear_reload_tracking()
	_commit_mechanics_to_item()
	_apply_mechanics_visual_state()


func on_cycle_complete() -> void:
	if _mechanics:
		_mechanics.cycle_action()
		# Slide-lock / bolt-lock on last round empty
		if _mechanics.is_empty() and weapon_data and weapon_data.locks_open_on_empty:
			_mechanics.bolt_locked_open = true
			_shoot_motion.fire_part_locked = true
		_commit_mechanics_to_item()


func _commit_mechanics_to_item() -> void:
	if _item_ref == null or _mechanics == null:
		return
	var state := _mechanics.to_save_dict()
	if _item_ref.has_method("set_firearm_mechanical_state"):
		_item_ref.set_firearm_mechanical_state(state)
	var mag := _item_ref.get_magazine()
	if mag != null and not mag.resource_path.begins_with("res://"):
		mag.loaded_rounds = _mechanics.magazine_rounds
		mag.cartridge_stack = _mechanics.get_magazine_stack_array()
	var total := _mechanics.get_loaded_total()
	_item_ref.charge_current = float(total)
	# Safely check and call update wieldable data on WieldableItemPD
	if _item_ref.get("is_being_wielded") == true:
		_item_ref.update_wieldable_data(player_interaction_component)
	_item_ref.charge_changed.emit()


func _restore_mechanics_from_item() -> void:
	if _mechanics == null:
		return
	var restored := false
	if _item_ref and _item_ref.has_method("has_firearm_mechanical_state") and _item_ref.has_firearm_mechanical_state():
		var state: Dictionary = _item_ref.get_firearm_mechanical_state()
		# charge_current is only a MIRROR of this dict — except the "charge loose
		# rounds into a gun" paths (WieldableItemPD.add(): dragging ammo onto the
		# weapon, or picking ammo up while wielding it) bump charge_current alone.
		# When the two disagree, charge_current is the newer truth; restoring the
		# stale dict here would silently destroy the rounds just loaded.
		var state_total: int = int(state.get("magazine_rounds", 0)) + int(state.get("chamber_rounds", 0))
		if state_total == int(_item_ref.charge_current):
			restored = _mechanics.restore_from_save_dict(state)
	if restored:
		return
	var total := int(_item_ref.charge_current) if _item_ref else 0
	_mechanics.reconstruct_from_total(total)
	if _mechanics.is_empty() and weapon_data and weapon_data.locks_open_on_empty:
		# Legacy saves only stored charge_current. This inference may be wrong for an
		# old manually-closed empty weapon, but preserves the common empty-slide-lock case.
		_mechanics.bolt_locked_open = true


## Re-reads the item after something OUTSIDE the weapon changed its ammo (the
## inventory charging loose rounds into it). Without this the live mechanics keep
## the old count and the next _commit_mechanics_to_item() writes it straight back
## over the rounds that were just loaded.
func sync_mechanics_from_item() -> void:
	if _mechanics == null or _item_ref == null:
		return
	_restore_mechanics_from_item()
	_apply_mechanics_visual_state()
	_commit_mechanics_to_item()


func _apply_mechanics_visual_state() -> void:
	if _mechanics == null or _shoot_motion == null:
		return
	if weapon_data != null:
		weapon_data.apply_mechanics_visual_state(self)
	var should_lock_fire_part := _mechanics.bolt_locked_open
	_shoot_motion.fire_part_locked = should_lock_fire_part
	if _shoot_motion.fire_part == null:
		return
	if should_lock_fire_part:
		_shoot_motion.fire_part.position = _shoot_motion.fire_part_rest_position + _shoot_motion.fire_part_position_offset
	else:
		_shoot_motion.fire_part.position = _shoot_motion.fire_part_rest_position


# ── Helpers ──────────────────────────────────────────────────────────────────

## Play `anim_name` only if the AnimationPlayer really has it. Returns false (and warns)
## otherwise, so callers never latch a WeaponState that only `animation_finished` can clear.
func _play_anim(anim_name: String) -> bool:
	if animation_player == null or anim_name == "" or not animation_player.has_animation(anim_name):
		push_warning("cogito_weapon: %s has no animation '%s'" % [name, anim_name])
		return false
	animation_player.play(anim_name)
	return true


func _validate_required_setup() -> bool:
	var missing := PackedStringArray()
	if weapon_data == null:
		missing.append("weapon_data")
	if bullet_point == null:
		missing.append("%Bullet_Point Marker3D")
	if animation_player == null:
		missing.append("AnimationPlayer")
	if audio_stream_player_3d == null:
		missing.append("AudioStreamPlayer3D")

	# Configured-but-dangling optional wiring: warn loudly, don't brick the weapon —
	# every consumer already degrades gracefully when these resolve to null.
	# ponytail: warn-only; promote to fail-closed if a silent-null ever ships a bug.
	for entry: Array in [["fire_part_node", fire_part_node], ["bolt_part_node", bolt_part_node],
			["hammer_part_node", hammer_part_node]]:
		var path: NodePath = entry[1]
		if path != NodePath("") and (get_node_or_null(path) as Node3D) == null:
			push_warning("cogito_weapon: %s has %s = '%s' but no Node3D there." % [name, entry[0], path])
	if shell_casing_scene != null and shell_eject_point == null:
		push_warning("cogito_weapon: %s has shell_casing_scene but no %%shell_eject_point Marker3D." % name)

	if missing.is_empty():
		return true
	push_error("cogito_weapon: disabling %s; missing required setup: %s" % [name, ", ".join(missing)])
	return false


func _configure_recoil() -> void:
	var rn := _get_recoil_node()
	var recoil_mult: float = _item_ref.get_recoil_multiplier() if _item_ref else 1.0
	_shoot_motion.intensity_multiplier = recoil_mult
	if rn and weapon_data:
		rn.reset_recoil()
		var hip: Vector3 = Vector3(weapon_data.recoilVertical, weapon_data.recoilHorizontal, 0.0) * recoil_mult
		rn.set_recoil(hip)
		var aim: Vector3 = aim_recoil_values * recoil_mult if aim_recoil_values.length() > RECOIL_THRESHOLD else hip * ADS_RECOIL_SCALE
		rn.set_aim_recoil(aim)
		rn.return_speed = weapon_data.recoilRecovery


# ── Attachments ──────────────────────────────────────────────────────────────

## Spawns mount_scene visuals for the item's attachments and caches derived
## flags. Called on equip — attachments only change while holstered, so no
## live-refresh path is needed. Each visual inherits its animated socket.
func _apply_attachment_visuals() -> void:
	_clear_attachment_visuals()
	_flash_suppressed = false
	_cached_muzzle_obstruction_ext = 0.0
	if _item_ref == null:
		return
	var optic_mount := get_node_or_null("%Optic_Mount") as Node3D
	var muzzle_mounted := false
	var muzzle_visual_node: Node3D = null
	var has_data_only_suppressor := false
	for item in _item_ref.get_attached_items():
		if item.suppresses_muzzle_flash:
			_flash_suppressed = true
			if item.attachment_slot == AttachmentItemPD.AttachmentSlot.MUZZLE and item.mount_scene == null:
				has_data_only_suppressor = true
		if item.mount_scene == null:
			continue
		var node := item.mount_scene.instantiate() as Node3D
		if node == null:
			continue
		node.add_to_group("attachment_visual")
		match item.attachment_slot:
			AttachmentItemPD.AttachmentSlot.OPTIC:
				if optic_mount == null:
					push_warning("cogito_weapon: %s has optic '%s' but no %%Optic_Mount marker." % [name, item.name])
					node.free()
					continue
				optic_mount.add_child(node)
				node.transform = Transform3D.IDENTITY
				_optic_aim_camera = node.get_node_or_null("AimCamera") as Marker3D
				if node is ScopeController:
					node.view_obstructed.connect(cancel_ads_for_obstruction)
			AttachmentItemPD.AttachmentSlot.MUZZLE:
				if bullet_point == null:
					node.free()
					continue
				bullet_point.add_child(node)
				node.transform = Transform3D.IDENTITY
				muzzle_mounted = true
				muzzle_visual_node = node
			_:
				# Data-only slots (grip/stock v1) shouldn't carry a scene.
				node.free()
	if muzzle_visual_node != null:
		_cached_muzzle_obstruction_ext = _measure_muzzle_visual_overhang(muzzle_visual_node)
		if _cached_muzzle_obstruction_ext <= 0.005 and _flash_suppressed:
			_cached_muzzle_obstruction_ext = DATA_ONLY_SUPPRESSOR_EXTENSION_M
	elif has_data_only_suppressor:
		_cached_muzzle_obstruction_ext = DATA_ONLY_SUPPRESSOR_EXTENSION_M
	_apply_magazine_mesh(_item_ref.get_magazine())
	_set_nodes_visible(muzzle_hide_nodes, not muzzle_mounted)


func _measure_muzzle_visual_overhang(muzzle_visual: Node3D) -> float:
	if muzzle_visual == null or bullet_point == null:
		return 0.0
	var bore_dir := get_physical_barrel_direction()
	var muzzle_pos := bullet_point.global_position
	var max_overhang := 0.0
	var meshes: Array[Node] = []
	if muzzle_visual is MeshInstance3D:
		meshes.append(muzzle_visual)
	meshes.append_array(muzzle_visual.find_children("*", "MeshInstance3D", true, false))
	for n in meshes:
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var aabb := mi.get_aabb()
		for ix in 2:
			for iy in 2:
				for iz in 2:
					var local_pt := aabb.position + Vector3(
						aabb.size.x * float(ix),
						aabb.size.y * float(iy),
						aabb.size.z * float(iz)
					)
					var world_pt := mi.global_transform * local_pt
					max_overhang = maxf(max_overhang, (world_pt - muzzle_pos).dot(bore_dir))
	return max_overhang


func _clear_attachment_visuals() -> void:
	_optic_aim_camera = null
	_cached_muzzle_obstruction_ext = 0.0
	for node in find_children("*", "", true, false):
		if node.is_in_group("attachment_visual"):
			node.get_parent().remove_child(node)
			node.queue_free()
	_apply_magazine_mesh(null)
	_set_nodes_visible(muzzle_hide_nodes, true)


## Swaps the built-in magazine mesh for the fitted magazine's own. Null (or a
## magazine with no mesh of its own) restores what the scene authored. Only the
## `mesh` property changes, so the animation tracks that drive these nodes'
## transform and visibility keep working untouched.
func _apply_magazine_mesh(magazine: AttachmentItemPD) -> void:
	var swap_in: Mesh = magazine.magazine_mesh if magazine != null else null
	for path in magazine_mesh_nodes:
		var mesh_node := get_node_or_null(path) as MeshInstance3D
		if mesh_node == null:
			continue
		if not _builtin_magazine_meshes.has(path):
			_builtin_magazine_meshes[path] = mesh_node.mesh
		mesh_node.mesh = swap_in if swap_in != null else _builtin_magazine_meshes[path]


func _set_nodes_visible(paths: Array[NodePath], is_visible: bool) -> void:
	for path in paths:
		var node := get_node_or_null(path) as Node3D
		if node != null:
			node.visible = is_visible


## Refresh the active sight when equipping or beginning ADS.
func _compute_effective_ads() -> void:
	_eff_ads_fov = ads_fov
	_eff_ads_time = ads_time
	_eff_ads_position = Vector3(0, ads_position.y, ads_position.z)
	if _item_ref == null:
		return
	_eff_ads_time = ads_time * _item_ref.attachment_multiplier(&"ads_time_multiplier")
	var optic: AttachmentItemPD = _item_ref.get_attachment_item(AttachmentItemPD.AttachmentSlot.OPTIC)
	var eye_point := get_node_or_null("AimCamera") as Marker3D
	if eye_point == null:
		eye_point = get_node_or_null("%AimCamera") as Marker3D
	if optic:
		if optic.ads_fov_override > 0.0:
			_eff_ads_fov = optic.ads_fov_override
		_eff_ads_position = ads_position + optic.ads_position_offset
		_eff_ads_position.x = 0.0
		eye_point = _optic_aim_camera
	_eff_ads_position = _ads.align_eye_position(eye_point, _rest_rotation_degrees, _eff_ads_position)


func _apply_recoil() -> void:
	if _shoot_motion.native_model != null:
		_shoot_motion.native_model.fire(_ads.is_aiming, _shoot_motion.intensity_multiplier)
		return
	var rn := _get_recoil_node()
	if rn:
		rn.recoil_fire(_ads.is_aiming)


func _get_recoil_node() -> Node3D:
	if not player_interaction_component:
		return null
	var player := player_interaction_component.get_parent()
	if not player:
		return null
	return player.find_child("CameraRecoil", true, false) as Node3D


func _is_player_sprinting() -> bool:
	if not player_interaction_component:
		return false
	var player := player_interaction_component.get_parent()
	return player != null and player.get("is_sprinting") == true


func _is_player_input_blocked() -> bool:
	if player_interaction_component == null:
		return false
	var player := player_interaction_component.get_parent()
	return player != null and (player.get("is_movement_paused") == true \
			or player.get("is_showing_ui") == true or player.get("is_dead") == true \
			or player_interaction_component.is_consumable_action_active())


func _get_reload_animation_name() -> String:
	var is_empty := _mechanics != null and _mechanics.is_empty()
	if _ads.is_aiming:
		if is_empty and anim_reload_empty_ads != "":
			return anim_reload_empty_ads
		if anim_reload_ads != "":
			return anim_reload_ads
		if is_empty and anim_reload_empty != "":
			return anim_reload_empty
	if is_empty and anim_reload_empty != "":
		return anim_reload_empty
	return anim_reload


func _is_reload_animation(anim_name: StringName) -> bool:
	return anim_name == anim_reload \
		or anim_name == anim_reload_empty \
		or (anim_reload_ads != "" and anim_name == anim_reload_ads) \
		or (anim_reload_empty_ads != "" and anim_name == anim_reload_empty_ads)


func _uses_animation_shoot_motion() -> bool:
	if shoot_motion_mode != ShootMotionMode.ANIMATION:
		return false
	var shoot_anim := _get_shoot_animation_name()
	return shoot_anim != "" and animation_player.has_animation(shoot_anim)


func _get_shoot_animation_name() -> String:
	if _ads.is_aiming and anim_shoot_ads != "" and animation_player.has_animation(anim_shoot_ads):
		return anim_shoot_ads
	return anim_action_primary


func _is_shoot_animation_name(anim_name: StringName) -> bool:
	return anim_name == anim_action_primary or (anim_shoot_ads != "" and anim_name == anim_shoot_ads)


func _is_shoot_animation_playing() -> bool:
	return animation_player.is_playing() and _is_shoot_animation_name(animation_player.current_animation)


func _sync_shoot_motion_config() -> void:
	_shoot_motion.hip_shot_position_offset = hip_shot_position_offset
	_shoot_motion.hip_shot_rotation_deg = hip_shot_rotation_deg
	_shoot_motion.ads_shot_position_offset = ads_shot_position_offset
	_shoot_motion.ads_shot_rotation_deg = ads_shot_rotation_deg
	_shoot_motion.shoot_kick_out_time = shoot_kick_out_time
	_shoot_motion.shoot_return_time = shoot_return_time
	_shoot_motion.fire_part_position_offset = fire_part_position_offset
	_shoot_motion.fire_part_out_time = fire_part_out_time
	_shoot_motion.fire_part_return_time = fire_part_return_time
	_resolve_fire_part()


func _resolve_fire_part() -> void:
	_shoot_motion.fire_part = null
	if fire_part_node != NodePath(""):
		_shoot_motion.fire_part = get_node_or_null(fire_part_node) as Node3D
	if _shoot_motion.fire_part:
		_shoot_motion.fire_part_rest_position = _shoot_motion.fire_part.position


func _capture_rest_state() -> void:
	_rest_rotation_degrees = rotation_degrees
	_shoot_motion.base_position = position
	_shoot_motion.base_rotation_degrees = rotation_degrees
	if _shoot_motion != null and _shoot_motion.fire_part_locked:
		return
	_resolve_fire_part()


func _apply_rest_pose() -> void:
	_shoot_motion.base_position = _ads.get_rest_position(weapon_data, _eff_ads_position, default_position)
	rotation_degrees = _rest_rotation_degrees
	if _shoot_motion.fire_part and not _shoot_motion.fire_part_locked:
		_shoot_motion.fire_part.position = _shoot_motion.fire_part_rest_position


func _reset_state() -> void:
	reset_camera_shake()
	_state = WeaponState.IDLE
	_obstruction_blocked = false
	_ads_input_held = false
	_aiming_interrupted_by_overlap = false
	_obstruction_overlap_depth = 0.0
	_obstruction_overlap_value = 0.0
	_obstruction_weapon_ln = 0.0
	_fire_cooldown = 0.0
	_trigger_held = false
	_sprint_blocked_press = false
	_ads.is_aiming = false
	if _bolt_cycle_tween:
		_bolt_cycle_tween.kill()
		_bolt_cycle_tween = null
	if _bolt_root_tween:
		_bolt_root_tween.kill()
		_bolt_root_tween = null
	if _hammer_tween:
		_hammer_tween.kill()
		_hammer_tween = null
	# Per-type rest snap (bolt forward+locked, hammer rest, etc.).
	if weapon_data:
		weapon_data.on_reset(self)
	_shoot_motion.fire_part_locked = false
	_capture_rest_state()

func _play_reload_sound() -> void:
	if not sound_reload:
		return
	_audio_reload.stream = sound_reload
	_audio_reload.play()


func _spawn_muzzle_flash_fpv(shot_direction: Vector3) -> void:
	if _flash_suppressed or muzzle_flash_scene == null or bullet_point == null:
		return
	var flash := muzzle_flash_scene.instantiate() as Node3D
	if flash == null:
		return
	if flash is MuzzleFlashBurst:
		bullet_point.add_child(flash)
		var up := Vector3.RIGHT if absf(shot_direction.normalized().dot(Vector3.UP)) > 0.99 else Vector3.UP
		# Author the pilot in metres along -Z, independent of the imported gun/marker axes.
		flash.global_basis = Basis.looking_at(shot_direction, up).scaled(Vector3.ONE * muzzle_flash_scale)
		flash.play()
		return
	flash.scale = Vector3.ONE * muzzle_flash_scale
	# Parent under the muzzle marker so the flash follows the gun.
	bullet_point.add_child(flash)
	flash.transform = Transform3D.IDENTITY
	# ~7 frames at 60 fps — long enough for GPUParticles3D to emit + render a visible burst,
	# short enough to avoid catching VFXController's second loop cycle (stale particles).
	# weakref prevents "lambda capture freed" error if weapon is unequipped before timeout.
	var flash_ref: WeakRef = weakref(flash)
	get_tree().create_timer(0.05, false).timeout.connect(func():
		var f: Object = flash_ref.get_ref()
		if f != null:
			f.call("queue_free")
	)


func _spawn_shell_casing() -> void:
	var world_root := get_tree().current_scene
	if shell_casing_scene == null or shell_eject_point == null or world_root == null:
		return

	var shell := shell_casing_scene.instantiate()
	if not shell is ShellCasingFx:
		shell.free()
		push_warning("shell_casing_scene root must be ShellCasingFx.")
		return
	var shell_instance := shell as ShellCasingFx
	shell_instance.ejection_profile = shell_ejection_profile
	# Casings can hit the environment without blocking interaction or scope queries.
	shell_instance.collision_layer = 0

	if player_interaction_component:
		var player := player_interaction_component.get_parent()
		if "main_velocity" in player:
			shell_instance.player_velocity = player.main_velocity
		shell_instance.player_node = player

	world_root.add_child(shell_instance)
	shell_instance.global_transform = shell_eject_point.global_transform

	var active_shells := get_tree().get_nodes_in_group("shell_casings")
	if active_shells.size() > max_shell_casings:
		active_shells[0].queue_free()
