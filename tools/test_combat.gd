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
	var fallen: Node3D = game.props.player_body(1)
	assert(fallen and fallen.get_meta("bodies").size() == 11, "a knocked-out player leaves a ragdoll")
	player.respawn()
	assert(player.health == 100 and player.position.is_equal_approx(player.spawn_position))
	assert(game.props.player_body(1) == null or game.props.player_body(1).is_queued_for_deletion(), "the ragdoll goes on respawn")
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
	# A shot barrel blows up, sets off the gas tank next to it and throws the crate.
	var barrel: Node3D = game.props._spawn_prop("barrel", Transform3D(Basis.IDENTITY, Vector3(40, 0.4, -40)), 1)
	var tank: Node3D = game.props._spawn_prop("propane_tank", Transform3D(Basis.IDENTITY, Vector3(42, 0.4, -40)), 1)
	var crate: Node3D = game.props._spawn_prop("crate", Transform3D(Basis.IDENTITY, Vector3(40, 0.4, -43)), 1)
	await wait_frames(60)
	assert(is_instance_valid(barrel) and barrel.get_parent() == game.props, "a barrel is safe until it is shot")
	game.props.shot_as_host(barrel.get_meta("bodies")[0])
	await wait_frames(5)
	var thrown: float = crate.get_meta("bodies")[0].linear_velocity.length()
	await wait_frames(20)
	print("Barrel blast threw the crate at ", snappedf(thrown, 0.1), " m/s")
	assert(not is_instance_valid(barrel) and not is_instance_valid(tank) and thrown > 5.0, "explosive barrel")
	print("COMBAT SOLO PASS")
	quit()
