extends Node3D

## The main scene. It builds the empty world and the Host/Join menu,
## and handles connecting players together.
##
## How the networking works:
## - One player clicks "Host". Their game becomes the host (no separate server needed)
##   and gets a room code (see online.gd for how room codes get through routers).
## - The other player types the room code (or the host's IP) and joins.
## - Every copy of the game creates one player body per person, named after
##   that person's network ID (the host is always ID 1). Because the names
##   match on every computer, each player can send "here's where I am" to
##   their own body on everyone else's screen.

const PORT := 7777
const MAX_CLIENTS := 1 # people who can join the host. Raise this for more players.
const GROUND_SIZE := 200.0
# White box in the middle of the world that players spawn on top of.
const SPAWN_BOX_SIZE := Vector3(10.0, 2.0, 4.0)
const SPAWN_HEIGHT := 2.5 # just above the box's top (box is 2 tall)

const PlayerScript := preload("res://player.gd")
const SettingsScript := preload("res://settings.gd")
const PauseMenuScript := preload("res://pause_menu.gd")
const OnlineScript := preload("res://online.gd")
const PropsScript := preload("res://props.gd")
const SpawnMenuScript := preload("res://spawn_menu.gd")
const InterfaceTheme := preload("res://interface_theme.tres")
const LobbyMapShader := preload("res://lobby_map.gdshader")

# A simple checkerboard floor so you can actually see yourself moving.
const CHECKER_SHADER := """
shader_type spatial;

uniform vec3 color_a : source_color = vec3(0.36, 0.39, 0.44);
uniform vec3 color_b : source_color = vec3(0.27, 0.29, 0.33);
uniform float tile_size = 2.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 cell = floor(world_pos.xz / tile_size);
	float checker = mod(cell.x + cell.y, 2.0);
	ALBEDO = mix(color_a, color_b, checker);
	ROUGHNESS = 0.9;
}
"""

var players_root: Node3D
var settings # shared by the players and the pause menu (see settings.gd)
var online # room codes + NAT traversal (see online.gd)
var props # physics props: crates, balls, ragdolls (see props.gd)
var spawn_menu # the Q menu (see spawn_menu.gd)

# UI
var menu: Control
var lobby_content: Control
var settings_button: Button
var host_button: Button
var join_button: Button
var ip_input: LineEdit
var code_input: LineEdit
var join_code_button: Button
var status_label: Label
var notification: PanelContainer
var notification_label: Label
var notification_tween: Tween
var fps_label: Label
var crosshair: Label
var pause_menu # the Esc menu (see pause_menu.gd)


func _ready() -> void:
	get_window().content_scale_size = Vector2i(1280, 720)
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND

	settings = SettingsScript.new()
	settings.load_from_disk()
	settings.apply_display()

	online = OnlineScript.new()
	add_child(online)

	_build_world()

	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)

	_build_ui()

	pause_menu = PauseMenuScript.new()
	pause_menu.settings = settings
	pause_menu.leave_requested.connect(_on_leave_requested)
	pause_menu.lobby_settings_closed.connect(_show_lobby_actions)
	add_child(pause_menu)

	props = PropsScript.new()
	props.name = "Props" # same name on every computer, so network messages find it
	add_child(props)

	spawn_menu = SpawnMenuScript.new()
	spawn_menu.settings = settings
	spawn_menu.spawn_requested.connect(_on_spawn_requested)
	spawn_menu.clear_requested.connect(_on_clear_requested)
	add_child(spawn_menu)

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	_handle_launch_args()


func _process(_delta: float) -> void:
	crosshair.visible = pause_menu.in_game and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	fps_label.visible = settings.show_fps
	if settings.show_fps:
		fps_label.text = "%d FPS" % Engine.get_frames_per_second()


