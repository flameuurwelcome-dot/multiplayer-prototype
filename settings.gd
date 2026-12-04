extends RefCounted

## All the player's settings in one place. main.gd makes one of these and hands it
## to the players and the pause menu, so everyone reads the same values.
## They're saved to a file so they stick between sessions.

const SAVE_PATH := "user://settings.cfg"
const NAMES := ["camera_first_person", "mouse_sensitivity", "invert_y", "fov",
		"fullscreen", "vsync", "max_fps", "show_fps"]

var camera_first_person := false
var mouse_sensitivity := 1.0 # multiplier: 1.0 = normal
var invert_y := false
var fov := 75.0
var fullscreen := false
var vsync := true
var max_fps := 0 # 0 = no limit
var show_fps := false

# Not saved: true while the pause/settings menu is on screen (players ignore input then)
var menu_open := false
# Not saved: true while the Q spawn menu is held open (you can still walk, but not look/grab)
var spawn_menu_open := false


func load_from_disk() -> void:
	var file := ConfigFile.new()
	if file.load(SAVE_PATH) != OK:
		return # first launch, keep the defaults
	for setting in NAMES:
		set(setting, file.get_value("settings", setting, get(setting)))


func save() -> void:
	var file := ConfigFile.new()
	for setting in NAMES:
		file.set_value("settings", setting, get(setting))
	file.save(SAVE_PATH)


func reset_to_defaults() -> void:
	var fresh = get_script().new()
	for setting in NAMES:
		set(setting, fresh.get(setting))


# Window/screen settings take effect immediately.
func apply_display() -> void:
	var mode := DisplayServer.window_get_mode()
	var is_fullscreen := mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	if fullscreen and not is_fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif not fullscreen and is_fullscreen:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = max_fps
