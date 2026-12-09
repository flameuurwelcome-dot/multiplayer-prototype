extends RefCounted

const BLAST_BUS := &"Bomb Blasts"
const GUN_BUS := &"Gunfire"
const GARAGE_BUS := &"Garage Reverb"
const GUN_SHOTS := ["pistol_shot", "shotgun_shot", "rifle_shot", "sniper_shot", "admin_shot"]
const MAX_VOICES := 32
const LOUD_VOICE_RESERVE := 8

const STREAMS := {
	"impact": preload("res://assets/audio/prop-impact.wav"),
	"ball_impact": preload("res://assets/audio/impact.wav"),
	"whoosh": preload("res://assets/audio/whoosh.wav"),
	"zap": preload("res://assets/audio/switch.wav"),
	"pop": preload("res://assets/audio/click.wav"),
	"step": preload("res://assets/audio/step-03.wav"),
	"boom": preload("res://assets/audio/bomb-blast.wav"),
	"pistol_shot": preload("res://assets/audio/guns/pistol_shot.wav"),
	"shotgun_shot": preload("res://assets/audio/guns/shotgun_shot.wav"),
	"rifle_shot": preload("res://assets/audio/guns/rifle_shot.wav"),
	"pistol_reload": preload("res://assets/audio/guns/pistol_reload.wav"),
	"rifle_reload": preload("res://assets/audio/guns/rifle_reload.wav"),
	"shotgun_pump": preload("res://assets/audio/guns/shotgun_pump.wav"),
	"shotgun_shell": preload("res://assets/audio/guns/shotgun_shell.wav"),
	"dry_fire": preload("res://assets/audio/guns/dry_fire.wav"),
	"casing_1": preload("res://assets/audio/guns/casing_1.wav"),
	"casing_2": preload("res://assets/audio/guns/casing_2.wav"),
	"casing_3": preload("res://assets/audio/guns/casing_3.wav"),
	"bullet_hit": preload("res://assets/audio/guns/bullet_hit.wav"),
	"ricochet": preload("res://assets/audio/guns/ricochet.wav"),
	"sniper_shot": preload("res://assets/audio/guns/sniper_shot.wav"),
	"sniper_bolt": preload("res://assets/audio/guns/sniper_bolt.wav"),
	"sniper_reload": preload("res://assets/audio/guns/sniper_reload.wav"),
	"admin_shot": preload("res://assets/audio/guns/admin_shot.wav"),
	"scope": preload("res://assets/audio/guns/scope.wav"),
	"nuke": preload("res://assets/audio/nuke.wav"),
	"swish": preload("res://assets/audio/swish.wav"),
	"car_crash": preload("res://assets/audio/cars/crash.wav"),
	"glass_break": preload("res://assets/audio/cars/glass.wav"),
	"tyre_burst": preload("res://assets/audio/cars/tyre_burst.wav"),
}
const CRASHES := ["car_crash", "glass_break", "tyre_burst"]
static var _garage_reverb := false
static var _voices: Node3D


static func positional_bus() -> StringName:
	return GARAGE_BUS if _garage_reverb else &"Master"


static func set_garage_reverb(enabled: bool) -> void:
	var index := AudioServer.get_bus_index(GARAGE_BUS)
	if enabled and index < 0:
		# Gunfire and blast buses must be to the right of this send target.
		index = 1
		AudioServer.add_bus(index)
		AudioServer.set_bus_name(index, GARAGE_BUS)
		var reverb := AudioEffectReverb.new()
		reverb.room_size = 0.94
		reverb.predelay_msec = 75.0
		reverb.predelay_feedback = 0.30
		reverb.damping = 0.38
		reverb.hipass = 0.22
		reverb.wet = 0.34
		AudioServer.add_bus_effect(index, reverb)
	_garage_reverb = enabled
	for bus in [GUN_BUS, BLAST_BUS]:
		var existing := AudioServer.get_bus_index(bus)
		if existing >= 0:
			AudioServer.set_bus_send(existing, positional_bus())
	if index >= 0:
		AudioServer.set_bus_effect_enabled(index, 0, enabled)