# Lets a shortcut start the game already hosting or joining (used by "Test multiplayer.bat"):
#   Godot.exe --path <project folder> -- --host
#   Godot.exe --path <project folder> -- --join 127.0.0.1
func _handle_launch_args() -> void:
	var args := OS.get_cmdline_user_args()
	if "--host" in args:
		_host.call_deferred()
	if "--test-props" in args:
		_run_props_test.call_deferred()
	if "--test-client" in args:
		_run_client_test.call_deferred()
	var join_index := args.find("--join")
	if join_index != -1:
		if join_index + 1 < args.size():
			ip_input.text = args[join_index + 1]
		_join.call_deferred()


# ---------------------------------------------------------------------------
# Hosting and joining
# ---------------------------------------------------------------------------

func _host() -> void:
	_set_buttons_disabled(true)
	_set_status("Finding your public address...")
	# Must happen before the server opens, since it uses the same port.
	var public_address: Dictionary = await online.find_public_address(PORT)

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, MAX_CLIENTS)
	if err != OK:
		_set_buttons_disabled(false)
		_set_status("Couldn't host on port %d (error %d). Is another copy of the game already hosting?" % [PORT, err])
		return
	multiplayer.multiplayer_peer = peer
	_spawn_player(1) # the host is always ID 1
	_enter_game("Hosting", "Getting a room code…")

	var code: String = await online.open_room(peer, PORT, public_address)
	if multiplayer.multiplayer_peer != peer:
		return # left the game while that was happening
	var title := "Room code unavailable"
	var details := "Same Wi-Fi IP: %s" % _local_ip()
	if code.is_empty():
		details += "\n%s" % online.last_error
	else:
		title = "Room code: %s" % code
	if public_address.is_empty():
		details += "\nPublic address unavailable. Try joining on the same Wi-Fi."
	pause_menu.match_connection.text = "%s\n%s" % [title, details]
	_notify(title, "Esc → Match Info")



func _join_with_code() -> void:
	var code := code_input.text.strip_edges().to_upper()
	if code.length() != OnlineScript.ROOM_CODE_LENGTH:
		_set_status("Room codes are %d letters/numbers long." % OnlineScript.ROOM_CODE_LENGTH)
		return
	_set_buttons_disabled(true)
	_set_status("Looking for room %s... (can take ~10 seconds)" % code)
	var error: String = await online.join_room(code)
	if not error.is_empty():
		_set_buttons_disabled(false)
		_set_status(error)
	# On success, _on_connected_to_server() has already put us in the game.


func _join() -> void:
	var address := ip_input.text.strip_edges()
	if address.is_empty():
		address = "127.0.0.1"
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(address, PORT)
	if err != OK:
		_set_status("Couldn't start connecting (error %d)." % err)
		return
	multiplayer.multiplayer_peer = peer
	_set_buttons_disabled(true)
	_set_status("Connecting to %s ..." % address)


func _leave_game(message: String) -> void:
	props.clear_local()
	spawn_menu.in_game = false
	online.close()
	pause_menu.in_game = false
	pause_menu.close_all()
	_remove_all_players()
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_clear_notification()
	menu.visible = true
	lobby_content.show()
	_set_buttons_disabled(false)
	_set_status(message)
	host_button.grab_focus()


# ---------------------------------------------------------------------------
# Network events
# ---------------------------------------------------------------------------

# Runs on everyone whenever someone new is connected to us
# (on the joining player it also runs once for the host, ID 1).
func _on_peer_connected(id: int) -> void:
	_spawn_player(id)
	if multiplayer.is_server():
		props.send_everything_to(id) # show the newcomer what's already been spawned
	if pause_menu.in_game:
		_notify("A player joined")


func _on_peer_disconnected(id: int) -> void:
	var player := players_root.get_node_or_null(str(id))
	if player:
		players_root.remove_child(player)
		player.queue_free()
	_update_player_count()
	if pause_menu.in_game:
		_notify("A player left")


# Joining player only: we made it in.
func _on_connected_to_server() -> void:
	_spawn_player(multiplayer.get_unique_id())
	_enter_game("Connected to host")


# Joining player only: couldn't reach the host.
func _on_connection_failed() -> void:
	if online.is_joining:
		return # online.gd is trying several addresses and handles its own failures
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_set_buttons_disabled(false)
	_set_status("Couldn't connect. Check the IP address and that the host has clicked Host.")


