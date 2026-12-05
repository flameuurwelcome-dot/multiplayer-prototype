extends RefCounted

## Graphics options: the presets, the list the Graphics menu shows, and how the saved
## settings (settings.gd) are handed to the engine. Brightness/contrast/saturation and
## the Display options aren't part of the presets.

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


static func is_preset_setting(setting: String) -> bool:
	return PRESETS["High"].has(setting)


static func apply(s, viewport: Viewport) -> void:
	viewport.scaling_3d_scale = s.render_scale
	viewport.scaling_3d_mode = [Viewport.SCALING_3D_MODE_BILINEAR, Viewport.SCALING_3D_MODE_FSR,
			Viewport.SCALING_3D_MODE_FSR2][s.upscaler]
	viewport.msaa_3d = s.msaa
	viewport.screen_space_aa = s.screen_aa
	viewport.use_taa = s.taa
	viewport.use_debanding = s.debanding
	viewport.anisotropic_filtering_level = s.texture_filtering
	viewport.mesh_lod_threshold = LOD_THRESHOLDS[s.model_detail]

	for meadow in viewport.get_tree().get_nodes_in_group("meadow"):
		meadow.set_detail(s.model_detail)

	RenderingServer.directional_shadow_atlas_set_size(SHADOW_SIZES[s.shadows], true)
	RenderingServer.directional_soft_shadow_filter_set_quality(SHADOW_FILTERS[s.shadows])
	for sun in viewport.get_tree().get_nodes_in_group("sun"):
		sun.shadow_enabled = s.shadows > 0
		sun.directional_shadow_max_distance = s.shadow_distance
	for lamp: Light3D in viewport.get_tree().get_nodes_in_group("industrial_lights"):
		lamp.shadow_enabled = s.shadows > 1 and lamp.get_meta("shadow_fixture", true)
	for lamp: Light3D in viewport.get_tree().get_nodes_in_group("studio_lights"):
		lamp.shadow_enabled = s.shadows > 0

	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	for world_env in viewport.get_tree().get_nodes_in_group("world_environment"):
		var env: Environment = world_env.environment
		var indoor: bool = world_env.get_meta("indoor", false)
		var studio_preview: bool = world_env.get_viewport().get_meta("studio_preview", false)
		env.ssao_enabled = s.ambient_occlusion and not studio_preview
		env.ssil_enabled = s.indirect_light and not indoor
		env.sdfgi_enabled = s.global_illumination and forward_plus and not studio_preview
		env.ssr_enabled = s.reflections and not indoor
		env.glow_enabled = s.glow
		env.fog_enabled = s.fog and not indoor
		env.adjustment_enabled = true
		env.adjustment_brightness = s.brightness
		env.adjustment_contrast = s.contrast
		env.adjustment_saturation = s.saturation
	# How far you can see is the cameras' far plane (player.gd reads view_distance too).
	var camera := viewport.get_camera_3d()
	if camera:
		camera.far = s.view_distance