static func play(parent: Node, sound: String, where: Vector3, strength := 1.0) -> void:
	if not parent.is_inside_tree() or not STREAMS.has(sound):
		return
	var gunshot := sound in GUN_SHOTS
	var blast := sound == "boom" or sound == "nuke"
	var crash := sound in CRASHES
	var reach := 55.0
	if gunshot:
		reach = 420.0
	elif blast:
		reach = 2000.0 if sound == "nuke" else 250.0
	elif crash:
		reach = 160.0
	var window := parent.get_tree().root
	var listener: Node3D = window.get_audio_listener_3d()
	if not listener:
		listener = window.get_camera_3d()
	if listener and listener.global_position.distance_squared_to(where) > reach * reach:
		return
	var player := _available_voice(window, gunshot or blast or crash)
	if not player:
		return
	if player.stream != STREAMS[sound]:
		player.stream = STREAMS[sound]
	player.global_position = where
	player.max_distance = reach
	player.bus = positional_bus()
	player.max_db = 3.0
	player.pitch_scale = 1.0
	player.attenuation_filter_cutoff_hz = 5000.0
	player.attenuation_filter_db = -24.0
	if gunshot:
		# Loud and far-carrying; distance muffles the crack. A limiter keeps rapid fire clean.
		_prepare_bus(GUN_BUS, -1.5)
		player.bus = GUN_BUS
		player.volume_db = linear_to_db(clampf(strength, 0.05, 1.0)) - 2.0
		player.unit_size = 14.0
		player.attenuation_filter_cutoff_hz = 2600.0
		player.attenuation_filter_db = -18.0
	elif blast:
		_prepare_blast_bus()
		player.bus = BLAST_BUS
		player.volume_db = linear_to_db(clampf(strength, 0.05, 1.0))
		player.max_db = 3.0 if sound == "nuke" else 0.0
		player.unit_size = 260.0 if sound == "nuke" else 32.0
		player.attenuation_filter_db = 0.0
	elif crash:
		# A wreck is heard across the yard, a tap only close by.
		player.volume_db = -3.0 + linear_to_db(clampf(strength, 0.05, 1.0))
		player.unit_size = 9.0 + 9.0 * clampf(strength, 0.0, 1.0)
	else:
		player.volume_db = (-14.0 if sound == "impact" else -10.0) + linear_to_db(clampf(strength, 0.05, 1.0))
		player.unit_size = 5.0
	player.pitch_scale = randf_range(0.95, 1.05)
	player.play()


static func _available_voice(window: Window, loud: bool) -> AudioStreamPlayer3D:
	if not is_instance_valid(_voices):
		_voices = Node3D.new()
		_voices.name = "OneShotAudio"
		window.add_child(_voices)
	var limit := MAX_VOICES if loud else MAX_VOICES - LOUD_VOICE_RESERVE
	for index in mini(limit, _voices.get_child_count()):
		var voice := _voices.get_child(index) as AudioStreamPlayer3D
		if not voice.playing:
			return voice
	# Let the current sounds finish. Restarting voices here would still flood the audio queue.
	if _voices.get_child_count() >= limit:
		return null
	var player := AudioStreamPlayer3D.new()
	_voices.add_child(player)
	return player


static func stop_one_shots() -> void:
	if is_instance_valid(_voices):
		for voice: AudioStreamPlayer3D in _voices.get_children():
			voice.stop()


static func _prepare_blast_bus() -> void:
	_prepare_bus(BLAST_BUS, -2.5)


static func _prepare_bus(bus: StringName, ceiling: float) -> void:
	if AudioServer.get_bus_index(bus) >= 0:
		return
	var index := AudioServer.bus_count
	AudioServer.add_bus()
	AudioServer.set_bus_name(index, bus)
	AudioServer.set_bus_send(index, positional_bus())
	var limiter := AudioEffectHardLimiter.new()
	limiter.ceiling_db = ceiling
	AudioServer.add_bus_effect(index, limiter)
