extends RefCounted

const STREAMS := {
	"impact": preload("res://assets/audio/prop-impact.wav"),
	"ball_impact": preload("res://assets/audio/impact.wav"),
	"whoosh": preload("res://assets/audio/whoosh.wav"),
	"zap": preload("res://assets/audio/switch.wav"),
	"pop": preload("res://assets/audio/click.wav"),
	"step": preload("res://assets/audio/step-03.wav"),
	"boom": preload("res://assets/audio/bomb-blast.wav"),
}

static func play(parent: Node, sound: String, where: Vector3, strength := 1.0) -> void:
	if not parent.is_inside_tree() or not STREAMS.has(sound):
		return
	var player := AudioStreamPlayer3D.new()
	player.stream = STREAMS[sound]
	if sound == "boom":
		player.volume_db = -3.5 + linear_to_db(clampf(strength, 0.05, 1.0))
		player.unit_size = 20.0 # a bomb carries further
		player.max_distance = 250.0
	else:
		player.volume_db = (-14.0 if sound == "impact" else -10.0) + linear_to_db(clampf(strength, 0.05, 1.0))
		player.unit_size = 5.0
		player.max_distance = 55.0
	player.pitch_scale = randf_range(0.95, 1.05)
	# Props keeps only physics props as children.
	parent.get_tree().root.add_child(player)
	player.global_position = where
	player.finished.connect(player.queue_free)
	player.play()