# Joining player only: the host closed the game or left.
func _on_server_disconnected() -> void:
	_leave_game("The host left the game.")


# "Leave game" in the pause menu.
func _on_leave_requested() -> void:
	_leave_game("You left the game.")


# Spawn menu: put the chosen thing where the local player is aiming.
func _on_spawn_requested(kind: String) -> void:
	var me = players_root.get_node_or_null(str(multiplayer.get_unique_id()))
	if me:
		props.request_spawn(kind, me.get_spawn_transform())


func _on_clear_requested() -> void:
	props.request_clear()


# ---------------------------------------------------------------------------
# Players
# ---------------------------------------------------------------------------

func _spawn_player(id: int) -> void:
	if players_root.has_node(str(id)):
		return # already have this one
	var player = PlayerScript.new()
	player.name = str(id) # same name on every computer, so network messages find it
	player.set_multiplayer_authority(id) # only this person controls it
	player.settings = settings
	player.props = props
	player.vclip_changed.connect(_on_vclip_changed)
	player.position = Vector3(-3.0 if id == 1 else 3.0, SPAWN_HEIGHT, 0.0) # on top of the white box
	players_root.add_child(player)
	_update_player_count()


func _on_vclip_changed(enabled: bool) -> void:
	if enabled:
		_notify("VClip enabled", "Space / Ctrl · Ascend / descend")
	else:
		_notify("VClip disabled")


func _remove_all_players() -> void:
	for player in players_root.get_children():
		players_root.remove_child(player)
		player.queue_free()


# ---------------------------------------------------------------------------
# World
# ---------------------------------------------------------------------------

func _build_world() -> void:
	# Sky + ambient light
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	env.sky = sky
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	# Sun
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, -30.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)

	# Ground: a big flat slab you can stand on
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	add_child(ground)

	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(GROUND_SIZE, 1.0, GROUND_SIZE)
	shape.shape = box
	shape.position.y = -0.5 # top of the box sits at y = 0
	ground.add_child(shape)

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(GROUND_SIZE, GROUND_SIZE)
	floor_mesh.mesh = plane
	var shader := Shader.new()
	shader.code = CHECKER_SHADER
	var floor_material := ShaderMaterial.new()
	floor_material.shader = shader
	floor_mesh.material_override = floor_material
	ground.add_child(floor_mesh)

	_build_spawn_box()


# A white box sitting on the floor in the middle of the world. Players start on top of it.
func _build_spawn_box() -> void:
	var box_body := StaticBody3D.new()
	box_body.name = "SpawnBox"
	box_body.position = Vector3(0.0, SPAWN_BOX_SIZE.y / 2.0, 0.0) # bottom rests on the floor
	add_child(box_body)

	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = SPAWN_BOX_SIZE
	shape.shape = box_shape
	box_body.add_child(shape)

	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = SPAWN_BOX_SIZE
	mesh.mesh = box_mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.95, 0.95, 0.95) # white
	mesh.material_override = material
	box_body.add_child(mesh)


# ---------------------------------------------------------------------------
# UI (menu + in-game overlay), built in code so there are no extra scene files
# ---------------------------------------------------------------------------

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	menu = Control.new()
	menu.theme = InterfaceTheme
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(menu)

	var background := ColorRect.new()
	background.color = Color("#14161a")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu.add_child(background)

	lobby_content = CenterContainer.new()
	lobby_content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu.add_child(lobby_content)

	var layout := HBoxContainer.new()
	layout.add_theme_constant_override("separation", 68)
	lobby_content.add_child(layout)
	_build_lobby_identity(layout)
	_build_lobby_actions(layout)
	_build_notification(layer)
	_build_crosshair(layer)

	fps_label = Label.new()
	fps_label.theme = InterfaceTheme
	fps_label.anchor_left = 1.0
	fps_label.anchor_right = 1.0
	fps_label.offset_left = -150.0
	fps_label.offset_right = -24.0
	fps_label.offset_top = 24.0
	fps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	fps_label.add_theme_color_override("font_outline_color", Color.BLACK)
	fps_label.add_theme_constant_override("outline_size", 6)
	fps_label.visible = false
	layer.add_child(fps_label)


