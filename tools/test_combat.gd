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
	# Bullets leave the muzzle, recoil lifts them, and a head shot hurts more than a body shot.
	var world: Node = game.get_node("World")
	var stand := func(x: float, z: float) -> void:
		if player.health == 0:
			player.respawn()
		player.global_position = Vector3(x, world.height_at(x, z) + 0.05, z)
		player.velocity = Vector3.ZERO
		player.reset_physics_interpolation()
	stand.call(70.0, -30.0)
	await wait_frames(30)
	player.inventory.add_tool("pistol")
	await wait_frames(40)
	var eye: Vector3 = player.gun_eye()
	var muzzle := eye + Vector3(0.12, -0.12, -0.55)
	assert(game.combat._muzzle_as_host(player, muzzle).is_equal_approx(muzzle), "a shot starts at the muzzle")
	assert(game.combat._muzzle_as_host(player, eye + Vector3(0, 0, -9)).is_equal_approx(eye), "a far-off muzzle is refused")
	player.cam_yaw.rotation.y = 0.0
	player.cam_pitch.rotation.x = 0.0
	await wait_frames(3)
	player._kick = Vector2.ZERO
	var level: Vector3 = player._shot_line(100.0)[1]
	player._kick = Vector2(0.0, 0.2)
	var lifted: Vector3 = player._shot_line(100.0)[1]
	player._kick = Vector2.ZERO
	print("Shot direction level %.3f, with the gun kicked up %.3f" % [level.y, lifted.y])
	assert(lifted.y > level.y + 0.1, "recoil lifts the shot")
	var losses := []
	for aim_at_head: bool in [true, false]:
		var target_prop: Node3D = game.props._spawn_as_host("sparring_bot",
				Transform3D(Basis.IDENTITY, Vector3(70, world.height_at(70, -38) + 0.1, -38)), 1)
		var target: CharacterBody3D = target_prop.get_node("Bot")
		await wait_frames(20)
		var full: int = target.health
		var point: Vector3 = target.head_point() if aim_at_head else target.global_position + Vector3.UP * 1.1
		var from: Vector3 = player.gun_eye() + Vector3(0.0, -0.05, -0.4)
		game.combat._fire_as_host(1, from, (point - from).normalized())
		await wait_frames(2)
		losses.append(full - (target.health if is_instance_valid(target) else 0))
		if is_instance_valid(target_prop) and target_prop.get_parent() == game.props:
			game.props._remove(target_prop)
		await wait_frames(30)
	print("Pistol head shot took %d, body shot %d" % losses)
	assert(losses[1] > 0 and losses[0] > losses[1], "head shots hurt more")
	for prop in game.props.get_children():
		if prop.get_meta("kind", "") == "bot_ragdoll":
			game.props._remove(prop)

	# A bomb that knocks a player out throws the body in one piece.
	stand.call(95.0, -30.0)
	await wait_frames(30)
	game.combat.damage(player, 80)
	var bomb: Node3D = game.props._spawn_prop("bomb", Transform3D(Basis.IDENTITY, player.global_position + Vector3(1.1, 0.3, 0.2)), 1)
	await wait_frames(3)
	game.props._explode_as_host(bomb)
	assert(player.health == 0, "the bomb finishes a hurt player")
	var thrown_body: Node3D = game.props.player_body(1)
	var parts: Array = thrown_body.get_meta("bodies")
	var start: Vector3 = parts[0].global_position
	var stretch := 0.0
	var spin := 0.0
	var fastest := 0.0
	var lowest := 100.0
	for frame in 180:
		await physics_frame
		await process_frame # after props.gd has steadied the body for this step
		for part: RigidBody3D in parts:
			stretch = maxf(stretch, part.global_position.distance_to(parts[0].global_position))
			spin = maxf(spin, part.angular_velocity.length())
			fastest = maxf(fastest, part.linear_velocity.length())
			lowest = minf(lowest, part.global_position.y - world.height_at(part.global_position.x, part.global_position.z))
	print("Bombed body: flew %.1f m, parts at most %.2f m from the hips, top speed %.1f m/s, top spin %.1f rad/s, lowest %.2f m" % [
			parts[0].global_position.distance_to(start), stretch, fastest, spin, lowest])
	assert(stretch < 1.1 and fastest < 30.0 and spin < 25.0 and lowest > -0.3, "the bombed body holds together")
	assert(parts[0].global_position.distance_to(start) > 2.0, "the bombed body is thrown")

	# Nuke: the shockwave takes a moment to arrive. Close by nobody survives, far off
	# things are thrown.
	stand.call(-120.0, 90.0)
	await wait_frames(30)
	var ground_zero: Vector3 = player.global_position + Vector3(30.0, 0.6, 0.0)
	var nuke: Node3D = game.props._spawn_prop("nuke", Transform3D(Basis.IDENTITY, ground_zero), 1)
	var far_spot := ground_zero + Vector3(85.0, 0.0, 0.0)
	far_spot.y = world.height_at(far_spot.x, far_spot.z) + 0.5
	var far_crate: RigidBody3D = game.props._spawn_prop("crate", Transform3D(Basis.IDENTITY, far_spot), 1).get_meta("bodies")[0]
	await wait_frames(70)
	assert(is_instance_valid(nuke) and nuke.get_parent() == game.props, "a nuke lying still is safe")
	game.props._explode_as_host(nuke)
	await wait_frames(6)
	assert(player.health == 100, "the shockwave has not arrived yet")
	await wait_frames(30)
	assert(player.health == 0, "nobody survives close to a nuke")
	assert(far_crate.linear_velocity.length() < 1.0, "the far crate is still waiting for the wave")
	await wait_frames(24)
	print("Nuke threw a crate 85 m away at %.1f m/s" % far_crate.linear_velocity.length())
	assert(far_crate.linear_velocity.length() > 5.0, "the shockwave throws far props")
	print("COMBAT SOLO PASS")
	quit()
