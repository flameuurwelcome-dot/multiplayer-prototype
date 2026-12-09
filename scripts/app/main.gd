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
const ENET_CLIENT_CAPACITY := 4095
const FPS_REPORT_PATH := "user://focus-performance.txt"

const Sfx := preload("res://scripts/audio/sfx.gd")
const PlayerScene := preload("res://scenes/player/player.tscn")
const SettingsScript := preload("res://scripts/ui/settings.gd")
const PauseMenuScene := preload("res://scenes/ui/pause_menu.tscn")
const OnlineScript := preload("res://scripts/network/online.gd")
const PropsScript := preload("res://scripts/props/props.gd")
const SpawnMenuScene := preload("res://scenes/ui/spawn_menu.tscn")
const ObjMenuScene := preload("res://scenes/ui/obj_import_menu.tscn")
const ObjMenu := preload("res://scripts/ui/obj_import_menu.gd")
const AvatarMenuScene := preload("res://scenes/ui/avatar_import_menu.tscn")
const AvatarMenu := preload("res://scripts/ui/avatar_import_menu.gd")
const RangeTerrain := preload("res://scripts/world/range/range_terrain.gd")
const Guns := preload("res://scripts/items/guns.gd")
const MAP_SCENES := {
	"studio": "res://scenes/maps/studio.tscn",
	"market": "res://scenes/maps/market_world.scn",
	"garage": "res://scenes/maps/garage_compiled.scn",
	"range": "res://scenes/maps/range.scn",
	"flat": "res://scenes/maps/flat.tscn",
	"mega": "res://scenes/maps/mega.tscn",
}
const StudioWorld := preload("res://scripts/world/studio/studio.gd")
const GarageWorld := preload("res://scripts/world/garage.gd")
const PositionalShadows := preload("res://scripts/world/positional_shadows.gd")
const StaticShadowBake := preload("res://scripts/world/static_shadow_bake.gd")
const StudioMenu := preload("res://scripts/ui/studio_menu.gd")
const MenuMotion := preload("res://scripts/ui/menu_motion.gd")
const SessionRules := preload("res://scripts/network/session_rules.gd")
const HostSetup := preload("res://scripts/ui/host_setup.gd")
const SandboxConsoleScene := preload("res://scenes/ui/sandbox_console.tscn")
const SandboxConsole := preload("res://scripts/ui/sandbox_console.gd")
const PhotoModeScene := preload("res://scenes/ui/photo_mode.tscn")
const PhotoMode := preload("res://scripts/ui/photo_mode.gd")
const CombatScene := preload("res://scenes/ui/combat.tscn")
const Combat := preload("res://scripts/items/combat.gd")
const ToolItems := preload("res://scripts/items/items.gd")
const AtmosphereScript := preload("res://scripts/world/atmosphere.gd")
const Car := preload("res://scripts/vehicles/cars/car.gd")
const InterfaceTheme := preload("res://assets/ui/dark_theme.tres")

@onready var players_root: Node3D = $Players
var world: Node3D
var atmosphere: AtmosphereScript
var session_rules := SessionRules.DEFAULTS.duplicate()
var _host_draft := SessionRules.DEFAULTS.duplicate()
var _world_map := ""
var _player_numbers := {} # peer ID -> the number the Esc menu and the console's "tp" know them by (the host is 1)
var _next_player_number := 1
var _loaded_maps: Dictionary[String, PackedScene] = {}
var _gameplay_prepared := false
var _map_tasks: Array[Thread] = []
var _setup_offline := false
var _offline_session := false
var _clock_sync_left := 12.0
var game_version: String
var settings # shared by the players and the pause menu (see settings.gd)
var online # room codes + NAT traversal (see online.gd)
var props # physics props: crates, balls, ragdolls (see props.gd)
var combat: Combat
var spawn_menu # the Q menu (see spawn_menu.gd)
var obj_menu: ObjMenu
var avatar_menu: AvatarMenu
var _avatar_from_settings := false
var obj_spawn := Transform3D.IDENTITY
@onready var download_stack: VBoxContainer = $DownloadOverlay/Stack
var download_rows := {}

# UI
@onready var menu: Control = $HUD/Lobby
@onready var lobby_content: Control = $HUD/Lobby/Content
@onready var map_select: OptionButton = $HUD/Lobby/Content/Actions/Map
@onready var host_setup: HostSetup = $HUD/Lobby/HostSetup
var sandbox_console: SandboxConsole
@onready var studio_menu: StudioMenu = $HUD/Lobby/StudioMenu
var photo_mode: PhotoMode
@onready var hud_layer: CanvasLayer = $HUD
@onready var settings_button: Button = $HUD/Lobby/Content/Actions/BottomRow/Settings
@onready var host_button: Button = $HUD/Lobby/Content/Actions/Host
@onready var offline_button: Button = $HUD/Lobby/Content/Actions/Offline
@onready var join_button: Button = $HUD/Lobby/Content/Actions/JoinRow/Join
@onready var join_input: LineEdit = $HUD/Lobby/Content/Actions/JoinRow/Address # a room code or an IP address
@onready var status_label: Label = $HUD/Lobby/Content/Actions/Status
@onready var notifications: VBoxContainer = $HUD/Notifications
@onready var fps_label: Label = $HUD/FPS
@onready var crosshair: Label = $HUD/Crosshair
@onready var loading := $LoadingScreen
var pause_menu # the Esc menu (see pause_menu.gd)
var _fps_test_running := false
var _fps_mouse_motion_events := 0


func _enter_tree() -> void:
	# Set this before the authored title-stage children enter the rendering world.
	get_tree().physics_interpolation = true


func _exit_tree() -> void:
	for task in _map_tasks:
		task.wait_to_finish()
	_map_tasks.clear()


func _ready() -> void:
	get_window().content_scale_size = Vector2i(1280, 720)
	get_window().content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	get_window().content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	# Nothing here is clicked on with the mouse cursor, so skip the engine's ray cast for it.
	get_viewport().physics_object_picking = false

	settings = SettingsScript.new()
	settings.load_from_disk()
	settings.apply_display()

	online = OnlineScript.new()
	add_child(online)

	_connect_lobby_actions()
	settings.apply_graphics(get_viewport())
	_show_lobby_actions()

	pause_menu = PauseMenuScene.instantiate()
	pause_menu.settings = settings
	pause_menu.leave_requested.connect(_on_leave_requested)
	pause_menu.respawn_requested.connect(_on_respawn_requested)
	pause_menu.photo_requested.connect(_on_photo_requested)
	pause_menu.pose_selected.connect(_on_pose_selected)
	pause_menu.avatar_requested.connect(_open_avatar_menu)
	pause_menu.lobby_settings_closed.connect(func() -> void:
		_show_lobby_actions()
		settings_button.grab_focus()
	)
	add_child(pause_menu)
	pause_menu.backdrop.visibility_changed.connect(_sync_hud)

	props = PropsScript.new()
	props.name = "Props" # same name on every computer, so network messages find it
	props.process_physics_priority = -1 # Update replicated chairs before their riders follow them.
	add_child(props)
	combat = CombatScene.instantiate()
	combat.name = "Combat"
	combat.players = players_root
	combat.props = props
	props.combat = combat
	add_child(combat)
	photo_mode = PhotoModeScene.instantiate()
	photo_mode.closed.connect(func() -> void:
		_sync_hud()
		pause_menu.open_pause()
	)
	add_child(photo_mode)

	spawn_menu = SpawnMenuScene.instantiate()
	spawn_menu.settings = settings
	spawn_menu.spawn_requested.connect(_on_spawn_requested)
	spawn_menu.clear_requested.connect(_on_clear_requested)
	spawn_menu.import_requested.connect(_open_obj_import)
	add_child(spawn_menu)
	spawn_menu.visibility_changed.connect(_sync_hud)
	spawn_menu.cached_model_requested.connect(_on_cached_model_requested)
	props.model_cached.connect(spawn_menu.add_cached_model)
	props.model_cache_cleared.connect(spawn_menu.clear_cached_models)

	obj_menu = ObjMenuScene.instantiate()
	obj_menu.settings = settings
	obj_menu.import_requested.connect(func(data: PackedByteArray, options: Dictionary) -> void:
		props.request_import(data, options, obj_spawn)
	)
	props.model_import_result.connect(obj_menu.finish)
	props.model_download.connect(_show_model_download)
	add_child(obj_menu)
	avatar_menu = AvatarMenuScene.instantiate()
	avatar_menu.props = props
	avatar_menu.closed.connect(_close_avatar_menu)
	avatar_menu.saved_model_changed.connect(_sync_studio_avatar)
	props.avatar_import_result.connect(avatar_menu.finish)
	props.avatar_changed.connect(_on_avatar_changed)
	add_child(avatar_menu)
	_sync_studio_avatar.call_deferred()

	sandbox_console = SandboxConsoleScene.instantiate()
	sandbox_console.settings = settings
	sandbox_console.action_requested.connect(_run_sandbox_command)
	add_child(sandbox_console)

	game_version = FileAccess.get_file_as_string("res://version.txt").strip_edges()
	$HUD/Lobby/Content/Actions/BottomRow/Version.text = "v" + game_version
	var scene_multiplayer := multiplayer as SceneMultiplayer
	scene_multiplayer.auth_callback = _check_peer_version
	scene_multiplayer.auth_timeout = 30.0 # a guest builds the map before it answers: the Mega Map takes seconds
	scene_multiplayer.peer_authenticating.connect(_send_session_auth)
	scene_multiplayer.peer_authentication_failed.connect(_on_peer_version_failed)

	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)

	_handle_launch_args()