func _build_lobby_identity(layout: HBoxContainer) -> void:
	var identity := VBoxContainer.new()
	identity.custom_minimum_size.x = 548
	identity.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	identity.add_theme_constant_override("separation", 14)
	layout.add_child(identity)

	var version := Label.new()
	version.text = "VERSION %s" % _game_version()
	version.theme_type_variation = &"KeyLabel"
	version.add_theme_font_size_override("font_size", 14)
	identity.add_child(version)

	var title := Label.new()
	title.text = "Multiplayer\nPrototype"
	title.theme_type_variation = &"TechnicalLabel"
	title.add_theme_font_size_override("font_size", 66)
	title.add_theme_constant_override("line_spacing", -13)
	identity.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "A two-player sandbox."
	subtitle.theme_type_variation = &"MutedLabel"
	subtitle.add_theme_font_size_override("font_size", 21)
	identity.add_child(subtitle)

	var map := ColorRect.new()
	map.custom_minimum_size.y = 228
	map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var map_material := ShaderMaterial.new()
	map_material.shader = LobbyMapShader
	map.material = map_material
	identity.add_child(map)


func _build_lobby_actions(layout: HBoxContainer) -> void:
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 444
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	layout.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 13)
	panel.add_child(box)

	var heading := Label.new()
	heading.text = "Multiplayer session"
	heading.theme_type_variation = &"TechnicalLabel"
	heading.add_theme_font_size_override("font_size", 26)
	box.add_child(heading)

	host_button = Button.new()
	host_button.text = "Host game"
	host_button.theme_type_variation = &"AccentButton"
	host_button.custom_minimum_size.y = 50
	host_button.pressed.connect(_host)
	box.add_child(host_button)

	box.add_child(HSeparator.new())

	var code_label := Label.new()
	code_label.text = "Room code"
	box.add_child(code_label)

	var code_row := HBoxContainer.new()
	box.add_child(code_row)
	code_input = LineEdit.new()
	code_input.accessibility_name = code_label.text
	code_input.placeholder_text = "e.g. K7QM2X"
	code_input.max_length = OnlineScript.ROOM_CODE_LENGTH
	code_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	code_input.text_submitted.connect(func(_text: String) -> void: _join_with_code())
	code_row.add_child(code_input)

	join_code_button = Button.new()
	join_code_button.text = "Join with code"
	join_code_button.custom_minimum_size = Vector2(144, 42)
	join_code_button.pressed.connect(_join_with_code)
	code_row.add_child(join_code_button)

	var ip_label := Label.new()
	ip_label.text = "IP address"
	box.add_child(ip_label)

	var ip_row := HBoxContainer.new()
	box.add_child(ip_row)
	ip_input = LineEdit.new()
	ip_input.accessibility_name = ip_label.text
	ip_input.text = "127.0.0.1"
	ip_input.placeholder_text = "e.g. 192.168.1.20"
	ip_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ip_input.text_submitted.connect(func(_text: String) -> void: _join())
	ip_row.add_child(ip_input)

	join_button = Button.new()
	join_button.text = "Join by IP"
	join_button.custom_minimum_size = Vector2(144, 42)
	join_button.pressed.connect(_join)
	ip_row.add_child(join_button)

	var ip_hint := Label.new()
	ip_hint.text = "For same Wi-Fi or port-forwarded games."
	ip_hint.theme_type_variation = &"MutedLabel"
	box.add_child(ip_hint)

	status_label = Label.new()
	status_label.theme_type_variation = &"AccentLabel"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.hide()
	box.add_child(status_label)

	box.add_child(HSeparator.new())

	var bottom_row := HBoxContainer.new()
	box.add_child(bottom_row)

	settings_button = Button.new()
	settings_button.text = "Settings"
	settings_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_button.pressed.connect(_on_main_menu_settings_pressed)
	bottom_row.add_child(settings_button)

	var quit_button := Button.new()
	quit_button.text = "Quit"
	quit_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	quit_button.pressed.connect(func() -> void: get_tree().quit())
	bottom_row.add_child(quit_button)


