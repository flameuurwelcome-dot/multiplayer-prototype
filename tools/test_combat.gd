extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func wait_frames(count: int) -> void:
	for i in count:
		await physics_frame

func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game._start_offline_test_game()
	var player: CharacterBody3D = game.players_root.get_node("1")
	player.position = Vector3(15, 11, -9)
	player.reset_physics_interpolation()
	await wait_frames(100)
	assert(player.health == 100, "fall damage")
	var launch := func(speed: float) -> Node3D:
		var prop: Node3D = game.props._spawn_as_host("crate",
				Transform3D(Basis.IDENTITY, player.position + Vector3(0, 0.4, 2.9)), 1)
		var body: RigidBody3D = prop.get_meta("bodies")[0]
		body.gravity_scale = 0.0
		body.linear_velocity = Vector3.FORWARD * speed
		return prop
	var slow: Node3D = launch.call(4.0)
	await wait_frames(51)
	assert(player.health == 100, "slow prop injured player")
	game.props._remove(slow)
	var fast: Node3D = launch.call(22.0)
	await wait_frames(21)
	print("Fast prop health: ", player.health)
	assert(player.health < 100 and player.health > 0, "fast prop damage missing")
	game.props._remove(fast)
	player._toggle_vclip()
	assert(not game.combat.damage(player, 100), "VClip player took damage")
	player._toggle_vclip()
	game.combat.damage(player, 100)
	assert(player.health == 0 and not player.body_pivot.visible)
	player.respawn()
	assert(player.health == 100 and player.position.is_equal_approx(player.spawn_position))
	player.global_position = Vector3(15, 0.35, -9)
	var bot_prop: Node3D = game.props._spawn_as_host("sparring_bot", Transform3D(Basis.IDENTITY, Vector3(15, 0.35, -13)), 1)
	var bot: CharacterBody3D = bot_prop.get_node("Bot")
	await wait_frames(193)
	print("Bot position: ", bot.position, " player health: ", player.health)
	assert(player.health < 100 and bot.health == bot.MAX_HEALTH)
	var old_name := String(bot_prop.name)
	assert(game.combat.damage(bot, 32, Vector3.FORWARD))
	assert(bot.health == 38)
	assert(game.combat.damage(bot, 60, Vector3.FORWARD))
	await wait_frames(3)
	assert(not game.props.has_node(old_name))
	var last: Node = game.props.get_child(-1)
	assert(last.get_meta("kind") == "bot_ragdoll" and last.get_meta("bodies").size() == 11)
	print("COMBAT SOLO PASS")
	quit()
