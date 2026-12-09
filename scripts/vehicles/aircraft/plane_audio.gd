extends Node3D

const Sfx := preload("res://scripts/audio/sfx.gd")

## What one aeroplane sounds like, on every computer: its engine and propeller, the wind
## over it, its wheels on the ground and the stall warning in the cabin.
## The engine is three loops made at steady revs (LAYERS, tools/build_plane_audio.py). All
## three start together and play in step: their pitch follows the rev counter, and the mix
## is the two nearest in revs, louder with the throttle open.

const LAYERS := [600.0, 1500.0, 2400.0]
const ENGINE_DB := 5.0
const WIND_DB := -2.0
const ROLL_DB := -7.0
const HORN_DB := -9.0
const SILENT := 0.004

var engine: Array[AudioStreamPlayer3D] = []
var wind: AudioStreamPlayer3D
var roll: AudioStreamPlayer3D
var horn: AudioStreamPlayer3D
var alive := 0.0 # 0 with the propeller stopped, 1 with it turning
var throttle := 0.0
var rush := 0.0
var rumble := 0.0


func _init() -> void:
	for layer in LAYERS.size():
		engine.append(_player(load("res://assets/audio/plane/engine_%d.wav" % layer), 16.0, 900.0))
	wind = _player(load("res://assets/audio/plane/wind.wav"), 6.0, 160.0)
	roll = _player(load("res://assets/audio/cars/roll_road.wav"), 5.0, 90.0)
	horn = _player(load("res://assets/audio/plane/stall.wav"), 1.5, 14.0)


func _player(stream: AudioStream, unit: float, reach: float) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	player.unit_size = unit
	player.max_distance = reach
	player.area_mask = 0
	player.bus = Sfx.positional_bus()
	add_child(player)
	return player


# Every frame. revs: the propeller's; gas: 0..1 where the throttle lever is; airspeed in m/s;
# stalling: 0..1 how near the wing is to letting go; rolling: m/s the wheels turn at on the ground.
func fly(revs: float, gas: float, airspeed: float, stalling: float, rolling: float, delta: float) -> void:
	var turning := revs > 40.0
	alive = move_toward(alive, 1.0 if turning else 0.0, delta * (4.0 if turning else 2.0))
	throttle = move_toward(throttle, gas, delta * 6.0)
	if alive <= 0.0:
		if engine[0].playing:
			for player in engine:
				player.stop()
	else:
		if not engine[0].playing:
			for player in engine:
				player.play()
		var heard := clampf(revs, 250.0, 3600.0)
		var place := 0.0
		for layer in LAYERS.size() - 1:
			if heard > LAYERS[layer]:
				place = layer + clampf(log(heard / LAYERS[layer]) / log(LAYERS[layer + 1] / LAYERS[layer]), 0.0, 1.0)
		var loud := alive * (0.5 + 0.5 * throttle) * (0.45 + 0.55 * clampf(revs / 2700.0, 0.0, 1.0))
		for layer in LAYERS.size():
			_mix(engine[layer], maxf(1.0 - absf(place - layer), 0.0) * loud, ENGINE_DB, heard / LAYERS[layer], true)
	# The wind grows with the square of the speed, and rises a little in pitch.
	rush = move_toward(rush, clampf(airspeed / 62.0, 0.0, 1.3), delta * 2.0)
	_mix(wind, rush * rush, WIND_DB, clampf(0.7 + airspeed / 120.0, 0.7, 1.4))
	rumble = move_toward(rumble, pow(clampf(rolling / 30.0, 0.0, 1.0), 0.7), delta * 6.0)
	_mix(roll, rumble, ROLL_DB, clampf(0.6 + rolling / 50.0, 0.6, 1.5))
	_mix(horn, smoothstep(0.2, 0.5, stalling), HORN_DB, 0.94 + 0.12 * stalling)


static func _mix(player: AudioStreamPlayer3D, amount: float, loudest: float, pitch: float, keep := false) -> void:
	if amount < SILENT and not keep:
		if player.playing:
			player.stop()
		return
	player.volume_db = loudest + linear_to_db(maxf(amount, 0.0001))
	player.max_db = player.volume_db + 1.0 # no louder inside than beside it
	player.pitch_scale = pitch
	if not player.playing:
		player.play()