func _build_notification(layer: CanvasLayer) -> void:
	notification = PanelContainer.new()
	notification.theme = InterfaceTheme
	notification.theme_type_variation = &"OverlayPanel"
	notification.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notification.custom_minimum_size.x = 280
	notification.hide()
	layer.add_child(notification)

	notification_label = Label.new()
	notification_label.theme_type_variation = &"AccentLabel"
	notification.add_child(notification_label)


# Small "+" in the middle of the screen, so you can see what you'll grab.
func _build_crosshair(layer: CanvasLayer) -> void:
	crosshair = Label.new()
	crosshair.text = "+"
	crosshair.add_theme_font_size_override("font_size", 22)
	crosshair.add_theme_color_override("font_outline_color", Color.BLACK)
	crosshair.add_theme_constant_override("outline_size", 5)
	crosshair.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	crosshair.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	crosshair.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crosshair.visible = false
	layer.add_child(crosshair)


func _notify(title: String, detail := "") -> void:
	_clear_notification()
	notification_label.text = title if detail.is_empty() else "%s\n%s" % [title, detail]
	notification.reset_size()
	var offscreen := Vector2(-notification.get_combined_minimum_size().x - 12, 24)
	notification.position = offscreen
	notification.show()

	notification_tween = create_tween().set_trans(Tween.TRANS_CUBIC)
	notification_tween.tween_property(notification, "position:x", 24.0, 0.24).set_ease(Tween.EASE_OUT)
	notification_tween.tween_interval(4.0)
	notification_tween.tween_property(notification, "position:x", offscreen.x, 0.2).set_ease(Tween.EASE_IN)
	notification_tween.tween_callback(notification.hide)


func _clear_notification() -> void:
	if notification_tween:
		notification_tween.kill()
	notification.hide()


func _on_main_menu_settings_pressed() -> void:
	lobby_content.hide()
	pause_menu.open_settings(true)


func _show_lobby_actions() -> void:
	lobby_content.show()
	settings_button.grab_focus()


func _enter_game(title: String, details := "") -> void:
	pause_menu.match_connection.text = title if details.is_empty() else "%s\n%s" % [title, details]
	menu.hide()
	pause_menu.close_all()
	pause_menu.in_game = true
	spawn_menu.in_game = true
	get_viewport().gui_release_focus()
	_set_status("")
	_update_player_count()
	_notify(title, "Esc → Match Info")


func _update_player_count() -> void:
	pause_menu.match_players.text = "%d / %d players" % [players_root.get_child_count(), MAX_CLIENTS + 1]


func _set_status(text: String) -> void:
	status_label.text = text
	status_label.visible = not text.is_empty()


func _set_buttons_disabled(disabled: bool) -> void:
	host_button.disabled = disabled
	join_button.disabled = disabled
	join_code_button.disabled = disabled
	code_input.editable = not disabled
	ip_input.editable = not disabled


# The game's version number (version.txt; updates replace this file too).
func _game_version() -> String:
	var file := FileAccess.open("res://version.txt", FileAccess.READ)
	return file.get_as_text().strip_edges() if file else "?"


# Finds this computer's address on the local network (what a friend on the
# same Wi-Fi would type in). Over the internet you'd use your public IP instead.
func _local_ip() -> String:
	var fallback := ""
	for address in IP.get_local_addresses():
		if address.count(".") != 3 or address.begins_with("127.") or address.begins_with("169.254."):
			continue # skip IPv6, loopback and "no network" addresses
		if address.begins_with("192.168."):
			return address
		if fallback.is_empty():
			fallback = address
	return fallback if not fallback.is_empty() else "(couldn't find it - check your network settings)"


