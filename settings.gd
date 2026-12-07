extends RefCounted

## All the player's settings in one place. main.gd makes one of these and hands it
## to the players and the pause menu, so everyone reads the same values.
## They're saved to a file so they stick between sessions.

const Graphics := preload("res://graphics.gd")
const SAVE_PATH := "user://settings.cfg"
const NAMES := ["camera_first_person", "mouse_sensitivity", "invert_y", "fov", "steering_limit",
		"fullscreen", "vsync", "max_fps", "show_fps",
		"graphics_preset", "render_scale", "upscaler", "msaa", "screen_aa", "taa", "shadows",
		"shadow_distance", "view_distance", "ambient_occlusion", "indirect_light", "reflections",
		"global_illumination", "glow", "fog", "fog_density", "texture_filtering", "model_detail", "debanding",
		"brightness", "contrast", "saturation", "protogen"]

var camera_first_person := false
var mouse_sensitivity := 1.0 # multiplier: 1.0 = normal
var invert_y := false
var fov := 75.0
# Driving: A and D turn the wheels no further than the tyres can use at the car's speed,
# and as far as it takes to steer into a slide. Off: the keys go to full lock at any speed.
var steering_limit := true
var fullscreen := false
var vsync := true
var max_fps := 0 # 0 = no limit
var show_fps := false

# Graphics (graphics.gd says what each one does and what the presets set).
# Defaults are the "High" preset.
var graphics_preset := "High"
var render_scale := 1.0
var upscaler := 0 # 0 plain, 1 FSR 1, 2 FSR 2
var msaa := 1 # 0 off, 1 2x, 2 4x, 3 8x
var screen_aa := 0 # 0 off, 1 FXAA, 2 SMAA
var taa := false
var shadows := 3 # 0 off .. 4 ultra
var shadow_distance := 140.0
var view_distance := 1200.0
var ambient_occlusion := true
var indirect_light := false
var reflections := false
var global_illumination := false
var glow := true
var fog := true
var fog_density := 1.0
var texture_filtering := 3 # 0 off, 1 2x, 2 4x, 3 8x, 4 16x
var model_detail := 2 # 0 low .. 3 max
var debanding := true
var brightness := 1.0
var contrast := 1.0
var saturation := 1.0
var protogen := false # secret: the faint switch at the very bottom of the Graphics menu

# Not saved: true while the pause/settings menu is on screen (players ignore input then)
var menu_open := false
var aiming := false # looking down a gun's sights (not saved)
# Not saved: true while the Q spawn menu is held open (you can still walk, but not look/grab)
var spawn_menu_open := false
var hud_hidden := false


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
# Fullscreen is a borderless window exactly the size of the screen, not Godot's own
# fullscreen mode: on some PCs (seen on the owner's) that mode stutters badly while the
# game has focus, even in an empty project. This looks the same and runs smoothly.
func apply_display() -> void:
	var mode := DisplayServer.window_get_mode()
	if mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN \
			or (fullscreen and mode == DisplayServer.WINDOW_MODE_MAXIMIZED):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	var is_fullscreen := DisplayServer.window_get_flag(DisplayServer.WINDOW_FLAG_BORDERLESS)
	var screen := DisplayServer.window_get_current_screen()
	if fullscreen and not is_fullscreen:
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
		DisplayServer.window_set_position(DisplayServer.screen_get_position(screen))
		DisplayServer.window_set_size(DisplayServer.screen_get_size(screen))
	elif not fullscreen and is_fullscreen:
		DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
		var size := Vector2i(1280, 720)
		DisplayServer.window_set_size(size)
		DisplayServer.window_set_position(DisplayServer.screen_get_position(screen) + (DisplayServer.screen_get_size(screen) - size) / 2)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = max_fps


func apply_preset(preset: String) -> void:
	for setting in Graphics.PRESETS[preset]:
		set(setting, Graphics.PRESETS[preset][setting])
	graphics_preset = preset


func apply_graphics(viewport: Viewport) -> void:
	Graphics.apply(self, viewport)
