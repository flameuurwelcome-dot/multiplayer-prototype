extends RefCounted

## First-person gun and arms are drawn with their own, fixed field of view (like most
## shooters), so they look the same at any FOV setting and never poke into walls.
## material() turns a StandardMaterial3D/ORMMaterial3D into a copy whose shader
## projects with FOV and pulls the depth right up to the camera (viewmodel shader below).

const FOV := 52.0 # degrees, vertical
const FOCAL := 1.0 / tan(deg_to_rad(FOV) * 0.5)

const CODE := """
uniform float viewmodel_focal = 2.0;
uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D albedo_texture : source_color, MATERIAL_FILTER, hint_default_white;
uniform bool vertex_albedo = false;
uniform float roughness = 1.0;
uniform float metallic = 0.0;
uniform float specular = 0.5;
uniform bool use_orm = false;
uniform sampler2D orm_texture : hint_default_white, MATERIAL_FILTER;
uniform bool use_normal = false;
uniform sampler2D normal_texture : hint_normal, MATERIAL_FILTER;
uniform float normal_scale = 1.0;
uniform vec4 emission_color : source_color = vec4(0.0);
uniform sampler2D emission_texture : source_color, MATERIAL_FILTER, hint_default_black;
uniform float emission_energy = 0.0;
uniform bool emission_multiply = false;

void vertex() {
	vec4 clip = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	clip.xy *= viewmodel_focal / abs(PROJECTION_MATRIX[1][1]);
	clip.z = mix(clip.z, clip.w, 0.93); // drawn in front of the world
	POSITION = clip;
}

void fragment() {
	vec4 color = albedo * texture(albedo_texture, UV);
	if (vertex_albedo) {
		color *= COLOR;
	}
	ALBEDO = color.rgb;
	vec3 emissive_texel = texture(emission_texture, UV).rgb;
	EMISSION = (emission_multiply ? emission_color.rgb * emissive_texel : emission_color.rgb + emissive_texel)
			* emission_energy;
#ifdef USE_ALPHA
	ALPHA = color.a;
#endif
#ifndef UNSHADED
	if (use_orm) {
		vec4 orm = texture(orm_texture, UV);
		AO = orm.r;
		ROUGHNESS = orm.g * roughness;
		METALLIC = orm.b;
	} else {
		ROUGHNESS = roughness;
		METALLIC = metallic;
	}
	SPECULAR = specular;
	if (use_normal) {
		NORMAL_MAP = texture(normal_texture, UV).rgb;
		NORMAL_MAP_DEPTH = normal_scale;
	}
#endif
}
"""
const FILTERS := ["filter_nearest", "filter_linear", "filter_nearest_mipmap", "filter_linear_mipmap",
		"filter_nearest_mipmap_anisotropic", "filter_linear_mipmap_anisotropic"]

static var _shaders := {} # render modes -> Shader
static var _copies := {} # source material -> ShaderMaterial


static func material(source: Material) -> Material:
	if not source is BaseMaterial3D:
		return source
	if _copies.has(source):
		return _copies[source]
	var base := source as BaseMaterial3D
	var unshaded := base.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
	var add := base.blend_mode == BaseMaterial3D.BLEND_MODE_ADD
	var alpha := base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	var modes := ["cull_disabled" if base.cull_mode == BaseMaterial3D.CULL_DISABLED else "cull_back"]
	if unshaded:
		modes.append("unshaded")
	if add:
		modes.append_array(["blend_add", "depth_draw_never"])
	elif alpha:
		modes.append("depth_prepass_alpha")
	var render_modes := ", ".join(modes)
	var filter: String = FILTERS[base.texture_filter]
	var key := [render_modes, filter]
	if not _shaders.has(key):
		var shader := Shader.new()
		var defines := ("#define USE_ALPHA\n" if alpha else "") + ("#define UNSHADED\n" if unshaded else "")
		shader.code = "shader_type spatial;\nrender_mode %s;\n%s%s" % [render_modes, defines, CODE.replace("MATERIAL_FILTER", filter)]
		_shaders[key] = shader
	var copy := ShaderMaterial.new()
	copy.shader = _shaders[key]
	copy.render_priority = base.render_priority
	copy.set_meta(&"source", base)
	copy.set_shader_parameter("viewmodel_focal", FOCAL)
	_copies[source] = copy
	refresh(copy)
	return copy


# Copy the source material's current values (colours, textures) into its copy.
static func refresh(copy: ShaderMaterial) -> void:
	var base: BaseMaterial3D = copy.get_meta(&"source")
	copy.set_shader_parameter("albedo", base.albedo_color)
	copy.set_shader_parameter("albedo_texture", base.albedo_texture)
	copy.set_shader_parameter("vertex_albedo", base.vertex_color_use_as_albedo)
	copy.set_shader_parameter("roughness", base.roughness)
	copy.set_shader_parameter("metallic", base.metallic)
	copy.set_shader_parameter("specular", base.metallic_specular)
	var orm := base as ORMMaterial3D
	copy.set_shader_parameter("use_orm", orm != null and orm.orm_texture != null)
	if orm:
		copy.set_shader_parameter("orm_texture", orm.orm_texture)
	copy.set_shader_parameter("use_normal", base.normal_enabled and base.normal_texture != null)
	copy.set_shader_parameter("normal_texture", base.normal_texture)
	copy.set_shader_parameter("normal_scale", base.normal_scale)
	copy.set_shader_parameter("emission_color", base.emission)
	copy.set_shader_parameter("emission_texture", base.emission_texture)
	copy.set_shader_parameter("emission_energy", base.emission_energy_multiplier if base.emission_enabled else 0.0)
	copy.set_shader_parameter("emission_multiply", base.emission_operator == BaseMaterial3D.EMISSION_OP_MULTIPLY)


# Every mesh under root draws as part of the viewmodel (on) or normally (off).
static func apply(root: Node, on: bool) -> void:
	var meshes: Array[Node] = root.find_children("*", "MeshInstance3D", true, false)
	if root is MeshInstance3D:
		meshes.append(root)
	for mesh: MeshInstance3D in meshes:
		if mesh.material_override:
			mesh.material_override = _swap(mesh.material_override, on)
		elif mesh.mesh:
			for surface in mesh.mesh.get_surface_count():
				var current := mesh.get_surface_override_material(surface)
				if current == null:
					current = mesh.mesh.surface_get_material(surface)
				if current:
					mesh.set_surface_override_material(surface, _swap(current, on))


static func _swap(current: Material, on: bool) -> Material:
	if on:
		return material(current)
	return current.get_meta(&"source") if current.has_meta(&"source") else current


# Where a point near a first-person gun appears to be: the same spot on screen at the
# same distance, so effects in the world (smoke, shells, tracers) start at the drawn muzzle.
static func apparent(camera: Camera3D, point: Vector3) -> Vector3:
	var local := camera.to_local(point)
	var world_focal := 1.0 / tan(deg_to_rad(camera.fov) * 0.5)
	local.x *= FOCAL / world_focal
	local.y *= FOCAL / world_focal
	return camera.to_global(local)