# Developer test (run with  -- --host --test-props): spawns one of everything,
# lets physics run, then prints where things ended up and quits.
func _run_props_test() -> void:
	while not pause_menu.in_game:
		await get_tree().process_frame
	props.request_spawn("ragdoll", Transform3D(Basis(), Vector3(0, 2.0, -6)))
	props.request_spawn("crate", Transform3D(Basis(), Vector3(2, 3.0, -6)))
	props.request_spawn("ball", Transform3D(Basis(), Vector3(-2, 4.0, -6)))
	await get_tree().create_timer(4.0).timeout
	for prop in props.get_children():
		var positions := []
		for body in prop.get_meta("bodies"):
			positions.append("%s(%.2f, %.2f, %.2f)" % [body.name, body.global_position.x, body.global_position.y, body.global_position.z])
		print("PROPS TEST ", prop.name, " ", prop.get_meta("kind"), ": ", ", ".join(positions))
	# Grab the ragdoll's head and lift it 2 m above the box for 2 seconds
	props.update_grab("prop_1", 2, Vector3.ZERO, Vector3(0, 5.0, -6))
	for i in 120:
		props.update_grab("prop_1", 2, Vector3.ZERO, Vector3(0, 5.0, -6))
		await get_tree().physics_frame
	var head: Node3D = props.get_node("prop_1").get_meta("bodies")[2]
	var lowest := 99.0
	var highest := -99.0
	var feet: Node3D = props.get_node("prop_1").get_meta("bodies")[6]
	for i in 240: # four more seconds: does it settle and hold steady?
		props.update_grab("prop_1", 2, Vector3.ZERO, Vector3(0, 5.0, -6))
		await get_tree().physics_frame
		if i % 30 == 0:
			print("PROPS TEST t=%.1fs head y %.2f, left foot y %.2f" % [2.0 + i / 60.0, head.global_position.y, feet.global_position.y])
		if i >= 180:
			lowest = minf(lowest, head.global_position.y)
			highest = maxf(highest, head.global_position.y)
	print("PROPS TEST grabbed head at (%.2f, %.2f, %.2f), wanted (0, 5, -6); height range over last second %.2f..%.2f" % [head.global_position.x, head.global_position.y, head.global_position.z, lowest, highest])
	print("PROPS TEST dangling left foot at height %.2f" % feet.global_position.y)
	for prop in props.get_children():
		var b: Node3D = prop.get_meta("bodies")[0]
		print("PROPS TEST final ", prop.name, " ", prop.get_meta("kind"), " first part at (%.2f, %.2f, %.2f)" % [b.global_position.x, b.global_position.y, b.global_position.z])
	var me = players_root.get_node_or_null("1")
	if me:
		print("PROPS TEST player animation: ", me.anim_player.current_animation if me.anim_player else "NO ANIMATION PLAYER")
		if me.anim_player:
			print("PROPS TEST animations available: ", me.anim_player.get_animation_list(), " libraries: ", me.anim_player.get_animation_library_list())
	get_tree().quit()


# Developer test for the joining side (run with  -- --join 127.0.0.1 --test-client):
# checks that spawned things show up, and that grabbing works from a guest.
func _run_client_test() -> void:
	while not pause_menu.in_game:
		await get_tree().process_frame
	await get_tree().create_timer(2.0).timeout
	print("CLIENT TEST sees ", props.get_child_count(), " props: ", props.get_children().map(func(p): return "%s=%s" % [p.name, p.get_meta("kind")]))
	for i in 120: # hold the ball 3 m up for 2 seconds
		props.update_grab("prop_3", 0, Vector3.ZERO, Vector3(-2, 3.0, -6))
		await get_tree().physics_frame
	for prop in props.get_children():
		var b: Node3D = prop.get_meta("bodies")[0]
		print("CLIENT TEST copy of ", prop.name, " first part at (%.2f, %.2f, %.2f)" % [b.global_position.x, b.global_position.y, b.global_position.z])
	var host_player = players_root.get_node_or_null("1")
	if host_player:
		print("CLIENT TEST host player animation as seen here: ", host_player.anim_player.current_animation)
	get_tree().quit()
