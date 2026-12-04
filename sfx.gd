extends RefCounted

## Sound effects, made in code (no audio files), short and quiet on purpose.
## Sfx.play(parent, "impact" / "whoosh" / "zap" / "pop" / "boom", where, strength 0..1)

const RATE := 22050
const LOUDNESS_DB := -10.0 # at full strength; everything else is quieter
const LENGTHS := {"impact": 0.25, "whoosh": 0.35, "zap": 0.22, "pop": 0.09, "boom": 1.4}

static var _streams := {}


static func play(parent: Node, sound: String, where: Vector3, strength := 1.0) -> void:
	if not parent.is_inside_tree() or not LENGTHS.has(sound):
		return
	if not _streams.has(sound):
		_streams[sound] = _make(sound)
	var player := AudioStreamPlayer3D.new()
	player.stream = _streams[sound]
	player.volume_db = LOUDNESS_DB + linear_to_db(clampf(strength, 0.05, 1.0))
	player.pitch_scale = randf_range(0.88, 1.12) # so repeats don't sound copy-pasted
	player.unit_size = 20.0 if sound == "boom" else 6.0 # a bomb carries further
	player.max_distance = 250.0 if sound == "boom" else 70.0
	parent.get_tree().root.add_child(player) # not under parent: Props must only hold props
	player.global_position = where
	player.play()
	parent.get_tree().create_timer(LENGTHS[sound] * 1.5 + 0.1).timeout.connect(player.queue_free)


static func _make(sound: String) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var length: float = LENGTHS[sound]
	var count := int(RATE * length)
	var data := PackedByteArray()
	data.resize(count * 2)
	var muffled := 0.0 # low-passed noise
	var phase := 0.0
	for i in count:
		var t := float(i) / RATE
		var noise := rng.randf_range(-1.0, 1.0)
		var s := 0.0
		match sound:
			"impact": # dull thump: a falling low tone plus a little muffled noise
				muffled = lerpf(muffled, noise, 0.08)
				phase += TAU * lerpf(110.0, 50.0, t / length) / RATE
				s = (sin(phase) * 0.8 + muffled * 2.0) * exp(-t * 22.0)
			"whoosh": # air rushing past: noise that swells and fades
				muffled = lerpf(muffled, noise, 0.15)
				s = muffled * 2.2 * sin(PI * t / length)
			"zap": # a falling buzz
				phase += TAU * lerpf(900.0, 180.0, t / length) / RATE
				s = signf(sin(phase)) * 0.35 * exp(-t * 12.0)
			"boom": # a sharp crack that rolls into a long low rumble
				muffled = lerpf(muffled, noise, 0.03 + 0.25 * exp(-t * 30.0))
				phase += TAU * lerpf(70.0, 32.0, minf(t / 0.6, 1.0)) / RATE
				s = (muffled * 3.0 + sin(phase) * 0.9) * exp(-t * 3.2) + noise * 0.8 * exp(-t * 40.0)
			"pop": # a short rising blip
				phase += TAU * lerpf(400.0, 900.0, t / length) / RATE
				s = sin(phase) * 0.6 * exp(-t * 30.0)
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 0.5 * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	return wav
