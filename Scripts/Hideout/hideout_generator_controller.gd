extends Node
class_name HideoutGeneratorController
## Controls the Hideout diesel backup generator:
## ON (default) = Full bunker fluorescent & shooting range floodlights + low generator hum.
## OFF = Red emergency standby lights across the bunker.

@export var generator_switch: CogitoSwitch
@export var generator_audio: AudioStreamPlayer3D
@export var main_lights: Array[Light3D] = []
@export var emergency_lights: Array[Light3D] = []

var is_powered: bool = true


func _ready() -> void:
	if is_instance_valid(generator_audio) and generator_audio.stream is AudioStreamWAV:
		(generator_audio.stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_FORWARD
	if generator_switch != null:
		if not generator_switch.switched.is_connected(_on_generator_switched):
			generator_switch.switched.connect(_on_generator_switched)
		apply_power_state(generator_switch.is_on)
	else:
		apply_power_state(true)


func _on_generator_switched(switched_on: bool) -> void:
	apply_power_state(switched_on)


func apply_power_state(powered: bool) -> void:
	is_powered = powered
	for l in main_lights:
		if is_instance_valid(l):
			l.visible = powered
	for el in emergency_lights:
		if is_instance_valid(el):
			el.visible = not powered
	if is_instance_valid(generator_audio):
		if powered and generator_audio.stream != null:
			if not generator_audio.playing:
				generator_audio.play()
		else:
			generator_audio.stop()