func _process(delta: float) -> void:
	if pause_menu.in_game and multiplayer.is_server() and atmosphere.cycling and not multiplayer.get_peers().is_empty():
		_clock_sync_left -= delta
		if _clock_sync_left <= 0.0:
			_clock_sync_left = 12.0
			_apply_clock.rpc(atmosphere.hour, true)
	crosshair.visible = pause_menu.in_game and not combat.is_local_downed() and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and not settings.aiming
	fps_label.visible = settings.show_fps
	if settings.show_fps:
		fps_label.text = "%d FPS" % Engine.get_frames_per_second()


func _input(event: InputEvent) -> void:
	if _fps_test_running and event is InputEventMouseMotion:
		_fps_mouse_motion_events += 1
	var key := event as InputEventKey
	if not key or not key.pressed or key.echo or not pause_menu or not pause_menu.in_game:
		return
	match key.keycode:
		KEY_F1:
			settings.hud_hidden = not settings.hud_hidden
			if settings.hud_hidden and pause_menu.poses_root.visible:
				pause_menu.close_poses()
			_sync_hud()
		KEY_F2:
			if pause_menu.poses_root.visible:
				pause_menu.close_poses()
			elif not settings.spawn_menu_open and (not settings.menu_open or photo_mode.active):
				var player = players_root.get_node_or_null(str(multiplayer.get_unique_id()))
				if player and player.motion and player.health > 0 and player.seated_prop.is_empty():
					pause_menu.open_poses(player.motion.static_pose)
		_:
			return
	get_viewport().set_input_as_handled()


# Lets a shortcut start the game already hosting or joining (used by "Test multiplayer.bat"):
#   Godot.exe --path <project folder> -- --host
#   Godot.exe --path <project folder> -- --join 127.0.0.1
# "--map mega" picks the map that --host and the offline tests start on, and "--at city" has the
# frame-rate test stand at one of the map's places.
func _handle_launch_args() -> void:
	var args := OS.get_cmdline_user_args()
	var map_index := args.find("--map")
	if map_index != -1 and map_index + 1 < args.size() and SessionRules.MAPS.has(args[map_index + 1]):
		_host_draft.map = args[map_index + 1]
		session_rules.map = args[map_index + 1]
	if "--host" in args:
		_host.call_deferred()
	if "--test-props" in args:
		_run_props_test.call_deferred()
	if "--test-client" in args:
		_run_client_test.call_deferred()
	if "--test-items" in args:
		_run_items_test.call_deferred()
	if "--protogen" in args:
		settings.protogen = true # for testing the look over the network (not saved)
	if "--test-bomb" in args:
		_run_bomb_test.call_deferred()
	if "--test-fps" in args:
		_run_fps_test.call_deferred()
	if "--test-world" in args:
		_run_world_test.call_deferred()
	if "--test-ui" in args:
		_run_ui_test.call_deferred()
	if "--test-guns" in args:
		_run_guns_test.call_deferred()
	var join_index := args.find("--join")
	if join_index != -1:
		_join.call_deferred(args[join_index + 1] if join_index + 1 < args.size() else "127.0.0.1")


# ---------------------------------------------------------------------------
# Hosting and joining
# ---------------------------------------------------------------------------

func _host(rules := {}, offline := false) -> void:
	if rules.is_empty():
		rules = _host_draft
	_begin_loading("Play offline" if offline else "Host a game")
	var prepared: Dictionary = await _prepare_map(rules)
	if prepared.is_empty():
		_loading_failed("Couldn’t load %s." % SessionRules.MAPS[rules.map])
		return
	await _prepare_gameplay()
	loading.stage("Preparing the map to render…", -1.0, "Building the scene and compiling map shaders")
	await get_tree().process_frame
	_apply_session(rules, prepared)
	_offline_session = offline
	_spawn_player(1) # the host is always ID 1
	if not "--test-props" in OS.get_cmdline_user_args():
		props.spawn_court_balls()
		if session_rules.starter_props:
			props.spawn_starting_props(world.get_node("StarterProps").position)
	_enter_game("Playing offline" if offline else "Hosting", "" if offline else "Finding a public address…")
	if not offline:
		_start_room(world)


func _start_room(match_world: Node3D) -> void:
	await get_tree().process_frame
	if not is_instance_valid(match_world) or world != match_world:
		return
	# STUN temporarily needs the game port to discover the router's exact UDP mapping.
	var public_address: Dictionary = await online.find_public_address(PORT)
	if not is_instance_valid(match_world) or world != match_world:
		return
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(PORT, ENET_CLIENT_CAPACITY)
	if err != OK:
		_offline_session = true
		_update_player_count()
		pause_menu.match_connection.text = "Playing offline\nCouldn’t open UDP port %d." % PORT
		_notify("Multiplayer unavailable", "You can keep playing offline.")
		return
	multiplayer.multiplayer_peer = peer
	pause_menu.match_connection.text = "Getting a room code…\nSame Wi-Fi IP: %s" % _local_ip()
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
	_notify(title, "Press Esc to see it again")



# The one Join box takes either a room code (6 letters/numbers) or an IP address.
func _on_join_pressed() -> void:
	if join_button.disabled:
		return
	var text := join_input.text.strip_edges()
	if text.is_empty():
		_set_status("Type the room code your friend sees in their Esc menu.")
	elif text.length() == OnlineScript.ROOM_CODE_LENGTH and not "." in text and not ":" in text:
		_join_with_code(text.to_upper())
	else:
		_join(text)


func _join_with_code(code: String) -> void:
	_begin_loading("Join a game")
	await _prepare_gameplay()
	loading.stage("Looking for room %s…" % code)
	var error: String = await online.join_room(code)
	if not error.is_empty():
		_unload_world()
		_loading_failed(error)
	# On success, _on_connected_to_server() has already put us in the game.


func _join(address: String) -> void:
	_begin_loading("Join a game")
	await _prepare_gameplay()
	loading.stage("Connecting…", -1.0, address)
	var ip := address
	if not ip.is_valid_ip_address():
		ip = await OnlineScript.resolve_address(get_tree(), address, IP.TYPE_ANY)
	if ip.is_empty():
		_loading_failed("Couldn’t look up %s." % address)
		return
	online.compatibility_error = ""
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, PORT)
	if err != OK:
		_loading_failed("Couldn't start connecting (error %d)." % err)
		return
	multiplayer.multiplayer_peer = peer


func _leave_game(message: String) -> void:
	photo_mode.close_to_game()
	if world is StudioWorld:
		world.console.close()
	combat.reset()
	avatar_menu.session_ended()
	sandbox_console.in_game = false
	sandbox_console.reset()
	obj_menu.close(false)
	for row in download_stack.get_children():
		row.hide()
		row.queue_free()
	download_rows.clear()
	props.clear_local()
	spawn_menu.in_game = false
	online.close()
	_offline_session = false
	loading.hide()
	studio_menu.show()
	pause_menu.in_game = false
	pause_menu.close_all()
	settings.hud_hidden = false
	_sync_hud()
	_remove_all_players()
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_clear_notifications()
	_unload_world()
	menu.show()
	session_rules = SessionRules.DEFAULTS.duplicate()
	props.session_rules = session_rules
	_show_lobby_actions()
	_set_buttons_disabled(false)
	_set_status(message)
	host_button.grab_focus()


# ---------------------------------------------------------------------------
# Network events
# ---------------------------------------------------------------------------

func _send_session_auth(id: int) -> void:
	# A computer building a big map answers nothing for some seconds: wait longer than
	# ENet's usual five before taking it for gone.
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet and enet.get_peer(id):
		enet.get_peer(id).set_timeout(0, 20000, 40000)
	var payload := game_version
	if multiplayer.is_server():
		var rules := session_rules.duplicate()
		rules.hour = atmosphere.hour
		if "map_seed" in world:
			rules.seed = world.map_seed
		# The newcomer's number goes along, so that it knows where to stand before it is in.
		if not _player_numbers.has(id):
			_player_numbers[id] = _next_player_number # in the order they joined
			_next_player_number += 1
		payload += "\n" + JSON.stringify(rules) + "\n" + str(_player_numbers[id])
	(multiplayer as SceneMultiplayer).send_auth(id, payload.to_utf8_buffer())


func _check_peer_version(id: int, data: PackedByteArray) -> void:
	var scene_multiplayer := multiplayer as SceneMultiplayer
	var payload := data.get_string_from_utf8() if data.size() <= 1024 else ""
	var other_version := payload.get_slice("\n", 0)
	if other_version == game_version:
		if multiplayer.is_server() and payload == game_version:
			scene_multiplayer.complete_auth(id)
			return
		if not multiplayer.is_server() and id == 1:
			var rules := SessionRules.validate(JSON.parse_string(payload.get_slice("\n", 1)))
			if not rules.is_empty():
				var peer := multiplayer.multiplayer_peer
				var prepared: Dictionary = await _prepare_map(rules)
				if multiplayer.multiplayer_peer != peer or not scene_multiplayer.get_authenticating_peers().has(id):
					return
				if prepared.is_empty():
					online.compatibility_error = "Couldn’t load %s." % SessionRules.MAPS[rules.map]
					scene_multiplayer.disconnect_peer(id)
					return
				loading.stage("Preparing the map to render…", -1.0, "Building the scene and compiling map shaders")
				await get_tree().process_frame
				if multiplayer.multiplayer_peer != peer or not scene_multiplayer.get_authenticating_peers().has(id):
					return
				_apply_session(rules, prepared)
				_player_numbers[multiplayer.get_unique_id()] = maxi(payload.get_slice("\n", 2).to_int(), 2)
				scene_multiplayer.complete_auth(id)
				return
	if not multiplayer.is_server() and other_version.is_valid_int() and other_version != game_version:
		online.compatibility_error = "Host is on version %s. You’re on version %s. Restart both games to update." % [other_version, game_version]
	scene_multiplayer.disconnect_peer(id)


