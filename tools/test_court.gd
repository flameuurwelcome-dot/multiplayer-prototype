extends SceneTree

## Basketball: the court's balls, a ball dropped through a ring, and throws from the
## free-throw line (2 points) and from beyond the arc (3) that follow the aiming arc.
##   godot --headless --script res://tools/test_court.gd
## A failed assert leaves it running: use a timeout.

func _initialize() -> void:
	run.call_deferred()


func wait_frames(count: int) -> void:
	for i in count:
		await physics_frame


func run() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.settings.camera_first_person = true # whatever the saved settings say
	game._start_offline_test_game()
	var props: Node = game.props
	var player: CharacterBody3D = game.players_root.get_node("1")
	props.spawn_court_balls()
	await wait_frames(90)
	var balls: Array[Node] = props.get_children().filter(func(prop: Node) -> bool: return prop.get_meta("kind") == "basketball")
	assert(balls.size() == 2, "the court starts with two balls")
	var ball: RigidBody3D = balls[0].get_meta("bodies")[0]
	print("Court balls resting at height %.2f and %.2f" % [ball.global_position.y, balls[1].get_meta("bodies")[0].global_position.y])
	assert(ball.global_position.y > 0.15 and ball.global_position.y < 0.3, "a ball rests on the court floor")
	var rims := get_nodes_in_group(&"hoop")
	assert(rims.size() == 2, "two hoops")
	var rim: Node3D = rims[0]
	var board: Label3D = rim.get_node("../Score")
	var into_court: Vector3 = rim.get_parent().global_basis.z

	# Dropped straight through the ring.
	ball.global_position = rim.global_position + Vector3.UP * 0.7
	ball.linear_velocity = Vector3.ZERO
	await wait_frames(70)
	print("Dropped through the ring: score %s, ball now at height %.2f" % [board.text, ball.global_position.y])
	assert(board.text == "2", "a ball dropped through the ring scores 2")
	# Dropped onto the ring's edge: it bounces off the ring and does not score.
	ball.global_position = rim.global_position + Vector3(0.225, 0.7, 0.0)
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	await wait_frames(25)
	print("Dropped on the ring's edge: ball at height %.2f moving %.1f m/s sideways" % [ball.global_position.y,
			Vector2(ball.linear_velocity.x, ball.linear_velocity.z).length()])

	var total := 2
	for shot: Array in [["free-throw line", 4.2, 2], ["beyond the arc", 8.2, 3]]:
		# Stand facing the hoop, pick the ball up with E, wind up and throw.
		var stand: Vector3 = rim.global_position + into_court * float(shot[1])
		player.global_position = Vector3(stand.x, 0.2, stand.z)
		player.velocity = Vector3.ZERO
		player.cam_yaw.rotation.y = atan2(into_court.x, into_court.z)
		player.cam_pitch.rotation.x = 0.8 # a high arc drops into the ring instead of skimming it
		player.reset_physics_interpolation()
		await wait_frames(30)
		ball.global_position = player.camera.global_position - player.camera.global_basis.z * 1.2
		ball.linear_velocity = Vector3.ZERO
		await wait_frames(2)
		player._interact()
		assert(player.grabbing and player.grab_mode == "ball", "E picks the ball up")
		await wait_frames(45)
		var off: float = ball.global_position.distance_to(player._grab_target())
		print("Held ball is %.2f m from the hands" % off)
		assert(off < 0.2, "the held ball stays in the hands")
		# Aim by the dotted arc, as a player does: the ball is held off to one side, so turn
		# until its path, not the crosshair, crosses the middle of the ring.
		for i in 3:
			var path: Vector3 = -player.camera.global_basis.z.slide(Vector3.UP).normalized()
			var to_ring: Vector3 = (rim.global_position - ball.global_position).slide(Vector3.UP)
			player.cam_yaw.rotation.y += path.signed_angle_to(to_ring, Vector3.UP)
			await wait_frames(20)
		# Find the wind-up whose arc drops through the middle of the ring.
		var low := 0.0
		var high := 1.0
		for i in 24:
			player._ball_charge = (low + high) * 0.5
			if _height_at_ring(ball.global_position, player._ball_velocity(), rim.global_position, ball.linear_damp) > rim.global_position.y:
				high = player._ball_charge
			else:
				low = player._ball_charge
		print("From the %s (%.1f m): wind-up %.2f, leaving at %.1f m/s" % [shot[0], shot[1], player._ball_charge, player._ball_velocity().length()])
		assert(player._ball_charge > 0.02 and player._ball_charge < 0.98, "the hoop is within throwing range")
		player._throw_ball()
		assert(not player.grabbing)
		await wait_frames(150)
		total += int(shot[2])
		print("Score after the throw: %s (expected %d)" % [board.text, total])
		assert(board.text == str(total), "the throw from the %s scores %d" % [shot[0], shot[2]])
	print("COURT PASS")
	quit()


# The same sum the aiming arc does: how high the ball is when it comes down past the ring.
func _height_at_ring(from: Vector3, velocity: Vector3, ring: Vector3, damp: float) -> float:
	var step := 1.0 / 60.0
	var fall := Vector3.DOWN * float(ProjectSettings.get_setting("physics/3d/default_gravity"))
	var drag := 1.0 - step * (float(ProjectSettings.get_setting("physics/3d/default_linear_damp")) + damp)
	var away := Vector2(ring.x - from.x, ring.z - from.z).length()
	var at := from
	for i in 400:
		velocity = (velocity + fall * step) * drag
		at += velocity * step
		if Vector2(at.x - from.x, at.z - from.z).length() >= away:
			return at.y
		if at.y < -5.0:
			break
	return -100.0
