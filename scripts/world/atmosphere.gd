extends Node3D

## The physical sky and its reflection cubemap are only refreshed when the sun moves.
## Cloud drift lives in a separate, depth-tested pass so it can stay smooth at any FPS.

signal clock_changed

const HOURS_PER_SECOND := 0.02
const REFRESH_PERIOD := 0.25

var hour := 14.0
var cycling := false
@export var indoor := false
var environment: Environment
var sun: DirectionalLight3D
var moon: DirectionalLight3D
var _cloud_material: ShaderMaterial
var _sky_material: ShaderMaterial
var _remaining := 0.0


func _ready() -> void:
	environment = $WorldEnvironment.environment
	if indoor:
		set_process(false)
		return
	sun = $Sun
	moon = $Moon
	moon.add_to_group("sun")
	moon.light_color = Color("#cedbfa")
	moon.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	moon.directional_shadow_split_1 = 0.24
	moon.directional_shadow_blend_splits = true
	_sky_material = environment.sky.sky_material
	_cloud_material = $CloudDeck.material_override
	configure(hour, cycling)


func configure(value: float, advance: bool) -> void:
	var wrapped := fposmod(value, 24.0)
	var clock_updated := not is_equal_approx(hour, wrapped) or cycling != advance
	hour = wrapped
	cycling = advance
	set_process(advance)
	if sun:
		_refresh()
	if clock_updated:
		clock_changed.emit()


func _process(delta: float) -> void:
	hour = fposmod(hour + delta * HOURS_PER_SECOND, 24.0)
	_remaining -= delta
	if sun and _remaining <= 0.0:
		_refresh()


func _refresh() -> void:
	_remaining = REFRESH_PERIOD
	var angle := (hour - 6.0) * TAU / 24.0
	var path := Vector3.BACK.rotated(Vector3.UP, deg_to_rad(-32))
	var up := Vector3.UP.rotated(path, deg_to_rad(21))
	var east := path.cross(up).normalized()
	var to_sun := up * sin(angle) + east * cos(angle)
	var daylight := smoothstep(-0.12, 0.32, to_sun.y)
	var sunset := 1.0 - smoothstep(0.02, 0.45, to_sun.y)
	var to_moon := Vector3(-to_sun.x, -to_sun.y * 0.58, -to_sun.z).normalized()
	var moonlight := smoothstep(0.0, 0.28, to_moon.y)
	sun.basis = Basis.looking_at(-to_sun)
	sun.light_energy = lerpf(0.0, 1.10, smoothstep(-0.025, 0.30, to_sun.y))
	sun.light_color = Color("#fff2e4").lerp(Color("#ffab70"), sunset * 0.74)
	sun.visible = sun.light_energy > 0.0
	moon.basis = Basis.looking_at(-to_moon)
	moon.light_energy = 0.36 * moonlight
	moon.visible = moonlight > 0.0
	environment.ambient_light_color = Color("#8b9ab6").lerp(Color("#c9d6eb"), daylight)
	environment.ambient_light_energy = lerpf(0.14, 0.44, daylight)
	environment.fog_light_color = Color("#283448").lerp(Color("#859eb9"), daylight)
	_sky_material.set_shader_parameter("sun_direction", to_sun)
	_sky_material.set_shader_parameter("moon_direction", to_moon)
	_cloud_material.set_shader_parameter("sun_direction", to_sun)
	_cloud_material.set_shader_parameter("moon_direction", to_moon)
	_cloud_material.set_shader_parameter("moonlight", moonlight)
	_cloud_material.set_shader_parameter("daylight", daylight)
	_cloud_material.set_shader_parameter("warmth", sunset * smoothstep(-0.16, 0.02, to_sun.y))