func _apply_session(rules: Dictionary, prepared := {}) -> void:
	session_rules = rules.duplicate()
	props.session_rules = session_rules
	_set_world(rules.map, int(rules.get("seed", 0)), prepared)
	atmosphere.configure(rules.hour, rules.cycle)
	_clock_sync_left = 12.0


@rpc("authority", "call_remote", "reliable")
func _apply_clock(hour: float, advance: bool) -> void:
	session_rules.hour = hour
	session_rules.cycle = advance
	atmosphere.configure(hour, advance)


func _on_peer_version_failed(id: int) -> void:
	if multiplayer.is_server():
		if _player_numbers.get(id, 0) == _next_player_number - 1:
			_next_player_number -= 1 # never got in: the next one to join gets this number
		_player_numbers.erase(id)
		_notify("A player couldn’t join", "Restart both games to use the same version.")
		return
	if online.compatibility_error.is_empty():
		online.compatibility_error = "Couldn’t verify the host’s version. Restart both games to update."
	if not online.is_joining:
		_on_connection_failed.call_deferred()


# Runs on everyone whenever someone new is connected to us
# (on the joining player it also runs once for the host, ID 1).
func _on_peer_connected(id: int) -> void:
	_spawn_player(id)
	if multiplayer.is_server():
		_apply_player_numbers.rpc(_player_numbers)
		props.send_everything_to(id) # show the newcomer what's already been spawned
		combat.send_state_to(id)
		if world is StudioWorld:
			world.lighting.send_to(id)
	if pause_menu.in_game:
		_notify("A player joined")


func _on_peer_disconnected(id: int) -> void:
	combat.player_removed(id)
	if multiplayer.is_server():
		_player_numbers.erase(id) # the others keep their numbers, and this one is not given out again
		_apply_player_numbers.rpc(_player_numbers)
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
	_unload_world()
	var error: String = online.compatibility_error
	_loading_failed(error if not error.is_empty() else "Couldn't connect. Check the IP address and that the host has clicked Host.")


# Joining player only: the host closed the game or left.
func _on_server_disconnected() -> void:
	_leave_game("The host left the game.")


# "Leave game" in the pause menu.
func _on_leave_requested() -> void:
	_leave_game("You left the game.")


func _on_respawn_requested() -> void:
	var player = players_root.get_node_or_null(str(multiplayer.get_unique_id()))
	if player:
		player.respawn()
		pause_menu.resume()


func _on_photo_requested() -> void:
	var player := players_root.get_node_or_null(str(multiplayer.get_unique_id())) as CharacterBody3D
	if not player or not pause_menu.in_game:
		return
	pause_menu.close_all()
	photo_mode.open(player, players_root)
	_sync_hud()


func _on_pose_selected(pose: StringName) -> void:
	var player = players_root.get_node_or_null(str(multiplayer.get_unique_id()))
	if player:
		player.set_static_pose(pose)


func _sync_hud() -> void:
	var visible_hud: bool = not settings.hud_hidden and not photo_mode.active
	var show_readouts: bool = visible_hud and not pause_menu.backdrop.visible and not spawn_menu.visible
	hud_layer.visible = visible_hud or not pause_menu.in_game
	combat.hud.visible = pause_menu.in_game and show_readouts and not (world is StudioWorld and world.console.is_processing())
	download_stack.get_parent().visible = visible_hud
	for player in players_root.get_children():
		player._update_name_tag_visibility()
		if player.inventory:
			player.inventory.visible = show_readouts
	if world is StudioWorld:
		world.console.set_hud_hidden(not visible_hud)
	photo_mode.set_hud_hidden(settings.hud_hidden)


func _open_avatar_menu(from_settings: bool) -> void:
	_avatar_from_settings = from_settings
	pause_menu.pause_root.hide()
	pause_menu.settings_root.hide()
	avatar_menu.open()


func _close_avatar_menu() -> void:
	if _avatar_from_settings:
		pause_menu.open_settings(not pause_menu.in_game)
	elif pause_menu.in_game:
		pause_menu.open_pause()


func _on_avatar_changed(peer_id: int, asset: Dictionary) -> void:
	var player := players_root.get_node_or_null(str(peer_id))
	if player:
		player.set_avatar(asset)


# Spawn menu: put the chosen thing where the local player is aiming.
func _on_spawn_requested(kind: String, bomb_settings := Vector2.ZERO) -> void:
	if not props.can_spawn(multiplayer.get_unique_id()):
		_notify("Only the host can spawn props")
		return
	var me = players_root.get_node_or_null(str(multiplayer.get_unique_id()))
	if me:
		var where: Transform3D = me.get_spawn_transform()
		if PropsScript.Car.is_car(kind):
			where.basis = where.basis.rotated(Vector3.UP, PI) # facing away from you, ready to drive
		elif PropsScript.Aircraft.is_plane(kind):
			# Nose away from you, and far enough off that the tail and the wings clear you.
			where.basis = where.basis.rotated(Vector3.UP, PI)
			where.origin -= where.basis.z * float(PropsScript.Aircraft.spec_of(kind).get("clear", 7.0))
		props.request_spawn(kind, where, bomb_settings)


func _on_cached_model_requested(model_id: String) -> void:
	if not props.can_spawn(multiplayer.get_unique_id()):
		_notify("Only the host can spawn props")
		return
	var me = players_root.get_node_or_null(str(multiplayer.get_unique_id()))
	if me and pause_menu.in_game:
		props.request_cached_model(model_id, me.get_spawn_transform())


func _open_obj_import(restore_mouse: int) -> void:
	if not props.can_spawn(multiplayer.get_unique_id()):
		Input.mouse_mode = restore_mouse
		_notify("Only the host can import props")
		return
	var me = players_root.get_node_or_null(str(multiplayer.get_unique_id()))
	if me and pause_menu.in_game:
		obj_spawn = me.get_spawn_transform()
		obj_menu.open(restore_mouse)


func _on_clear_requested() -> void:
	if props.can_clear(multiplayer.get_unique_id()):
		props.request_clear()
	else:
		_notify("Only the host can clear props")


# ---------------------------------------------------------------------------
# Players
# ---------------------------------------------------------------------------

func _spawn_player(id: int) -> void:
	if players_root.has_node(str(id)):
		return # already have this one
	var player = PlayerScene.instantiate()
	player.name = str(id) # same name on every computer, so network messages find it
	if multiplayer.is_server() and not _player_numbers.has(id):
		_player_numbers[id] = _next_player_number # in the order they joined
		_next_player_number += 1
	player.set_multiplayer_authority(id) # only this person controls it
	player.settings = settings
	player.props = props
	player.combat = combat
	# Everyone starts on a spot of their own: two players standing in one another lift each other
	# off the ground. The host and the first guest are 3 m either side of the marker, the next two
	# between them, and further ones in rows behind and in front. (A guest only knows its own number
	# this early; where it puts the copies of the others does not matter.)
	var slot: int = _player_numbers.get(id, 1 if id == 1 else 2) - 1
	var spot := Vector3([-3.0, 3.0, -1.0, 1.0][slot % 4], 0.0, [0.0, 1.3, -1.3][(slot / 4) % 3])
	player.position = world.get_node("PlayerSpawn").position + spot
	player.clip_follow_camera = world is GarageWorld
	player.use_baked_light_probes = world.has_node("LightmapGI")
	players_root.add_child(player)
	var appearance: Dictionary = props.avatar_for(id)
	if not appearance.is_empty():
		player.set_avatar(appearance)
	combat.player_added(id)
	if photo_mode.active:
		player.set_photo_view(true)
	_update_player_count()


# From the host: who has which number.
@rpc("authority", "call_remote", "reliable")
func _apply_player_numbers(numbers: Dictionary) -> void:
	_player_numbers = numbers
	_update_player_count()


func _remove_all_players() -> void:
	_player_numbers.clear()
	_next_player_number = 1
	for player in players_root.get_children():
		players_root.remove_child(player)
		player.queue_free()


# ---------------------------------------------------------------------------
# World
# ---------------------------------------------------------------------------

func _prepare_gameplay() -> void:
	if _gameplay_prepared or DisplayServer.get_name() == "headless":
		return
	loading.stage("Loading built-in props…", 0.0)
	await props.prepare_scenes(_loading_units.bind("prop scenes"))
	# The renderer needs to submit a draw to finish some pipeline variants.
	var view := SubViewport.new()
	var viewport := get_viewport()
	view.size = Vector2i(112, 80)
	view.own_world_3d = true
	view.msaa_3d = viewport.msaa_3d
	view.use_taa = viewport.use_taa
	view.scaling_3d_mode = viewport.scaling_3d_mode
	view.screen_space_aa = viewport.screen_space_aa
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(view)
	var camera := Camera3D.new()
	camera.position = Vector3(0.25, 0.25, 1.7)
	camera.attributes = CameraAttributesPractical.new()
	view.add_child(camera)
	camera.look_at(Vector3.ZERO)
	camera.make_current()
	if RenderingServer.get_current_rendering_method() == &"forward_plus":
		var environment := Environment.new()
		environment.ssao_enabled = settings.ambient_occlusion
		environment.ssil_enabled = settings.indirect_light
		environment.ssr_enabled = settings.reflections
		camera.environment = environment
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-40.0, 30.0, 0.0)
	light.shadow_enabled = true
	view.add_child(light)
	loading.stage("Preparing weapon shaders…", 0.0)
	await Guns.prepare_rendering(view, _loading_units.bind("weapon views"))
	loading.stage("Preparing prop shaders…", 0.0)
	camera.position = Vector3(4, 3, 5)
	camera.look_at(Vector3.ZERO)
	await props.prepare_rendering(view, _loading_units.bind("prop models"))
	view.queue_free()
	_gameplay_prepared = true


