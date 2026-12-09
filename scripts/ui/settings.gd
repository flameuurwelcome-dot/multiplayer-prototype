extends RefCounted

## All the player's settings in one place. main.gd makes one of these and hands it
## to the players and the pause menu, so everyone reads the same values.
## They're saved to a file so they stick between sessions.

const SAVE_PATH := "user://settings.cfg"
const NAMES := ["camera_first_person", "mouse_sensitivity", "invert_y", "fov", "steering_limit",
		"fullscreen", "vsync", "max_fps", "show_fps",
		"graphics_preset", "render_scale", "upscaler", "msaa", "screen_aa", "taa", "shadows",
		"shadow_distance", "view_distance", "ambient_occlusion", "indirect_light", "reflections",
		"global_illumination", "glow", "fog", "fog_density", "texture_filtering", "model_detail", "debanding",
		"brightness", "contrast", "saturation", "protogen"]

const PRESETS := {
	"Low": {"render_scale": 0.67, "upscaler": 1, "msaa": 0, "screen_aa": 1, "taa": false,
		"shadows": 1, "shadow_distance": 60.0, "view_distance": 600.0, "ambient_occlusion": false,
		"indirect_light": false, "reflections": false, "global_illumination": false, "glow": false,
		"fog": true, "texture_filtering": 1, "model_detail": 0, "debanding": false},
	"Medium": {"render_scale": 0.85, "upscaler": 1, "msaa": 0, "screen_aa": 1, "taa": false,
		"shadows": 2, "shadow_distance": 100.0, "view_distance": 900.0, "ambient_occlusion": true,
		"indirect_light": false, "reflections": false, "global_illumination": false, "glow": true,
		"fog": true, "texture_filtering": 2, "model_detail": 1, "debanding": false},
	"High": {"render_scale": 1.0, "upscaler": 0, "msaa": 1, "screen_aa": 0, "taa": false,
		"shadows": 3, "shadow_distance": 140.0, "view_distance": 1200.0, "ambient_occlusion": true,
		"indirect_light": false, "reflections": false, "global_illumination": false, "glow": true,
		"fog": true, "texture_filtering": 3, "model_detail": 2, "debanding": true},
	"Max": {"render_scale": 1.0, "upscaler": 0, "msaa": 3, "screen_aa": 0, "taa": true,
		"shadows": 4, "shadow_distance": 250.0, "view_distance": 2000.0, "ambient_occlusion": true,
		"indirect_light": true, "reflections": true, "global_illumination": true, "glow": true,
		"fog": true, "texture_filtering": 4, "model_detail": 3, "debanding": true},
}

# What the Graphics menu shows, in sections. Each row: [setting, label, kind]
#   no kind            on/off switch
#   Array of labels    a drop-down (the setting stores the index)
#   Dictionary         a drop-down of label -> value
#   Vector3            a slider (min, max, step); a 4th item is how to show the number
const OPTIONS := [
	["Display", [
		["fullscreen", "Fullscreen"],
		["vsync", "VSync"],
		["max_fps", "Max FPS", {"Unlimited": 0, "30": 30, "60": 60, "120": 120, "144": 144, "240": 240, "360": 360}],
		["show_fps", "Show FPS counter"],
	]],
	["Sharpness", [
		["render_scale", "Render resolution", Vector3(0.1, 2.0, 0.01), "×"],
		["upscaler", "Upscaling", ["Plain", "AMD FSR 1", "AMD FSR 2"]],
		["msaa", "Anti-aliasing (MSAA)", ["Off", "2x", "4x", "8x"]],
		["screen_aa", "Edge smoothing", ["Off", "FXAA", "SMAA"]],
		["taa", "Temporal anti-aliasing"],
		["texture_filtering", "Texture filtering", ["Off", "2x", "4x", "8x", "16x"]],
		["debanding", "Debanding"],
	]],
	["Lighting", [
		["shadows", "Shadows", ["Off", "Low", "Medium", "High", "Ultra"]],
		["shadow_distance", "Shadow distance", Vector3(1.0, INF, 1.0), "m"],
		["ambient_occlusion", "Ambient occlusion"],
		["indirect_light", "Indirect lighting (SSIL)"],
		["global_illumination", "Global illumination (SDFGI)"],
		["reflections", "Screen reflections"],
		["glow", "Glow"],
		["fog", "Distance haze"],
		["fog_density", "Fog density", Vector3(0.0, INF, 0.05), "×"],
	]],
	["Detail", [
		["view_distance", "View distance", Vector3(1.0, INF, 1.0), "m"],
		["model_detail", "Model detail", ["Low", "Medium", "High", "Max"]],
	]],
	["Picture", [
		["brightness", "Brightness", Vector3(0.0, INF, 0.01), "×"],
		["contrast", "Contrast", Vector3(0.0, INF, 0.01), "×"],
		["saturation", "Saturation", Vector3(0.0, INF, 0.01), "×"],
	]],
]

