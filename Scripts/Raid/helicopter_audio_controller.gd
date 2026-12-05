extends Node3D
class_name HelicopterAudioController
## Spatialized 3D Escape from Tarkov helicopter audio controller:
## Sequences approach, flare/landing, seamless looped ground/hover turbine chop, and sliding cabin door foley.

@export var approach_stream: AudioStream
@export var landing_stream: AudioStream
@export var idle_loop_stream: AudioStream
@export var door_open_stream: AudioStream
@export var door_close_stream: AudioStream
@export_range(80.0, 260.0, 5.0) var sound_event_loudness: float = 210.0

var rotor_player: AudioStreamPlayer3D
var foley_player: AudioStreamPlayer3D


func _ready() -> void:
	_ensure_players()
	_configure_loop_stream()


func _ensure_players() -> void:
	rotor_player = get_node_or_null("RotorTurbineAudio") as AudioStreamPlayer3D
	if rotor_player == null:
		rotor_player = AudioStreamPlayer3D.new()
		rotor_player.name = "RotorTurbineAudio"
		rotor_player.unit_size = 38.0
		rotor_player.max_distance = 220.0
		rotor_player.attenuation_filter_cutoff_hz = 12000.0
		add_child(rotor_player)

	foley_player = get_node_or_null("CabinDoorAudio") as AudioStreamPlayer3D
	if foley_player == null:
		foley_player = AudioStreamPlayer3D.new()
		foley_player.name = "CabinDoorAudio"
		foley_player.unit_size = 18.0
		foley_player.max_distance = 75.0
		add_child(foley_player)


func _configure_loop_stream() -> void:
	if idle_loop_stream is AudioStreamWAV:
		var wav := idle_loop_stream as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		var bytes_per_sample := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
		var channels := 2 if wav.stereo else 1
		var frame_bytes := maxi(bytes_per_sample * channels, 1)
		if wav.data.size() > frame_bytes:
			wav.loop_begin = 0
			wav.loop_end = int(wav.data.size() / frame_bytes)


func play_approach(emit_ai_alert: bool = true) -> void:
	_ensure_players()
	if approach_stream != null:
		rotor_player.stream = approach_stream
		rotor_player.pitch_scale = 1.0
		rotor_player.volume_db = 2.0
		rotor_player.play()
	if emit_ai_alert:
		_emit_sound_event(&"helicopter")


func play_landing() -> void:
	_ensure_players()
	if landing_stream != null:
		rotor_player.stream = landing_stream
		rotor_player.pitch_scale = 1.0
		rotor_player.volume_db = 2.5
		rotor_player.play()
	_emit_sound_event(&"helicopter")


func play_idle_loop() -> void:
	_ensure_players()
	_configure_loop_stream()
	if idle_loop_stream != null:
		rotor_player.stream = idle_loop_stream
		rotor_player.pitch_scale = 1.0
		rotor_player.volume_db = 1.5
		rotor_player.play()


func play_departure() -> void:
	_ensure_players()
	_configure_loop_stream()
	if idle_loop_stream != null and (rotor_player.stream != idle_loop_stream or not rotor_player.playing):
		rotor_player.stream = idle_loop_stream
		rotor_player.play()
	rotor_player.pitch_scale = 1.08
	rotor_player.volume_db = 3.0
	_emit_sound_event(&"helicopter")


func play_door_open() -> void:
	_ensure_players()
	if door_open_stream != null:
		foley_player.stream = door_open_stream
		foley_player.play()


func play_door_close() -> void:
	_ensure_players()
	if door_close_stream != null:
		foley_player.stream = door_close_stream
		foley_player.play()


func stop_all() -> void:
	if is_instance_valid(rotor_player):
		rotor_player.stop()
	if is_instance_valid(foley_player):
		foley_player.stop()


func _emit_sound_event(kind: StringName) -> void:
	var se := get_node_or_null("/root/SoundEvents")
	if se != null:
		var actor: Node = CogitoSceneManager._current_player_node if is_instance_valid(CogitoSceneManager._current_player_node) else self
		se.sound_emitted.emit(Vector3(global_position.x, maxf(global_position.y, 0.2), global_position.z), sound_event_loudness, kind, actor)
