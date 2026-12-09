extends Node3D

const Sfx := preload("res://scripts/audio/sfx.gd")

## What one car sounds like, on every computer: its engine, its tyres and its gearbox.
## Engine recordings are looped at four RPMs, with separate load and coast takes.
## Blend the two closest RPMs and use the throttle to mix load and coast.

const LAYERS := [950.0, 1800.0, 3300.0, 5600.0]
const ENGINE_DB := -1.0
const ROLL_DB := -5.0
const SQUEAL_DB := -4.0
const WHINE_DB := -4.0
const SILENT := 0.004

var engine: Array[AudioStreamPlayer3D] = [] # for each layer: off the throttle, on it
var roll: AudioStreamPlayer3D
var squeal: AudioStreamPlayer3D
var whine: AudioStreamPlayer3D
var knock: AudioStreamPlayer3D # a gear going in
var blow_off: AudioStreamPlayer3D # only on a turbocharged engine
var rolls := {} # "road", "dirt", "snow" -> loop
var ground := ""
var alive := 0.0 # 0 with the engine stopped, 1 with it running
var heard_rpm := 0.0
var throttle := 0.0
var gear := 0
var boost := 0.0
var grind := 0.0 # how loud the tyres roll


static func _stream(file: String) -> AudioStream:
	return load("res://assets/audio/cars/%s.wav" % file)


func setup(sound: String, turbo: bool) -> void:
	for layer in LAYERS.size():
		for pedal: String in ["off", "on"]:
			var player := _player(_stream("%s_%d_%s" % [sound, layer, pedal]), 9.0, 240.0)
			player.volume_db = -80.0
			engine.append(player)
	for kind: String in ["road", "dirt", "snow"]:
		rolls[kind] = _stream("roll_" + kind)
	roll = _player(rolls.road, 5.0, 90.0)
	squeal = _player(_stream("squeal"), 9.0, 200.0)
	whine = _player(_stream("gear_whine"), 5.0, 80.0)
	knock = _player(_stream("shift"), 5.0, 60.0)
	knock.volume_db = -4.0
	if turbo:
		blow_off = _player(_stream("blow_off"), 7.0, 120.0)


func _player(stream: AudioStream, unit: float, reach: float) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	player.unit_size = unit
	player.max_distance = reach
	player.area_mask = 0
	player.bus = Sfx.positional_bus()
	add_child(player)
	return player


# Every physics tick. revs: the engine's; gas: 0..1 throttle; skid: 0..1 how hard the tyres
# slide; surface: the entry of Surfaces.TYPES under them; rolling: m/s the tyres on the
# ground turn at.
func drive(revs: float, redline: float, gas: float, new_gear: int, skid: float, surface: Dictionary, rolling: float, delta: float) -> void:
	# ---- Engine
	var running := revs > 60.0
	alive = move_toward(alive, 1.0 if running else 0.0, delta * (6.0 if running else 3.0))
	throttle = move_toward(throttle, gas, delta * 10.0)
	if alive <= 0.0:
		if engine[0].playing:
			for player in engine:
				player.stop()
	else:
		var target_rpm := clampf(revs, 350.0, 9500.0)
		if not engine[0].playing:
			heard_rpm = target_rpm
			for player in engine:
				player.play()
		heard_rpm = lerpf(heard_rpm, target_rpm, 1.0 - exp(-24.0 * delta))
		var place := 0.0
		for layer in LAYERS.size() - 1:
			if heard_rpm > LAYERS[layer]:
				place = layer + clampf(log(heard_rpm / LAYERS[layer]) / log(LAYERS[layer + 1] / LAYERS[layer]), 0.0, 1.0)
		var loud := alive * (0.42 + 0.58 * throttle) * (0.6 + 0.4 * clampf(revs / redline, 0.0, 1.0))
		for layer in LAYERS.size():
			var share := maxf(1.0 - absf(place - layer), 0.0) * loud
			var pitch := clampf(heard_rpm / LAYERS[layer], 0.35, 2.0)
			_mix(engine[layer * 2], share * (1.0 - throttle), ENGINE_DB, pitch, true)
			_mix(engine[layer * 2 + 1], share * throttle, ENGINE_DB, pitch, true)

	# ---- Gearbox
	if new_gear != gear:
		if new_gear != 0 and running:
			knock.pitch_scale = randf_range(0.9, 1.1)
			knock.play()
		gear = new_gear
	_mix(whine, clampf(rolling / 2.5, 0.0, 1.0) if gear < 0 else 0.0, WHINE_DB, clampf(0.6 + rolling / 10.0, 0.6, 2.6))
	if blow_off:
		# The turbo fills while the throttle is held open at speed, and lets go when it shuts.
		var filling := throttle * clampf((revs - 2200.0) / 2400.0, 0.0, 1.0)
		if throttle < 0.25 and boost > 0.55:
			blow_off.volume_db = -2.0 + linear_to_db(boost)
			blow_off.pitch_scale = randf_range(0.92, 1.08)
			blow_off.play()
			boost = 0.0
		boost = move_toward(boost, filling, delta * (2.2 if filling > boost else 0.8))

	# ---- Tyres
	var loose: float = surface.loose
	var wanted: String = surface.sound
	# On loose ground a sliding tyre throws it about; on a hard road it squeals.
	var rumble := pow(clampf(rolling / 30.0, 0.0, 1.0), 0.7) * (1.0 + loose * 0.6) + loose * skid * 0.8
	if wanted != ground:
		# Another kind of ground: let the old noise die away before the new one starts.
		rumble = 0.0
		if grind < SILENT:
			ground = wanted
			roll.stream = rolls[wanted]
	grind = move_toward(grind, rumble, delta * 6.0)
	_mix(roll, grind, ROLL_DB, clampf(0.6 + rolling / 50.0, 0.6, 1.5))
	_mix(squeal, smoothstep(0.08, 0.8, skid) * (1.0 - loose), SQUEAL_DB, 0.88 + 0.2 * skid)


static func _mix(player: AudioStreamPlayer3D, amount: float, loudest: float, pitch: float, keep := false) -> void:
	if amount < SILENT and not keep:
		if player.playing:
			player.stop()
		return
	player.volume_db = loudest + linear_to_db(maxf(amount, 0.0001))
	player.max_db = player.volume_db + 1.0 # no louder inside the car than beside it
	player.pitch_scale = pitch
	if not player.playing:
		player.play()
