extends SceneTree

const Sfx := preload("res://scripts/audio/sfx.gd")
const NEAR := Vector3(0.0, 0.0, -5.0)


func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	AudioServer.set_bus_mute(0, true)
	Sfx.set_garage_reverb(true)

	Sfx.play(root, "step", Vector3(0.0, 0.0, -70.0))
	assert(not root.has_node("OneShotAudio"))
	for i in 300:
		Sfx.play(root, "step", NEAR)
	var pool := root.get_node("OneShotAudio")
	assert(pool.get_child_count() == Sfx.MAX_VOICES - Sfx.LOUD_VOICE_RESERVE)
	var quiet := pool.get_child(0) as AudioStreamPlayer3D
	for i in 100:
		Sfx.play(root, "pistol_shot", NEAR)
	assert(pool.get_child_count() == Sfx.MAX_VOICES)
	assert(quiet.stream == Sfx.STREAMS.step, "A busy voice should run to completion.")
	var loud := pool.get_child(Sfx.MAX_VOICES - 1) as AudioStreamPlayer3D
	assert(loud.playing and loud.bus == Sfx.GUN_BUS)
	assert(AudioServer.get_bus_send(AudioServer.get_bus_index(loud.bus)) == Sfx.GARAGE_BUS)

	await create_timer(loud.stream.get_length() + 0.5).timeout
	for voice: AudioStreamPlayer3D in pool.get_children():
		assert(not voice.playing, "Finished sounds must release their voice.")
	Sfx.play(root, "boom", NEAR)
	assert(quiet.playing and quiet.bus == Sfx.BLAST_BUS and is_zero_approx(quiet.max_db))
	Sfx.stop_one_shots()
	assert(not quiet.playing)
	Sfx.set_garage_reverb(false)
	Sfx.play(root, "step", NEAR)
	assert(quiet.playing and quiet.bus == &"Master")
	assert(is_equal_approx(quiet.max_db, 3.0) and is_equal_approx(quiet.attenuation_filter_db, -24.0))
	assert(pool.get_child_count() == Sfx.MAX_VOICES)
	Sfx.stop_one_shots()
	await process_frame
	print("Positional audio range, voice limits, loud reserve, reuse and garage routing passed.")
	quit()
