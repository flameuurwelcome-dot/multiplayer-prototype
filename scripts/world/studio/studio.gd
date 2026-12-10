extends "res://scripts/world/map_geometry.gd"

const StudioLighting := preload("res://scripts/world/studio/studio_lighting.gd")
const StudioConsoleScene := preload("res://scenes/ui/studio_console.tscn")
const StudioConsole := preload("res://scripts/world/studio/studio_console.gd")

@export var menu_preview := false
var console: StudioConsole
var _shadow_layout: PackedInt32Array
var _shadow_atlas_size := 0

@onready var lighting: StudioLighting = $Lighting
@onready var stage_mark: Marker3D = $StageMark


func _ready() -> void:
	_collect_scene_occluders()
	var viewport := get_viewport()
	_shadow_atlas_size = viewport.positional_shadow_atlas_size
	_shadow_layout = StudioLighting.reserve_shadow_slots(viewport, menu_preview)
	viewport.add_to_group("studio_viewports")
	var atmosphere := $Atmosphere
	if menu_preview:
		atmosphere.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		atmosphere.environment.ambient_light_color = Color("#bac7d1")
		atmosphere.environment.ambient_light_energy = 0.00265 if atmosphere._physical else 0.39

	var linked_lights := {}
	for fixture: SpotLight3D in lighting.get_children():
		if menu_preview:
			fixture.shadow_enabled = fixture.get_meta(&"stage_shadow", false)
			fixture.light_size = 0.0
			if not fixture.shadow_enabled:
				fixture.remove_from_group("studio_lights")
		if fixture.has_meta(&"fixture"):
			var primary: StringName = fixture.get_meta(&"fixture")
			if not linked_lights.has(primary):
				var linked: Array[SpotLight3D] = []
				linked_lights[primary] = linked
			linked_lights[primary].append(fixture)

	for fixture: SpotLight3D in lighting.get_children():
		if not fixture.has_meta(&"caption"):
			continue
		var linked: Array[SpotLight3D] = []
		if linked_lights.has(fixture.name):
			linked = linked_lights[fixture.name]
		var lens: StandardMaterial3D = fixture.get_meta(&"lens")
		if atmosphere._physical:
			lens.emission_intensity = 260.0
		lighting.register(fixture, fixture.get_meta(&"caption"), linked, lens)
	lighting.set_environment(atmosphere.environment, $LightmapGI)

	if not menu_preview:
		console = StudioConsoleScene.instantiate()
		console.lighting = lighting
		console.transform = $ConsolePosition.transform
		add_child(console)
		lighting.control_position = console.to_global(StudioConsole.CENTER)


func _exit_tree() -> void:
	var viewport := get_viewport()
	if viewport:
		viewport.remove_from_group("studio_viewports")
		viewport.positional_shadow_atlas_size = _shadow_atlas_size
		for quadrant in _shadow_layout.size():
			viewport.set_positional_shadow_atlas_quadrant_subdiv(quadrant, _shadow_layout[quadrant])
	super._exit_tree()