func _prepare_map(rules: Dictionary) -> Dictionary:
	var map_id: String = rules.map
	var path: String = MAP_SCENES[map_id]
	loading.stage("Loading %s…" % SessionRules.MAPS[map_id], 0.0)
	await get_tree().process_frame
	if map_id in ["range", "mega"] and not RangeTerrain.ensure_available():
		return {}
	if not _loaded_maps.has(map_id):
		if ResourceLoader.load_threaded_request(path, "PackedScene") != OK:
			return {}
		var progress := []
		while ResourceLoader.load_threaded_get_status(path, progress) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			loading.progress(progress[0], "%d%% of map resources" % floori(progress[0] * 100.0))
			await get_tree().process_frame
		if ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_LOADED:
			return {}
		_loaded_maps[map_id] = ResourceLoader.load_threaded_get(path)
	var prepared := {"map": map_id}
	if map_id == "mega":
		var mega := load("res://scripts/world/mega/mega.gd") as Script # already loaded with the map
		var seed_number := int(rules.get("seed", 0))
		loading.stage("Generating Mega Map…", -1.0, "Building terrain, roads, city blocks and forests")
		var task := Thread.new()
		if task.start(mega.prepare_seed.bind(seed_number)) != OK:
			return {}
		_map_tasks.append(task)
		while task.is_alive():
			await get_tree().process_frame
		prepared.mega = task.wait_to_finish()
		_map_tasks.erase(task)
	return prepared


func _set_world(map_id: String, map_seed := 0, prepared := {}) -> void:
	if not MAP_SCENES.has(map_id):
		map_id = "range"
	if map_id == _world_map:
		return
	if map_id in ["range", "mega"] and not RangeTerrain.ensure_available():
		push_error("Terrain3D could not be loaded for this map.")
		return
	_unload_world()
	_world_map = map_id
	if not _loaded_maps.has(map_id):
		_loaded_maps[map_id] = load(MAP_SCENES[map_id])
	world = _loaded_maps[map_id].instantiate()
	world.name = "World"
	if map_seed != 0 and "map_seed" in world:
		world.map_seed = map_seed # a guest builds the map from the host's seed
	if prepared.has("mega"):
		world.prepared = prepared.mega
	add_child(world)
	atmosphere = world.get_node("Atmosphere")
	var shadows := PositionalShadows.new()
	shadows.name = "PositionalShadows"
	world.add_child(shadows)
	if not world.has_node("DaylightBake"):
		var lighting_bake := StaticShadowBake.new()
		lighting_bake.name = "DaylightBake"
		lighting_bake.map_id = map_id
		world.add_child(lighting_bake)
	settings.apply_graphics(get_viewport())


func _unload_world() -> void:
	if not world:
		return
	Sfx.stop_one_shots()
	remove_child(world)
	world.queue_free()
	world = null
	atmosphere = null
	_world_map = ""


# ---------------------------------------------------------------------------
# Lobby actions and transient HUD messages
# ---------------------------------------------------------------------------

func _sync_studio_avatar() -> void:
	studio_menu.set_avatar(avatar_menu.saved_avatar())


func _connect_lobby_actions() -> void:
	lobby_content.visibility_changed.connect(func() -> void:
		$HUD/Lobby/TitleRail.visible = lobby_content.is_visible_in_tree()
	)
	for map_id: String in SessionRules.MAPS:
		map_select.add_item(SessionRules.MAPS[map_id])
		map_select.set_item_metadata(map_select.item_count - 1, map_id)
	map_select.item_selected.connect(func(index: int) -> void:
		_host_draft.map = map_select.get_item_metadata(index)
		_host_draft.hour = 21.5 if _host_draft.map == "market" else SessionRules.DEFAULTS.hour
	)
	host_button.pressed.connect(_open_host_setup)
	offline_button.pressed.connect(_open_host_setup.bind(true))
	join_input.text_submitted.connect(func(_text: String) -> void: _on_join_pressed())
	join_button.pressed.connect(_on_join_pressed)
	settings_button.pressed.connect(_on_main_menu_settings_pressed)
	$HUD/Lobby/Content/Actions/BottomRow/Quit.pressed.connect(func() -> void: get_tree().quit())
	host_setup.canceled.connect(_cancel_host_setup)
	host_setup.confirmed.connect(func(rules: Dictionary) -> void:
		_host_draft = rules
		_cancel_host_setup()
		_host(rules, _setup_offline)
	)


func _show_model_download(id: String, filename: String, loaded: int, total: int) -> void:
	if not download_rows.has(id):
		var row := PanelContainer.new()
		row.theme_type_variation = &"OverlayPanel"
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		download_stack.add_child(row)
		# Keep the most recent few cards visible when a newcomer receives the whole session.
		if download_stack.get_child_count() > 5:
			download_stack.get_child(download_stack.get_child_count() - 6).hide()
		var column := VBoxContainer.new()
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(column)
		var text := Label.new()
		text.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		text.theme_type_variation = &"OverlayMutedLabel"
		column.add_child(text)
		var progress := ProgressBar.new()
		progress.theme_type_variation = &"OverlayProgress"
		progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
		progress.show_percentage = false
		progress.custom_minimum_size.y = 2
		column.add_child(progress)
		download_rows[id] = [row, text, progress]
		MenuMotion.expand(row, Vector2.ONE)
	var entry: Array = download_rows[id]
	var percent := clampi(roundi(100.0 * loaded / total), 0, 100)
	var caption := "Receiving %s · %d%%" % [filename, percent]
	if entry[1].text != caption:
		entry[1].text = caption
		entry[2].value = percent
	if loaded < 0 or loaded == total:
		entry[1].text = ("Import failed · " if loaded < 0 else "Received · ") + filename
		download_rows.erase(id)
		var animation: Tween = entry[0].create_tween()
		animation.tween_interval(2.2)
		animation.tween_property(entry[0], "modulate:a", 0.0, 0.25)
		animation.tween_callback(entry[0].queue_free)


func _notify(title: String, detail := "") -> void:
	var panel := PanelContainer.new()
	panel.theme_type_variation = &"OverlayPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notifications.add_child(panel)

	var rows := VBoxContainer.new()
	rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rows.add_theme_constant_override("separation", 2)
	panel.add_child(rows)

	var label := Label.new()
	label.theme_type_variation = &"OverlayHeading"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.text = title
	rows.add_child(label)
	if not detail.is_empty():
		var secondary := Label.new()
		secondary.theme_type_variation = &"OverlayMutedLabel"
		secondary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		secondary.text = detail
		rows.add_child(secondary)

	var motion := MenuMotion.expand(panel, Vector2(1.0, 0.0))
	motion.tween_interval(4.0)
	motion.tween_property(panel, "modulate:a", 0.0, 0.25)
	motion.tween_callback(panel.queue_free)


func _clear_notifications() -> void:
	for slot in notifications.get_children():
		slot.hide()
		slot.queue_free()


func _on_main_menu_settings_pressed() -> void:
	lobby_content.hide()
	pause_menu.open_settings(true)


func _open_host_setup(offline := false) -> void:
	_setup_offline = offline
	lobby_content.hide()
	host_setup.open(_host_draft, offline)


func _cancel_host_setup() -> void:
	host_setup.hide()
	_show_lobby_actions()
	(offline_button if _setup_offline else host_button).grab_focus()


func _show_lobby_actions() -> void:
	lobby_content.show()
	MenuMotion.expand(lobby_content, Vector2(0.0, 0.5))


func _enter_game(title: String, details := "") -> void:
	pause_menu.match_connection.text = title if details.is_empty() else "%s\n%s" % [title, details]
	menu.hide()
	pause_menu.close_all()
	pause_menu.in_game = true
	spawn_menu.in_game = true
	sandbox_console.in_game = true
	_sync_hud()
	sandbox_console.cheats_enabled = multiplayer.is_server() and session_rules.cheats
	get_viewport().gui_release_focus()
	_set_status("")
	_update_player_count()
	_notify(title, "Esc opens the menu")
	avatar_menu.enter_match()
	if loading.visible:
		loading.stage("Rendering the first frame…")
		_finish_loading(world)


func _update_player_count() -> void:
	for player in players_root.get_children():
		player.set_number(_player_numbers.get(str(player.name).to_int(), 0))
	if _offline_session:
		pause_menu.match_players.text = "%s   ·   Solo" % SessionRules.MAPS[_world_map]
	else:
		var count := players_root.get_child_count()
		var players := "%d %s" % [count, "player" if count == 1 else "players"]
		pause_menu.match_players.text = "%s   ·   %s\n%s" % [SessionRules.MAPS[_world_map], players, _player_list()]


# Everyone here with their number: "1 Host (you)     2 Guest".
func _player_list() -> String:
	var entries := []
	var ids := _player_numbers.keys()
	ids.sort_custom(func(a: int, b: int) -> bool: return _player_numbers[a] < _player_numbers[b])
	for id: int in ids:
		if players_root.has_node(str(id)):
			entries.append("%d %s%s" % [_player_numbers[id], "Host" if id == 1 else "Guest", " (you)" if id == multiplayer.get_unique_id() else ""])
	# Four to a line, so that a full room does not stretch the Esc menu.
	var lines := []
	for from in range(0, entries.size(), 4):
		lines.append("     ".join(entries.slice(from, from + 4)))
	return "\n".join(lines)