const SHADOW_SIZES := [1024, 1024, 2048, 4096, 8192]
const SHADOW_FILTERS := [0, 1, 2, 3, 5] # RenderingServer soft shadow quality
const LOD_THRESHOLDS := [4.0, 2.0, 1.0, 0.0] # pixels of error allowed before a simpler model is used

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
	for setting in PRESETS[preset]:
		set(setting, PRESETS[preset][setting])
	graphics_preset = preset


static func is_preset_setting(setting: String) -> bool:
	return PRESETS["High"].has(setting)


func apply_graphics(viewport: Viewport) -> void:
	var renderer := RenderingServer.get_current_rendering_method()
	var forward_plus := renderer == "forward_plus"
	_apply_viewport(viewport, renderer)
	var shadow_atlas: int = SHADOW_SIZES[shadows] if shadows > 0 else 0
	for studio_view: Viewport in viewport.get_tree().get_nodes_in_group("studio_viewports"):
		if studio_view != viewport:
			_apply_viewport(studio_view, renderer)
		# The console monitor has a 480×270 render target.
		studio_view.positional_shadow_atlas_size = shadow_atlas >> 2 if studio_view is SubViewport and not studio_view.own_world_3d else shadow_atlas
	for world in viewport.get_tree().get_nodes_in_group("baked_fixture_shadows"):
		world.set_shadow_quality(shadows, shadow_distance, shadow_atlas)

	for meadow in viewport.get_tree().get_nodes_in_group("meadow"):
		meadow.set_detail(model_detail)

	RenderingServer.directional_shadow_atlas_set_size(SHADOW_SIZES[shadows], true)
	RenderingServer.directional_soft_shadow_filter_set_quality(SHADOW_FILTERS[shadows])
	RenderingServer.positional_soft_shadow_filter_set_quality(SHADOW_FILTERS[shadows])
	for sky_light: DirectionalLight3D in viewport.get_tree().get_nodes_in_group("sun"):
		sky_light.shadow_enabled = shadows > 0
		sky_light.directional_shadow_max_distance = shadow_distance
	for daylight in viewport.get_tree().get_nodes_in_group("daylight_bake"):
		daylight.update_shadows()
	for lamp: Light3D in viewport.get_tree().get_nodes_in_group("industrial_lights"):
		lamp.shadow_enabled = shadows > 1 and lamp.get_meta("shadow_fixture", true)
	for lamp: SpotLight3D in viewport.get_tree().get_nodes_in_group("studio_lights"):
		lamp.shadow_enabled = shadows > 0
		lamp.distance_fade_enabled = true
		lamp.distance_fade_shadow = shadow_distance
		lamp.distance_fade_begin = maxf(view_distance, shadow_distance) + lamp.spot_range

	var fog_active: bool = fog and fog_density > 0.0
	for world_env: WorldEnvironment in viewport.get_tree().get_nodes_in_group("world_environment"):
		var env: Environment = world_env.environment
		var indoor: bool = world_env.get_meta("indoor", false)
		var baked_lighting: bool = world_env.get_meta("baked_lighting", false)
		env.ssao_enabled = ambient_occlusion and renderer != "mobile"
		env.ssil_enabled = indirect_light and forward_plus and not baked_lighting
		env.sdfgi_enabled = global_illumination and forward_plus and not baked_lighting
		env.ssr_enabled = reflections and forward_plus
		env.glow_enabled = glow
		env.fog_density = float(world_env.get_meta("base_fog_density")) * fog_density
		env.volumetric_fog_density = float(world_env.get_meta("base_volumetric_fog_density")) * fog_density
		env.volumetric_fog_enabled = fog_active and indoor and forward_plus
		env.fog_enabled = fog_active and not env.volumetric_fog_enabled
		env.adjustment_enabled = true
		env.adjustment_brightness = brightness
		env.adjustment_contrast = contrast
		env.adjustment_saturation = saturation
	for studio in viewport.get_tree().get_nodes_in_group("studio_lighting"):
		studio.set_indirect_quality(global_illumination and forward_plus, indirect_light and forward_plus)


func _apply_viewport(viewport: Viewport, renderer: StringName) -> void:
	var forward_plus := renderer == "forward_plus"
	viewport.scaling_3d_scale = render_scale
	viewport.scaling_3d_mode = [Viewport.SCALING_3D_MODE_BILINEAR, Viewport.SCALING_3D_MODE_FSR,
			Viewport.SCALING_3D_MODE_FSR2][upscaler] if forward_plus else Viewport.SCALING_3D_MODE_BILINEAR
	viewport.msaa_3d = msaa
	viewport.screen_space_aa = screen_aa if renderer != "gl_compatibility" else Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.use_taa = taa and forward_plus
	viewport.use_debanding = debanding
	viewport.anisotropic_filtering_level = texture_filtering
	viewport.mesh_lod_threshold = LOD_THRESHOLDS[model_detail]
	var camera := viewport.get_camera_3d()
	if camera:
		camera.far = view_distance
