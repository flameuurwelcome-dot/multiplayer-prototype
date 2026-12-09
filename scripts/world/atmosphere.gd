extends Node3D

## The physical sky and its reflection cubemap are only refreshed when the sun moves.
## Cloud drift lives in a separate, depth-tested pass so it can stay smooth at any FPS.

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
	_sky_material = environment.sky.sky_material
	_cloud_material = $CloudDeck.material_override
	configure(hour, cycling)


func configure(value: float, advance: bool) -> void:
	hour = fposmod(value, 24.0)
	cycling = advance
	set_process(advance)
	if sun:
		_refresh()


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
	sun.basis = Basis.looking_at(-to_sun)
	sun.light_energy = lerpf(0.0, 1.10, smoothstep(-0.025, 0.30, to_sun.y))
	sun.light_color = Color("#fff2e4").lerp(Color("#ffab70"), sunset * 0.74)
	moon.basis = Basis.looking_at(to_sun)
	moon.light_energy = 0.18 * (1.0 - daylight)
	environment.ambient_light_color = Color("#8499d1").lerp(Color("#c9d6eb"), daylight)
	environment.ambient_light_energy = lerpf(0.19, 0.44, daylight)
	environment.fog_light_color = Color("#252e47").lerp(Color("#859eb9"), daylight)
	_sky_material.set_shader_parameter("sun_direction", to_sun)
	_cloud_material.set_shader_parameter("sun_direction", to_sun)
	_cloud_material.set_shader_parameter("daylight", daylight)
	_cloud_material.set_shader_parameter("warmth", sunset * smoothstep(-0.16, 0.02, to_sun.y))