# The console's "tp": to a player by number, or to one of the map's named places.
func _teleport(player: Node, argument: String) -> void:
	if player == null:
		return
	var places: Array = world.place_names() if world.has_method("place_names") else []
	var spot := Vector3.ZERO
	var facing := NAN
	if argument.is_valid_int():
		var target: Node3D = null
		for id: int in _player_numbers:
			if _player_numbers[id] == argument.to_int():
				target = players_root.get_node_or_null(str(id))
		if target == null:
			sandbox_console.write("There is no player %s. Type players to list them." % argument)
			return
		if target == player:
			sandbox_console.write("That is you.")
			return
		# Beside them, a little above the ground, facing the way they face.
		facing = target.body_pivot.rotation.y
		spot = target.global_position + Basis(Vector3.UP, facing) * Vector3(2.4, 0.0, 0.0) + Vector3.UP * 0.4
	elif places.has(argument):
		var found: Array = world.place(argument)
		spot = found[0]
		facing = found[1]
	else:
		sandbox_console.write("Use tp and a player's number%s." % ("" if places.is_empty() else ", or a place: " + ", ".join(places)))
		return
	# Not into somebody who already stands there (everyone typing "tp city" would): two players in
	# one spot lift each other off the ground. Try the spots around it instead.
	var wanted := spot
	for attempt in 13:
		var taken := false
		for other: Node3D in players_root.get_children():
			var apart := other.global_position - spot
			taken = taken or (other != player and absf(apart.y) < 3.0 and Vector2(apart.x, apart.z).length() < 1.3)
		if not taken:
			break
		spot = wanted + Vector3(1.6 + 1.5 * (attempt / 6), 0.0, 0.0).rotated(Vector3.UP, attempt * TAU / 6.0 + attempt / 6 * 0.5)
	if player.teleport(spot, facing):
		sandbox_console.close()
	else:
		sandbox_console.write("Get out of your seat first.")


func _run_sandbox_command(text: String) -> void:
	if not pause_menu.in_game:
		return
	var words := text.to_lower().split(" ", false)
	var command := words[0] if not words.is_empty() else ""
	var argument := words[1] if words.size() == 2 else ""
	var player = players_root.get_node_or_null(str(multiplayer.get_unique_id()))
	var can_cheat: bool = multiplayer.is_server() and session_rules.cheats
	match command:
		"help":
			sandbox_console.write("help, info, respawn, players, tp <number or place>, perf, perf copy")
			if can_cheat:
				sandbox_console.write("time <0–24>, cycle <on|off>, clear, give, spawn <prop>")
			return
		"info":
			sandbox_console.write("%s · %s · %d players" % [
				SessionRules.MAPS[_world_map], SessionRules.format_hour(atmosphere.hour), players_root.get_child_count()])
			return
		"respawn":
			if player:
				player.respawn()
				sandbox_console.close()
			return
		"players":
			sandbox_console.write(_player_list())
			return
		"tp":
			_teleport(player, argument)
			return
		"perf":
			if argument == "copy":
				var report := FileAccess.get_file_as_string(FPS_REPORT_PATH) if FileAccess.file_exists(FPS_REPORT_PATH) else ""
				if report.is_empty():
					sandbox_console.write("Run perf and wait for the capture to finish first.")
				else:
					DisplayServer.clipboard_set(report)
					sandbox_console.write("Performance report copied.")
			elif not argument.is_empty():
				sandbox_console.write("Use perf to record or perf copy to copy the last report.")
			elif _fps_test_running:
				sandbox_console.write("A performance capture is already running.")
			else:
				sandbox_console.close()
				_notify("Recording 30 seconds", "Hold still, then move the mouse, then Alt+Tab and back")
				_capture_fps()
			return
	if command in ["time", "cycle", "clear", "give", "spawn"] and not can_cheat:
		sandbox_console.write("That command requires host cheats.")
		return
	match command:
		"time":
			if argument.is_valid_float() and is_finite(argument.to_float()):
				_set_session_clock(fposmod(argument.to_float(), 24.0), atmosphere.cycling)
			else:
				sandbox_console.write("Use time followed by an hour, e.g. time 21.5.")
		"cycle":
			if argument in ["on", "off"]:
				_set_session_clock(atmosphere.hour, argument == "on")
			else:
				sandbox_console.write("Use cycle on or cycle off.")
		"clear":
			props.request_clear()
			sandbox_console.write("Props cleared.")
		"give":
			if player:
				for tool: String in ToolItems.LOADOUT:
					if tool != "hands":
						combat.grant_item(multiplayer.get_unique_id(), tool)
						player.inventory.add_tool(tool)
				sandbox_console.write("Tools and guns added to your hotbar.")
		"spawn":
			if not props._is_known_kind(argument):
				sandbox_console.write("Props: " + ", ".join(PropsScript.KINDS + PropsScript.Car.SPECS.keys() + [PropsScript.Aircraft.KIND] + PropsScript.Catalog.CHAIRS.keys()))
			else:
				_on_spawn_requested(argument)
		_:
			sandbox_console.write("Unknown command. Type help.")


func _set_session_clock(hour: float, advance: bool) -> void:
	session_rules.hour = hour
	session_rules.cycle = advance
	atmosphere.configure(hour, advance)
	_clock_sync_left = 12.0
	_apply_clock.rpc(hour, advance)
	sandbox_console.write("Time set to %s." % SessionRules.format_hour(hour))


func _set_status(text: String) -> void:
	status_label.text = text
	status_label.visible = not text.is_empty()


func _begin_loading(heading: String) -> void:
	_set_buttons_disabled(true)
	_set_status("")
	get_viewport().gui_release_focus()
	loading.begin(heading)
	studio_menu.hide()


func _loading_units(done: int, total: int, units: String) -> void:
	loading.progress(float(done) / maxi(total, 1), "%d / %d %s" % [done, total, units])


func _loading_failed(reason: String) -> void:
	loading.hide()
	studio_menu.show()
	_set_buttons_disabled(false)
	_set_status(reason)


func _finish_loading(match_world: Node3D) -> void:
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		if not is_instance_valid(match_world) or world != match_world:
			return
		loading.stage("Ready", 1.0)
		await RenderingServer.frame_post_draw
	if is_instance_valid(match_world) and world == match_world:
		loading.hide()


func _set_buttons_disabled(disabled: bool) -> void:
	host_button.disabled = disabled
	offline_button.disabled = disabled
	map_select.disabled = disabled
	join_button.disabled = disabled
	join_input.editable = not disabled
	settings_button.disabled = disabled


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
	props.begin_grab("prop_1", 2, Vector3.ZERO, Vector3(0, 5.0, -6))
	for i in 120:
		props.update_grab(Vector3(0, 5.0, -6))
		await get_tree().physics_frame
	var head: Node3D = props.get_node("prop_1").get_meta("bodies")[2]
	var lowest := 99.0
	var highest := -99.0
	var feet: Node3D = props.get_node("prop_1").get_meta("bodies")[6]
	for i in 240: # four more seconds: does it settle and hold steady?
		props.update_grab(Vector3(0, 5.0, -6))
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
		print("PROPS TEST player animation state: ", me.current_anim)
	get_tree().quit()


# Developer test for a guest (host with plain  -- --host , guest with
# -- --join 127.0.0.1 --test-items): checks the loadout, drops and picks up a tool, uses the Launcher,
# then gets in the host's starting car, drives it with the real keys and gets out with E.
func _run_items_test() -> void:
	while not pause_menu.in_game:
		await get_tree().process_frame
	await get_tree().create_timer(2.0).timeout
	var me = players_root.get_node(str(multiplayer.get_unique_id()))
	var find_kind := func(kind: String) -> String:
		for prop in props.get_children():
			if prop.get_meta("kind") == kind:
				return str(prop.name)
		return ""
	var count_kind := func(kind: String) -> int:
		return props.get_children().filter(func(p): return p.get_meta("kind") == kind).size()
	var press := func(key: Key, down: bool) -> void:
		var event := InputEventKey.new()
		event.physical_keycode = key
		event.keycode = key
		event.pressed = down
		Input.parse_input_event(event)
	assert(me.inventory.owned == ToolItems.LOADOUT)
	for kind: String in ToolItems.pickup_kinds():
		assert(count_kind.call(kind) == 0)
	me.inventory.select_slot(ToolItems.TOOLS.tool.slot)
	press.call(KEY_G, true)
	press.call(KEY_G, false)
	await get_tree().create_timer(0.4).timeout
	assert(not me.inventory.has_tool("tool") and me.inventory.current_tool() == "hands")
	assert(count_kind.call("pickup_tool") == 1)
	props.request_pickup(find_kind.call("pickup_tool"))
	await get_tree().create_timer(0.4).timeout
	assert(me.inventory.has_tool("tool") and count_kind.call("pickup_tool") == 0)
	me._drop_tool()
	await get_tree().create_timer(0.4).timeout
	print("ITEMS TEST verified the loadout, G drop and pickup")

	# Launcher: hold a pickup in front, then fire it.
	var target: String = find_kind.call("pickup_tool")
	var item: Node3D = props.get_node(target).get_meta("bodies")[0]
	var hold_spot := Vector3(0, 2.0, -8)
	props.begin_grab(target, 0, Vector3.ZERO, hold_spot)
	for i in 60:
		props.update_grab(hold_spot)
		await get_tree().physics_frame
	print("ITEMS TEST launcher holding item at (%.2f, %.2f, %.2f), wanted (0, 2, -8)" % [item.global_position.x, item.global_position.y, item.global_position.z])
	props.end_grab()
	props.request_push(target, Vector3(0, 2.4, -30))
	await get_tree().create_timer(0.5).timeout
	print("ITEMS TEST launched item now at (%.2f, %.2f, %.2f)" % [item.global_position.x, item.global_position.y, item.global_position.z])

	# Car: get in, drive with W, brake with Space, get out with E.
	var car: String = find_kind.call("car")
	var chassis: RigidBody3D = props.car_chassis(car)
	me.global_position = chassis.to_global(Car.SPECS.car.exit)
	me.reset_physics_interpolation()
	await get_tree().create_timer(0.25).timeout
	props.request_enter_seat(car)
	await get_tree().create_timer(0.5).timeout
	print("ITEMS TEST in car: seat=%s, collision off=%s, distance to seat %.2f, holding %s (shown: %s)" % [
			me.seated_prop, me.capsule_node.disabled, me.global_position.distance_to(chassis.to_global(Vector3(Car.SPECS.car.seat.x, Car.SPECS.car.floor, Car.SPECS.car.seat.z))),
			me._gun, is_instance_valid(me._gun_model) and me._gun_model.visible])
	var start := chassis.global_position
	press.call(KEY_W, true)
	for i in 8:
		await get_tree().create_timer(0.25).timeout
		if not is_instance_valid(chassis):
			print("ITEMS TEST the car disappeared")
			get_tree().quit()
			return
		print("ITEMS TEST driving: car at %s, speed %.2f" % [chassis.global_position, chassis.linear_velocity.length()])
	press.call(KEY_W, false)
	press.call(KEY_SPACE, true)
	await get_tree().create_timer(1.5).timeout
	press.call(KEY_SPACE, false)
	print("ITEMS TEST drove the car %.1f m (car copy here), now %.2f m/s, me still seated: %s" % [
			chassis.global_position.distance_to(start), chassis.linear_velocity.length(), me.seated_prop == car])
	press.call(KEY_E, true)
	press.call(KEY_E, false)
	await get_tree().create_timer(0.5).timeout
	print("ITEMS TEST after E: seat='%s', collision off=%s, %.2f m from the car" % [
			me.seated_prop, me.capsule_node.disabled, me.global_position.distance_to(chassis.global_position)])
	get_tree().quit()


