extends RefCounted

## Sound effects. Most are recorded files (assets/audio, see SOURCES.md); the bomb's
## "boom" is generated in code.
## Sfx.play(parent, "impact" / "ball_impact" / "whoosh" / "zap" / "pop" / "step" / "boom", where, strength 0..1)

const STREAMS := {
	"impact": preload("res://assets/audio/prop-impact.wav"),
	"ball_impact": preload("res://assets/audio/impact.wav"),
	"whoosh": preload("res://assets/audio/whoosh.wav"),
	"zap": preload("res://assets/audio/switch.wav"),
	"pop": preload("res://assets/audio/click.wav"),
	"step": preload("res://assets/audio/step-03.wav"),
}

const BOOM_RATE := 22050
const BOOM_LENGTH := 1.4

static var _boom: AudioStreamWAV


static func play(parent: Node, sound: String, where: Vector3, strength := 1.0) -> void:
	if not parent.is_inside_tree() or not (STREAMS.has(sound) or sound == "boom"):
		return
	var player := AudioStreamPlayer3D.new()
	if sound == "boom":
		if _boom == null:
			_boom = _make_boom()
		player.stream = _boom
		player.volume_db = -6.0 + linear_to_db(clampf(strength, 0.05, 1.0))
		player.unit_size = 20.0 # a bomb carries further
		player.max_distance = 250.0
	else:
		player.stream = STREAMS[sound]
		player.volume_db = (-14.0 if sound == "impact" else -10.0) + linear_to_db(clampf(strength, 0.05, 1.0))
		player.unit_size = 5.0
		player.max_distance = 55.0
	player.pitch_scale = randf_range(0.95, 1.05)
	# Props keeps only physics props as children.
	parent.get_tree().root.add_child(player)
	player.global_position = where
	player.finished.connect(player.queue_free)
	player.play()


# A sharp crack that rolls into a long low rumble.
static func _make_boom() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var count := int(BOOM_RATE * BOOM_LENGTH)
	var data := PackedByteArray()
	data.resize(count * 2)
	var muffled := 0.0 # low-passed noise
	var phase := 0.0
	for i in count:
		var t := float(i) / BOOM_RATE
		var noise := rng.randf_range(-1.0, 1.0)
		muffled = lerpf(muffled, noise, 0.03 + 0.25 * exp(-t * 30.0))
		phase += TAU * lerpf(70.0, 32.0, minf(t / 0.6, 1.0)) / BOOM_RATE
		var s := (muffled * 3.0 + sin(phase) * 0.9) * exp(-t * 3.2) + noise * 0.8 * exp(-t * 40.0)
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 0.5 * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = BOOM_RATE
	wav.data = data
	return wav
