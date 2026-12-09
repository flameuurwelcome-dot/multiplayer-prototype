extends Node3D

## What the jet sounds like on every computer, and when. Sound crosses the air at SOUND
## metres a second, so what a listener hears now is what the jet made some time ago, where it
## was then. This keeps where the jet has been for the last few seconds, finds the latest place
## whose sound has just reached the listener, and plays the engine there, as loud as it ran
## then and at the pitch that the jet's and the listener's own movement make of it (Doppler).
## A jet coming faster than its own sound has nothing that has arrived yet: it is silent until
## its shock waves pass, which is the boom, and only then is its engine heard, from behind it.
## Whoever is in it hears the engine through the airframe, at once.
## The whine, roar, afterburner and boom are made by tools/build_jet_audio.py; the wind is the
## Cessna's and the wheels are the cars'.

const PlaneAudio := preload("res://scripts/vehicles/aircraft/plane_audio.gd")

const SOUND := 340.0 # m/s
const KEPT := 14.0 # s of the jet's past it remembers
const EVERY := 0.05 # s between the places it remembers
const ABOARD := 8.0 # m: a listener this near hears it through the airframe
const WHINE_DB := -4.0
const ROAR_DB := 4.0
const BURNER_DB := 7.0
const BOOM_DB := 6.0
const WIND_DB := -3.0
const ROLL_DB := -7.0
const CABIN_DB := -9.0 # what the canopy keeps out

var heard := Node3D.new() # where the sound now arriving was made
var whine: AudioStreamPlayer3D
var roar: AudioStreamPlayer3D
var burner: AudioStreamPlayer3D
var boom: AudioStreamPlayer3D
var wind: AudioStreamPlayer3D
var roll: AudioStreamPlayer3D
var _when := PackedFloat32Array()
var _where := PackedVector3Array()
var _how := PackedVector4Array() # the engine's power, its afterburner, the Mach number and how fast the engine turned, then
var _clock := 0.0
var _unheard := false # nothing it has made has reached the listener yet
var _ear := Vector3.ZERO
var _ear_speed := Vector3.ZERO
var _shift := 1.0
var _rush := 0.0
var _rumble := 0.0


func _init() -> void:
	heard.top_level = true
	add_child(heard)
	whine = _player(heard, load("res://assets/audio/jet/whine.wav"), 14.0, 2500.0)
	roar = _player(heard, load("res://assets/audio/jet/roar.wav"), 45.0, 7000.0)
	burner = _player(heard, load("res://assets/audio/jet/burner.wav"), 70.0, 9000.0)
	boom = _player(self, load("res://assets/audio/jet/boom.wav"), 500.0, 14000.0)
	boom.top_level = true
	boom.volume_db = BOOM_DB
	boom.max_db = BOOM_DB
	wind = _player(self, load("res://assets/audio/plane/wind.wav"), 5.0, 120.0)
	roll = _player(self, load("res://assets/audio/cars/roll_road.wav"), 5.0, 90.0)


func _player(under: Node, stream: AudioStream, unit: float, reach: float) -> AudioStreamPlayer3D:
	var player := AudioStreamPlayer3D.new()
	player.stream = stream
	player.unit_size = unit
	player.max_distance = reach
	player.area_mask = 0
	player.bus = PlaneAudio.Sfx.positional_bus()
	under.add_child(player)
	return player


# Every frame. power: 0 idle to 1 full dry power; turning: 0 stopped to 1 running; burn: the
# afterburner, 0 to 1; airspeed in m/s.
func fly(power: float, turning: float, burn: float, airspeed: float, mach: float, grounded: bool, _gear: float, delta: float) -> void:
	if not is_inside_tree():
		return
	_clock += delta
	var at := global_position
	var now := Vector4(power, burn, mach, turning)
	var speed := Vector3.ZERO
	if not _when.is_empty():
		speed = (at - _where[-1]) / maxf(_clock - _when[-1], 0.001)
	if _when.is_empty() or _clock - _when[-1] >= EVERY:
		_when.append(_clock)
		_where.append(at)
		_how.append(now)
		while _when[0] < _clock - KEPT:
			_when.remove_at(0)
			_where.remove_at(0)
			_how.remove_at(0)
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	var ear := camera.global_position
	var ear_speed := (ear - _ear) / maxf(delta, 0.001)
	_ear = ear
	if ear_speed.length() < 1500.0: # (faster is a cut to another view, not a listener moving)
		_ear_speed = ear_speed

	# The latest place the jet was whose sound has had the time to get here.
	var aboard := ear.distance_to(at) < ABOARD
	var made := at
	var then := now
	var arrived := true
	if not aboard:
		arrived = false
		var newer_gap := ear.distance_to(at)
		var newer_time := _clock
		var newer_at := at
		var newer := now
		for i in range(_when.size() - 1, -1, -1):
			var gap := ear.distance_to(_where[i]) - SOUND * (_clock - _when[i])
			if gap <= 0.0:
				var part := gap / (gap - newer_gap)
				made = _where[i].lerp(newer_at, part)
				then = _how[i].lerp(newer, part)
				speed = (newer_at - _where[i]) / maxf(newer_time - _when[i], 0.001)
				arrived = true
				break
			newer_gap = gap
			newer_time = _when[i]
			newer_at = _where[i]
			newer = _how[i]
	if arrived and _unheard and then.z > 1.0:
		# The shock waves have just reached the listener.
		boom.global_position = made
		boom.play()
	_unheard = not arrived
	heard.global_position = made

	var shift := 1.0
	if not aboard and arrived:
		var towards := (made - ear).normalized()
		shift = clampf((SOUND + _ear_speed.dot(towards)) / maxf(SOUND + speed.dot(towards), SOUND * 0.2), 0.35, 2.5)
	_shift = lerpf(_shift, shift, minf(delta * 10.0, 1.0))
	var cabin := db_to_linear(CABIN_DB) if aboard else 1.0
	var spool := then.w if arrived else 0.0
	var running := then.x
	var alight := then.y
	# (Faster than sound, the exhaust's noise cannot catch up with the cockpit: less of it gets in.)
	var outrun := 1.0 - 0.5 * smoothstep(0.95, 1.15, mach) if aboard else 1.0
	PlaneAudio._mix(whine, spool * (0.3 + 0.7 * running) * cabin, WHINE_DB, (0.55 + 0.45 * running) * _shift)
	PlaneAudio._mix(roar, spool * (0.1 + 0.9 * running * running) * cabin * outrun, ROAR_DB, (0.8 + 0.3 * running) * _shift)
	PlaneAudio._mix(burner, alight * cabin * outrun, BURNER_DB, (0.9 + 0.15 * alight) * _shift)
	_rush = move_toward(_rush, clampf(airspeed / 260.0, 0.0, 1.4), delta * 2.0)
	PlaneAudio._mix(wind, _rush * _rush, WIND_DB, clampf(0.75 + airspeed / 400.0, 0.75, 1.6))
	_rumble = move_toward(_rumble, pow(clampf(airspeed / 60.0, 0.0, 1.0), 0.7) if grounded else 0.0, delta * 6.0)
	PlaneAudio._mix(roll, _rumble, ROLL_DB, clampf(0.6 + airspeed / 90.0, 0.6, 1.6))