# Tests started without --host play offline (counts as the host, ID 1), so they don't
# need port 7777 (which a copy of the game you're playing may be holding).
func _start_offline_test_game() -> void:
	if "--host" in OS.get_cmdline_user_args():
		return
	_apply_session(session_rules)
	_spawn_player(1)
	_enter_game("Testing")


func _run_fps_test() -> void:
	_start_offline_test_game()
	while not pause_menu.in_game:
		await get_tree().process_frame
	var args := OS.get_cmdline_user_args()
	var place_index := args.find("--at")
	if place_index != -1 and place_index + 1 < args.size():
		_teleport(players_root.get_node("1"), args[place_index + 1])
		await get_tree().create_timer(3.0).timeout # let what is near be filled in before measuring
	await _capture_fps()
	get_tree().quit()


func _capture_fps() -> void:
	_fps_test_running = true
	var window := get_window()
	var rid := window.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var report := PackedStringArray()
	report.append("Game %s | Godot %s | %s %s | %s / %s | %s" % [
			game_version, Engine.get_version_info()["string"], OS.get_name(), OS.get_version(),
			RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name(),
			RenderingServer.get_video_adapter_name()])
	report.append("Map %s | %s %s at %.1f Hz | VSync %d | max FPS %d | render scale %.2f" % [
			_world_map, "borderless" if window.borderless else str(window.mode), window.size,
			DisplayServer.screen_get_refresh_rate(), DisplayServer.window_get_vsync_mode(),
			Engine.max_fps, window.scaling_3d_scale])
	for second in range(1, 31):
		var frame_times := PackedFloat32Array()
		var focused := window.has_focus()
		var focus_changed := false
		var draws_before := Engine.get_frames_drawn()
		_fps_mouse_motion_events = 0
		var started := Time.get_ticks_usec()
		var last := started
		while last - started < 1000000:
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			frame_times.append((now - last) / 1000.0)
			focus_changed = focus_changed or window.has_focus() != focused
			last = now
		var duration := (last - started) / 1000000.0
		frame_times.sort()
		var p95 := frame_times[ceili(frame_times.size() * 0.95) - 1]
		report.append("%2d s | focus %s | mouse %s, %d events | %.0f FPS, %.0f draws/s | %.2f ms p95, %.2f ms worst | process %.2f ms, physics %.2f ms, render CPU %.2f ms, GPU %.2f ms | %d draw calls" % [
				second, "changed" if focus_changed else str(focused),
				"captured" if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED else "free", _fps_mouse_motion_events,
				frame_times.size() / duration, (Engine.get_frames_drawn() - draws_before) / duration,
				p95, frame_times[-1],
				Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
				RenderingServer.viewport_get_measured_render_time_cpu(rid), RenderingServer.viewport_get_measured_render_time_gpu(rid),
				Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)])
	RenderingServer.viewport_set_measure_render_time(rid, false)
	_fps_test_running = false
	var report_text := "\n".join(report) + "\n"
	print(report_text)
	var file := FileAccess.open(FPS_REPORT_PATH, FileAccess.WRITE)
	if file != null and file.store_string(report_text):
		_notify("Performance report saved", "Open the console and type perf copy")
	else:
		_notify("Couldn’t save the performance report", "The capture is in the game log")


# Developer test (run with  -- --test-bomb): a bomb lies still, gets thrown
# with the Launcher push (mustn't go off yet), then is held up high on the Gravity Gun
# (mustn't go off) and slammed into the ground (must). Prints how fast things flew.
func _run_bomb_test() -> void:
	_start_offline_test_game()
	while not pause_menu.in_game:
		await get_tree().process_frame
	var spawn := func(kind: String, at: Vector3) -> String:
		props.request_spawn(kind, Transform3D(Basis(), at))
		return str(props.get_child(props.get_child_count() - 1).name)
	var bomb: String = spawn.call("bomb", Vector3(-20, 0.05, 15))
	var second_bomb: String = spawn.call("bomb", Vector3(-20, 0.05, 21))
	var crates := [spawn.call("crate", Vector3(-17, 0.05, 15)), spawn.call("crate", Vector3(-20, 0.05, 18)), spawn.call("ragdoll", Vector3(-23, 1.0, 15))]
	await get_tree().create_timer(2.0).timeout
	print("BOMB TEST lying still for 2 s: bombs still there %s %s" % [props.has_node(bomb), props.has_node(second_bomb)])
	props.request_push(bomb, Vector3(0, 6, 0)) # a small upward toss
	await get_tree().create_timer(0.1).timeout
	print("BOMB TEST right after a Launcher push: still there %s" % props.has_node(bomb))
	await get_tree().create_timer(1.6).timeout
	print("BOMB TEST after landing from a small toss: still there %s" % props.has_node(bomb))
	if not props.has_node(bomb):
		get_tree().quit()
		return
	var body: RigidBody3D = props.get_node(bomb).get_meta("bodies")[0]
	var high := body.global_position + Vector3(0, 4, 0)
	props.begin_grab(bomb, 0, Vector3.ZERO, high)
	for i in 90: # hold it up and wave it about
		props.update_grab(high + Vector3(sin(i * 0.1) * 2.0, 0, 0))
		await get_tree().physics_frame
	print("BOMB TEST held and waved on the Gravity Gun: still there %s" % props.has_node(bomb))
	if not props.has_node(bomb):
		get_tree().quit()
		return
	print("BOMB TEST held at height %.2f" % body.global_position.y)
	var fastest := {}
	for i in 90: # slam it down
		if props.has_node(bomb):
			props.update_grab(high + Vector3(0, -10, 0))
		await get_tree().physics_frame
		for prop_name in crates:
			for b: RigidBody3D in props.get_node(prop_name).get_meta("bodies"):
				fastest[prop_name] = maxf(fastest.get(prop_name, 0.0), b.linear_velocity.length())
	props.end_grab()
	print("BOMB TEST after the slam: bomb gone %s, second bomb (6 m away) gone %s" % [not props.has_node(bomb), not props.has_node(second_bomb)])
	for prop_name in crates:
		print("BOMB TEST %s (%s) fastest %.1f m/s" % [prop_name, props.kind_of(prop_name), fastest[prop_name]])
	if DisplayServer.get_name() != "headless":
		await _show_nuke(spawn)
	get_tree().quit()


# With a window: bomb_test_*.png of the drift car, the nuke lying there, and its blast
# seen from 190 m away as the seconds pass.
func _show_nuke(spawn: Callable) -> void:
	var camera := Camera3D.new()
	add_child(camera)
	camera.make_current()
	var snap := func(shot_name: String, from: Vector3, at: Vector3) -> void:
		camera.position = from
		camera.look_at(at)
		for frame in 4:
			await RenderingServer.frame_post_draw
		var path := ProjectSettings.globalize_path("user://bomb_test_%s.png" % shot_name)
		get_viewport().get_texture().get_image().save_png(path)
		print("BOMB TEST screenshot ", path)
	spawn.call("drift_car", Vector3(100, 0.05, 30))
	var nuke: String = spawn.call("nuke", Vector3(104, 0.05, 30))
	await get_tree().create_timer(1.5).timeout
	await snap.call("drift_car", Vector3(96.5, 1.7, 34.5), Vector3(100.5, 0.6, 30))
	await snap.call("drift_car_rear", Vector3(98.5, 1.5, 36.0), Vector3(100, 0.7, 30))
	await snap.call("nuke_prop", Vector3(105.6, 0.9, 31.6), Vector3(104, 0.4, 30))
	var far: String = spawn.call("nuke", Vector3(150, 0.05, 0))
	props._remove(props.get_node(nuke))
	await get_tree().create_timer(0.5).timeout
	props._explode_as_host(props.get_node(far))
	var clock := 0.0
	for moment: float in [0.1, 0.6, 1.5, 3.0, 5.0, 8.0, 12.0, 18.0, 22.0]:
		await get_tree().create_timer(moment - clock).timeout
		clock = moment
		await snap.call("nuke_%04.1fs" % moment, Vector3(-30, 8, 60), Vector3(150, 46, 0))


# Developer test (run with  -- --test-ui, not headless): screenshots of every menu
# and the in-game HUD, saved as ui_test_*.png in the user:// folder.
func _run_ui_test() -> void:
	var snap := func(shot_name: String) -> void:
		for frame in 15:
			await RenderingServer.frame_post_draw
		var path := ProjectSettings.globalize_path("user://ui_test_%s.png" % shot_name)
		get_viewport().get_texture().get_image().save_png(path)
		print("UI TEST screenshot ", path)
	await snap.call("main_menu")
	_on_main_menu_settings_pressed()
	await snap.call("settings")
	pause_menu._close_settings()
	_set_status("Couldn't connect. Check the IP address and that the host has clicked Host.")
	await snap.call("main_menu_status")
	# In game without opening the network port (offline counts as the host, ID 1).
	_start_offline_test_game()
	pause_menu.match_connection.text = "Room code: ABC123\nSame Wi-Fi IP: 192.168.1.20"
	await get_tree().create_timer(1.0).timeout
	players_root.get_node("1").inventory.add_tool("tool")
	await snap.call("hud")
	spawn_menu.open()
	await snap.call("spawn_menu")
	spawn_menu._search.text = "cube"
	spawn_menu._search.text_changed.emit("cube")
	await snap.call("spawn_menu_search")
	spawn_menu.close()
	pause_menu.open_pause()
	await snap.call("pause")
	pause_menu._open_controls()
	await snap.call("controls")
	pause_menu._open_credits()
	await snap.call("credits")
	pause_menu.open_settings(false)
	pause_menu._open_graphics()
	await snap.call("graphics")
	pause_menu._on_preset_pressed("Low")
	await snap.call("graphics_low")
	pause_menu._graphics_widgets["shadows"][0].item_selected.emit(4) # change one option by hand
	await snap.call("graphics_custom")
	# The secret switch at the bottom of the Graphics list (shown as if hovered).
	var secret: CheckButton = pause_menu._graphics_widgets["protogen"][0]
	var scroll := secret.get_parent().get_parent().get_parent() as ScrollContainer
	await get_tree().process_frame
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await snap.call("graphics_secret_hidden")
	secret.get_parent().modulate.a = 1.0
	await snap.call("graphics_secret_shown")
	secret.toggled.emit(true)
	pause_menu.close_all()
	# Look at yourself from the front and the side with a separate camera.
	var me: Node3D = players_root.get_node("1")
	settings.camera_first_person = false # your own body is hidden in first person
	await get_tree().process_frame
	var look_camera := Camera3D.new()
	add_child(look_camera)
	for view in [["front", Vector3(0.4, 1.6, -2.0)], ["side", Vector3(2.0, 1.4, -0.6)], ["back", Vector3(-0.8, 1.7, 2.2)]]:
		var forward: Vector3 = -me.body_pivot.global_basis.z
		var eye: Vector3 = me.global_position + me.body_pivot.global_basis * view[1]
		look_camera.look_at_from_position(eye, me.global_position + Vector3.UP * 1.25)
		look_camera.make_current()
		await snap.call("protogen_" + view[0])
	settings.protogen = false
	await get_tree().create_timer(0.3).timeout
	print("UI TEST protogen parts after switching off: ", me.protogen_parts.size(), ", meshes ", me.model_meshes.size())
	look_camera.queue_free()
	me.camera.make_current()
	pause_menu._on_preset_pressed("Max")
	pause_menu.close_all()
	await snap.call("game_max")
	pause_menu._on_preset_pressed("Low")
	await snap.call("game_low")
	pause_menu._on_preset_pressed("High")
	get_tree().quit()


# Developer test (run with  -- --test-world, not headless): checks the ground is solid
# where it should be, then saves a few screenshots of the map to the user:// folder.
func _run_world_test() -> void:
	set_process(false)
	menu.hide()
	_set_world("range")
	var lobby_camera := Camera3D.new()
	add_child(lobby_camera)
	lobby_camera.make_current()
	await get_tree().physics_frame
	var space := get_world_3d().direct_space_state
	for spot in [Vector2(0, 8), Vector2(60, 60), Vector2(150, 30), Vector2(280, 0), Vector2(-200, 100), Vector2(0, -320)]:
		var query := PhysicsRayQueryParameters3D.create(Vector3(spot.x, 300, spot.y), Vector3(spot.x, -50, spot.y))
		var hit := space.intersect_ray(query)
		var expected: float = $World.height_at(spot.x, spot.y)
		print("WORLD TEST ground at %s: hit %s (map says %.2f)" % [spot, "%.2f on %s" % [hit.position.y, hit.collider.name] if hit else "NOTHING", expected])
	var views := [
		[Vector3(-12, 7, 20), Vector3(0, 2, 0)],
		[Vector3(60, 30, 70), Vector3(150, 0, 0)],
		[Vector3(120, 4, 30), Vector3(140, 2, -45)],
		[Vector3(0, 60, 100), Vector3(0, 40, -300)],
		[Vector3(221, 29, 34), Vector3(280, -7, 0)],
	]
	for i in views.size():
		lobby_camera.h_offset = 0.0
		lobby_camera.fov = 70
		lobby_camera.position = views[i][0]
		lobby_camera.look_at(views[i][1])
		for frame in 10:
			await RenderingServer.frame_post_draw
		var path := ProjectSettings.globalize_path("user://world_test_%d.png" % i)
		get_viewport().get_texture().get_image().save_png(path)
		print("WORLD TEST screenshot ", path)
	# In game, with the tool slots showing.
	_host()
	while not pause_menu.in_game:
		await get_tree().process_frame
	var me = players_root.get_node("1")
	me.inventory.add_tool("tool")
	me.inventory.cycle_mode(1)
	for frame in 20:
		await RenderingServer.frame_post_draw
	var hud_path := ProjectSettings.globalize_path("user://world_test_hud.png")
	get_viewport().get_texture().get_image().save_png(hud_path)
	print("WORLD TEST screenshot ", hud_path)
	# The starting car and donut.
	lobby_camera.position = Vector3(4, 4, -11)
	lobby_camera.look_at(Vector3(4, 0.5, 2))
	lobby_camera.make_current()
	for frame in 20:
		await RenderingServer.frame_post_draw
	var items_path := ProjectSettings.globalize_path("user://world_test_items.png")
	get_viewport().get_texture().get_image().save_png(items_path)
	print("WORLD TEST screenshot ", items_path)
	# The donut up close, and looking up at the sky.
	for shot in [["donut", Vector3(-6.0, 0.75, 4.75), Vector3(-6.0, 0.15, 6.0)], ["sky", Vector3(0, 2, 0), Vector3(0, 500, -60)]]:
		lobby_camera.position = shot[1]
		lobby_camera.look_at(shot[2])
		for frame in 20:
			await RenderingServer.frame_post_draw
		var shot_path := ProjectSettings.globalize_path("user://world_test_%s.png" % shot[0])
		get_viewport().get_texture().get_image().save_png(shot_path)
		print("WORLD TEST screenshot ", shot_path)
	# The basketball court, a hoop up close, and winding up a throw at it.
	var court: Node3D = world.get_node("BasketballCourt")
	var rim: Node3D = court.get_node("HoopNorth/Rim")
	for shot in [["court", court.global_position + Vector3(-13, 8, 19), court.global_position + Vector3(0, 1, -3)],
			["hoop", rim.global_position + Vector3(1.6, 0.5, 2.6), rim.global_position + Vector3(0, 0.1, -0.2)]]:
		lobby_camera.position = shot[1]
		lobby_camera.look_at(shot[2])
		for frame in 20:
			await RenderingServer.frame_post_draw
		var shot_path := ProjectSettings.globalize_path("user://world_test_%s.png" % shot[0])
		get_viewport().get_texture().get_image().save_png(shot_path)
		print("WORLD TEST screenshot ", shot_path)
	me.global_position = Vector3(rim.global_position.x + 0.6, 0.2, rim.global_position.z + 5.0)
	me.cam_yaw.rotation.y = 0.0
	me.cam_pitch.rotation.x = 0.42
	me.camera.make_current()
	await get_tree().create_timer(0.5).timeout
	props.request_spawn("basketball", Transform3D(Basis(), me.camera.global_position - me.camera.global_basis.z * 1.2))
	await get_tree().physics_frame
	await get_tree().physics_frame
	me._interact()
	await get_tree().create_timer(0.6).timeout
	for view in ["ball_held", "ball_aim", "ball_aim_third", "ball_side"]:
		if view == "ball_aim":
			me._ball_charge = 0.0
			await get_tree().create_timer(0.42).timeout
		elif view == "ball_aim_third":
			me.settings.camera_first_person = false # not saved
			await get_tree().create_timer(0.3).timeout
		elif view == "ball_side":
			lobby_camera.position = me.global_position + Vector3(2.4, 1.5, -1.6)
			lobby_camera.look_at(me.global_position + Vector3(0.0, 1.2, -0.3))
			lobby_camera.make_current()
		for frame in 3:
			await RenderingServer.frame_post_draw
		var view_path := ProjectSettings.globalize_path("user://world_test_%s.png" % view)
		get_viewport().get_texture().get_image().save_png(view_path)
		print("WORLD TEST screenshot ", view_path, " holding ", me.grabbing, " wind-up ", snappedf(me._ball_charge, 0.01))
	get_tree().quit()


# Developer test (run with  -- --test-guns, not headless): each gun at the hip, down
# the sights, firing and reloading in first person, then held in third person.
func _run_guns_test() -> void:
	_start_offline_test_game()
	while not pause_menu.in_game:
		await get_tree().process_frame
	var me = players_root.get_node("1")
	var close_camera := Camera3D.new() # for third-person close-ups
	close_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_child(close_camera)
	var was_first_person: bool = settings.camera_first_person
	settings.camera_first_person = true
	var spot := Vector3(12.0, 0.0, 14.0)
	spot.y = $World.height_at(spot.x, spot.z) + 0.1
	me.global_position = spot
	me.reset_physics_interpolation()
	me.cam_yaw.rotation.y = -PI / 2.0
	me.cam_pitch.rotation.x = -0.05
	var shoot := func(name: String) -> void:
		for frame in 3:
			await RenderingServer.frame_post_draw
		var path := ProjectSettings.globalize_path("user://guns_test_%s.png" % name)
		get_viewport().get_texture().get_image().save_png(path)
		print("GUNS TEST screenshot ", path)
	var click := func(button: MouseButton, down: bool) -> void:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.pressed = down
		event.position = get_viewport().get_visible_rect().size / 2.0
		Input.parse_input_event(event)
	for id in ["pistol", "shotgun", "rifle", "sniper"]:
		combat.grant_item(1, id)
		me.inventory.add_tool(id)
		await get_tree().create_timer(0.8).timeout
		await shoot.call(id + "_hip")
		# A scope is looked through for real (right click steps the zoom); sights are held up.
		var scoped: bool = me.Guns.DATA[id].has("scope")
		if scoped:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
			click.call(MOUSE_BUTTON_RIGHT, true)
			click.call(MOUSE_BUTTON_RIGHT, false)
		for frame in 30:
			me._aim = maxf(me._aim, 0.0 if scoped else 1.0)
			await get_tree().process_frame
		await shoot.call(id + "_sights")
		if scoped:
			click.call(MOUSE_BUTTON_RIGHT, true)
			click.call(MOUSE_BUTTON_RIGHT, false)
			for frame in 20:
				await get_tree().process_frame
			await shoot.call(id + "_zoomed")
			print("GUNS TEST %s scope step %d, zoom %.1f, field of view %.1f" % [id, me._scope, me._scope_zoom, me.camera.fov])
		me._fire_after = 0
		me._try_fire()
		for frame in 2:
			me._aim = maxf(me._aim, 0.0 if scoped else 1.0)
			await get_tree().process_frame
		await shoot.call(id + "_fire")
		for frame in 12 if not scoped else 40:
			me._aim = maxf(me._aim, 0.0 if scoped else 1.0)
			await get_tree().process_frame
		await shoot.call(id + "_after")
		if scoped:
			print("GUNS TEST %s scope step after the shot: %d, aim %.2f" % [id, me._scope, me._aim])
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			me._scope = 0
		for frame in 30:
			await get_tree().process_frame
		var spec: Dictionary = me.Guns.DATA[id]
		me._ammo[id] = 0 if spec.action != "Pump" else int(spec.capacity) - 2
		me._start_reload()
		await get_tree().create_timer(0.5 * float(spec.reload) if spec.action != "Pump" else 0.6).timeout
		await shoot.call(id + "_reload")
		await get_tree().create_timer(3.0).timeout
		print("GUNS TEST %s rounds after reload: %d / %d" % [id, me._ammo[id], spec.capacity])
		# Close up in third person, from the right and from the front left.
		settings.camera_first_person = false
		me.cam_yaw.rotation.y = -PI / 2.0 # a real mouse may have turned the view while it was captured
		me.cam_pitch.rotation.x = -0.05
		for frame in 10:
			await get_tree().process_frame
		close_camera.fov = 40
		close_camera.make_current()
		var hands: Vector3 = me.gun_eye() + Vector3(0.3, -0.25, 0.0)
		for view in [["side", Vector3(0.1, 0.15, 1.1)], ["front", Vector3(1.0, 0.1, -0.7)]]:
			close_camera.position = hands + view[1]
			close_camera.look_at(hands)
			await shoot.call(id + "_third_" + view[0])
		settings.camera_first_person = true
		me.camera.make_current()
	# Admin Gun: hold left click on a crate, then right click for the bursting bullets.
	combat.grant_item(1, "admin")
	me.inventory.add_tool("admin")
	props.request_spawn("crate", Transform3D(Basis(), me.global_position + Vector3(9.0, 0.6, 0.0)))
	await get_tree().create_timer(1.2).timeout
	var target_crate: Node3D = props.get_child(props.get_child_count() - 1).get_meta("bodies")[0]
	var crate_start := target_crate.global_position
	me.cam_pitch.rotation.x = -0.09
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	click.call(MOUSE_BUTTON_LEFT, true)
	await get_tree().create_timer(0.4).timeout
	await shoot.call("admin_spray")
	click.call(MOUSE_BUTTON_LEFT, false)
	print("GUNS TEST admin spray pushed the crate %.2f m" % target_crate.global_position.distance_to(crate_start))
	click.call(MOUSE_BUTTON_RIGHT, true)
	await get_tree().create_timer(0.45).timeout
	await shoot.call("admin_blast")
	click.call(MOUSE_BUTTON_RIGHT, false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await get_tree().create_timer(0.5).timeout
	print("GUNS TEST admin blasts threw the crate %.2f m, my health %d" % [
			target_crate.global_position.distance_to(crate_start) if is_instance_valid(target_crate) else -1.0, me.health])
	settings.camera_first_person = false
	for frame in 10:
		await get_tree().process_frame
	close_camera.make_current()
	close_camera.position = me.gun_eye() + Vector3(0.3, -0.15, 0.55)
	close_camera.look_at(me.gun_eye() + Vector3(0.3, -0.25, 0.0))
	await shoot.call("admin_third")
	settings.camera_first_person = true
	me.camera.make_current()
	# The Multi-Tool: its screen, the menu pose with Ctrl held, and a mode change.
	me.inventory.add_tool("tool")
	me.cam_pitch.rotation.x = -0.05
	await get_tree().create_timer(0.8).timeout
	await shoot.call("tool_hip")
	var ctrl := InputEventKey.new()
	ctrl.keycode = KEY_CTRL
	ctrl.physical_keycode = KEY_CTRL
	ctrl.pressed = true
	Input.parse_input_event(ctrl)
	me.inventory.cycle_mode(1)
	await get_tree().create_timer(0.6).timeout
	await shoot.call("tool_menu")
	print("GUNS TEST tool mode after one step: %s (held %s)" % [me.inventory.mode, me._gun])
	ctrl = ctrl.duplicate()
	ctrl.pressed = false
	Input.parse_input_event(ctrl)
	me.inventory.cycle_mode(-1)
	await get_tree().create_timer(0.4).timeout
	# A sandbox tool: held like a gun, and the Gravity Gun's beam leaves its emitter.
	props.request_spawn("crate", Transform3D(Basis(), me.global_position + Vector3(3.0, 1.0, 0.0)))
	await get_tree().create_timer(1.5).timeout
	me.cam_pitch.rotation.x = -0.3
	me._try_grab("gravity", 10.0)
	print("GUNS TEST tool held: %s, grabbing: %s" % [me._gun, me.grabbing])
	await get_tree().create_timer(0.6).timeout
	await shoot.call("tool_grab")
	me._release_grab()
	settings.camera_first_person = false
	for frame in 10:
		await get_tree().process_frame
	close_camera.make_current()
	close_camera.position = me.gun_eye() + Vector3(0.4, 0.1, 1.0)
	close_camera.look_at(me.gun_eye() + Vector3(0.3, -0.25, 0.0))
	await shoot.call("tool_third")
	settings.camera_first_person = was_first_person
	get_tree().quit()


# Developer test for the joining side (run with  -- --join 127.0.0.1 --test-client):
# checks that spawned things show up, and that grabbing works from a guest.
func _run_client_test() -> void:
	while not pause_menu.in_game:
		await get_tree().process_frame
	await get_tree().create_timer(2.0).timeout
	print("CLIENT TEST sees ", props.get_child_count(), " props: ", props.get_children().map(func(p): return "%s=%s" % [p.name, p.get_meta("kind")]))
	props.begin_grab("prop_3", 0, Vector3.ZERO, Vector3(-2, 3.0, -6))
	for i in 120: # hold the ball 3 m up for 2 seconds
		props.update_grab(Vector3(-2, 3.0, -6))
		await get_tree().physics_frame
	for prop in props.get_children():
		var b: Node3D = prop.get_meta("bodies")[0]
		print("CLIENT TEST copy of ", prop.name, " first part at (%.2f, %.2f, %.2f)" % [b.global_position.x, b.global_position.y, b.global_position.z])
	var host_player = players_root.get_node_or_null("1")
	if host_player:
		print("CLIENT TEST host player animation state: ", host_player.current_anim)
		print("CLIENT TEST host is a protogen here: %s (%d parts)" % [host_player.protogen, host_player.protogen_parts.get("meshes", []).size()])

	# Tools from the guest's side: launching, freezing (Gravity Gun right click) and removing.
	var crate: Node3D = props.get_node("prop_2").get_meta("bodies")[0]
	var before := crate.global_position.y
	props.request_push("prop_2", Vector3(0, 12, 0))
	await get_tree().create_timer(0.5).timeout
	print("CLIENT TEST launched crate: height %.2f -> %.2f" % [before, crate.global_position.y])
	var ball: Node3D = props.get_node("prop_3").get_meta("bodies")[0]
	props.begin_grab("prop_3", 0, Vector3.ZERO, Vector3(-2, 4.0, -6))
	for i in 30: # lift the ball, then freeze it in the air
		props.update_grab(Vector3(-2, 4.0, -6))
		await get_tree().physics_frame
	props.end_grab(true)
	await get_tree().create_timer(0.3).timeout
	var frozen_at := ball.global_position.y
	await get_tree().create_timer(1.0).timeout
	print("CLIENT TEST frozen ball height %.2f, one second later %.2f" % [frozen_at, ball.global_position.y])
	props.request_remove("prop_2")
	await get_tree().create_timer(0.5).timeout
	print("CLIENT TEST after removing the crate: ", props.get_children().map(func(p): return str(p.name)))
	get_tree().quit()
